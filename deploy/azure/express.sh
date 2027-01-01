#!/usr/bin/env bash
# ============================================================
# Switch the shared environment to Azure Container Apps express
# ============================================================
# CodeLens and FluxDB run in one Container Apps environment. In a
# standard environment, waking a sleeping app takes Azure about
# twenty seconds; in an express one it takes a few, for the same
# price. This changes the environment in place, so both apps keep
# their names, settings and web addresses.
#
# The "Switch to Azure Express" workflow runs the steps one by one.
# In Azure Cloud Shell, all of them at once:
#
#   bash CodeLens/deploy/azure/express.sh
#
#   check      both apps are ready and Azure agrees to the change
#   rehearse   do it to a throwaway environment first, and stop if
#              its web address changes: links to the apps would break
#   switch     change the real one, and change it back if it fails or
#              the web addresses change. Both sites are offline
#              meanwhile; Microsoft says 15 to 30 minutes
#   verify     both sites answer, then time a visit after they have
#              gone back to sleep
#   cleanup    remove the throwaway environment
#
# Safe to run again: a switch that was interrupted is picked up
# where it stopped, and one that fails is undone.
# ============================================================
set -euo pipefail

RESOURCE_GROUP="${RESOURCE_GROUP:-rg-portfolio}"
ENVIRONMENT="${ENVIRONMENT:-cae-portfolio}"
REHEARSAL="${REHEARSAL:-$ENVIRONMENT-rehearsal}"
# Where to rehearse when Azure refuses a second environment in the region of the
# real one: a student or trial subscription can have one a region. These all offer
# express, and where it happens makes no difference to what a rehearsal shows.
REHEARSAL_REGIONS="${REHEARSAL_REGIONS:-canadacentral francecentral norwayeast eastus2 northeurope}"
# Tags the subscription's policies require, as setup.sh recorded them.
if [ -z "${AZURE_TAGS:-}" ]; then AZURE_TAGS='{}'; fi
# How long to wait for Azure to change a mode, and how often to look.
MODE_TIMEOUT_SECONDS="${MODE_TIMEOUT_SECONDS:-2700}"
POLL_SECONDS="${POLL_SECONDS:-15}"
# Express puts an app to sleep five to six minutes after its last request.
SLEEP_SECONDS="${SLEEP_SECONDS:-450}"

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

# Git Bash on Windows: the Windows Azure CLI ends lines with CRLF.
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) az() { command az "$@" | tr -d '\r'; } ;;
esac

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
# On GitHub, notices and errors are shown on the page of the run.
notice() { if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::notice::$*"; else info "$*"; fi; }
fail() {
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error::$*"; else printf '\033[31merror: %s\033[0m\n' "$*" >&2; fi
  exit 1
}

# ---- Azure -------------------------------------------------------------------

SUBSCRIPTION_ID="${SUBSCRIPTION_ID:-$(az account show --query id -o tsv)}"
group_url="https://management.azure.com/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RESOURCE_GROUP/providers/Microsoft.App"
environment_api="api-version=2026-07-01"
app_api="api-version=2025-01-01"

# A workflow's sign-in to Azure lasts an hour, and the whole switch can take
# longer, so every step and every change starts with a new one.
sign_in_again() {
  [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] && [ -n "${AZURE_CLIENT_ID:-}" ] || return 0
  az login --service-principal --username "$AZURE_CLIENT_ID" --tenant "$AZURE_TENANT_ID" -o none \
    --federated-token "$(curl --silent --show-error --fail --retry 5 \
      --header "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
      "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=api://AzureADTokenExchange" | jq -r .value)"
  az account set --subscription "$SUBSCRIPTION_ID"
}

environment_url() { echo "$group_url/managedEnvironments/$1"; }

# An environment as "mode state domain".
describe() {
  az rest --method get --url "$(environment_url "$1")?$environment_api" |
    jq -r '.properties | "\(.environmentMode // "WorkloadProfiles") \(.provisioningState) \(.defaultDomain // "-")"'
}

