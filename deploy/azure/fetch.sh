#!/usr/bin/env bash
# ============================================================
# Get a page from an app on Azure: fetch.sh <url> [curl options]
# ============================================================
# DNS answers are kept for an hour, and an environment that was
# just changed may have another IP address. So this asks Azure's
# own name servers where the app is now.
# ============================================================
set -euo pipefail

url="$1"
shift
host="$(cut -d/ -f3 <<< "$url")"

# The last thing that dig finds, or nothing.
ask() { dig -4 +short "$@" 2> /dev/null | tail -n 1 || true; }

ip=""
server="$(ask NS "${host#*.*.}")"
if [ -n "$server" ]; then ip="$(ask A "$host" "@$server")"; fi
# The name may stand for another one, which nobody has asked for before.
if [[ "$ip" == *. ]]; then ip="$(ask A "$ip")"; fi
# When that does not work, curl looks it up in the usual way.
[[ "$ip" =~ ^[0-9.]+$ ]] || ip=""

exec curl --silent --show-error --fail --max-time 60 ${ip:+--resolve "$host:443:$ip"} "$@" "$url"
