#!/bin/sh
# nixnas-alert: send a Pushover message. Silent no-op if credentials absent.
set -u
title="${2:-nixnas}"
message="${1:-nixnas alert}"
token_file="${PUSHOVER_TOKEN_FILE:-/run/nixnas/pushover-app-token}"
user_file="${PUSHOVER_USER_FILE:-/run/nixnas/pushover-user-key}"
api="${PUSHOVER_API_URL:-https://api.pushover.net/1/messages.json}"

[ -r "$token_file" ] || { echo "nixnas-alert: no token ($token_file), skipping: $message"; exit 0; }
[ -r "$user_file" ] || { echo "nixnas-alert: no user key ($user_file), skipping"; exit 0; }

token=$(tr -d '\n' < "$token_file")
user=$(tr -d '\n' < "$user_file")
curl -fsS --max-time 15 "$api" \
  --data-urlencode "token=$token" \
  --data-urlencode "user=$user" \
  --data-urlencode "title=$title" \
  --data-urlencode "message=$message" >/dev/null || echo "nixnas-alert: pushover send failed" >&2
