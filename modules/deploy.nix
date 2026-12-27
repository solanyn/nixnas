# nixnas.deploy — pull-based auto-deploy: poll the flake repo, and when
# origin/<branch> moves, run `nixos-rebuild switch --flake .#<attr>`.
# Pull only: no inbound webhook, no listener, works behind NAT.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.deploy;

  deployScript = pkgs.writeShellApplication {
    name = "nixnas-deploy";
    runtimeInputs = [
      pkgs.git
      pkgs.coreutils
      pkgs.gnugrep
    ];
    text = ''
      set -euo pipefail
      repo=${lib.escapeShellArg cfg.repoDir}
      branch=${lib.escapeShellArg cfg.branch}
      revfile=/var/lib/nixnas/deployed-rev

      if [ ! -d "$repo/.git" ]; then
        mkdir -p "$(dirname "$repo")" /var/lib/nixnas
        git clone --quiet ${lib.escapeShellArg cfg.repoUrl} "$repo"
      fi

      cd "$repo"
      git fetch --quiet origin "$branch"
      remote=$(git rev-parse "origin/$branch")
      deployed=$(cat "$revfile" 2>/dev/null || echo none)

      if [ "$remote" = "$deployed" ]; then
        echo "up to date at $remote"
        exit 0
      fi

      echo "deploying $remote (was $deployed)"
      git checkout --quiet -f "$branch" 2>/dev/null || git checkout --quiet -b "$branch" "origin/$branch"
      git reset --quiet --hard "origin/$branch"

      ${config.system.build.nixos-rebuild}/bin/nixos-rebuild switch --flake ".#${cfg.flakeAttr}"

      echo "$remote" > "$revfile"
      echo "deployed $remote"
    '';
  };
in
{
  options.nixnas.deploy = {
    enable = lib.mkEnableOption "pull-based auto-deploy (poll flake repo, nixos-rebuild switch)";

    repoUrl = lib.mkOption {
      type = lib.types.str;
      default = "https://github.com/solanyn/nixnas.git";
    };
    branch = lib.mkOption {
      type = lib.types.str;
      default = "main";
    };
    flakeAttr = lib.mkOption {
      type = lib.types.str;
      default = "nas";
    };
    repoDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/nixnas/repo";
    };
    onCalendar = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* *:0/5:00";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.nixnas-deploy = {
      description = "nixnas auto-deploy: git fetch + nixos-rebuild switch on new commits";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [ "network-online.target" ];
      path = [ pkgs.git ];
      script = "exec ${deployScript}/bin/nixnas-deploy";
      serviceConfig = {
        Type = "oneshot";
        Nice = 10;
      };
    };

    systemd.timers.nixnas-deploy = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.onCalendar;
        Persistent = true;
      };
    };
  };
}
