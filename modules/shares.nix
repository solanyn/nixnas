# nixnas.shares — declarative NFS exports and Samba shares (the TrueNAS
# "sharing" screens, as data).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixnas.shares;
  sp = config.services.onepassword-secrets.secretPaths;
  smbUsers = lib.unique (lib.concatLists (lib.mapAttrsToList (_: sh: sh.users) cfg.smb));
  smbSecret =
    user:
    "smb"
    + lib.toUpper (builtins.substring 0 1 user)
    + builtins.substring 1 (builtins.stringLength user) user;
  timeMachineShares = lib.attrNames (lib.filterAttrs (_: sh: sh.timeMachine) cfg.smb);

  smbShare =
    name: sh:
    {
      path = sh.path;
      comment = sh.comment;
      browseable = lib.boolToString sh.browseable;
      "read only" = lib.boolToString sh.readOnly;
      "create mask" = "0664";
      "directory mask" = "2775";
      # shadow_copy_zfs is not shipped by nixpkgs samba 4.25 (it has
      # shadow_copy2 only); an unknown vfs module fails every tree connect.
      "vfs objects" = "fruit streams_xattr";
      "smbd max xattr size" = "2097152";
      "fruit:resource" = "stream";
      "fruit:metadata" = "stream";
    }
    // lib.optionalAttrs (sh.users != [ ]) { "valid users" = lib.concatStringsSep " " sh.users; }
    // lib.optionalAttrs sh.timeMachine {
      "fruit:time machine" = "yes";
      "fruit:model" = "MacSamba";
    }
    // lib.optionalAttrs (sh.timeMachineMaxSize != null && sh.timeMachine) {
      "fruit:time machine max size" = sh.timeMachineMaxSize;
      "fruit:posix_rename" = "yes";
      "fruit:zero_file_id" = "yes";
      "fruit:encoding" = "native";
      "streams_xattr:prefix" = "user.";
      "streams_xattr:store_stream_type" = "no";
    }
    // sh.extra;

  sambaGlobal = {
    workgroup = "WORKGROUP";
    "server string" = "nixnas";
    security = "user";
    "passdb backend" = "tdbsam";
    "load printers" = "no";
    printing = "bsd";
    "log file" = "/var/log/samba/log.%m";
    "max log size" = "1000";
    "logging" = "file";
    "map to guest" = "Never";
    "ea support" = "yes";
    "store dos attributes" = "yes";
    "map archive" = "no";
    "map hidden" = "no";
    "map system" = "no";
    "unix charset" = "UTF-8";
    "server min protocol" = "SMB2_10";
    "fruit:model" = "MacSamba";
  };
in
{
  options.nixnas.shares = {
    nfs = lib.mkOption {
      default = { };
      description = ''
        NFS exports in `services.nfs.server.exports` shape:
        `{ "/mnt/world/media" = { "192.168.42.10" = [ "rw" "no_subtree_check" ]; }; }`.
        NFSv4-only server; no rpcbind/mountd exposure is needed for v4 clients.
      '';
      type = lib.types.attrsOf (lib.types.attrsOf (lib.types.listOf lib.types.str));
    };

    smb = lib.mkOption {
      default = { };
      description = "Samba shares keyed by share name.";
      type = lib.types.attrsOf (
        lib.types.submodule {
          options = {
            path = lib.mkOption { type = lib.types.str; };
            comment = lib.mkOption {
              type = lib.types.str;
              default = "";
            };
            users = lib.mkOption {
              type = lib.types.listOf lib.types.str;
              default = [ ];
            };
            readOnly = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            browseable = lib.mkOption {
              type = lib.types.bool;
              default = true;
            };
            timeMachine = lib.mkOption {
              type = lib.types.bool;
              default = false;
            };
            timeMachineMaxSize = lib.mkOption {
              type = lib.types.nullOr lib.types.str;
              default = null;
              description = "Optional fruit:time machine max size cap. null = uncapped (TrueNAS default).";
            };
            extra = lib.mkOption {
              type = lib.types.attrsOf lib.types.str;
              default = { };
            };
          };
        }
      );
    };

    smbPasswords = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = "Set Samba passwords from op://nas/smb/<USER>_PASSWORD at boot.";
    };
  };

  config = {
    services.nfs.server = lib.mkIf (cfg.nfs != { }) {
      enable = true;
      exports = cfg.nfs;
      createMountPoints = true;
    };

    services.onepassword-secrets.secrets = lib.mkIf (cfg.smb != { } && cfg.smbPasswords) (
      lib.listToAttrs (
        map (user: {
          name = smbSecret user;
          value = {
            reference = "op://nas/smb/${lib.toUpper user}_PASSWORD";
            path = "nixnas/smb-${user}";
            services = [ "nixnas-samba-users" ];
          };
        }) smbUsers
      )
    );

    systemd.services.nixnas-samba-users = lib.mkIf (cfg.smb != { } && cfg.smbPasswords) {
      description = "Set Samba account passwords from opnix secrets";
      wantedBy = [ "multi-user.target" ];
      after = [ "opnix-secrets.service" ];
      requires = [ "opnix-secrets.service" ];
      before = [ "samba-smbd.service" ];
      script = ''
        set -euo pipefail
        ${lib.concatMapStrings (user: ''
          printf '%s\n%s\n' "$(cat ${sp.${smbSecret user}})" "$(cat ${sp.${smbSecret user}})" | ${pkgs.samba}/bin/smbpasswd -s -a ${lib.escapeShellArg user}
        '') smbUsers}
      '';
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
    };

    services.samba = lib.mkIf (cfg.smb != { }) {
      enable = true;
      # Share passwords are set by the operator on the host with
      # `smbpasswd -a andrew` (never in Nix/Git).
      settings = {
        global = sambaGlobal;
      }
      // lib.mapAttrs smbShare cfg.smb;
    };

    # Advertise Time Machine shares over mDNS so macOS lists the NAS in
    # the Time Machine pane without tmutil. dkN=adVN must match the Samba
    # share name, per the canonical Samba Time Machine recipe.
    services.avahi = lib.mkIf (timeMachineShares != [ ]) {
      enable = true;
      openFirewall = true;
      nssmdns4 = true;
      publish = {
        enable = true;
        userServices = true;
      };
      extraServiceFiles.time-machine = ''
        <?xml version="1.0" standalone='no'?>
        <!DOCTYPE service-group SYSTEM "avahi-service.dtd">
        <service-group>
          <name replace-wildcards="yes">%h</name>
          <service>
            <type>_smb._tcp</type>
            <port>445</port>
          </service>
          <service>
            <type>_device-info._tcp</type>
            <port>0</port>
            <txt-record>model=TimeCapsule8,119</txt-record>
          </service>
          <service>
            <type>_adisk._tcp</type>
            ${lib.concatStringsSep "\n" (
              lib.imap0 (i: name: ''<txt-record>dk${toString i}=adVN=${name},adVF=0x82</txt-record>'') timeMachineShares
            )}
            <txt-record>sys=waMa=0,adVF=0x100</txt-record>
          </service>
        </service-group>
      '';
    };

    networking.firewall.allowedTCPPorts =
      lib.optional (cfg.nfs != { }) 2049 ++ lib.optional (cfg.smb != { }) 445;
  };
}
