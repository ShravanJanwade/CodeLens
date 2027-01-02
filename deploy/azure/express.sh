#!/usr/bin/env bash
# ============================================================
# Switch the shared environment to Azure Container Apps express
# ============================================================
# CodeLens and FluxDB run in one Container Apps environment. In a
# standard environment, waking a sleeping app takes Azure about
# half a minute; in an express one it takes a few seconds, for the
# same price. This changes the environment in place, so both apps
# keep their names, settings and web addresses.
#
# The "Switch to Azure Express" workflow runs the steps one by one.
# In Azure Cloud Shell, all of them at once:
#
#   bash CodeLens/deploy/azure/express.sh
#
#   check      both apps are ready and Azure agrees to the change
#   rehearse   run copies of both apps in a throwaway environment in
#              another region, time a first visit to them, and try the
#              change on it. Stop if that is slow, or if the copies get
#              new web addresses, because links to the real apps would
#              break
#   switch     change the real one, and change it back if that fails or
#              an app does not answer at its old web address. Both
#              sites are offline meanwhile; Microsoft says 15 to 30
#              minutes for each change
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
# Where to rehearse, in order of preference. A student subscription can have one
# environment in each region, express or not, and the real one takes its own region's.
REHEARSAL_REGIONS="${REHEARSAL_REGIONS:-canadacentral francecentral norwayeast}"
# true: stop when only part of the change could be rehearsed.
STRICT="${STRICT:-false}"
# Tags the subscription's policies require, as setup.sh recorded them.
if [ -z "${AZURE_TAGS:-}" ]; then AZURE_TAGS='{}'; fi
# How long to wait for Azure to change a mode, and how often to look.
MODE_TIMEOUT_SECONDS="${MODE_TIMEOUT_SECONDS:-2700}"
POLL_SECONDS="${POLL_SECONDS:-15}"
# Express puts an app to sleep five to six minutes after its last request.
SLEEP_SECONDS="${SLEEP_SECONDS:-450}"
# A first visit that takes longer than this is not worth a switch.
WORTH_SECONDS="${WORTH_SECONDS:-15}"
# How long an app may need to answer after a change. Microsoft says that one takes
# 15 to 30 minutes.
ANSWER_SECONDS="${ANSWER_SECONDS:-1800}"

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

# Every app in an environment, one JSON object a line.
apps() {
  az rest --method get --url "$group_url/containerApps?$app_api" |
    jq -c --arg environment "${1,,}" '.value[]
      | select((.properties.environmentId // .properties.managedEnvironmentId // "")
          | ascii_downcase | endswith("/managedenvironments/" + $environment))'
}

# The apps in an environment as "address name" lines, in $work/sites. Returns 1 when
# there are none, so that no check passes because it had nothing to look at.
sites() {
  apps "$1" | jq -r '.name as $name | .properties.configuration.ingress.fqdn // empty | . + " " + $name' |
    sed 's#^#https://#' > "$work/sites"
  [ -s "$work/sites" ]
}

# Why Azure refused the last request, on one line. Its errors are nested, and the
# innermost one says what is wrong. Anybody can read the notices of a run in a
# public repository, so the subscription's id is left out.
refusal() {
  local text code message
  text="$(tr -s '\r\n\t ' ' ' < "$work/refusal" | sed 's/\\"/"/g')"
  code="$(grep -o '"code": *"[^"]*"' <<< "$text" | tail -n 1 | cut -d'"' -f4 || true)"
  message="$(grep -o '"message": *"[^"]*"' <<< "$text" | tail -n 1 | cut -d'"' -f4 || true)"
  if [ -n "$message" ]; then text="${code:+$code: }${message%% For more information*}"; fi
  cut -c1-400 <<< "${text//"$SUBSCRIPTION_ID"/<id>}"
}

# Ask for a mode and wait for it. Returns 1 when Azure refuses or the change fails,
# and leaves the reason in $why.
why=""
change_mode() {
  local name="$1" mode="$2" started="$SECONDS" current="" state="" domain="" url change
  url="$(environment_url "$name")?$environment_api"
  sign_in_again
  info "asking Azure to make $name $mode..."
  # Azure wants the location in every change, also when it stays the same.
  if ! change="$(az rest --method get --url "$url" 2> "$work/refusal" |
    jq -c --arg mode "$mode" '{location, properties: {environmentMode: $mode}}')" ||
    ! az rest --method patch --url "$url" --body "$change" -o none 2> "$work/refusal"; then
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
        az rest --method get --url "$url" 2> /dev/null | jq -r '.properties.deploymentErrors // empty' > "$work/refusal" || true
        why="Azure reports the change as $state."
        if [ -s "$work/refusal" ]; then why="$why $(refusal)"; fi
        info "$why"
        return 1
        ;;
    esac
  done
  why="$name was still $current ($state) after $((MODE_TIMEOUT_SECONDS / 60)) minutes."
  info "$why"
  return 1
}

# Microsoft describes archiving as something for environments that nothing runs in, so
# a refusal may only mean that an app is awake.
archive() {
  local mode state domain
  read -r mode state domain < <(describe "$1") || true
  [ "${mode:-}" != "Archived" ] || return 0
  change_mode "$1" Archived && return 0
  info "trying once more in $((SLEEP_SECONDS / 60)) minutes, when its apps have gone to sleep..."
  sleep "$SLEEP_SECONDS"
  change_mode "$1" Archived
}

# Give an environment another mode. In May 2026 Microsoft's FAQ said that asking for one
# archives the environment and restores it in that mode, and that its domain stays the
# same; docs/deploy-azure.md links to it. The present FAQ names the two steps, so they are
# the second try. When Azure refuses the first, nothing has been offline yet.
# move <environment> <mode>
move() {
  change_mode "$1" "$2" && return 0
  info "trying it in two steps: archive, then restore as $2"
  archive "$1" && change_mode "$1" "$2"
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
  case "$mode" in
    Express)
      notice "$ENVIRONMENT is an express environment already."
      return 0
      ;;
    Archived)
      info "it is halfway: a switch was interrupted"
      return 0
      ;;
  esac
  apps "$ENVIRONMENT" > "$work/apps"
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
  local name
  for name in $(apps "$REHEARSAL" | jq -r .name); do
    info "removing $name..."
    az resource delete --resource-group "$RESOURCE_GROUP" --resource-type Microsoft.App/containerApps --name "$name" -o none
  done
  if describe "$REHEARSAL" > /dev/null 2>&1; then
    info "removing $REHEARSAL..."
    az resource delete --resource-group "$RESOURCE_GROUP" --resource-type Microsoft.App/managedEnvironments --name "$REHEARSAL" -o none
  fi
}

