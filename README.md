# nixnas

Declarative NixOS appliance replacing TrueNAS SCALE on `nas` (192.168.42.9).

The NAS's off-host storage is Cloudflare R2, not Backblaze. OpenBao backups
should use the existing `openbao` R2 bucket and a prefix reserved for encrypted
snapshots. Confirm the bucket is present in the Cloudflare OpenTofu root before
relying on it; never provision the bucket by hand.

## Runtime secrets

The NAS reads service secrets from its `nas` 1Password vault through opnix.
OpenBao keeps the existing static seal key across the host move. The backup
job gets a short-lived snapshot-only AppRole token, snapshots Raft, encrypts
locally with age and uploads only the encrypted file to R2. Use a dedicated
R2-only access key/config for this backup rather than a Backblaze credential
or the general NAS mirror key.

Required NAS vault material:

- `openbao/OPENBAO_BACKUP_APPROLE_SECRET_ID` — NAS-only AppRole SecretID.
- R2 S3-compatible Access Key ID and Secret Access Key, scoped to the OpenBao
  bucket/prefix, stored in the `nas` vault's rclone item/config.

Do not deploy until the exact 1Password fields exist, the SecretID authenticates
from the NAS path, and the R2 credential is checked. Keep VPS OpenBao and its
working backup path until NAS upload and restore have both been rehearsed.

## Build / evaluate

```sh
mise run eval
mise run check
```

Run on a Nix-equipped host. Build the x86_64-linux closure on a Linux builder
before deployment.
