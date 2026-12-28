# nixnas.versitygw — VersityGW S3 gateway as a native NixOS systemd service
# (pkgs.versitygw, v1.12.0 in nixpkgs 26.11 matches the pinned container image).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.versitygw;
in
{
  options.nixnas.versitygw = {
    enable = lib.mkEnableOption "VersityGW S3 gateway";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.versitygw;
      description = "VersityGW binary (nixpkgs package; pin nixpkgs to pin the version).";
    };

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/world/versitygw/data";
    };
    iamDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/world/versitygw/iam";
    };
    versioningDir = lib.mkOption {
      type = lib.types.str;
      default = "/mnt/world/versitygw/versioning";
    };

    uid = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1000;
    };
    gid = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1000;
    };

    envFile = lib.mkOption {
      type = lib.types.str;
      default = "/run/nixnas/versitygw.env";
      description = "Runtime env file with ROOT_ACCESS_KEY / ROOT_SECRET_KEY.";
    };

    buckets = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Declared VersityGW bucket directories under dataDir.";
    };

    webuiS3Url = lib.mkOption {
      type = lib.types.str;
      default = "http://nas.internal:9000";
    };
    webuiAdminUrl = lib.mkOption {
      type = lib.types.str;
      default = "http://nas.internal:9001";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = lib.all (
          name: name != "" && !lib.hasPrefix "." name && !lib.hasInfix "/" name
        ) cfg.buckets;
        message = "nixnas.versitygw.buckets entries must be single, non-hidden directory names.";
      }
      {
        assertion = cfg.buckets == lib.unique cfg.buckets;
        message = "nixnas.versitygw.buckets must not contain duplicates.";
      }
    ];

    # The gateway runs as the data owner (andrew:homelab = 1000:1000) so the
    # existing POSIX layout under world/versitygw needs no ownership changes.

    systemd.services.versitygw = {
      description = "VersityGW S3 gateway";
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      requires = [ "nixnas-datasets.service" ];
      after = [
        "nixnas-datasets.service"
        "network-online.target"
      ];
      environment = {
        VGW_METRICS_STATSD_SERVERS = "127.0.0.1:9125";
        VGW_WEBUI_GATEWAYS = cfg.webuiS3Url;
        VGW_WEBUI_ADMIN_GATEWAYS = cfg.webuiAdminUrl;
        TZ = "Australia/Sydney";
      };
      serviceConfig = {
        Type = "simple";
        User = "andrew";
        Group = "homelab";
        EnvironmentFile = cfg.envFile;
        ExecStart = lib.escapeShellArgs [
          (lib.getExe cfg.package)
          "--port"
          ":9000"
          "--admin-port"
          ":9001"
          "--iam-dir"
          cfg.iamDir
          "--webui"
          ":9002"
          "--webui-gateways"
          cfg.webuiS3Url
          "--webui-admin-gateways"
          cfg.webuiAdminUrl
          "posix"
          "--versioning-dir"
          cfg.versioningDir
          cfg.dataDir
        ];
        Restart = "on-failure";
        NoNewPrivileges = true;
        PrivateTmp = true;
      };
    };

    systemd.tmpfiles.rules = map (
      b: "d ${cfg.dataDir}/${b} 0755 ${toString cfg.uid} ${toString cfg.gid} -"
    ) cfg.buckets;

    networking.firewall.allowedTCPPorts = [
      9000
      9001
      9002
    ];
  };
}
