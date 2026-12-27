#!/usr/bin/env python3
"""nixnas snapshot manager.

Reads a JSON manifest mapping dataset -> {"hourly": n, "daily": n, "weekly": n,
"monthly": n} and, on each hourly run, creates the snapshots that are due and
prunes each frequency's snapshots down to its retention count.

Safety: only snapshots whose name starts with `nixnas_` and sits on a dataset
named in the manifest are ever created or destroyed.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import subprocess
import sys

PREFIX = "nixnas_"
FREQS = ("hourly", "daily", "weekly", "monthly")


def zfs(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(["zfs", *args], capture_output=True, text=True)


def list_nixnas_snapshots(dataset: str) -> list[str]:
    """Return short snapshot names (part after @) for nixnas snapshots."""
    res = zfs("list", "-H", "-t", "snapshot", "-o", "name", "-d", "1", dataset)
    if res.returncode != 0:
        raise RuntimeError(f"zfs list failed for {dataset}: {res.stderr.strip()}")
    prefix = dataset + "@" + PREFIX
    return sorted(
        line.split("@", 1)[1] for line in res.stdout.splitlines() if line.startswith(prefix)
    )


def stamp(freq: str, now: dt.datetime) -> str:
    if freq == "hourly":
        return "h_" + now.strftime("%Y%m%dT%H")
    if freq == "daily":
        return "d_" + now.strftime("%Y%m%d")
    if freq == "weekly":
        return "w_" + now.strftime("%G") + "W" + now.strftime("%V")
    if freq == "monthly":
        return "m_" + now.strftime("%Y%m")
    raise ValueError(freq)


def due(freq: str, now: dt.datetime) -> bool:
    if freq == "hourly":
        return True
    if freq == "daily":
        return now.hour == 0
    if freq == "weekly":
        return now.weekday() == 6 and now.hour == 0
    if freq == "monthly":
        return now.day == 1 and now.hour == 0
    return False


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--config", required=True)
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--now", help="override current time, ISO 8601 (for testing)")
    args = ap.parse_args()

    with open(args.config, encoding="utf-8") as fh:
        datasets: dict[str, dict[str, int]] = json.load(fh)

    now = dt.datetime.fromisoformat(args.now) if args.now else dt.datetime.now()
    # systemd timers fire at :00; tolerate a few minutes of drift.
    if now.minute > 10 and not args.now:
        now = now.replace(minute=0, second=0, microsecond=0)

    rc = 0
    for dataset, policy in sorted(datasets.items()):
        try:
            existing = list_nixnas_snapshots(dataset)
        except RuntimeError as exc:
            print(f"snapshots: {exc}", file=sys.stderr)
            rc = 1
            continue

        for freq in FREQS:
            keep = int(policy.get(freq, 0) or 0)
            if keep <= 0:
                continue
            tag = stamp(freq, now)

            if due(freq, now) and tag not in existing:
                name = f"{dataset}@{PREFIX}{tag}"
                if args.dry_run:
                    print("would create", name)
                else:
                    res = zfs("snapshot", name)
                    if res.returncode != 0:
                        print(f"snapshots: create {name} failed: {res.stderr.strip()}", file=sys.stderr)
                        rc = 1
                        continue
                    existing = sorted(existing + [PREFIX + tag])
                    print("created", name)

            # prune to `keep` newest for this frequency
            family = sorted(n for n in existing if n.startswith(PREFIX + freq[0] + "_"))
            excess = family[:-keep] if len(family) > keep else []
            for snap in excess:
                name = f"{dataset}@{snap}"
                if args.dry_run:
                    print("would destroy", name)
                else:
                    res = zfs("destroy", name)
                    if res.returncode != 0:
                        print(f"snapshots: destroy {name} failed: {res.stderr.strip()}", file=sys.stderr)
                        rc = 1
                    else:
                        print("destroyed", name)

    return rc


if __name__ == "__main__":
    sys.exit(main())
