# nixnas.gc — keep only the last N NixOS generations + collect everything else.
# No timestamps, no "30 days": after each switch/rebuild schedule we prune the
# system profile to N generations and garbage-collect unreachable store paths,
# so old nixpkgs closures (from different nixos-* states) don't pile up.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.gc;
in
{
  options.nixnas.gc = {
    enable = lib.mkEnableOption "keep only the last N generations and GC the Nix store";
    keepGenerations = lib.mkOption {
      type = lib.types.ints.positive;
      default = 5;
      description = "Number of NixOS system generations to keep for rollback.";
    };
    onCalendar = lib.mkOption {
      type = lib.types.str;
      default = "weekly";
    };
  };

  config = lib.mkIf cfg.enable {
    # Do not keep .drv files / build-time-only deps around.
    nix.settings.keep-derivations = false;
    nix.settings.keep-outputs = false;

    systemd.services.nixnas-gc = {
      description = "Prune NixOS generations to +${toString cfg.keepGenerations} and collect garbage";
      after = [ "nix-daemon.service" ];
      path = [ pkgs.nix ];
      script = ''
        set -euo pipefail
        nix-env --profile /nix/var/nix/profiles/system --delete-generations +${toString cfg.keepGenerations}
        nix-collect-garbage
      '';
      serviceConfig = {
        Type = "oneshot";
        Nice = 19;
      };
    };

    systemd.timers.nixnas-gc = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onCalendar;
        Persistent = true;
      };
    };
  };
}
