#!/usr/bin/env bash
set -euo pipefail
umask 077

usage() {
  cat >&2 <<'EOF'
usage: openbao_restore.sh local|r2 SNAPSHOT [--restore --offline --confirm SNAPSHOT] [--force] [--allow-production]

Without --restore, download, decrypt and verify the snapshot in a disposable
OpenBao Raft instance. No target is changed.

With --restore, apply the verified snapshot to the OpenBao at BAO_ADDR using
BAO_TOKEN_FILE or BAO_TOKEN. This is destructive: stop client traffic, disable
backup timers and preserve the current Raft data directory first. Production
addresses also require --allow-production.
EOF
  exit "${1:-2}"
}

[ "$#" -ge 2 ] || usage
mode=$1
name=$2
shift 2
restore=false
offline=false
force=false
allow_production=false
confirm=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --restore) restore=true ;;
    --offline) offline=true ;;
    --force) force=true ;;
    --allow-production) allow_production=true ;;
    --confirm)
      [ "$#" -ge 2 ] || usage
      confirm=$2
      shift
      ;;
    -h|--help) usage 0 ;;
    *) echo "unknown argument: $1" >&2; usage ;;
  esac
  shift
done

[[ $name =~ ^openbao-[0-9]{8}T[0-9]{6}Z\.snapshot\.age$ ]] || {
  echo "snapshot name must be openbao-YYYYMMDDTHHMMSSZ.snapshot.age" >&2
  exit 2
}

for tool in age bao jq; do
  command -v "$tool" >/dev/null 2>&1 || { echo "required tool not found: $tool" >&2; exit 1; }
done
age_bin=$(command -v age)
bao_bin=$(command -v bao)
jq_bin=$(command -v jq)

identity=${AGE_IDENTITY_FILE:-$HOME/.config/age/keys.txt}
[[ -r $identity ]] || { echo "age identity is not readable: $identity" >&2; exit 1; }
work=$(mktemp -d)
verify_pid=""
cleanup() {
  if [ -n "$verify_pid" ]; then
    kill "$verify_pid" >/dev/null 2>&1 || true
    wait "$verify_pid" >/dev/null 2>&1 || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT INT TERM

case "$mode" in
  local)
    command -v ssh >/dev/null 2>&1 || { echo "required tool not found: ssh" >&2; exit 1; }
    remote="${NIXNAS_SSH_HOST:-andrew@192.168.42.9}"
    "$(command -v ssh)" -o BatchMode=yes "$remote" \
      "sudo -n cat /var/lib/nixnas/openbao-backups/$name" > "$work/$name"
    ;;
  r2)
    command -v rclone >/dev/null 2>&1 || { echo "required tool not found: rclone" >&2; exit 1; }
    rclone_bin=$(command -v rclone)
    : "${OPENBAO_RCLONE_CONFIG:?set OPENBAO_RCLONE_CONFIG to the dedicated R2 rclone config}"
    "$rclone_bin" copyto --config "$OPENBAO_RCLONE_CONFIG" "r2:openbao/snapshots/$name" "$work/$name"
    ;;
  *) echo "mode must be local or r2" >&2; exit 2 ;;
esac

"$age_bin" --decrypt -i "$identity" -o "$work/snapshot" "$work/$name"
[[ -s $work/snapshot ]] || { echo "decrypted snapshot is empty" >&2; exit 1; }