# Every app in the shared environment, one JSON object a line.
apps() {
  az rest --method get --url "$group_url/containerApps?$app_api" |
    jq -c --arg environment "${ENVIRONMENT,,}" '.value[]
      | select((.properties.environmentId // .properties.managedEnvironmentId // "")
          | ascii_downcase | endswith("/managedenvironments/" + $environment))'
}

# Names of the resources of one type, so a missing one is not an error.
named() {
  az resource list --resource-group "$RESOURCE_GROUP" --resource-type "Microsoft.App/$1" --query '[].name' -o tsv
}

# Why Azure refused the last request, on one line. Its errors are nested, and the
# innermost one says what is wrong. Anybody can read the notices of a run in a
# public repository, so the subscription's id is left out.
refusal() {
  local text code message
  text="$(tr -s '\r\n\t ' ' ' < "$work/refusal" | sed 's/\\"/"/g')"
  code="$(grep -o '"code": *"[^"]*"' <<< "$text" | tail -n 1 | cut -d'"' -f4 || true)"
  message="$(grep -o '"message": *"[^"]*"' <<< "$text" | tail -n 1 | cut -d'"' -f4 || true)"
  if [ -n "$message" ]; then text="${code:+$code: }$message"; fi
  cut -c1-400 <<< "${text//"$SUBSCRIPTION_ID"/<id>}"
}

# Ask for a mode and wait for it. Returns 1 when Azure refuses or the change fails,
# and leaves the reason in $why.
why=""
change_mode() {
  local name="$1" mode="$2" started="$SECONDS" current="" state="" domain=""
  sign_in_again
  info "asking Azure to make $name $mode..."
  if ! az rest --method patch --url "$(environment_url "$name")?$environment_api" \
    --body "{\"properties\":{\"environmentMode\":\"$mode\"}}" -o none 2> "$work/refusal"; then
    why="Azure refused: $(refusal)"
    info "$why"
    return 1
  fi
  while [ $((SECONDS - started)) -lt "$MODE_TIMEOUT_SECONDS" ]; do
    sleep "$POLL_SECONDS"
    # One look that fails does not mean the change did.
    read -r current state domain < <(describe "$name" 2> /dev/null || echo "- unknown -") || true
    case "$state" in
      Succeeded)
        if [ "$current" = "$mode" ]; then
          info "$name is $mode, at $domain, after $((SECONDS - started)) seconds"
          return 0
        fi
        ;;
      Failed | Canceled | UpgradeFailed)
        why="Azure reports the change as $state."
        info "$why"
        return 1
        ;;
    esac
  done
  why="$name was still $current ($state) after $((MODE_TIMEOUT_SECONDS / 60)) minutes."
  info "$why"
  return 1
}

# Microsoft documents archiving an environment and restoring it as an express one.
# Asking for express directly is the same change in one step, so that is tried
# first. The real switch repeats whichever worked in the rehearsal.
make_express() {
  if [ "${EXPRESS_WAY:-direct}" = "direct" ]; then
    if change_mode "$1" Express; then
      EXPRESS_WAY=direct
      return 0
    fi
    [ -z "${EXPRESS_WAY:-}" ] || return 1
    info "trying it in two steps: archive, then restore as express"
  fi
  change_mode "$1" Archived && change_mode "$1" Express && EXPRESS_WAY=archive
}

# ---- steps -------------------------------------------------------------------

# Azure's verdict on the change. Prints its reasons when it says no.
eligible() {
  az rest --method post --url "$(environment_url "$ENVIRONMENT")/checkMigrationEligibility?$environment_api" \
    --body '{"targetMode":"Express"}' > "$work/verdict"
  [ "$(jq -r .isEligible "$work/verdict")" = "true" ]
}

check() {
  step "Check that both apps can move"
  local mode state domain app name revision blockers link
  read -r mode state domain < <(describe "$ENVIRONMENT") || fail "Could not read environment $ENVIRONMENT in $RESOURCE_GROUP."
  info "$ENVIRONMENT is $mode ($state), at $domain"
  if [ "$mode" = "Express" ]; then
    notice "$ENVIRONMENT is an express environment already."
    return 0
  fi
  apps > "$work/apps"
  [ -s "$work/apps" ] || fail "There are no apps in $ENVIRONMENT. Deploy them first."
  while read -r app; do
    name="$(jq -r .name <<< "$app")"
    revision="$(jq -r '.properties.latestReadyRevisionName // empty' <<< "$app")"
    [ -n "$revision" ] || fail "$name has no working version. Deploy it first."
    blockers="$(az rest --method get --url "$group_url/containerApps/$name/revisions/$revision?$app_api" | jq -r '
      .properties.template
      | [(.volumes[]? | select(.storageType == "AzureFile") | "keeps its data on a file share"),
         (.scale.rules[]? | select(.custom) | "has the \(.name) scale rule")]
      | unique | join(" and ")')"
    [ -z "$blockers" ] || fail "$name $blockers, which express does not support. Deploy the current master of its repository, then run this again. Nothing was changed."
    info "$name is ready"
  done < "$work/apps"

  if ! eligible; then
    # The environment still has links to the file shares the apps used to mount.
    # The shares themselves, and what is on them, are left alone.
    for link in $(az rest --method get --url "$(environment_url "$ENVIRONMENT")/storages?$environment_api" | jq -r '.value[]?.name'); do
      if az rest --method delete --url "$(environment_url "$ENVIRONMENT")/storages/$link?$environment_api" -o none; then
        info "unlinked the file share $link, which nothing uses any more"
      fi
    done
    if ! eligible; then
      fail "Azure says $ENVIRONMENT cannot become an express environment yet. $(
        jq -r '[.failureReasons[]? | "\(.code): \(.message)"] | join(" ")' "$work/verdict"
      ) Both apps run as before."
    fi
  fi
  info "Azure agrees to the change"
}

