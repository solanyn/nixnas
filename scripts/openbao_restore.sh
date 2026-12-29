#!/usr/bin/env bash
set -euo pipefail
umask 077

mode=${1:?usage: openbao_restore.sh local|r2 SNAPSHOT.age}
name=${2:?usage: openbao_restore.sh local|r2 SNAPSHOT.age}
case "$name" in
  openbao-*.snapshot.age) ;;
  *) echo "snapshot name must be openbao-*.snapshot.age" >&2; exit 2 ;;
esac

identity=${AGE_IDENTITY_FILE:-$HOME/.config/age/keys.txt}
[[ -r $identity ]] || { echo "age identity is not readable: $identity" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

case "$mode" in
  local)
    src="/var/lib/nixnas/openbao-backups/$name"
    scp "${NIXNAS_SSH_HOST:-andrew@192.168.42.9}:$src" "$work/$name"
    ;;
  r2)
    : "${OPENBAO_RCLONE_CONFIG:?set OPENBAO_RCLONE_CONFIG to the dedicated R2 rclone config}"
    rclone copyto --config "$OPENBAO_RCLONE_CONFIG" "r2:openbao/snapshots/$name" "$work/$name"
    ;;
  *) echo "mode must be local or r2" >&2; exit 2 ;;
esac

age --decrypt -i "$identity" -o "$work/snapshot" "$work/$name"
[[ -s $work/snapshot ]] || { echo "decrypted snapshot is empty" >&2; exit 1; }

cat <<'WARNING'
DANGER: this restores over the running OpenBao Raft data and replaces its
current state. Stop OpenBao and preserve its data directory separately first.
This automated path is disabled until a tested offline restore procedure exists.
WARNING
exit 3