# Stop the rehearsal: the real environment is as it was.
call_off() {
  cleanup || info "could not remove $REHEARSAL; the cleanup step tries again"
  fail "$* $ENVIRONMENT was not touched, and both apps run as before."
}

# The IP address of a site right now. DNS answers are kept for an hour, and a changed
# environment may have another address, so this asks Azure's own name servers. Prints
# nothing when that does not work.
address() {
  local server answer
  server="$(dig -4 +short NS "${1#*.*.}" 2> /dev/null | tail -n 1)" || return 0
  answer="$(dig -4 +short A "$1" "@$server" 2> /dev/null | tail -n 1)" || return 0
  # The name may stand for another one, which nobody has asked for before.
  if [[ "$answer" == *. ]]; then answer="$(dig -4 +short A "$answer" 2> /dev/null | tail -n 1)" || return 0; fi
  if [[ "$answer" =~ ^[0-9.]+$ ]]; then echo "$answer"; fi
}

# fetch <url> [curl options]
fetch() {
  local url="$1" host ip
  shift
  host="$(cut -d/ -f3 <<< "$url")"
  ip="$(address "$host")"
  curl --silent --show-error --fail ${ip:+--resolve "$host:443:$ip"} "$@" "$url"
}

# Wait for a page to answer.
answers() {
  local started="$SECONDS"
  until fetch "$1" --max-time 60 --output /dev/null; do
    [ $((SECONDS - started)) -lt "$ANSWER_SECONDS" ] || return 1
    sleep "$POLL_SECONDS"
  done
}

# Seconds until a page starts to arrive, or nothing when it does not.
visit() {
  local seconds
  seconds="$(fetch "$1" --max-time 60 --output /dev/null --write-out '%{time_starttransfer}')" &&
    printf '%.1f' "$seconds"
}

# How much of a first visit was the app's own start. Only CodeLens says.
own_start() {
  fetch "$1/health" --max-time 10 | jq -r '.startup.ms // empty | (. / 100 | round) / 10' 2> /dev/null || true
}

# Let the apps in $work/sites go to sleep, and say how long a first visit to each then
# takes. Returns 1 when that is too long to be worth a switch.
# first_visits [words to start each notice with]
first_visits() {
  local url name seconds own slow=0
  info "waiting $((SLEEP_SECONDS / 60)) minutes for both to go to sleep..."
  sleep "$SLEEP_SECONDS"
  while read -r url name; do
    seconds="$(visit "$url/" || true)"
    case "$seconds" in
      "")
        notice "${1:-}$name did not answer within a minute of waking"
        slow=1
        ;;
      0.*) notice "${1:-}$name answered in $seconds seconds, so it was not asleep; somebody may have visited" ;;
      *)
        own="$(own_start "$url")"
        notice "${1:-}$name woke up and answered a first visit in $seconds seconds${own:+, $own of them its own start}"
        if [ "${seconds%.*}" -ge "$WORTH_SECONDS" ]; then slow=1; fi
        ;;
    esac
  done < "$work/sites"
  return "$slow"
}

