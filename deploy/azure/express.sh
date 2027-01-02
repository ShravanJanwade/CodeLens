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
# In Azure Cloud Shell, both at once:
#
#   bash CodeLens/deploy/azure/express.sh
#
#   check    both apps are ready and Azure agrees to the change
#   switch   keep a copy of both apps, change the environment, and
#            see that both answer at the web addresses they had,
#            also after a sleep. An app that comes back without its
#            settings is made again from the copy. If one still does
#            not answer, the environment is put back. Both sites are
#            offline during a change, which takes 15 to 30 minutes
#            according to Microsoft
#
# There is no trial run: a student subscription can have only one
# environment, of any kind and in any region.
#
# Safe to run again: a switch that was cut off goes on from where
# it stopped, and so does undoing one.
# ============================================================
set -euo pipefail

RESOURCE_GROUP="${RESOURCE_GROUP:-rg-portfolio}"
ENVIRONMENT="${ENVIRONMENT:-cae-portfolio}"
# How often to look while waiting for Azure, and how long to keep trying what should work
# at once.
POLL_SECONDS="${POLL_SECONDS:-15}"
RETRY_SECONDS="${RETRY_SECONDS:-120}"
# How long a change may take in all, how long before it shows, and how long it may stand
# still halfway. Microsoft says 15 to 30 minutes for each half.
CHANGE_SECONDS="${CHANGE_SECONDS:-16200}"
START_SECONDS="${START_SECONDS:-2700}"
HALFWAY_SECONDS="${HALFWAY_SECONDS:-1800}"
# How long before trying again to undo a change, when that did not work.
PAUSE_SECONDS="${PAUSE_SECONDS:-600}"
# How long the settings of an app may take to come back after a change, and how long the
# app may take to answer. Azure can still be busy with both when the environment is ready.
SETTINGS_SECONDS="${SETTINGS_SECONDS:-300}"
ANSWER_SECONDS="${ANSWER_SECONDS:-1200}"
# How long after the last request an app is surely asleep: in an express environment, and
# in a standard one with the idleShutdownSeconds of main.bicep.
SLEEP_SECONDS="${SLEEP_SECONDS:-450}"
IDLE_SECONDS="${IDLE_SECONDS:-1920}"

here="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d)"

# GitHub shows a log only to people who are signed in, and the page of a run to everybody.
# So what was said, and after how many minutes, ends up there as well. A notice can be
# 4,096 characters long.
said=""
finish() {
  rm -rf "$work"
  [ -n "${GITHUB_ACTIONS:-}" ] && [ -n "$said" ] || return 0
  said="$(tail -c 4000 <<< "${said%$'\n'}")"
  echo "::notice title=Step by step::${said//$'\n'/%0A}"
}
trap finish EXIT

step() { printf '\n\033[1m==> %s\033[0m\n' "$*"; }
info() {
  printf '    %s\n' "$*"
  said="$said$((SECONDS / 60)):$(printf '%02d' $((SECONDS % 60))) $*"$'\n'
}
# On GitHub, notices and errors are shown on the page of the run.
notice() { if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::notice::$*"; else info "$*"; fi; }
fail() {
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::error::$*"; else printf '\033[31merror: %s\033[0m\n' "$*" >&2; fi
  exit 1
}

# Azure answers within seconds. A call that hangs must not hold up the rest.
azure_cli="$(type -P az)" || fail "The Azure CLI is not installed. Azure Cloud Shell has it."
az() { timeout 300 "$azure_cli" "$@"; }
# Git Bash on Windows: the Windows Azure CLI ends lines with CRLF.
case "$(uname -s)" in
  MINGW* | MSYS* | CYGWIN*) az() { timeout 300 "$azure_cli" "$@" | tr -d '\r'; } ;;
esac

# Try something until it works. Returns 1 when it has not after so many seconds.
# within <seconds> <command>
within() {
  local limit="$1" started="$SECONDS"
  shift
  until "$@"; do
    [ $((SECONDS - started)) -lt "$limit" ] || return 1
    sleep "$POLL_SECONDS"
  done
}

# ---- Azure -------------------------------------------------------------------

