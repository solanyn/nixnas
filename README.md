# nixnas

Declarative NixOS appliance that replaces TrueNAS SCALE on `nas` (192.168.42.9).
NixOS + Determinate Nix module; no Compose, no Doco-CD, no TrueNAS middleware,
no appliance accounts.

## Layout

- `flake.nix` — `nixosConfigurations.nas` (x86_64-linux) + `nixnas-ctl` package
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
- `packages/nixnas-ctl.nix` + `scripts/nixnas_ctl.py` — operator CLI

## Adding a dataset or a bucket

```
nixnas-ctl dataset add world/newthing --prop compression=lz4 --prop atime=off
nixnas-ctl bucket add newbucket
```

Both act immediately and print the exact snippet to commit into
`hosts/nas/default.nix` so the next `nixos-rebuild switch` stays in sync.

## Runtime secrets (not in the store)

Source: 1Password vault **`nas`** via opnix (`op://nas/<item>/<FIELD>`), token set
once on the host with `sudo opnix token set`. The vault holds only what the
appliance needs — never cluster material.

| 1Password | Field | Materialised as |
|---|---|---|
| `openbao` | `OPENBAO_STATIC_SEAL_KEY` | `/run/nixnas/openbao.env` |
| `cloudflare` | `CLOUDFLARE_DNS_TOKEN` | `/run/nixnas/acme.env` (`CF_DNS_API_TOKEN`, lego DNS-01) |
| `versitygw` | `VERSITYGW_ROOT_ACCESS_KEY`, `VERSITYGW_ROOT_SECRET_KEY` | `/run/nixnas/versitygw.env` |

Still to wire: `cloudflared` tunnel credentials JSON, Pushover app token + user
key, rclone.conf (R2/B2), OpenBao backup AppRole secret-id, Tailscale auth key.

- `/run/nixnas/rclone.conf` — rclone remote config for the R2 mirrors
- `/etc/ssh/ssh_ca_user.pub` — SSH CA public key for user certificates

SMB passwords are set on the host with `smbpasswd -a andrew` (never in Git).

## Build / evaluate

```
# evaluation only (fast, catches option/type errors)
nix eval .#nixosConfigurations.nas.config.system.build.toplevel.drvPath

# x86_64-linux closure build needs a Linux builder (Mac mini is aarch64)
```
