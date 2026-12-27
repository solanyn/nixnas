# nixnas.oci — declarative generic OCI containers (podman).
# Use only for images that are not covered by a native module; pin by digest:
#   nixnas.oci.containers.foo = {
#     image = "ghcr.io/org/app:v1.2.3@sha256:...";
#     ports = [ "8080:8080" ];
#     volumes = [ "/mnt/world/foo:/data" ];
#     environment = { TZ = "Australia/Sydney"; };
#     envFile = "/run/nixnas/foo.env";   # runtime secrets, never the store
#     user = "1000:1000";
#   };
{ config, lib, pkgs, ... }:

let
  cfg = config.nixnas.oci;

  mkContainer = name: c:
    {
      image = c.image;
      ports = c.ports;
      volumes = c.volumes;
      environment = c.environment;
      cmd = c.cmd;
      labels = c.labels;
      autoStart = c.autoStart;
      extraOptions =
        lib.optional (c.envFile != null) "--env-file=${c.envFile}"
        ++ lib.optional (c.user != null) "--user=${c.user}"
        ++ c.extraOptions;
    };
in
{
  options.nixnas.oci.containers = lib.mkOption {
    default = { };
    description = "Generic OCI containers (podman) declared in the flake, one systemd unit each.";
    type = lib.types.attrsOf (
      lib.types.submodule {
        options = {
          image = lib.mkOption {
            type = lib.types.str;
            description = "Pinned image reference (use a digest).";
          };
          ports = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
          };
          volumes = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
          };
          environment = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
            description = "Non-secret env vars only.";
          };
          envFile = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = "Runtime env file (e.g. /run/nixnas/<name>.env) passed via --env-file.";
          };
          user = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
          };
          cmd = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
          };
          labels = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
          };
          autoStart = lib.mkOption {
            type = lib.types.bool;
            default = true;
          };
          extraOptions = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
          };
        };
      }
    );
  };

  config = lib.mkIf (cfg.containers != { }) {
    virtualisation.oci-containers.backend = "podman";
    virtualisation.oci-containers.containers = lib.mapAttrs mkContainer cfg.containers;

    # Containers with /mnt/world volumes must wait for the dataset manifest.
    systemd.services = lib.mkIf (cfg.containers != { }) (
      lib.listToAttrs (
        lib.mapAttrsToList (name: _: {
          name = "podman-${name}";
          value = {
            requires = [ "nixnas-datasets.service" ];
            after = [ "nixnas-datasets.service" ];
          };
        }) cfg.containers
      )
    );
  };
}