SUBSCRIPTION_ID="${SUBSCRIPTION_ID:-$(az account show --query id -o tsv)}"
group_url="https://management.azure.com/subscriptions/$SUBSCRIPTION_ID/resourceGroups/$RESOURCE_GROUP/providers/Microsoft.App"
environment_url="$group_url/managedEnvironments/$ENVIRONMENT"
environment_api="api-version=2026-07-01"
app_api="api-version=2025-01-01"

# A workflow's sign-in to Azure lasts an hour, and the switch can take longer, so every
# step and every change starts with a new one.
sign_in_again() {
  [ -n "${ACTIONS_ID_TOKEN_REQUEST_URL:-}" ] && [ -n "${AZURE_CLIENT_ID:-}" ] || return 0
  local try token
  for try in 1 2 3; do
    [ "$try" = 1 ] || sleep "$POLL_SECONDS"
    if token="$(curl --silent --show-error --fail --max-time 60 --retry 5 \
      --header "Authorization: bearer $ACTIONS_ID_TOKEN_REQUEST_TOKEN" \
      "$ACTIONS_ID_TOKEN_REQUEST_URL&audience=api://AzureADTokenExchange" | jq -er .value)" &&
      az login --service-principal --username "$AZURE_CLIENT_ID" --tenant "$AZURE_TENANT_ID" \
        --federated-token "$token" -o none &&
      az account set --subscription "$SUBSCRIPTION_ID"; then
      return 0
    fi
  done
  return 1
}

# What the environment was at the last look: express, workloadprofiles or archived, how the
# last change to it went, and the end of its apps' web addresses.
mode="" state="" domain=""
look() {
  local seen found
  seen="$(az rest --method get --url "$environment_url?$environment_api" | jq -r '.properties
    | "\(.environmentMode // "WorkloadProfiles" | ascii_downcase) \(.provisioningState) \(.defaultDomain // "-")"')" || return 1
  [ -n "$seen" ] || return 1
  read -r mode state found <<< "$seen"
  # An archived one may not say.
  [ "$found" = "-" ] || domain="$found"
}

# Whether Azure was in the middle of a change then.
busy() {
  case "$state" in Succeeded | Failed | Canceled | UpgradeFailed) return 1 ;; esac
}

# One look that fails does not mean that a change did. The sign-in may have run out.
look_again() {
  look 2> /dev/null && return 0
  sign_in_again || true
  return 1
}
settled() { look_again && ! busy; }

# Nothing else can be asked of Azure while it is busy, not even to undo a change.
still_busy() {
  fail "Azure has not finished changing $ENVIRONMENT after $((CHANGE_SECONDS / 60)) minutes, and both sites are offline until it has. Run this again later: it goes on from there."
}

# The names of all apps in the environment.
names=""
read_names() {
  names="$(az rest --method get --url "$group_url/containerApps?$app_api" |
    jq -r --arg environment "${ENVIRONMENT,,}" '.value[]
      | select((.properties.environmentId // .properties.managedEnvironmentId // "")
          | ascii_downcase | endswith("/managedenvironments/" + $environment)) | .name')" && [ -n "$names" ]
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

# Send Azure the request for a mode. Returns 1 when it refuses, and leaves the reason in $why.
why=""
ask_for() {
  local want="$1" started="$SECONDS" tries=0 change before=""
  while :; do
    # Azure wants the location in every change, also when it stays the same, and the
    # subscription's policies want the tags. An earlier change may have got there just now.
    if change="$(az rest --method get --url "$environment_url?$environment_api" 2> "$work/refusal" |
      jq -c --arg mode "$want" '
        if .properties.provisioningState == "Succeeded"
          and (.properties.environmentMode // "" | ascii_downcase) == ($mode | ascii_downcase) then "there"
        else {location, tags: (.tags // {}), properties: {environmentMode: $mode}} end')" &&
      { [ "$change" = '"there"' ] ||
        az rest --method patch --url "$environment_url?$environment_api" --body "$change" -o none 2> "$work/refusal"; }; then
      return 0
    fi
    why="Azure refused: $(refusal)"
    [ "$why" = "$before" ] || info "$why"
    before="$why"
    case "$why" in
      # Asking again does not raise a limit.
      *MaxNumberOf*) return 1 ;;
      # It is busy with something else, or with this very change.
      *InProgress* | *"in progress"*) [ $((SECONDS - started)) -lt "$START_SECONDS" ] || return 1 ;;
      *)
        tries=$((tries + 1))
        [ "$tries" -lt 3 ] || return 1
        ;;
    esac
    sleep "$POLL_SECONDS"
    # The request may have arrived, and only the answer to it got lost.
    if look_again; then
      [ "$mode" != "${want,,}" ] || return 0
      case "$why" in
        *InProgress* | *"in progress"*) ;;
        *) ! busy || return 0 ;;
      esac
    fi
  done
}

