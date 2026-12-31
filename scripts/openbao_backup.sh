#!/bin/sh
set -eu
umask 077

: "${BAO_ADDR:?}"
: "${BAO_ROLE_ID:?}"
: "${BAO_SECRET_ID_FILE:?}"
: "${AGE_RECIPIENT:?}"
: "${BACKUP_DIR:?}"
: "${RETAIN:=5}"

case "$RETAIN" in
  ''|*[!0-9]*|0) echo "RETAIN must be a positive integer" >&2; exit 2 ;;
esac

[ -r "$BAO_SECRET_ID_FILE" ] || { echo "secret id file not readable" >&2; exit 1; }
install -d -m 0700 "$BACKUP_DIR"
workdir=$(mktemp -d)
token=""
part=""
cleanup() {
  if [ -n "$token" ]; then
    BAO_TOKEN="$token" bao token revoke -self >/dev/null 2>&1 || true
  fi
  if [ -n "$part" ]; then
    rm -f -- "$part"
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
[ -s "$workdir/snapshot" ] || { echo "Raft snapshot is empty" >&2; exit 1; }

out="$BACKUP_DIR/openbao-$(date -u +%Y%m%dT%H%M%SZ).snapshot.age"
part="$out.part"
age -r "$AGE_RECIPIENT" -o "$part" "$workdir/snapshot"
[ -s "$part" ] || { echo "Encrypted snapshot is empty" >&2; exit 1; }
mv "$part" "$out"
part=""

find "$BACKUP_DIR" -maxdepth 1 -type f -name 'openbao-*.snapshot.age' -exec basename {} \; \
  | LC_ALL=C sort -r | awk -v n="$RETAIN" 'NR > n' \
  | while IFS= read -r old; do rm -f -- "$BACKUP_DIR/$old"; done
printf 'wrote encrypted snapshot %s\n' "${out##*/}"