cleanup() {
  if grep -qx "$REHEARSAL" <<< "$(named managedEnvironments)"; then
    info "removing $REHEARSAL..."
    if grep -qx rehearsal <<< "$(named containerApps)"; then
      az resource delete --resource-group "$RESOURCE_GROUP" --resource-type Microsoft.App/containerApps --name rehearsal -o none
    fi
    az resource delete --resource-group "$RESOURCE_GROUP" --resource-type Microsoft.App/managedEnvironments --name "$REHEARSAL" -o none
  fi
}

# Stop the rehearsal: the real environment is as it was.
call_off() {
  cleanup || info "could not remove $REHEARSAL; the cleanup step tries again"
  fail "$* $ENVIRONMENT was not touched, and both apps run as before."
}

answers() {
  curl --silent --show-error --fail --retry 30 --retry-delay 5 --retry-all-errors --retry-max-time 300 \
    --max-time 60 --output /dev/null "$1"
}

# A small public image stands in for the apps, to see that an app survives the
# change and keeps its address.
rehearse() {
  step "Rehearse on a throwaway environment"
  local mode state before after home region regions created="" refusals="" url
  read -r mode state before < <(describe "$ENVIRONMENT") || fail "Could not read environment $ENVIRONMENT."
  if [ "$mode" != "WorkloadProfiles" ]; then
    info "$ENVIRONMENT is $mode, so there is nothing to rehearse"
    return 0
  fi
  cleanup
  home="$(az rest --method get --url "$(environment_url "$ENVIRONMENT")?$environment_api" |
    jq -r '.location | ascii_downcase | gsub(" "; "")')"
  regions="$home"
  for region in $REHEARSAL_REGIONS; do
    [ "$region" = "$home" ] || regions="$regions $region"
  done
  for region in $regions; do
    info "creating $REHEARSAL in $region (about 3 minutes)..."
    if az deployment group create --resource-group "$RESOURCE_GROUP" --name "$REHEARSAL-$(date +%s)" \
      --template-file "$here/rehearsal.bicep" \
      --parameters name="$REHEARSAL" location="$region" tags="$AZURE_TAGS" -o none 2> "$work/refusal"; then
      created="$region"
      break
    fi
    info "Azure refused: $(refusal)"
    refusals="$refusals $region: $(refusal)"
    # What a refused attempt left behind would block the next one.
    cleanup || info "could not remove what it left behind"
  done
  [ -n "$created" ] ||
    call_off "Azure would not create a second environment to rehearse on. Its reasons:$refusals To switch without a rehearsal, run this again with it turned off."
  read -r mode state before < <(describe "$REHEARSAL")
  url="https://rehearsal.$before"
  answers "$url" || call_off "The rehearsal app never answered at $url."
  info "a test app answers at $url"
  make_express "$REHEARSAL" || call_off "The rehearsal environment did not become an express one. $why"
  read -r mode state after < <(describe "$REHEARSAL")
  [ "$after" = "$before" ] ||
    call_off "The switch would give both apps new web addresses: in the rehearsal, $before became $after."
  answers "$url" || call_off "The test app did not survive the change: $url stopped answering."
  if [ -n "${GITHUB_ENV:-}" ]; then echo "EXPRESS_WAY=$EXPRESS_WAY" >> "$GITHUB_ENV"; fi
  cleanup
  notice "The rehearsal in $created went well: the test app kept its web address and answers from an express environment."
}