# Ask for a mode and wait for it. Returns 1 when Azure refuses or the change fails, and
# leaves the reason in $why.
change_mode() {
  local want="$1" from="" was="" now="" same=0 since started waited limit
  sign_in_again || true
  if look_again; then
    from="$mode" was="$state"
    if [ "$mode" = "${want,,}" ] && [ "$state" = "Succeeded" ]; then return 0; fi
  fi
  info "asking Azure to make $ENVIRONMENT $want..."
  ask_for "$want" || return 1
  started="$SECONDS" since="$SECONDS"
  while :; do
    sleep "$POLL_SECONDS"
    waited=$((SECONDS - started))
    [ "$waited" -lt "$CHANGE_SECONDS" ] || still_busy
    look_again || continue
    same=$((same + 1))
    if [ "$mode $state" != "$now" ]; then
      now="$mode $state" since="$SECONDS" same=0
      info "$ENVIRONMENT is $mode ($state) after $waited seconds"
    fi
    case "$state" in
      Succeeded)
        [ "$mode" != "${want,,}" ] || return 0
        # It may take a while to show that the change has begun. One that stops halfway has
        # ended there, and the rest has to be asked for.
        limit="$START_SECONDS"
        [ "$mode" = "$from" ] || limit="$HALFWAY_SECONDS"
        if [ $((SECONDS - since)) -ge "$limit" ]; then
          why="Azure accepted the change to $want, but $ENVIRONMENT was still $mode after $((limit / 60)) minutes."
          info "$why"
          return 1
        fi
        ;;
      Failed | Canceled | UpgradeFailed)
        # Right after the request, this may still be how the change before it ended.
        if [ "$state" != "$was" ] || [ "$same" -ge 8 ]; then
          az rest --method get --url "$environment_url?$environment_api" 2> /dev/null |
            jq -r '.properties.deploymentErrors // empty' > "$work/refusal" || true
          why="Azure reports the change as $state."
          if [ -s "$work/refusal" ]; then why="$why $(refusal)"; fi
          info "$why"
          return 1
        fi
        ;;
    esac
  done
}

# Archive the environment on its way to another mode. Microsoft describes archiving as
# something for environments that nothing runs in, so a refusal may only mean that an app
# is awake.
# archive <mode>
archive() {
  local asleep="$IDLE_SECONDS"
  if look_again && ! busy; then
    # An earlier change may have got here, or all the way, in the meantime.
    [ "$mode" != "archived" ] || return 0
    [ "$mode $state" != "${1,,} Succeeded" ] || return 0
  fi
  if [ "$mode" = "express" ]; then asleep="$SLEEP_SECONDS"; fi
  change_mode Archived && return 0
  info "trying once more in $((asleep / 60)) minutes, when its apps have fallen asleep..."
  sleep "$asleep"
  change_mode Archived
}

# Give the environment another mode. In May 2026 Microsoft's FAQ said that asking for one
# archives the environment and restores it in that mode, and that its domain stays the
# same; docs/deploy-azure.md links to it. The present FAQ names the two steps, so they are
# the second try. When Azure refuses the first, nothing has been offline yet.
move() {
  change_mode "$1" && return 0
  # A limit could also keep an archived environment from being restored.
  case "$why" in *MaxNumberOf*) return 1 ;; esac
  info "trying it in two steps: archive, then restore as $1"
  archive "$1" && change_mode "$1"
}

# ---- both sites --------------------------------------------------------------

# curl, without the old answers that DNS keeps for an hour.
# fetch <url> [curl options]
fetch() { bash "$here/fetch.sh" "$@"; }

# Where an app is.
site() { echo "https://$1.$domain"; }

answers() { fetch "$(site "$1")/health" --output /dev/null; }

# Seconds until an app's front page starts to arrive, or nothing when it does not.
visit() {
  local seconds
  seconds="$(fetch "$(site "$1")/" --output /dev/null --write-out '%{time_starttransfer}')" &&
    printf '%.1f' "$seconds"
}

