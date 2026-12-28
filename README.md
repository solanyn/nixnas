# nixnas

Declarative NixOS appliance that replaces TrueNAS SCALE on `nas` (192.168.42.9).
NixOS + Determinate Nix module; no Compose, no Doco-CD, no TrueNAS middleware,
no appliance accounts.

## Layout

- `flake.nix` — `nixosConfigurations.nas` (x86_64-linux) + installer
- `hosts/nas/` — the host: identity/network, users, dataset manifest, shares,
  snapshot retention, backup jobs, app toggles
- `modules/datasets.nix` — declarative ZFS datasets; existing datasets are
  **asserted** (fail closed on drift), `create = true` is the only way nixnas
  creates anything
- `modules/shares.nix` — NFS exports + Samba shares from one manifest
- `modules/snapshots.nix` + `scripts/snapshots.py` — own snapshot manager
  (`nixnas_h_*` / `_d_` / `_w_` / `_m_` names, count retention)
- `modules/backup.nix` — rclone mirror timers (ex-Cloud Sync)
- `modules/versitygw.nix` — VersityGW OCI unit + bucket dir manifest
- `modules/apps.nix` — traefik, tailscale, fluent-bit, node/smartctl exporters
  (native modules) and zot (pinned OCI unit)
- `modules/maintenance.nix` — ZFS scrub, smartd schedule
- `.mise/` — operator tasks (`eval`, `build`, `deploy`, state inspection)

## State ownership and operator tasks

The Git checkout is the source of truth. The NAS is never used to generate or
update the manifest. `mise` tasks inspect live state; NixOS applies declared
state on deploy.

Read-only inspection:

```
mise run dataset:list   # live ZFS datasets
mise run dataset:diff   # missing, property drift, or unmanaged live datasets
mise run bucket:list    # live VersityGW bucket directories
mise run bucket:diff    # missing or unmanaged bucket directories
```

`dataset:diff` and `bucket:diff` exit 0 when in sync, 1 on differences, and 2
when the live read or Nix evaluation fails.

To add or change a dataset or bucket:

1. Edit `hosts/nas/default.nix` (`nixnas.datasets` or
   `nixnas.versitygw.buckets`). Set `create = true` only when NixOS may create
   an absent dataset.
2. Run `mise run dataset:apply` / `bucket:apply`. They first print both diffs
   and require typing `deploy` (`NIXNAS_APPLY_CONFIRM=deploy` for unattended
   runs), then delegate to `mise run deploy`. This full NixOS switch runs
   `nixnas-datasets.service`, which creates only declared, missing datasets
   with their declared properties. Existing datasets are asserted and never
   modified: property drift fails the switch. Bucket directories are created
   from the declared list by tmpfiles.
3. Run `mise run dataset:diff` / `bucket:diff` afterward to verify.

Datasets and buckets are never deleted or renamed, and undeclared live entries
are reported rather than adopted. Every parent dataset must be declared
explicitly.

## Runtime secrets (not in the store)

Source: 1Password vault **`nas`** via opnix (`op://nas/<item>/<FIELD>`), token set
once on the host with `sudo opnix token set`. The vault holds only what the
appliance needs — never cluster material.

| 1Password | Field | Materialised as |
|---|---|---|
| `openbao` | `OPENBAO_STATIC_SEAL_KEY` | `/run/nixnas/openbao.env` |
| `cloudflare` | `CLOUDFLARE_DNS_TOKEN` | `/run/nixnas/acme.env` (`CF_DNS_API_TOKEN`, lego DNS-01) |
| `versitygw` | `VERSITYGW_ROOT_ACCESS_KEY`, `VERSITYGW_ROOT_SECRET_KEY` | `/run/nixnas/versitygw.env` |

Still to wire: Pushover app token + user key, rclone.conf (R2), OpenBao backup
AppRole secret-id.

- `/run/nixnas/rclone.conf` — rclone remote config for the R2 mirrors
- `/etc/ssh/ssh_ca_user.pub` — SSH CA public key for user certificates

SMB passwords are set on the host with `smbpasswd -a andrew` (never in Git).

## Build / evaluate

```
# evaluation only (fast, catches option/type errors)
nix eval .#nixosConfigurations.nas.config.system.build.toplevel.drvPath

# x86_64-linux closure build needs a Linux builder (Mac mini is aarch64)
```
