#!/bin/sh
# nixnas-health: periodic check (pool, failed units, SMART) -> Pushover if bad.
set -u
pool="${NIXNAS_POOL:-world}"
issues=""

health=$(zpool list -H -o health "$pool" 2>/dev/null || echo missing)
[ "$health" = "ONLINE" ] || issues="$issues
- zpool $pool: $health"

failed=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
[ -n "$failed" ] && issues="$issues
- failed units: $failed"

for dev in /dev/sd[a-z] /dev/nvme?n1; do
  [ -b "$dev" ] || continue
  out=$(smartctl -H "$dev" 2>/dev/null | grep -E 'SMART overall-health|overall-health self-assessment' || true)
  echo "$out" | grep -q PASSED || issues="$issues
- SMART $dev: ${out:-unknown}"
done

[ -z "$issues" ] && exit 0
nixnas-alert "nixnas health issues:$issues" "nixnas health"
