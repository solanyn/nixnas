#!/bin/sh
set -eu
umask 077

: "${RCLONE_CONFIG:?}"
: "${BACKUP_DIR:?}"
: "${BUCKET:?}"
: "${RETAIN:=5}"

case "$RETAIN" in
  ''|*[!0-9]*|0) echo "RETAIN must be a positive integer" >&2; exit 2 ;;
esac
[ -r "$RCLONE_CONFIG" ] || { echo "rclone config is not readable" >&2; exit 1; }

workdir=$(mktemp -d)
cleanup() { rm -rf "$workdir"; }
trap cleanup EXIT INT TERM

local_file="$workdir/local.list"
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'openbao-*.snapshot.age' -exec basename {} \; \
  | LC_ALL=C sort > "$local_file"
[ -s "$local_file" ] || { echo "no local encrypted OpenBao snapshots in $BACKUP_DIR" >&2; exit 1; }
latest=$(tail -n 1 "$local_file")

while IFS= read -r name; do
  rclone copyto --immutable --config "$RCLONE_CONFIG" \
    "$BACKUP_DIR/$name" "r2:$BUCKET/snapshots/$name"
done < "$local_file"

remote_file="$workdir/remote.list"
rclone lsf --files-only --config "$RCLONE_CONFIG" "r2:$BUCKET/snapshots/" \
  | tr -d '\r' | LC_ALL=C sort > "$remote_file"

while IFS= read -r name; do
  [ -n "$name" ] || continue
  case "$name" in
    openbao-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]T[0-9][0-9][0-9][0-9][0-9][0-9]Z.snapshot.age) ;;
    *) echo "refusing to prune: unexpected object r2:$BUCKET/snapshots/$name" >&2; exit 1 ;;
  esac
done < "$remote_file"

grep -Fxq "$latest" "$remote_file" || {
  echo "refusing to prune: latest local snapshot $latest is not visible in R2" >&2
  exit 1
}

total=$(wc -l < "$remote_file" | tr -d ' ')
if [ "$total" -gt "$RETAIN" ]; then
  remove_count=$((total - RETAIN))
  head -n "$remove_count" "$remote_file" | while IFS= read -r old; do
    [ -n "$old" ] || continue
    rclone deletefile --config "$RCLONE_CONFIG" "r2:$BUCKET/snapshots/$old"
    printf 'pruned R2 snapshot %s\n' "$old"
  done
fi
printf 'shipped %s and retained at most %s R2 snapshots\n' "$latest" "$RETAIN"
