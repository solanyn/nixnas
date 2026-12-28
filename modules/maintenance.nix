# nixnas.maintenance — the scheduled jobs the TrueNAS UI ran for us:
# ZFS scrub, SMART self-tests, and the health guard rail for the pool.
{
  config,
  lib,
  pkgs,
  ...
}:

{
  services.zfs.autoScrub = {
    enable = true;
    interval = "Sun *-*-* 00:00:00";
    randomizedDelaySec = "0";
    pools = [ config.nixnas.pool ];
  };

  services.smartd = {
    enable = true;
    # -a all attributes, -o offline tests, -S save attributes,
    # -s short test Sundays 03:00, long test Mondays 03:00.
    defaults.monitored = "-a -o on -S on -s (S/../../7/03|L/../../1/03)";
    notifications.wall.enable = true;
  };
}
