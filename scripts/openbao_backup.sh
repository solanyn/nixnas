#!/bin/sh
# nixnas: OpenBao Raft snapshot -> age -> BACKUP_DIR (a dataset).
# Offsite shipping is a separate nixnas.backup (rclone sync) job.
set -eu
umask 077

: "${BAO_ADDR:?}"
: "${BAO_ROLE_ID:?}"
: "${BAO_SECRET_ID_FILE:?}"
: "${AGE_RECIPIENT:?}"
: "${BACKUP_DIR:?}"
: "${RETAIN:=14}"

[ -r "$BAO_SECRET_ID_FILE" ] || { echo "secret id file not readable: $BAO_SECRET_ID_FILE" >&2; exit 1; }
mkdir -p "$BACKUP_DIR"

workdir=$(mktemp -d)
token=""
cleanup() {
  if [ -n "$token" ]; then
    BAO_TOKEN="$token" bao token revoke "$token" >/dev/null 2>&1 || true
  fi
  rm -rf "$workdir"
}
trap cleanup EXIT

secret_id=$(cat "$BAO_SECRET_ID_FILE")
token=$(bao login -method=approle "role_id=$BAO_ROLE_ID" "secret_id=$secret_id" -format=json | jq -r '.auth.client_token')
[ -n "$token" ] && [ "$token" != "null" ] || { echo "approle login failed" >&2; exit 1; }

BAO_TOKEN="$token" bao operator raft snapshot save "$workdir/snapshot"

out="$BACKUP_DIR/openbao-$(date -u +%Y%m%dT%H%M%SZ).snapshot.age"
age -r "$AGE_RECIPIENT" -o "$out.part" "$workdir/snapshot"
mv "$out.part" "$out"
echo "wrote $out"

# retention: keep newest $RETAIN
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'openbao-*.snapshot.age' -printf '%T@ %p\n' \
  | sort -nr | awk -v n="$RETAIN" 'NR > n {print $2}' | xargs -r rm -f --
