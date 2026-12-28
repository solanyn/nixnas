# nixnas.apps.cloudflareTunnel — Cloudflare Tunnel (cloudflared) for NAS
# hostnames, so the public path is client -> Cloudflare -> cloudflared on the
# NAS -> 127.0.0.1:<service>. No VPS edge, no cluster Envoy, no port forward.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.apps.cloudflareTunnel;
in
{
  options.nixnas.apps.cloudflareTunnel = {
    enable = lib.mkEnableOption "Cloudflare Tunnel ingress for NAS hostnames";

    credentialsFile = lib.mkOption {
      type = lib.types.str;
      default =
        config.services.onepassword-secrets.secretPaths.cloudflareTunnelToken
          or "/run/nixnas/cloudflared-credentials.json";
      description = "Tunnel token file (runtime file; from 1Password/opnix).";
    };

    ingress = lib.mkOption {
      type = lib.types.attrsOf lib.types.str;
      default = { };
      description = "hostname -> origin service URL, e.g. \"bao.goyangi.io\" = \"http://127.0.0.1:8200\".";
    };

    defaultService = lib.mkOption {
      type = lib.types.str;
      default = "http_status:404";
    };
  };

  config = lib.mkIf cfg.enable {
    services.cloudflared = {
      enable = true;
      tunnels.nixnas = {
        credentialsFile = cfg.credentialsFile;
        ingress = cfg.ingress;
        default = cfg.defaultService;
        protocol = "auto";
      };
    };

    # Use the tunnel token from opnix. The NixOS module loads the file as
    # systemd credentials.json; TUNNEL_TOKEN_FILE makes cloudflared consume the
    # token directly instead of expecting a JSON credentials document.
    systemd.services.cloudflared-tunnel-nixnas.environment.TUNNEL_TOKEN_FILE =
      "/run/credentials/cloudflared-tunnel-nixnas.service/credentials.json";
  };
}
