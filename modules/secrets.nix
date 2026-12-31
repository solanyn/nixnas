{ config, lib, ... }:
let
  cfg = config.nixnas.secrets;
  sp = config.services.onepassword-secrets.secretPaths;
in
{
  options.nixnas.secrets.enable = lib.mkEnableOption "1Password (opnix) secret injection for nixnas service credentials";

  config = lib.mkIf cfg.enable {
    services.onepassword-secrets = {
      enable = true;
      secrets = {
        openbaoStaticSealKey = {
          reference = "op://nas/openbao/OPENBAO_STATIC_SEAL_KEY";
          path = "nixnas/openbao-seal";
          services = [ "nixnas-secrets-env" ];
        };
        openbaoBackupSecretId = {
          reference = "op://nas/openbao/OPENBAO_BACKUP_APPROLE_SECRET_ID";
          path = "nixnas/openbao-backup-secret-id";
          services = [ "nixnas-secrets-env" ];
        };
        cloudflareDnsToken = {
          reference = "op://nas/cloudflare/CLOUDFLARE_DNS_TOKEN";
          path = "nixnas/cloudflare-dns";
          services = [ "nixnas-secrets-env" ];
        };
        cloudflareNasR2AccessKeyId = {
          reference = "op://nas/cloudflare/AWS_ACCESS_KEY_ID";
          path = "nixnas/cloudflare-r2-access-key-id";
          services = [ "nixnas-secrets-env" ];
        };
        cloudflareNasR2SecretAccessKey = {
          reference = "op://nas/cloudflare/AWS_SECRET_ACCESS_KEY";
          path = "nixnas/cloudflare-r2-secret-access-key";
          services = [ "nixnas-secrets-env" ];
        };
        cloudflareR2ApiEndpoint = {
          reference = "op://nas/cloudflare/CLOUDFLARE_R2_API_ENDPOINT";
          path = "nixnas/cloudflare-r2-endpoint";
          services = [ "nixnas-secrets-env" ];
        };
        cloudflareTunnelToken = {
          reference = "op://nas/cloudflare/CLOUDFLARE_TUNNEL_TOKEN";
          path = "nixnas/cloudflare-tunnel-token";
          services = [ "cloudflared-tunnel-nixnas" ];
        };
        versitygwRootAccessKey = {
          reference = "op://nas/versitygw/VERSITYGW_ROOT_ACCESS_KEY";
          path = "nixnas/versitygw-access";
          services = [ "nixnas-secrets-env" ];
        };
        versitygwRootSecretKey = {
          reference = "op://nas/versitygw/VERSITYGW_ROOT_SECRET_KEY";
          path = "nixnas/versitygw-secret";
          services = [ "nixnas-secrets-env" ];
        };
      };
    };

    systemd.services.nixnas-secrets-env = {
      description = "Materialise nixnas env files from opnix (1Password) secrets";
      after = [ "opnix-secrets.service" ];
      requires = [ "opnix-secrets.service" ];
      wantedBy = [ "multi-user.target" ];
      before = [ "openbao.service" ];
      script = ''
        set -euo pipefail
        install -d -m 0700 /run/nixnas
        umask 077
        printf 'OPENBAO_STATIC_SEAL_KEY=%s\n' "$(cat ${sp.openbaoStaticSealKey})" > /run/nixnas/openbao.env
        install -m 0600 ${sp.openbaoBackupSecretId} /run/nixnas/openbao-backup.secret-id
        printf 'CF_DNS_API_TOKEN=%s\n' "$(cat ${sp.cloudflareDnsToken})" > /run/nixnas/acme.env
        {
          printf '[r2]\n'
          printf 'type = s3\n'
          printf 'provider = Cloudflare\n'
          printf 'access_key_id = %s\n' "$(cat ${sp.cloudflareNasR2AccessKeyId})"
          printf 'secret_access_key = %s\n' "$(cat ${sp.cloudflareNasR2SecretAccessKey})"
          printf 'endpoint = %s\n' "$(cat ${sp.cloudflareR2ApiEndpoint})"
          printf 'region = auto\n'
          printf 'acl = private\n'
          printf 'no_check_bucket = true\n'
        } > /run/nixnas/rclone.conf
        {
          printf 'ROOT_ACCESS_KEY=%s\n' "$(cat ${sp.versitygwRootAccessKey})"
          printf 'ROOT_SECRET_KEY=%s\n' "$(cat ${sp.versitygwRootSecretKey})"
        } > /run/nixnas/versitygw.env
      '';
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
    };
  };
}