# How much of a first visit was the app's own start. Only CodeLens says.
own_start() {
  fetch "$(site "$1")/health" | jq -r '.startup.ms // empty | (. / 100 | round) / 10' 2> /dev/null || true
}

# What an app printed last. Email addresses are left out, for the same reason as above.
last_lines() {
  az containerapp logs show --resource-group "$RESOURCE_GROUP" --name "$1" --tail 40 --format text 2> /dev/null |
    sed -E 's/[^[:space:]"=]+@[^[:space:]"]+/<email>/g' > "$work/lines" || true
  if [ -s "$work/lines" ]; then
    cat "$work/lines"
    notice "The last lines of $1: $(tail -n 4 "$work/lines" | tr -s '\r\n' ' ' | cut -c1-500)"
  fi
}

# Let both apps fall asleep, and say how long a first visit to each then takes. Returns 1
# when one does not wake up, and leaves the reason in $why.
wake_up() {
  local name seconds own
  info "waiting $((SLEEP_SECONDS / 60)) minutes for both to fall asleep..."
  sleep "$SLEEP_SECONDS"
  for name in $names; do
    seconds="$(visit "$name" || true)"
    case "$seconds" in
      "")
        notice "$name did not answer within a minute of waking"
        if ! within "$ANSWER_SECONDS" answers "$name"; then
          last_lines "$name"
          why="$name did not wake up again at $(site "$name")."
          return 1
        fi
        ;;
      0.*) notice "$name answered in $seconds seconds, so it was not asleep; somebody may have visited" ;;
      *)
        own="$(own_start "$name")"
        notice "$name woke up and answered a first visit in $seconds seconds${own:+, $own of them its own start}"
        ;;
    esac
  done
}

# ---- a copy of both apps -----------------------------------------------------
# Azure keeps an app's settings while its environment changes, but somebody's came back as
# an empty shell, and some of our secrets exist nowhere else: the key that stored GitHub
# tokens are encrypted with, for one. So a copy waits in the projects' storage account until
# the switch is over. One that is still there says that a switch did not get to its end.

vault="before-express"

# Sign in to the storage account, and have a place for the copy there.
open_storage() {
  AZURE_STORAGE_ACCOUNT="$(az storage account list --resource-group "$RESOURCE_GROUP" \
    --query "[?tags.portfolio=='shared'] | [0].name" -o tsv)" && [ -n "$AZURE_STORAGE_ACCOUNT" ] || return 1
  AZURE_STORAGE_KEY="$(az storage account keys list --resource-group "$RESOURCE_GROUP" \
    --account-name "$AZURE_STORAGE_ACCOUNT" --query '[0].value' -o tsv)" && [ -n "$AZURE_STORAGE_KEY" ] || return 1
  if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::add-mask::$AZURE_STORAGE_KEY"; fi
  export AZURE_STORAGE_ACCOUNT AZURE_STORAGE_KEY AZURE_CORE_ONLY_SHOW_ERRORS=true
  az storage container create --name "$vault" -o none
}

# No secret may show in a log.
hide_secrets() {
  [ -n "${GITHUB_ACTIONS:-}" ] || return 0
  jq -r '.apps[].properties.configuration.secrets[].value // "" | split("\n")[] | select(. != "") | "::add-mask::" + .' "$work/copy.json"
}

store_copy() {
  az storage blob upload --container-name "$vault" --name apps.json --file "$work/copy.json" \
    --overwrite --no-progress -o none
}

# An app as Azure needs it to make it again: the settings that each project's main.bicep
# gives it, and the secrets with their values, which are in $work/secrets.
definition() {
  jq -c --slurpfile secrets "$work/secrets" '{
      name, location, tags,
      properties: (.properties | {
        environmentId, workloadProfileName,
        configuration: (.configuration | {
          activeRevisionsMode, maxInactiveRevisions,
          ingress: (.ingress | {external, targetPort, transport, allowInsecure}),
          secrets: [$secrets[0].value[] | {name, value}]
        }),
        template: (.template | {
          containers: [.containers[] | {name, image, command, args, env, probes, resources: (.resources | {cpu, memory})}],
          scale
        })
      })
    } | walk(if type == "object" then with_entries(select(.value != null)) else . end)'
}