switch() {
  step "Switch $ENVIRONMENT to express"
  local mode state before after
  read -r mode state before < <(describe "$ENVIRONMENT") || fail "Could not read environment $ENVIRONMENT."
  if [ "$mode" = "Express" ] && [ "$state" = "Succeeded" ]; then
    info "it is one already"
    return 0
  fi
  info "both sites are offline from now on, for up to half an hour"
  if [ "$mode" = "Archived" ]; then
    change_mode "$ENVIRONMENT" Express || undo "$before" "The switch failed. $why"
  else
    make_express "$ENVIRONMENT" || undo "$before" "The switch failed. $why"
  fi
  read -r mode state after < <(describe "$ENVIRONMENT")
  # Links to the apps matter more than how fast they wake.
  if [ "$before" != "-" ] && [ "$after" != "$before" ]; then
    undo "$before" "The switch gave both apps new web addresses, ending in $after."
  fi
  notice "$ENVIRONMENT is an express environment, and both web addresses are the same as before."
}

# Go back to a standard environment, and say what became of the web addresses.
# undo <domain before the switch> <why>
undo() {
  local mode state domain
  read -r mode state domain < <(describe "$ENVIRONMENT") || true
  if [ "${mode:-}" = "WorkloadProfiles" ] && [ "${state:-}" = "Succeeded" ]; then
    fail "$2 Nothing was changed: both apps run as before, at $domain."
  fi
  info "$2 Putting $ENVIRONMENT back as a standard environment..."
  if ! change_mode "$ENVIRONMENT" WorkloadProfiles; then
    fail "$2 Undoing it failed too. $why Run this again: it picks up where the environment is now."
  fi
  read -r mode state domain < <(describe "$ENVIRONMENT")
  if [ "$1" != "-" ] && [ "$domain" != "$1" ]; then
    fail "$2 It was undone, but the web addresses end in $domain now, not $1. Redeploy both apps, and update the links to them."
  fi
  fail "$2 It was undone, and both apps run as before, at the same web addresses."
}

# Seconds until a page starts to arrive, or nothing when it does not.
visit() {
  local seconds
  seconds="$(curl --silent --fail --max-time 60 --output /dev/null --write-out '%{time_starttransfer}' "$1")" &&
    printf '%.1f' "$seconds"
}

verify() {
  step "Check both sites"
  local name host url seconds
  apps | jq -r '[.name, .properties.configuration.ingress.fqdn] | join(" ")' > "$work/sites"
  [ -s "$work/sites" ] || fail "There are no apps in $ENVIRONMENT."
  while read -r name host; do
    url="https://$host"
    answers "$url/health" ||
      fail "$name does not answer at $url. Its logs: az containerapp logs show -g $RESOURCE_GROUP -n $name --tail 200"
    info "$name answers at $url"
  done < "$work/sites"
  info "waiting $((SLEEP_SECONDS / 60)) minutes for both to go to sleep..."
  sleep "$SLEEP_SECONDS"
  while read -r name host; do
    url="https://$host"
    seconds="$(visit "$url/" || true)"
    case "$seconds" in
      "") notice "$name did not answer within a minute of waking ($url)" ;;
      0.*) notice "$name answered in $seconds seconds, so it was not asleep; somebody may have visited ($url)" ;;
      *) notice "$name woke up and answered a first visit in $seconds seconds ($url)" ;;
    esac
  done < "$work/sites"
}

steps=("$@")
if [ "${#steps[@]}" -eq 0 ]; then steps=(check rehearse switch verify); fi
for name in "${steps[@]}"; do
  case "$name" in
    check | rehearse | switch | verify | cleanup)
      sign_in_again
      "$name"
      ;;
    *) fail "Unknown step '$name'. Steps: check, rehearse, switch, verify, cleanup." ;;
  esac
done
