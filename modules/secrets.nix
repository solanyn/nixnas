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
        rcloneConfigR2 = {
          reference = "op://nas/rclone/RCLONE_CONFIG_R2";
          path = "nixnas/rclone-config-r2";
          services = [ "nixnas-secrets-env" ];
        };
        rcloneConfigOpenbao = {
          reference = "op://nas/rclone/OPENBAO_R2_CONFIG";
          path = "nixnas/rclone-openbao-config";
          services = [ "nixnas-secrets-env" ];
        };
        cloudflareDnsToken = {
          reference = "op://nas/cloudflare/CLOUDFLARE_DNS_TOKEN";
          path = "nixnas/cloudflare-dns";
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
        install -m 0600 ${sp.rcloneConfigR2} /run/nixnas/rclone.conf
        install -m 0600 ${sp.rcloneConfigOpenbao} /run/nixnas/rclone-openbao.conf
        printf 'CF_DNS_API_TOKEN=%s\n' "$(cat ${sp.cloudflareDnsToken})" > /run/nixnas/acme.env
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