verify_snapshot() {
  local snapshot=$1 port cluster_port cfg log status init unseal key token ready
  verify_snapshot_dir="$work/verify"
  mkdir -p "$verify_snapshot_dir"
  for _ in 1 2 3 4 5; do
    port=$(( 25000 + (RANDOM % 20000) ))
    cluster_port=$(( port + 1 ))
    cfg="$verify_snapshot_dir/server.hcl"
    log="$verify_snapshot_dir/server.log"
    rm -rf "$verify_snapshot_dir/raft"
    mkdir -p "$verify_snapshot_dir/raft"
    cat > "$cfg" <<EOF
ui = false
disable_mlock = true
api_addr = "http://127.0.0.1:$port"
cluster_addr = "http://127.0.0.1:$cluster_port"
storage "raft" {
  path = "$verify_snapshot_dir/raft"
  node_id = "restore-check"
}
listener "tcp" {
  address = "127.0.0.1:$port"
  cluster_address = "127.0.0.1:$cluster_port"
  tls_disable = true
}
EOF
    "$bao_bin" server -config "$cfg" >"$log" 2>&1 &
    verify_pid=$!
    ready=false
    for _ in $(seq 1 50); do
      if ! kill -0 "$verify_pid" 2>/dev/null; then break; fi
      status=$(BAO_ADDR="http://127.0.0.1:$port" "$bao_bin" status -format=json 2>/dev/null || true)
      if printf '%s' "$status" | "$jq_bin" -e '.initialized == false' >/dev/null 2>&1; then
        ready=true
        break
      fi
      sleep 0.2
    done
    if [ "$ready" = true ]; then
      break
    fi
    kill "$verify_pid" >/dev/null 2>&1 || true
    wait "$verify_pid" >/dev/null 2>&1 || true
    verify_pid=""
  done
  [ "$ready" = true ] || {
    echo "could not start disposable validation server" >&2
    cat "$log" >&2 || true
    return 1
  }

  init=$(BAO_ADDR="http://127.0.0.1:$port" "$bao_bin" operator init -key-shares=1 -key-threshold=1 -format=json)
  unseal=$(printf '%s' "$init" | "$jq_bin" -er '.unseal_keys_b64[0]')
  key=$(printf '%s' "$init" | "$jq_bin" -er '.root_token')
  BAO_ADDR="http://127.0.0.1:$port" "$bao_bin" operator unseal "$unseal" >/dev/null
  BAO_ADDR="http://127.0.0.1:$port" BAO_TOKEN="$key" BAO_MAX_RETRIES=0 BAO_DISABLE_REDIRECTS=true \
    "$bao_bin" operator raft snapshot restore -force "$snapshot" >/dev/null
  kill "$verify_pid" >/dev/null 2>&1 || true
  wait "$verify_pid" >/dev/null 2>&1 || true
  verify_pid=""
}

verify_snapshot "$work/snapshot"
printf 'verified snapshot %s (%s decrypted bytes)\n' "$name" "$(wc -c < "$work/snapshot" | tr -d ' ')"

if [ "$restore" = false ]; then
  printf 'No OpenBao target was changed. To apply it, rerun with --restore --offline --confirm %s and an explicit BAO_ADDR.\n' "$name"
  exit 0
fi

[ "$offline" = true ] || { echo "--restore requires --offline after stopping traffic, backup timers and preserving the target data directory" >&2; exit 2; }
[ "$confirm" = "$name" ] || { echo "--confirm must exactly match $name" >&2; exit 2; }
: "${BAO_ADDR:?set BAO_ADDR to the explicitly chosen restore target}"

token=""
if [ -n "${BAO_TOKEN_FILE:-}" ]; then
  [[ -r $BAO_TOKEN_FILE ]] || { echo "BAO_TOKEN_FILE is not readable" >&2; exit 1; }
  token=$(cat "$BAO_TOKEN_FILE")
elif [ -n "${BAO_TOKEN:-}" ]; then
  token=$BAO_TOKEN
fi
[ -n "$token" ] || { echo "set BAO_TOKEN_FILE or BAO_TOKEN for the restore target" >&2; exit 2; }

case "$BAO_ADDR" in
  http://*|https://*) ;;
  *) echo "BAO_ADDR must be an http(s) URL" >&2; exit 2 ;;
esac
case "$BAO_ADDR" in
  *bao.goyangi.io*|*192.168.42.9*|*nas.internal*)
    if [ "$allow_production" != true ]; then
      echo "refusing production target $BAO_ADDR without --allow-production" >&2
      exit 2
    fi
    ;;
esac

restore_args=()
if [ "$force" = true ]; then
  restore_args+=(-force)
fi
BAO_ADDR="$BAO_ADDR" BAO_TOKEN="$token" BAO_MAX_RETRIES=0 BAO_DISABLE_REDIRECTS=true \
  "$bao_bin" operator raft snapshot restore "${restore_args[@]}" "$work/snapshot"
printf 'restored snapshot %s to %s\n' "$name" "$BAO_ADDR"
