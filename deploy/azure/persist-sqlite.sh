#!/usr/bin/env bash
# ============================================================
# SQLite persistence for scale-to-zero hosting
# ============================================================
# Azure Container Apps stops the container when nobody is using
# the app and starts a fresh one on the next visit, so the
# container's own disk is empty every time it wakes. The database
# stays on that fast local disk, and this wrapper keeps a copy in
# Azure Blob Storage, in the container whose signed URL is
# PERSIST_URL:
#
#   on start     restore the newest readable snapshot
#   every 60s    snapshot again if a transaction has committed
#   on stop      snapshot once more after the app has exited
#
# Snapshots use SQLite's online backup API, so they are consistent
# while the app is writing. They travel over plain HTTPS: a mounted
# file share would have to be attached before the container could
# start, with a visitor waiting. Without PERSIST_URL (Render,
# Docker Compose) the wrapper simply runs the command it was given.
# ============================================================
set -uo pipefail

# In milliseconds. The app shows at /health how long a start took from here.
export CONTAINER_STARTED_AT="$((${EPOCHREALTIME/[.,]/} / 1000))"

if [ -z "${PERSIST_URL:-}" ]; then
  exec "$@"
fi

# https://<account>.blob.core.windows.net/<container>?<signature>. Anyone holding
# it can read and replace the database, so it is not passed on to the app.
container="${PERSIST_URL%%\?*}"
signature="${PERSIST_URL#*\?}"
unset PERSIST_URL

database="${DATABASE_URL:-/data/codelens.db}"
interval="${PERSIST_INTERVAL_SECONDS:-60}"
# The platform kills the container 30 seconds after asking it to stop, so the app
# gets half of that to exit and the last snapshot has the rest.
stop_timeout="${PERSIST_STOP_TIMEOUT_SECONDS:-15}"
snapshot="codelens.db"
scratch="${TMPDIR:-/tmp}/codelens-snapshot.db"

log() { echo "[persist] $*"; }

# Download a blob. 0: done, 1: there is no such blob, 2: storage did not answer.
# A container that has only just started may not have a network yet, so failures
# are retried for 20 seconds, and a lost DNS query is repeated after one.
fetch() {
  local status
  status="$(RES_OPTIONS='timeout:1 attempts:5' curl --silent --show-error --output "$2" --write-out '%{http_code}' \
    --connect-timeout 5 --max-time 15 --retry 30 --retry-delay 1 --retry-max-time 20 --retry-all-errors \
    "$container/$1?$signature")"
  case "$status" in
    200) return 0 ;;
    404) return 1 ;;
    *) log "could not read $1 from storage (HTTP $status)"; return 2 ;;
  esac
}

# Upload a file. A blob is only replaced once all of it has arrived, so an
# interrupted upload leaves the previous one as it was.
store() {
  local status
  status="$(curl --silent --show-error --output /dev/null --write-out '%{http_code}' \
    --connect-timeout 5 --max-time 12 --retry 1 --retry-delay 1 --retry-all-errors \
    --header 'x-ms-version: 2021-12-02' --header 'x-ms-blob-type: BlockBlob' --header 'Expect:' \
    --upload-file "$1" "$container/$2?$signature")"
  [ "$status" = "201" ] || { log "could not write $2 to storage (HTTP $status)"; return 1; }
}

# Copy one blob to another inside the storage account.
duplicate() {
  local status
  status="$(curl --silent --show-error --output /dev/null --write-out '%{http_code}' \
    --connect-timeout 5 --max-time 5 --request PUT --data '' \
    --header 'x-ms-version: 2021-12-02' --header 'x-ms-requires-sync: true' \
    --header "x-ms-copy-source: $container/$1?$signature" "$container/$2?$signature")"
  [ "$status" = "202" ] || log "could not keep $1 as $2 (HTTP $status)"
}

# Off when the stored snapshot could not be read: this run then starts without it
# and must not replace it.
saving=1
restored=
restore() {
  local candidate
  mkdir -p "$(dirname "$database")"
  for candidate in "$snapshot" "$snapshot.prev"; do
    fetch "$candidate" "$database.restoring"
    case $? in
      0)
        if [ "$(sqlite3 "$database.restoring" 'PRAGMA quick_check;' 2>/dev/null)" = "ok" ]; then
          mv -f "$database.restoring" "$database"
          restored="$candidate"
          log "restored $(stat -c %s "$database") bytes from $candidate"
          return 0
        fi
        log "skipping unreadable snapshot $candidate"
        ;;
      2)
        saving=0
        log "starting with a fresh database; the stored snapshot is left as it is, and nothing is saved over it"
        break
        ;;
    esac
  done
  rm -f "$database.restoring"
  if [ "$saving" -eq 1 ]; then log "no snapshot in storage yet; starting with a fresh database"; fi
}

# Changes on every commit, in rollback-journal and WAL mode alike.
fingerprint() { stat -c '%y %s' "$database" "$database-wal" 2>/dev/null; }

save() {
  [ "$saving" -eq 1 ] && [ -f "$database" ] || return 0
  rm -f "$scratch"
  if ! sqlite3 -cmd ".timeout 10000" "$database" ".backup '$scratch'"; then
    log "snapshot failed: could not back up $database"
    return 1
  fi
  # The first save of a run keeps the snapshot the run started from.
  if [ "$restored" = "$snapshot" ]; then duplicate "$snapshot" "$snapshot.prev"; fi
  restored=
  store "$scratch" "$snapshot" || { rm -f "$scratch"; return 1; }
  log "saved $(stat -c %s "$scratch") bytes to $snapshot"
  rm -f "$scratch"
}

stopping=0
app_pid=
sleep_pid=
stop_deadline=0
request_stop() {
  stopping=1
  stop_deadline=$((SECONDS + stop_timeout))
  log "stop requested; waiting for the app to exit"
  if [ -n "$app_pid" ]; then kill -TERM "$app_pid" 2>/dev/null; fi
  if [ -n "$sleep_pid" ]; then kill "$sleep_pid" 2>/dev/null; fi
}
trap request_stop TERM INT

restore
if [ "$stopping" -eq 1 ]; then exit 0; fi

"$@" &
app_pid=$!

last="$(fingerprint)"
next_save=$((SECONDS + interval))
# Short sleeps so a crashed app is noticed within seconds, not a full interval.
while [ "$stopping" -eq 0 ] && kill -0 "$app_pid" 2>/dev/null; do
  sleep 5 &
  sleep_pid=$!
  wait "$sleep_pid" 2>/dev/null
  sleep_pid=
  [ "$stopping" -eq 0 ] && [ "$SECONDS" -ge "$next_save" ] || continue
  next_save=$((SECONDS + interval))
  current="$(fingerprint)"
  if [ "$current" != "$last" ] && save; then
    last="$current"
  fi
done

# An app that ignores SIGTERM is killed here first, leaving time for the last save.
while kill -0 "$app_pid" 2>/dev/null; do
  if [ "$stopping" -eq 1 ] && [ "$SECONDS" -ge "$stop_deadline" ]; then
    log "app did not exit within ${stop_timeout}s; killing it"
    kill -KILL "$app_pid" 2>/dev/null
  fi
  sleep 0.2
done
wait "$app_pid"
status=$?

save
exit "$status"
