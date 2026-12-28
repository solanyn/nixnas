# nixnas.secrets — 1Password is the NAS's own secret source (opnix, runtime).
# Application secrets live in OpenBao; the NAS only uses 1Password for the
# credentials its own services need to boot (seal key, DNS token, S3 root keys).
{
  config,
  lib,
  pkgs,
  ...
}:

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

    # Turn raw opnix secret files into the env files the services read.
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
