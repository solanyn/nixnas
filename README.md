# nixnas

Declarative NixOS appliance replacing TrueNAS SCALE on `nas` (192.168.42.9).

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

## OpenBao backups

The NAS backs up its own OpenBao Raft data. Each run logs in with the
snapshot-only `openbao-backup` AppRole, saves a Raft snapshot, encrypts it
locally with `age`, and atomically renames the encrypted file into
`/var/lib/nixnas/openbao-backups`. Local retention is five snapshots.

A second timer copies encrypted snapshots to Cloudflare R2 bucket `openbao`
under `snapshots/` with `rclone copyto --immutable`, using the same NAS R2
rclone config as the dataset mirror jobs. After upload it prunes older
timestamp-named objects down to the same five-snapshot limit; it refuses to
prune if the latest local snapshot is not visible remotely or if the prefix
contains unexpected object names. The bucket is declared in
`opentofu/cloudflare`; never provision it by hand.

Required NAS 1Password vault (`nas`) material:

- `openbao/OPENBAO_STATIC_SEAL_KEY` — unchanged existing static seal key.
- `openbao/OPENBAO_BACKUP_APPROLE_SECRET_ID` — NAS-only AppRole SecretID.
- `cloudflare/AWS_ACCESS_KEY_ID`, `cloudflare/AWS_SECRET_ACCESS_KEY` and
  `cloudflare/CLOUDFLARE_R2_API_ENDPOINT` — existing NAS R2 credentials and
  endpoint, templated into `/run/nixnas/rclone.conf`; no separate rclone config
  field is needed.

The NAS materialises these through opnix into `/run/nixnas`. The NAS R2
credential is shared with the mirror jobs; the upload script restricts its own
writes and pruning to `openbao/snapshots/`. Do not deploy until the fields
exist, the SecretID authenticates from the NAS source address and the generated
rclone config can write and prune the intended bucket and prefix. Keep the VPS
OpenBao and its working backup path until NAS upload and restore have both been
rehearsed.

### Verifying and restoring

`mise run openbao:backup:list` lists local encrypted snapshots.
`mise run openbao:backup:restore-local <snapshot>` and
`mise run openbao:backup:restore-r2 <snapshot>` download, decrypt and restore
the snapshot into a disposable local Raft instance to prove it is usable. They
do not modify any running OpenBao.

Applying a snapshot is a separate, destructive recovery operation. Stop client
traffic and backup timers, preserve the existing Raft data directory, then run
`scripts/openbao_restore.sh local|r2 <snapshot> --restore --offline --confirm <snapshot>`
with an explicit `BAO_ADDR` and `BAO_TOKEN_FILE`. Production addresses also
need `--allow-production`. Use `--force` only for an independently initialized
target whose seal material matches the snapshot.

## Runtime secrets

Source: 1Password vault **`nas`** via opnix (`op://nas/<item>/<FIELD>`), token set
once on the host with `sudo opnix token set`. The vault holds only what the
appliance needs — never cluster material.

| 1Password | Field | Materialised as |
|---|---|---|
| `openbao` | `OPENBAO_STATIC_SEAL_KEY` | `/run/nixnas/openbao.env` |
| `openbao` | `OPENBAO_BACKUP_APPROLE_SECRET_ID` | `/run/nixnas/openbao-backup.secret-id` |
| `cloudflare` | `CLOUDFLARE_DNS_TOKEN` | `/run/nixnas/acme.env` (`CF_DNS_API_TOKEN`, lego DNS-01) |
| `cloudflare` | `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `CLOUDFLARE_R2_API_ENDPOINT` | `/run/nixnas/rclone.conf` (R2 template) |
| `cloudflare` | `CLOUDFLARE_TUNNEL_TOKEN` | configuration for `cloudflared-tunnel-nixnas` |
| `versitygw` | `VERSITYGW_ROOT_ACCESS_KEY`, `VERSITYGW_ROOT_SECRET_KEY` | `/run/nixnas/versitygw.env` |

SMB passwords are set on the host with `smbpasswd -a andrew` (never in Git).

## Build / evaluate

```sh
mise run eval
mise run check
```

Run on a Nix-equipped host. Build the x86_64-linux closure on a Linux builder
before deployment.
