#!/bin/sh
set -eu
umask 077

: "${BAO_ADDR:?}"
: "${BAO_ROLE_ID:?}"
: "${BAO_SECRET_ID_FILE:?}"
: "${AGE_RECIPIENT:?}"
: "${BACKUP_DIR:?}"
: "${RETAIN:=14}"

[ -r "$BAO_SECRET_ID_FILE" ] || { echo "secret id file not readable" >&2; exit 1; }
install -d -m 0700 "$BACKUP_DIR"
workdir=$(mktemp -d)
token=""
cleanup() {
  if [ -n "$token" ]; then
    BAO_TOKEN="$token" bao token revoke -self >/dev/null 2>&1 || true
  fi
  rm -rf "$workdir"
}
trap cleanup EXIT INT TERM

secret_id=$(cat "$BAO_SECRET_ID_FILE")
token=$(bao write -format=json auth/approle/login role_id="$BAO_ROLE_ID" secret_id="$secret_id" | jq -er '.auth.client_token')
unset secret_id
export BAO_TOKEN="$token"
bao operator raft snapshot save "$workdir/snapshot"
unset BAO_TOKEN

out="$BACKUP_DIR/openbao-$(date -u +%Y%m%dT%H%M%SZ).snapshot.age"
age -r "$AGE_RECIPIENT" -o "$out.part" "$workdir/snapshot"
mv "$out.part" "$out"

find "$BACKUP_DIR" -maxdepth 1 -type f -name 'openbao-*.snapshot.age' -printf '%T@ %p\n' \
  | sort -nr | awk -v n="$RETAIN" 'NR > n {print $2}' | xargs -r rm -f --
printf 'wrote encrypted snapshot %s\n' "${out##*/}"