# What rehearsal.bicep needs to copy both apps: the same images, sizes and settings,
# but made-up secrets, and not the addresses of the real data. The copies start with
# demo data, and keep nothing.
copies() {
  apps "$ENVIRONMENT" | jq -s --arg secret "$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')" '{
    "$schema": "https://schema.management.azure.com/schemas/2019-04-01/deploymentParameters.json#",
    contentVersion: "1.0.0.0",
    parameters: {apps: {value: map(
      {name, port: .properties.configuration.ingress.targetPort}
      + (.properties.template.containers[0] | {
          image,
          cpu: (.resources.cpu | tostring),
          memory: .resources.memory,
          probes: (.probes // []),
          env: [.env[]?
            | select((.secretRef and (.name | endswith("_URL"))) | not)
            | {name, value: (if .secretRef then $secret else .value // "" end)}]
        })
    )}}
  }'
}

# What an app printed last, before it is removed.
last_lines() {
  az containerapp logs show --resource-group "$RESOURCE_GROUP" --name "$1" --tail 40 --format text \
    > "$work/lines" 2> /dev/null || true
  cat "$work/lines"
  notice "The last lines of $1: $(tail -n 4 "$work/lines" | tr -s '\r\n' ' ' | cut -c1-500)"
}

# Check that every copy answers, or stop. copies_answer <what it means when one does not>
copies_answer() {
  local url name
  while read -r url name; do
    if ! answers "$url/health"; then
      last_lines "$name"
      call_off "$1: $name never answered at $url."
    fi
    info "$name answers at $url"
  done < "$work/sites"
}

# Run copies of both apps in a throwaway express environment, and see how fast they wake.
# Then make that a standard environment like the real one, and express again: that is the
# change itself, and the addresses must survive it.
rehearse() {
  step "Rehearse with copies of both apps"
  local mode state before after region url name refusals="" limit=""
  read -r mode state before < <(describe "$ENVIRONMENT") || fail "Could not read environment $ENVIRONMENT."
  if [ "$mode" != "WorkloadProfiles" ]; then
    info "$ENVIRONMENT is $mode, so there is nothing to rehearse"
    return 0
  fi
  # A switch is undone when an app does not answer after it. One that does not answer
  # now would only be offline for nothing.
  sites "$ENVIRONMENT" || fail "No app in $ENVIRONMENT has a web address."
  while read -r url name; do
    answers "$url/health" || fail "$name does not answer at $url. Get it to run first, then run this again. Nothing was changed."
    info "$name answers at $url"
  done < "$work/sites"
  cleanup
  copies > "$work/copies.json"
  before=""
  for region in $REHEARSAL_REGIONS; do
    info "creating $REHEARSAL in $region, with a copy of both apps (about 3 minutes)..."
    if az deployment group create --resource-group "$RESOURCE_GROUP" --name "$REHEARSAL-$(date +%s)" \
      --template-file "$here/rehearsal.bicep" --parameters "@$work/copies.json" \
      --parameters name="$REHEARSAL" location="$region" tags="$AZURE_TAGS" -o none 2> "$work/refusal"; then
      read -r mode state before < <(describe "$REHEARSAL")
      break
    fi
    why="$(refusal)"
    info "that did not work: $why"
    read -r mode state after < <(describe "$REHEARSAL" 2> /dev/null) || state=""
    # With the environment in place, it is an app that does not start, and it would not
    # in another region either.
    if [ "$state" = "Succeeded" ]; then
      for name in $(apps "$REHEARSAL" | jq -r .name); do last_lines "$name"; done
      call_off "Azure could not run copies of both apps in an express environment. $why"
    fi
    refusals="$refusals In $region: $why"
    # What a failed attempt left behind would be in the way of the next one.
    cleanup || info "could not remove what it left behind"
  done
  [ -n "$before" ] ||
    call_off "Azure would not run copies of both apps in another region, so nothing could be rehearsed.$refusals To switch all the same, run this again without a rehearsal."
  [ "$mode" = "Express" ] || call_off "Azure made the environment for the copies a $mode one, not an express one."
  sites "$REHEARSAL" || call_off "The copies of both apps got no web addresses."
  copies_answer "The apps do not run on express"
  first_visits "On express, " ||
    call_off "On express, a first visit is not fast enough to be worth the switch."

  # A switch is undone the same way. Azure may refuse a second standard environment in any
  # region; undoing the real switch does not make one. The copies are archived by then, so
  # the way from there to express can still be tried.
  if ! move "$REHEARSAL" WorkloadProfiles; then
    case "$why" in
      *MaxNumberOf*) limit="$why" ;;
      *) call_off "Both apps run on express, but an express environment could not be made a standard one, so a switch that goes wrong could not be undone. $why" ;;
    esac
  fi
  move "$REHEARSAL" Express ||
    call_off "Both apps run on express, but moving an environment there did not work in the rehearsal. ${limit:+$limit }$why"
  read -r mode state after < <(describe "$REHEARSAL")
  [ "$after" = "$before" ] ||
    call_off "The switch would give both apps new web addresses: in the rehearsal, $before became $after."
  copies_answer "The copies did not survive the change"
  if [ -n "$limit" ] && [ "$STRICT" = "true" ]; then
    call_off "The rest is for you to decide. Both apps run on express, and kept their web addresses when their environment was archived and restored as express. Only starting from a standard environment, as the real one does, could not be tried. $limit To go ahead, run this again and let it switch."
  fi
  cleanup
  if [ -n "$limit" ]; then
    notice "The rehearsal went well, as far as it goes: copies of both apps run on express, and kept their web addresses when their environment was archived and restored as express. Only starting from a standard environment, as the real one does, could not be tried. $limit"
  else
    notice "The rehearsal went well: copies of both apps run on express, and kept their web addresses through the change."
  fi
}

switch() {
  step "Switch $ENVIRONMENT to express"
  local mode state before after url name
  read -r mode state before < <(describe "$ENVIRONMENT") || fail "Could not read environment $ENVIRONMENT."
  if [ "$mode" = "Express" ] && [ "$state" = "Succeeded" ]; then
    info "it is one already"
    return 0
  fi
  # The addresses people have links to.
  sites "$ENVIRONMENT" || fail "No app in $ENVIRONMENT has a web address, so nothing could be checked after a switch. Nothing was changed."
  info "both sites are offline from now on, for up to an hour"
  move "$ENVIRONMENT" Express || undo "$before" "The switch failed. $why"
  read -r mode state after < <(describe "$ENVIRONMENT")
  # Links to the apps matter more than how fast they wake.
  if [ "$before" != "-" ] && [ "$after" != "$before" ]; then
    undo "$before" "The switch gave both apps new web addresses, ending in $after."
  fi
  while read -r url name; do
    answers "$url/health" || undo "$before" "After the switch, $name did not answer at $url."
    info "$name answers at $url"
  done < "$work/sites"
  notice "$ENVIRONMENT is an express environment, and both apps answer at the same web addresses as before. If one does not open on a computer that used it in the last hour, give it an hour: until then the computer may look for it in the old place."
}

# Go back to a standard environment, and say what became of the web addresses.
# undo <domain before the switch> <why>
undo() {
  local mode state domain url name
  read -r mode state domain < <(describe "$ENVIRONMENT") || true
  if [ "${mode:-}" = "WorkloadProfiles" ] && [ "${state:-}" = "Succeeded" ]; then
    fail "$2 Nothing was changed: both apps run as before, at $domain."
  fi
  info "$2 Putting $ENVIRONMENT back as a standard environment..."
  if ! move "$ENVIRONMENT" WorkloadProfiles; then
    fail "$2 Undoing it failed too. $why Run this again: it picks up where the environment is now."
  fi
  read -r mode state domain < <(describe "$ENVIRONMENT")
  if [ "$1" != "-" ] && [ "$domain" != "$1" ]; then
    fail "$2 It was undone, but the web addresses end in $domain now, not $1. Redeploy both apps, and update the links to them."
  fi
  while read -r url name; do
    answers "$url/health" || fail "$2 It was undone, but $name still does not answer at $url. Redeploy it."
  done < "$work/sites"
  fail "$2 It was undone, and both apps answer as before, at the same web addresses."
}

verify() {
  step "Check both sites"
  local url name
  sites "$ENVIRONMENT" || fail "No app in $ENVIRONMENT has a web address."
  while read -r url name; do
    answers "$url/health" ||
      fail "$name does not answer at $url. Its logs: az containerapp logs show -g $RESOURCE_GROUP -n $name --tail 200"
    info "$name answers at $url"
  done < "$work/sites"
  first_visits || true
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