# Copy both apps to $work/copy.json and to storage. Returns 1 when anything is missing.
keep_copy() {
  local name
  : > "$work/definitions"
  for name in $names; do
    az rest --method post --url "$group_url/containerApps/$name/listSecrets?$app_api" > "$work/secrets" || return 1
    az rest --method get --url "$group_url/containerApps/$name?$app_api" | definition >> "$work/definitions" || return 1
  done
  jq -s --arg domain "$domain" '{domain: $domain, apps: .}' "$work/definitions" > "$work/copy.json" || return 1
  hide_secrets
  jq -e '(.apps | length > 0) and all(.apps[].properties;
      .template.containers[0].image and .configuration.ingress.targetPort
      and ([.template.containers[].env[]?.secretRef // empty]
           - [.configuration.secrets[] | select(.value) | .name]) == [])' "$work/copy.json" > /dev/null || return 1
  store_copy
}

# Get the copy that an earlier switch left. Sets $found to whether there is one.
found=""
find_copy() {
  found="$(az storage blob exists --container-name "$vault" --name apps.json --query exists -o tsv)" || return 1
  [ "$found" = "true" ] || return 0
  az storage blob download --container-name "$vault" --name apps.json --file "$work/copy.json" --no-progress -o none || return 1
  names="$(jq -r '.apps[].name' "$work/copy.json")" && [ -n "$names" ]
}

# The switch is over, one way or the other, and the copy holds secrets.
drop_copy() {
  within "$RETRY_SECONDS" az storage blob delete --container-name "$vault" --name apps.json -o none ||
    notice "The copy of both apps, which holds their secrets, could not be removed. It is apps.json in the $vault container of the storage account."
}

