# nixnas.apps — the application plane: native NixOS modules where nixpkgs has
# them, pinned OCI container units where it does not (zot).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.apps;
in
{
  options.nixnas.apps = {
    tailscale.enable = lib.mkEnableOption "Tailscale (native NixOS service)";
    fluentBit.enable = lib.mkEnableOption "Fluent Bit (native NixOS service, journald input)";
    exporters.enable = lib.mkEnableOption "node_exporter + smartctl_exporter (native NixOS services)";
    zot.enable = lib.mkEnableOption "Zot OCI registry (pinned OCI container unit)";
  };

  config = {
    # ---- Tailscale -------------------------------------------------------
    services.tailscale = lib.mkIf cfg.tailscale.enable {
      enable = true;
      extraUpFlags = [ "--accept-routes" ];
    };

    # ---- Fluent Bit ------------------------------------------------------
    services.fluent-bit = lib.mkIf cfg.fluentBit.enable {
      enable = true;
      settings = {
        service = {
          flush = 5;
          log_level = "info";
        };
        pipeline = {
          inputs = [
            {
              name = "systemd";
              tag = "nixnas.systemd";
              systemd_filter = "_SYSTEMD_UNIT=*";
            }
          ];
          filters = [
            {
              name = "modify";
              match = "nixnas.systemd";
              add = [
                "host nixnas"
                "source systemd"
              ];
            }
          ];
          outputs = [
            {
              name = "forward";
              match = "nixnas.systemd";
              host = "fluent-bit.goyangi.io";
              port = 24224;
            }
          ];
        };
      };
    };

    # ---- Prometheus exporters -------------------------------------------
    services.prometheus.exporters.node = lib.mkIf cfg.exporters.enable { enable = true; };
    services.prometheus.exporters.smartctl = lib.mkIf cfg.exporters.enable { enable = true; };
    # ---- Zot -------------------------------------------------------------
    environment.etc."nixnas/zot.json".text = lib.mkIf cfg.zot.enable (
      builtins.toJSON {
        distSpecVersion = "1.1";
        storage.rootDirectory = "/var/lib/registry";
        # Zot garbage collection: prune unreferenced blobs (every 24h, 1h grace).
        storage.gc = true;
        storage.gcDelay = "1h";
        storage.gcInterval = "24h";
        http = {
          address = "0.0.0.0";
          port = "5000";
        };
        log.level = "info";
        extensions.metrics.enable = true;
      }
    );

    virtualisation.oci-containers.backend = "podman";

    virtualisation.oci-containers.containers.zot = lib.mkIf cfg.zot.enable {
      image = "ghcr.io/project-zot/zot-linux-amd64:v2.1.24";
      ports = [ "5000:5000" ];
      volumes = [
        "/var/lib/zot:/var/lib/registry"
        "/etc/nixnas/zot.json:/etc/zot/config.json:ro"
      ];
      extraOptions = [ "--user=1000:1000" ];
    };

    systemd.tmpfiles.rules = lib.mkIf cfg.zot.enable [ "d /var/lib/zot 0755 1000 1000 -" ];

    systemd.services.podman-zot = lib.mkIf cfg.zot.enable {
      requires = [ "nixnas-datasets.service" ];
      after = [ "nixnas-datasets.service" ];
    };

    # StatsD -> Prometheus bridge (native prometheus-statsd-exporter):
    # versitygw and Envoy (both loopback 127.0.0.1:9125) push StatsD here;
    # the cluster scrapes :9102/metrics.
    services.prometheus.exporters.statsd = lib.mkIf cfg.exporters.enable {
      enable = true;
      extraFlags = [
        "--statsd.listen-udp=127.0.0.1:9125"
        "--statsd.listen-tcp=127.0.0.1:9125"
      ];
    };

    networking.firewall.allowedTCPPorts =
      lib.optionals cfg.exporters.enable [
        9100
        9633
        9102
      ]
      ++ lib.optional cfg.zot.enable 5000;
  };
}
