# nixnas.backup — rclone mirror jobs (replaces TrueNAS Cloud Sync + R2 tasks).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.backup;

  mkService =
    name: job:
    let
      args = [
        "${pkgs.rclone}/bin/rclone"
        "sync"
        job.source
        "${job.remote}:${job.bucket}"
        "--config"
        cfg.rcloneConfig
        "--transfers"
        (toString job.transfers)
        "--checkers"
        (toString job.checkers)
      ]
      ++ lib.concatMap (e: [
        "--exclude"
        e
      ]) job.excludes
      ++ job.extraArgs;
    in
    {
      description = "nixnas rclone sync ${name}";
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "nixnas-datasets.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.escapeShellArgs args;
      };
    };

  mkTimer = job: {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = job.onCalendar;
      Persistent = true;
    };
  };
in
{
  options.nixnas.backup = {
    rcloneConfig = lib.mkOption {
      type = lib.types.str;
      default = "/run/nixnas/rclone.conf";
      description = "rclone config file with the remote credentials (runtime file, never in the store).";
    };

    jobs = lib.mkOption {
      default = { };
      description = "rclone sync jobs keyed by job name. Mirrors are deletion-propagating: use `rclone copy` for restores.";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            source = lib.mkOption { type = lib.types.str; };
            remote = lib.mkOption { type = lib.types.str; };
            bucket = lib.mkOption { type = lib.types.str; };
            onCalendar = lib.mkOption {
              type = lib.types.str;
              default = "*-*-* 04:30:00";
            };
            transfers = lib.mkOption {
              type = lib.types.ints.positive;
              default = 4;
            };
            checkers = lib.mkOption {
              type = lib.types.ints.positive;
              default = 4;
            };
            excludes = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
            extraArgs = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
          };
        }
      );
    };
  };

  config = {
    systemd.services = lib.mkIf (cfg.jobs != { }) (
      lib.mapAttrs' (name: job: lib.nameValuePair "nixnas-backup-${name}" (mkService name job)) cfg.jobs
    );
    systemd.timers = lib.mkIf (cfg.jobs != { }) (
      lib.mapAttrs' (name: job: lib.nameValuePair "nixnas-backup-${name}" (mkTimer job)) cfg.jobs
    );
  };
}
