# nixnas.versitygw — VersityGW S3 gateway as a pinned OCI container unit
# plus the bucket directory manifest (no Compose, no docker socket controller).
{ config, lib, pkgs, ... }:

let
  cfg = config.nixnas.versitygw;
in
{
  options.nixnas.versitygw = {
    enable = lib.mkEnableOption "VersityGW S3 gateway";

    image = lib.mkOption {
      type = lib.types.str;
      default = "ghcr.io/versity/versitygw:v1.12.0@sha256:6c597c8e9f7aa4ea25ebc1c414349949d1b385a08eac84705e1ec2a876bb8158";
      description = "Pinned image reference. Update deliberately: the POSIX layout is a data-compatibility boundary.";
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
      description = "Bucket directories to ensure under dataDir. Add new buckets here (or with `nixnas-ctl bucket add`).";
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
    virtualisation.oci-containers.backend = "podman";

    virtualisation.oci-containers.containers.versitygw = {
      image = cfg.image;
      ports = [
        "9000:9000"
        "9001:9001"
        "9002:9002"
      ];
      volumes = [
        "${cfg.dataDir}:/mnt/data"
        "${cfg.iamDir}:/mnt/iam"
        "${cfg.versioningDir}:/mnt/versioning"
      ];
      environment = {
        VGW_PORT = ":9000";
        VGW_IAM_DIR = "/mnt/iam";
        VGW_VERSIONING_DIR = "/mnt/versioning";
        VGW_BACKEND = "posix";
        VGW_BACKEND_ARGS = "/mnt/data";
        VGW_ADMIN_PORT = ":9001";
        VGW_WEBUI_PORT = ":9002";
        VGW_WEBUI_GATEWAYS = cfg.webuiS3Url;
        VGW_WEBUI_ADMIN_GATEWAYS = cfg.webuiAdminUrl;
        # StatsD metrics -> statsd_exporter container (same podman network).
        VGW_METRICS_STATSD_SERVERS = "statsd-exporter:9125";
        TZ = "Australia/Sydney";
      };
      # Secrets are supplied from a root-owned runtime file, not the Nix store.
      extraOptions = [
        "--env-file=${cfg.envFile}"
        "--user=${toString cfg.uid}:${toString cfg.gid}"
      ];
    };

    systemd.services.podman-versitygw = {
      requires = [ "nixnas-datasets.service" ];
      after = [ "nixnas-datasets.service" ];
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
