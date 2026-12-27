# nixnas.alerts — Pushover alerts (external; does not depend on the cluster).
# - systemd OnFailure hooks for the critical units
# - periodic health check (zpool, failed units, SMART)
{ config, lib, pkgs, ... }:

let
  cfg = config.nixnas.alerts;

  alertBin = pkgs.writeShellApplication {
    name = "nixnas-alert";
    runtimeInputs = [
      pkgs.curl
      pkgs.coreutils
    ];
    text = "exec sh ${pkgs.writeText "nixnas_alert.sh" (builtins.readFile ../scripts/nixnas_alert.sh)} \"$@\"";
  };

  healthBin = pkgs.writeShellApplication {
    name = "nixnas-health";
    runtimeInputs = [
      alertBin
      pkgs.zfs
      pkgs.smartmontools
      pkgs.systemd
      pkgs.coreutils
      pkgs.gnugrep
      pkgs.gawk
    ];
    text = "exec sh ${pkgs.writeText "nixnas_health.sh" (builtins.readFile ../scripts/nixnas_health.sh)}";
  };

  alertService = name: msg: {
    description = "Pushover alert for ${name}";
    path = [ alertBin ];
    script = "nixnas-alert ${lib.escapeShellArg msg} nixnas";
    serviceConfig = {
      Type = "oneshot";
      UMask = "0077";
    };
  };
in
{
  options.nixnas.alerts = {
    enable = lib.mkEnableOption "Pushover alerting for nixnas";

    watchUnits = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "nixnas-datasets"
        "nixnas-snapshots"
        "nixnas-openbao-backup"
        "openbao"
        "envoy"
        "nfs-server"
        "samba-smbd"
        "podman-versitygw"
        "podman-zot"
      ];
      description = "Units whose failure triggers a Pushover alert.";
    };

    healthOnCalendar = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* 08:00:00";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [ alertBin ];

    # Per-unit failure hooks + health check (one services attrset = no duplicate key).
    systemd.services = lib.listToAttrs (
      lib.concatMap (
        name: [
          {
            name = "nixnas-alert-${name}";
            value = alertService name "Unit failed: ${name}";
          }
          {
            name = name;
            value.unitConfig.OnFailure = [ "nixnas-alert-${name}.service" ];
          }
        ]
      ) cfg.watchUnits
      ++ [
        {
          name = "nixnas-health";
          value = {
            description = "nixnas health check -> Pushover on problems";
            path = [ healthBin ];
            script = "nixnas-health";
            serviceConfig.Type = "oneshot";
            environment.NIXNAS_POOL = config.nixnas.pool;
          };
        }
      ]
    );

    systemd.timers.nixnas-health = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.healthOnCalendar;
        Persistent = true;
      };
    };
  };
}