# Whether Azure has an app with everything that is in the copy: its image, whatever the
# version, its way in from the web, its settings and its secrets. Without the secret it
# reads its data with, an app would start empty and answer all the same.
complete() {
  az rest --method post --url "$group_url/containerApps/$1/listSecrets?$app_api" > "$work/secrets" 2> /dev/null || return 1
  az rest --method get --url "$group_url/containerApps/$1?$app_api" 2> /dev/null |
    jq -e --arg name "$1" --slurpfile copy "$work/copy.json" --slurpfile secrets "$work/secrets" '
      def names: [.[]?.name];
      def repository: sub("@.*$"; "") | sub(":[^:/]*$"; "");
      ($copy[0].apps[] | select(.name == $name) | .properties) as $was | .properties
      | ((.template.containers[0].image // "") | repository) == ($was.template.containers[0].image | repository)
        and .configuration.ingress != null
        and ($was.template.containers[0].env | names) - (.template.containers[0].env | names) == []
        and ($was.configuration.secrets | names) - ([$secrets[0].value[]? | select((.value // "") != "")] | names) == []' > /dev/null
}

# send_app <name> <check>
send_app() {
  # It may have come back by itself in the meantime.
  "$2" "$1" && return 0
  az rest --method put --url "$group_url/containerApps/$1?$app_api" --body "@$work/app.json" -o none 2> "$work/refusal" && return 0
  why="Azure would not make $1 again: $(refusal)"
  return 1
}

# Make an app again from the copy, for the mode the environment has now, unless it passes
# the check before Azure accepts that: Azure refuses as long as it is busy with the app.
# Given a time as well, it starts a new version even when nothing else is different.
# put_back <name> <check> [time]
put_back() {
  jq --arg name "$1" --arg mode "$mode" --arg time "${3:-}" '
    .apps[] | select(.name == $name) | del(.name)
    | if $mode == "express"
      then del(.properties.workloadProfileName, .properties.configuration.maxInactiveRevisions,
               .properties.template.scale.cooldownPeriod, .properties.template.scale.pollingInterval)
      else . end
    | if $time == "" then . else .properties.template.containers[0].env += [{name: "MADE_AGAIN_AT", value: $time}] end
  ' "$work/copy.json" > "$work/app.json" || return 1
  sign_in_again || true
  within "$ANSWER_SECONDS" send_app "$1" "$2" && return 0
  info "$why"
  return 1
}

# See to it that an app has its settings, and answers. Returns 1 when it does not, and
# leaves the reason in $why.
bring_back() {
  sign_in_again || true
  if ! within "$SETTINGS_SECONDS" complete "$1"; then
    info "$1 came back without all of its settings; making it again from the copy"
    put_back "$1" complete || return 1
    if ! within "$SETTINGS_SECONDS" complete "$1"; then
      why="Azure did not keep all settings of $1."
      return 1
    fi
  fi
  if ! within "$ANSWER_SECONDS" answers "$1"; then
    last_lines "$1"
    info "$1 does not answer; making it again from the copy"
    # When Azure will not have that, the app may still come back by itself.
    put_back "$1" answers "$(date +%s)" || true
    if ! within "$ANSWER_SECONDS" answers "$1"; then
      last_lines "$1"
      why="$1 did not answer at $(site "$1")."
      return 1
    fi
  fi
  info "$1 answers at $(site "$1")"
}

# ---- steps -------------------------------------------------------------------

# Azure's verdict on the change, in $work/verdict.
ask_verdict() {
  az rest --method post --url "$environment_url/checkMigrationEligibility?$environment_api" \
    --body '{"targetMode":"Express"}' > "$work/verdict" &&
    jq -e 'has("isEligible")' "$work/verdict" > /dev/null
}
eligible() {
  within "$RETRY_SECONDS" ask_verdict || fail "Azure did not say whether $ENVIRONMENT can move. Run this again. Nothing was changed."
  [ "$(jq -r .isEligible "$work/verdict")" = "true" ]
}

# What is in the way of moving an app, in $blockers.
blockers=""
read_blockers() {
  local revision
  revision="$(az rest --method get --url "$group_url/containerApps/$1?$app_api" | jq -r '.properties.latestReadyRevisionName // empty')" || return 1
  if [ -z "$revision" ]; then
    blockers="has no working version"
    return 0
  fi
  blockers="$(az rest --method get --url "$group_url/containerApps/$1/revisions/$revision?$app_api" | jq -r '
    .properties.template
    | [(.volumes[]? | select(.storageType == "AzureFile") | "keeps its data on a file share, which express does not support"),
       (.scale.rules[]? | select(.custom) | "has the \(.name) scale rule, which express does not support")]
    | unique | join(" and ")')"
}

check() {
  step "Check that both apps can move"
  local name link
  within "$RETRY_SECONDS" look || fail "Could not read environment $ENVIRONMENT in $RESOURCE_GROUP."
  info "$ENVIRONMENT is $mode ($state)${domain:+, at $domain}"
  if [ "$mode" = "express" ]; then return 0; fi
  if [ "$mode" = "archived" ] || busy; then
    info "it is halfway: a switch was cut off"
    return 0
  fi
  within "$RETRY_SECONDS" read_names || fail "Found no apps in $ENVIRONMENT. Deploy them first."
  for name in $names; do
    within "$RETRY_SECONDS" read_blockers "$name" || fail "Could not read $name. Run this again. Nothing was changed."
    [ -z "$blockers" ] || fail "$name $blockers. Deploy the current master of its repository, then run this again. Nothing was changed."
    info "$name is ready"
  done

  if ! eligible; then
    # The environment still has links to the file shares the apps used to mount.
    # The shares themselves, and what is on them, are left alone.
    for link in $(az rest --method get --url "$environment_url/storages?$environment_api" | jq -r '.value[]?.name'); do
      if az rest --method delete --url "$environment_url/storages/$link?$environment_api" -o none; then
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

switch() {
  step "Switch $ENVIRONMENT to express"
  local before name
  within "$RETRY_SECONDS" look || fail "Could not read environment $ENVIRONMENT in $RESOURCE_GROUP."
  if busy; then
    info "Azure is still changing it; waiting..."
    within "$CHANGE_SECONDS" settled || still_busy
  fi
  within "$RETRY_SECONDS" open_storage ||
    fail "Could not open the storage account of both projects, where a copy of them has to be kept. Nothing was changed."
  within "$RETRY_SECONDS" find_copy ||
    fail "Could not see whether an earlier switch left a copy of both apps. Run this again. Nothing was changed."

  if [ "$found" = "true" ]; then
    hide_secrets
    before="$(jq -r .domain "$work/copy.json")"
    [ -n "$domain" ] || domain="$before"
    why="$(jq -r '.undoing // empty' "$work/copy.json")"
    if [ -n "$why" ]; then undo "$before" "$why"; fi
    info "an earlier switch was cut off; going on from there"
  else
    within "$RETRY_SECONDS" read_names || fail "Found no apps in $ENVIRONMENT. Deploy them first."
    case "$mode" in
      express)
        info "it is one already"
        wake_up || fail "$why"
        return 0
        ;;
      workloadprofiles) ;;
      *) fail "$ENVIRONMENT is $mode, and there is no copy of its apps to go by. Make it a standard one first, which docs/deploy-azure.md describes." ;;
    esac
  fi

  if [ "$mode" = "workloadprofiles" ]; then
    for name in $names; do
      # A switch is undone when an app does not answer after it. One that does not answer
      # now would only be offline for nothing.
      if [ "$found" = "true" ]; then
        bring_back "$name" || fail "$why Get it to run first, then run this again. Nothing was changed."
      else
        within "$ANSWER_SECONDS" answers "$name" ||
          fail "$name does not answer at $(site "$name"). Get it to run first, then run this again. Nothing was changed."
        info "$name answers at $(site "$name")"
      fi
    done
    within "$RETRY_SECONDS" keep_copy || fail "Could not keep a copy of both apps, with their secrets. Nothing was changed."
    info "kept a copy of both apps, with their secrets, in the storage account"
    # The addresses people have links to.
    before="$domain"
  fi

  if [ "$mode" != "express" ] || [ "$state" != "Succeeded" ]; then
    info "both sites are offline from now on, for up to an hour"
    move Express || undo "$before" "The switch failed. $why"
  fi
  # Links to the apps matter more than how fast they wake.
  if [ "$domain" != "$before" ]; then
    undo "$before" "The switch gave both apps new web addresses, ending in $domain."
  fi
  for name in $names; do
    bring_back "$name" || undo "$before" "The environment became an express one, but an app did not run there. $why"
  done
  wake_up || undo "$before" "The environment became an express one, but an app did not run well there. $why"
  drop_copy
  if [ -n "${GITHUB_OUTPUT:-}" ]; then echo "switched=true" >> "$GITHUB_OUTPUT"; fi
  notice "$ENVIRONMENT is an express environment, and both apps answer at the same web addresses as before. If one does not open on a computer that used it in the last hour, give it an hour: until then the computer may look for it in the old place."
}

# Go back to a standard environment, and say what became of both apps.
# undo <domain before the switch> <why>
undo() {
  local name undone="It was undone" broken="" tries=3
  # When this is cut off, the next run goes on undoing it, and does not switch again.
  if jq --arg why "$2" '.undoing = $why' "$work/copy.json" > "$work/marked.json"; then
    mv "$work/marked.json" "$work/copy.json"
    store_copy || true
  fi
  within "$CHANGE_SECONDS" settled || still_busy
  if [ "$mode" = "workloadprofiles" ] && [ "$state" = "Succeeded" ]; then
    undone="$ENVIRONMENT is a standard environment, as before"
  else
    info "$2 Putting $ENVIRONMENT back as a standard environment..."
    until move WorkloadProfiles; do
      tries=$((tries - 1))
      [ "$tries" -gt 0 ] ||
        fail "$2 Undoing it failed too. $why Run this again: it goes on from where the environment is now, with the copy of both apps that it kept."
      info "trying again in $((PAUSE_SECONDS / 60)) minutes..."
      sleep "$PAUSE_SECONDS"
    done
  fi
  for name in $names; do
    bring_back "$name" || broken="$broken $why"
  done
  [ -z "$broken" ] || fail "$2 $undone, but not everything is well.$broken Run this again: it goes on from here, with the copy of both apps that it kept."
  drop_copy
  if [ "$domain" != "$1" ]; then
    fail "$2 $undone, but both web addresses end in $domain now, not $1. Run Deploy to Azure in both projects, and update the links to them."
  fi
  fail "$2 $undone, and both apps answer at the same web addresses."
}

steps=("$@")
if [ "${#steps[@]}" -eq 0 ]; then steps=(check switch); fi
for name in "${steps[@]}"; do
  case "$name" in
    check | switch)
      sign_in_again || fail "Signing in to Azure did not work. Run this again. Nothing was changed."
      "$name"
      ;;
    *) fail "Unknown step '$name'. Steps: check, switch." ;;
  esac
done
