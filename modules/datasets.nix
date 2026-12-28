# nixnas.datasets — declarative ZFS dataset manifest.
#
# - `create = true`  : create the dataset if absent, with the declared
#                      properties. If it already exists, assert its properties
#                      and fail closed on mismatch (never silently change it).
# - `create = false` : dataset MUST exist; listed properties are asserted and
#                      the unit fails closed on a mismatch (never "fixes" an
#                      existing dataset's ACL type, recordsize, etc.).
#
# Datasets are never destroyed or renamed by this module. Every parent must be
# declared too, so `zfs create -p` cannot create an unmanaged intermediate.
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
    if spec.create then "reconcile create ${args}" else "reconcile require ${args}";
  names = lib.attrNames cfg;

  inPool = name: name == pool || lib.hasPrefix "${pool}/" name;
  validComponents =
    name: lib.all (part: part != "" && part != "." && part != "..") (lib.splitString "/" name);
  parentDeclared = name: name == pool || builtins.hasAttr (lib.dirOf name) cfg;
  rootDeclared = builtins.hasAttr pool cfg && !(builtins.getAttr pool cfg).create;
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
        (e.g. "world/media"). Existing datasets are asserted and never modified;
        every parent dataset must be listed too. Set `create = true` only for
        datasets nixnas is allowed to create when absent.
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
    assertions = [
      {
        assertion = lib.all inPool names;
        message = "nixnas.datasets keys must be the pool root or datasets below it.";
      }
      {
        assertion = lib.all validComponents names;
        message = "nixnas.datasets keys must not contain empty, '.' or '..' path components.";
      }
      {
        assertion = lib.all parentDeclared names;
        message = "nixnas.datasets must declare every parent dataset explicitly.";
      }
      {
        assertion = rootDeclared;
        message = "nixnas.datasets must declare the pool root with create = false.";
      }
    ];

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

        assert_props() {
          ds="$1"; shift
          for kv in "$@"; do
            key="''${kv%%=*}"
            want="''${kv#*=}"
            got="$(zfs get -H -o value "$key" "$ds")"
            if [ "$got" != "$want" ]; then
              echo "nixnas-datasets: $ds property $key is '$got', manifest expects '$want'" >&2
              exit 1
            fi
          done
        }

        reconcile() {
          mode="$1"; shift
          ds="$1"; shift
          if zfs list -H -t filesystem -o name "$ds" >/dev/null 2>&1; then
            # Existing datasets are never modified: drift fails closed.
            assert_props "$ds" "$@"
          elif [ "$mode" = "create" ]; then
            create_args=()
            for kv in "$@"; do
              create_args+=(-o "$kv")
            done
            zfs create -p "''${create_args[@]}" "$ds"
            echo "nixnas-datasets: created $ds"
          else
            echo "nixnas-datasets: dataset $ds is missing and create=false" >&2
            exit 1
          fi
        }

        ${lib.concatStringsSep "\n" (lib.mapAttrsToList datasetCall cfg)}
      '';
    };
  };
}
