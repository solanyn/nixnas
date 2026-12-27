#!/usr/bin/env python3
"""nixnas-ctl — small operator CLI for the nixnas appliance.

Subcommands
  dataset add <dataset> [--prop k=v]...   create a ZFS dataset now, print the
                                          nixnas.datasets declaration to commit
  dataset list                            list datasets under the pool
  bucket add <name> [--no-mkdir]          ensure a VersityGW bucket dir exists,
                                          print the versitygw.buckets entry
  bucket list                             list bucket directories

The appliance is declarative: `add` does the operation immediately so the new
dataset/bucket can be used right away, and prints the exact Nix snippet that
must be committed so a later `nixos-rebuild switch` reconciles to the same
state. Nothing here deletes data.
"""

from __future__ import annotations

import argparse
import os
import pwd
import grp
import shlex
import subprocess
import sys

POOL = os.environ.get("NIXNAS_POOL", "world")
VERSITYGW_DATA = os.environ.get("NIXNAS_VERSITYGW_DATA", "/mnt/world/versitygw/data")
DEFAULT_UID = int(os.environ.get("NIXNAS_UID", "1000"))
DEFAULT_GID = int(os.environ.get("NIXNAS_GID", "1000"))


def run(cmd: list[str], check: bool = True) -> subprocess.CompletedProcess[str]:
    res = subprocess.run(cmd, capture_output=True, text=True)
    if check and res.returncode != 0:
        raise SystemExit(f"{' '.join(shlex.quote(c) for c in cmd)}: {res.stderr.strip()}")
    return res


def full_dataset(name: str) -> str:
    return name if name.startswith(POOL + "/") or name == POOL else f"{POOL}/{name}"


def cmd_dataset_add(args: argparse.Namespace) -> int:
    ds = full_dataset(args.dataset)
    props = {}
    for kv in args.prop or []:
        if "=" not in kv:
            raise SystemExit(f"--prop must be key=value, got {kv!r}")
        k, v = kv.split("=", 1)
        props[k] = v
    exists = run(["zfs", "list", "-H", "-o", "name", ds], check=False).returncode == 0
    if not exists:
        run(["zfs", "create", "-p", ds])
        print(f"created {ds}")
    else:
        print(f"{ds} already exists")
    for k, v in props.items():
        run(["zfs", "set", f"{k}={v}", ds])
        print(f"set {k}={v} on {ds}")

    print("\n# add to hosts/nas/default.nix under nixnas.datasets:")
    prop_nix = " ".join(f'{k} = "{v}";' for k, v in props.items())
    print(f'  "{ds}" = {{ create = true; properties = {{ {prop_nix} }}; }};')
    return 0


def cmd_dataset_list(args: argparse.Namespace) -> int:
    res = run(["zfs", "list", "-H", "-o", "name,used,avail,compression,mountpoint", "-r", POOL], check=False)
    if res.returncode != 0:
        raise SystemExit(res.stderr.strip())
    sys.stdout.write(res.stdout)
    return 0


def owner_ids() -> tuple[int, int]:
    uid = DEFAULT_UID
    gid = DEFAULT_GID
    try:
        uid = pwd.getpwnam("andrew").pw_uid
        gid = grp.getgrnam("homelab").gr_gid
    except KeyError:
        pass
    return uid, gid


def cmd_bucket_add(args: argparse.Namespace) -> int:
    name = args.name.strip("/")
    if "/" in name or not name or name.startswith("."):
        raise SystemExit(f"invalid bucket name: {args.name!r}")
    path = os.path.join(VERSITYGW_DATA, name)
    uid, gid = owner_ids()
    if args.no_mkdir:
        print(f"skipping mkdir for {path}")
    else:
        os.makedirs(path, exist_ok=True)
        os.chown(path, uid, gid)
        os.chmod(path, 0o755)
        print(f"bucket dir ready: {path} (owner {uid}:{gid})")
    print("\n# add to hosts/nas/default.nix -> nixnas.versitygw.buckets:")
    print(f'  "{name}"')
    print("\n# optional: add to nixnas.backup.jobs if this bucket needs an R2 mirror.")
    return 0


def cmd_bucket_list(args: argparse.Namespace) -> int:
    try:
        entries = sorted(
            e for e in os.listdir(VERSITYGW_DATA) if not e.startswith(".") and os.path.isdir(os.path.join(VERSITYGW_DATA, e))
        )
    except FileNotFoundError:
        raise SystemExit(f"{VERSITYGW_DATA} does not exist")
    for e in entries:
        sys.stdout.write(e + "\n")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser(prog="nixnas-ctl", description=__doc__.splitlines()[0])
    sub = ap.add_subparsers(dest="cmd", required=True)

    d = sub.add_parser("dataset", help="dataset operations")
    dsub = d.add_subparsers(dest="sub", required=True)
    da = dsub.add_parser("add", help="create dataset + set props, print Nix snippet")
    da.add_argument("dataset")
    da.add_argument("--prop", action="append", metavar="KEY=VALUE")
    da.set_defaults(func=cmd_dataset_add)
    dl = dsub.add_parser("list", help="list datasets")
    dl.set_defaults(func=cmd_dataset_list)

    b = sub.add_parser("bucket", help="VersityGW bucket directory operations")
    bsub = b.add_subparsers(dest="sub", required=True)
    ba = bsub.add_parser("add", help="ensure bucket directory, print Nix snippet")
    ba.add_argument("name")
    ba.add_argument("--no-mkdir", action="store_true")
    ba.set_defaults(func=cmd_bucket_add)
    bl = bsub.add_parser("list", help="list bucket directories")
    bl.set_defaults(func=cmd_bucket_list)

    args = ap.parse_args()
    return args.func(args)


if __name__ == "__main__":
    sys.exit(main())
