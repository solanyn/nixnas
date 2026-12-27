# nixnas.datasets — declarative ZFS dataset manifest.
#
# - `create = true`  : create the dataset (and missing parents) if absent, then
#                      set properties.
# - `create = false` : dataset MUST exist; listed properties are asserted and
#                      the unit fails closed on a mismatch (never "fixes" an
#                      existing dataset's ACL type, recordsize, etc.).
#
# Datasets are never destroyed, renamed or re-mounted by this module.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.datasets;
  pool = config.nixnas.pool;

  quote = lib.escapeShellArg;

  datasetCall =
    name: spec:
    let
      props = lib.mapAttrsToList (k: v: "${k}=${v}") spec.properties;
      args = lib.concatMapStringsSep " " quote ([ name ] ++ props);
    in
    if spec.create then "apply create ${args}" else "apply require ${args}";
in
{
  options.nixnas = {
    pool = lib.mkOption {
      type = lib.types.str;
      default = "world";
      description = "ZFS pool holding all nixnas data. Must already exist and be imported.";
    };

    datasets = lib.mkOption {
      default = { };
      description = ''
        Declarative manifest of ZFS datasets. Keys are full dataset names
        (e.g. "world/media"). Existing datasets are asserted, never modified
        beyond the properties listed here; set `create = true` only for
        datasets nixnas is allowed to create.
      '';
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            create = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            properties = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = { };
              description = "ZFS properties as string values (e.g. compression = \"lz4\").";
            };
          };
        }
      );
    };
  };

  config = lib.mkIf (cfg != { }) {
    systemd.services.nixnas-datasets = {
      description = "Reconcile declarative ZFS dataset manifest (nixnas)";
      wantedBy = [ "multi-user.target" ];
      after = [
        "zfs-import.target"
        "zfs-mount.service"
      ];
      before = [
        "nfs-server.service"
        "samba-smbd.service"
        "versitygw.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      path = [
        pkgs.zfs
        pkgs.coreutils
        pkgs.gnugrep
      ];
      script = ''
        set -euo pipefail

        pool=${quote pool}
        if ! zpool list -H -o name "$pool" >/dev/null 2>&1; then
          echo "nixnas-datasets: pool $pool is not imported, refusing to continue" >&2
          exit 1
        fi
        health="$(zpool list -H -o health "$pool")"
        if [ "$health" != "ONLINE" ]; then
          echo "nixnas-datasets: pool $pool health is $health, refusing to continue" >&2
          exit 1
        fi

        apply() {
          mode="$1"; shift
          ds="$1"; shift
          if zfs list -H -o name "$ds" >/dev/null 2>&1; then
            if [ "$mode" = "create" ]; then
              : # already exists: ensure properties below
            fi
          elif [ "$mode" = "create" ]; then
            zfs create -p "$ds"
          else
            echo "nixnas-datasets: dataset $ds is missing and create=false" >&2
            exit 1
          fi

          if [ "$mode" = "require" ]; then
            for kv in "$@"; do
              key="''${kv%%=*}"
              want="''${kv#*=}"
              got="$(zfs get -H -o value "$key" "$ds")"
              if [ "$got" != "$want" ]; then
                echo "nixnas-datasets: $ds property $key is '$got', manifest expects '$want'" >&2
                exit 1
              fi
            done
          else
            for kv in "$@"; do
              key="''${kv%%=*}"
              want="''${kv#*=}"
              zfs set "$key=$want" "$ds"
            done
          fi
        }

        ${lib.concatStringsSep "\n" (lib.mapAttrsToList datasetCall cfg)}
      '';
    };
  };
}
