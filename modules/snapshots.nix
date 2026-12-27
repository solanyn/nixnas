# nixnas.snapshots — periodic ZFS snapshots with count-based retention.
#
# Snapshots are named `nixnas_<freq>_<stamp>` per dataset:
#   h = hourly  (<YYYYMMDD>T<HH>)
#   d = daily   (<YYYYMMDD>)
#   w = weekly  (<ISO year>W<ISO week>, taken Sunday 00:00)
#   m = monthly (<YYYYMM>, taken on the 1st at 00:00)
#
# A count of 0 disables that frequency for the dataset.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.snapshots;

  script = pkgs.writeTextFile {
    name = "nixnas-snapshots.py";
    text = builtins.readFile ../scripts/snapshots.py;
  };

  manifest = pkgs.writeText "nixnas-snapshots.json" (builtins.toJSON cfg.datasets);
in
{
  options.nixnas.snapshots = {
    enable = lib.mkEnableOption "periodic ZFS snapshots with retention";

    onCalendar = lib.mkOption {
      type = lib.types.str;
      default = "hourly";
      description = "systemd calendar for the snapshot timer (hourly is assumed).";
    };

    datasets = lib.mkOption {
      default = { };
      description = "Map of full dataset name to retention counts.";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            hourly = lib.mkOption {
              type = lib.types.ints.unsigned;
              default = 0;
            };
            daily = lib.mkOption {
              type = lib.types.ints.unsigned;
              default = 0;
            };
            weekly = lib.mkOption {
              type = lib.types.ints.unsigned;
              default = 0;
            };
            monthly = lib.mkOption {
              type = lib.types.ints.unsigned;
              default = 0;
            };
          };
        }
      );
    };
  };

  config = lib.mkIf (cfg.enable && cfg.datasets != { }) {
    systemd.services.nixnas-snapshots = {
      description = "Take and prune nixnas ZFS snapshots";
      after = [ "zfs-import.target" ];
      path = [ pkgs.zfs ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.python3}/bin/python3 ${script} --config ${manifest}";
      };
    };

    systemd.timers.nixnas-snapshots = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onCalendar;
        Persistent = true;
      };
    };
  };
}
