# nixnas.openbao — OpenBao (native NixOS service) on the appliance.
#
# Backups: a timer takes a Raft snapshot, seals it with age and drops it in
# BACKUP_DIR on the root disk. A normal nixnas.backup job (rclone sync) then
# ships that directory offsite. No Doco-CD, no container, no tailnet IPs.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.openbao;

  backupScript = pkgs.writeTextFile {
    name = "nixnas-openbao-backup.sh";
    text = builtins.readFile ../scripts/openbao_backup.sh;
  };
in
{
  options.nixnas.openbao = {
    enable = lib.mkEnableOption "OpenBao on nixnas";

    listenAddress = lib.mkOption {
      type = lib.types.str;
      default = "192.168.42.9:8200";
      description = "Local (LAN) listen address. Config uses local IPs only.";
    };

    apiAddr = lib.mkOption {
      type = lib.types.str;
      default = "https://bao.goyangi.io";
    };

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/openbao/data";
    };

    backupDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/nixnas/openbao-backups";
    };

    envFile = lib.mkOption {
      type = lib.types.str;
      default = "/run/nixnas/openbao.env";
      description = "Runtime env file holding OPENBAO_STATIC_SEAL_KEY.";
    };

    backup = {
      enable = lib.mkEnableOption "scheduled age-encrypted Raft snapshot into backupDir";
      onCalendar = lib.mkOption {
        type = lib.types.str;
        default = "*-*-* 03:17:00";
      };
      retain = lib.mkOption {
        type = lib.types.ints.positive;
        default = 14;
      };
      roleId = lib.mkOption {
        type = lib.types.str;
        default = "4d593c28-c944-28a3-9d67-7042a8658198";
        description = "AppRole role_id allowed to take Raft snapshots.";
      };
      secretIdFile = lib.mkOption {
        type = lib.types.str;
        default = "/run/nixnas/openbao-backup.secret-id";
      };
      ageRecipient = lib.mkOption {
        type = lib.types.str;
        default = "age1yq7xwc03yg7gp2ew9k3jehrz6ctlmuwsffypwvskvl27e26frqmqa5d7de";
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # static service account (uid allocated by NixOS; chown data at cutover)
    users.groups.openbao = { };
    users.users.openbao = {
      isSystemUser = true;
      group = "openbao";
    };

    services.openbao = {
      enable = true;
      settings = {
        ui = true;
        cluster_name = "goyangi-nas-openbao";
        api_addr = cfg.apiAddr;
        cluster_addr = "http://127.0.0.1:8201";
        disable_mlock = true;

        storage.raft.path = cfg.dataDir;
        storage.raft.node_id = "nas-openbao-1";

        listener.nas = {
          type = "tcp";
          address = cfg.listenAddress;
          cluster_address = "127.0.0.1:8201";
          tls_disable = true;
          x_forwarded_for_authorized_addrs = "127.0.0.1/32,192.168.42.0/24,10.42.0.0/16,10.43.0.0/16,172.16.7.0/24";
        };

        seal.static = {
          current_key_id = "goyangi-v1";
          current_key = "env://OPENBAO_STATIC_SEAL_KEY";
        };
      };
    };

    systemd.services.nixnas-openbao-import = {
      description = "Seed OpenBao Raft data from the legacy TrueNAS path";
      wantedBy = [ "multi-user.target" ];
      before = [ "openbao.service" ];
      requires = [ "nixnas-datasets.service" ];
      path = [ pkgs.coreutils ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -eu
        old=/mnt/world/doco-cd/openbao/data
        if [ ! -e "${cfg.dataDir}/raft/raft.db" ] && [ -f "$old/raft/raft.db" ]; then
          install -d -m 0700 -o openbao -g openbao "${cfg.dataDir}"
          cp -a "$old/." "${cfg.dataDir}/"
          chown -R openbao:openbao "${cfg.dataDir}"
          echo "Imported OpenBao Raft data from $old"
        fi
      '';
    };

    systemd.services.openbao = {
      after = [
        "nixnas-datasets.service"
        "nixnas-openbao-import.service"
      ];
      requires = [
        "nixnas-datasets.service"
        "nixnas-openbao-import.service"
      ];
      serviceConfig = {
        DynamicUser = lib.mkForce false;
        EnvironmentFile = cfg.envFile;
        ReadWritePaths = [ (builtins.dirOf cfg.dataDir) ];
      };
    };

    systemd.tmpfiles.rules = [
      "d ${builtins.dirOf cfg.dataDir} 0700 openbao openbao -"
      "d ${cfg.dataDir} 0700 openbao openbao -"
    ];

    networking.firewall.allowedTCPPorts = [ 8200 ];

    # --- backup: snapshot -> age -> dataset (cloud sync handled by nixnas.backup)
    systemd.services.nixnas-openbao-backup = lib.mkIf cfg.backup.enable {
      description = "OpenBao Raft snapshot -> age -> ${cfg.backupDir}";
      after = [ "openbao.service" ];
      requires = [ "openbao.service" ];
      path = [
        pkgs.openbao
        pkgs.age
        pkgs.jq
        pkgs.coreutils
        pkgs.findutils
        pkgs.gnugrep
      ];
      environment = {
        BAO_ADDR = "http://${cfg.listenAddress}";
        BAO_ROLE_ID = cfg.backup.roleId;
        BAO_SECRET_ID_FILE = cfg.backup.secretIdFile;
        AGE_RECIPIENT = cfg.backup.ageRecipient;
        BACKUP_DIR = cfg.backupDir;
        RETAIN = toString cfg.backup.retain;
      };
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.bash}/bin/bash ${backupScript}";
      };
    };

    systemd.timers.nixnas-openbao-backup = lib.mkIf cfg.backup.enable {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.backup.onCalendar;
        Persistent = true;
      };
    };
  };
}
