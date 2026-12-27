# nixnas host `nas` — the NixOS that replaces TrueNAS SCALE on the NAS box.
{ config, lib, pkgs, ... }:

let
  # ZFS property sets, asserted against the live datasets (never "fixed").
  zprops =
    {
      acltype,
      aclmode,
      aclinherit,
      mountpoint,
    }:
    {
      inherit acltype aclmode aclinherit mountpoint;
      atime = "off";
      compression = "lz4";
      recordsize = "1M";
    };

  k8sNodes = [
    "192.168.42.10/32"
    "192.168.42.11/32"
    "192.168.42.12/32"
  ];

  nfsBase = [
    "rw"
    "sync"
    "no_subtree_check"
  ];
  nfsExport = lib.listToAttrs (map (c: lib.nameValuePair c nfsBase) k8sNodes);
  # TrueNAS: media = mapall andrew:homelab; TimeMachine = maproot andrew:homelab
  nfsExportSquashAll = lib.listToAttrs (map (c: lib.nameValuePair c (nfsBase ++ [ "all_squash" "anonuid=1000" "anongid=1000" ])) k8sNodes);
  nfsExportSquashRoot = lib.listToAttrs (map (c: lib.nameValuePair c (nfsBase ++ [ "root_squash" "anonuid=1000" "anongid=1000" ])) k8sNodes);
in
{
  imports = [
    ../../modules
    ./disk.nix
  ];

  ### Identity and network ################################################

  networking.hostName = "nas";
  networking.domain = "goyangi.io";
  networking.hostId = "5b2fd7c1"; # must be stable; not a secret
  networking.useDHCP = true;
  networking.firewall.enable = true;

  time.timeZone = "Australia/Sydney";

  ### Boot / storage ######################################################

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  # keep the boot menu in step with nixnas.gc.keepGenerations
  boot.loader.systemd-boot.configurationLimit = 5;
  boot.zfs.extraPools = [ "world" ];
  boot.supportedFilesystems = [ "zfs" ];

  # Boot disk is the spare 3 TB Hitachi (sdc); disk layout in hosts/nas/disk.nix.
  boot.initrd.availableKernelModules = [ "xhci_pci" "ahci" "usb_storage" "sd_mod" "nvme" ];
  boot.initrd.kernelModules = [ "zfs" ];

  ### Users (TrueNAS appliance accounts dropped) ##########################

  users.mutableUsers = false;

  users.groups.homelab.gid = 1000;
  users.groups.howin.gid = 3000;

  users.users.andrew = {
    isNormalUser = true;
    uid = 1000;
    group = "homelab";
    extraGroups = [ "wheel" ];
    home = "/mnt/world/users/andrew/andrew";
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJmLeED0vULl2cOz9pKhxXSBhl8PGY2KnXmqFtrgqYO/"
    ];
  };

  users.users.howin = {
    isNormalUser = true;
    uid = 3000;
    group = "howin";
  };

  # truenas_admin (950), builtin_administrators/users, apps (568) are gone.
  security.sudo.wheelNeedsPassword = false;

  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      # TODO: add TrustedUserCAKeys once the CA public key is placed at
      # /etc/ssh/ssh_ca_user.pub (not present on the old NAS, so not assumed).
    };
  };

  ### nixnas dataset manifest (mirrors the live pool) ####################

  nixnas.datasets = {
    world = {
      create = false;
      properties = zprops {
        acltype = "posix";
        aclmode = "discard";
        aclinherit = "discard";
        mountpoint = "/mnt/world";
      };
    };

    # nfsv4 datasets (ACL shape preserved; never rewritten by nixnas)
    "world/media" = {
      create = false;
      properties = zprops {
        acltype = "nfsv4";
        aclmode = "passthrough";
        aclinherit = "passthrough";
        mountpoint = "/mnt/world/media";
      };
    };
    "world/TimeMachine" = {
      create = false;
      properties = zprops {
        acltype = "nfsv4";
        aclmode = "restricted";
        aclinherit = "passthrough";
        mountpoint = "/mnt/world/TimeMachine";
      };
    };
    "world/backups" = {
      create = false;
      properties = zprops {
        acltype = "nfsv4";
        aclmode = "passthrough";
        aclinherit = "passthrough";
        mountpoint = "/mnt/world/backups";
      };
    };
    "world/kubernetes" = {
      create = false;
      properties = zprops {
        acltype = "nfsv4";
        aclmode = "passthrough";
        aclinherit = "passthrough";
        mountpoint = "/mnt/world/kubernetes";
      };
    };
    "world/lake" = {
      create = false;
      properties = zprops {
        acltype = "nfsv4";
        aclmode = "passthrough";
        aclinherit = "passthrough";
        mountpoint = "/mnt/world/lake";
      };
    };
    "world/photos" = {
      create = false;
      properties = zprops {
        acltype = "nfsv4";
        aclmode = "passthrough";
        aclinherit = "passthrough";
        mountpoint = "/mnt/world/photos";
      };
    };
    "world/kopiur" = {
      create = false;
      properties = zprops {
        acltype = "nfsv4";
        aclmode = "passthrough";
        aclinherit = "passthrough";
        mountpoint = "/mnt/world/kopiur";
      };
    };
    "world/versitygw" = {
      create = false;
      properties = zprops {
        acltype = "nfsv4";
        aclmode = "passthrough";
        aclinherit = "passthrough";
        mountpoint = "/mnt/world/versitygw";
      };
    };

    # posix datasets
    "world/opencloud" = {
      create = false;
      properties = zprops {
        acltype = "posix";
        aclmode = "discard";
        aclinherit = "discard";
        mountpoint = "/mnt/world/opencloud";
      };
    };
    "world/users" = {
      create = false;
      properties = zprops {
        acltype = "posix";
        aclmode = "discard";
        aclinherit = "discard";
        mountpoint = "/mnt/world/users";
      };
    };
    "world/users/andrew" = {
      create = false;
      properties = zprops {
        acltype = "posix";
        aclmode = "discard";
        aclinherit = "discard";
        mountpoint = "/mnt/world/users/andrew";
      };
    };
    "world/doco-cd" = {
      create = false;
      properties = zprops {
        acltype = "posix";
        aclmode = "discard";
        aclinherit = "discard";
        mountpoint = "/mnt/world/doco-cd";
      };
    };

    # New for the nixnas install: OpenBao lives on its own dataset, and Raft
    # snapshot dumps land in a separate dataset that the rclone job mirrors.
    "world/openbao" = {
      create = true;
      properties = zprops {
        acltype = "posix";
        aclmode = "discard";
        aclinherit = "discard";
        mountpoint = "/mnt/world/openbao";
      };
    };
    "world/openbao-backups" = {
      create = true;
      properties = zprops {
        acltype = "posix";
        aclmode = "discard";
        aclinherit = "discard";
        mountpoint = "/mnt/world/openbao-backups";
      };
    };
  };

  ### Shares ##############################################################

  nixnas.shares = {
    nfs = {
      "/mnt/world/media" = nfsExportSquashAll;
      "/mnt/world/TimeMachine" = nfsExportSquashRoot;
      "/mnt/world/kubernetes" = nfsExport;
      "/mnt/world/photos" = nfsExport;
      "/mnt/world/lake" = nfsExport;
      "/mnt/world/kopiur" = nfsExport;
      "/mnt/world/versitygw" = nfsExport;
      "/mnt/world/backups" = nfsExport;
      "/mnt/world/opencloud" = nfsExport;
    };

    smb = {
      TimeMachine = {
        path = "/mnt/world/TimeMachine/%U";
        comment = "Time Machine";
        users = [ "andrew" ];
        timeMachine = true;
      };
      media = {
        path = "/mnt/world/media";
        comment = "Media";
        users = [ "andrew" ];
      };
      weebgang = {
        path = "/mnt/world/media/downloads/torrents/complete/shared";
        comment = "Weebgang (read-only)";
        users = [ "andrew" ];
        readOnly = true;
      };
      lake = {
        path = "/mnt/world/lake";
        users = [ "andrew" ];
      };
      versitygw = {
        path = "/mnt/world/versitygw";
        users = [ "andrew" ];
      };
      backups = {
        path = "/mnt/world/backups";
        users = [ "andrew" ];
      };
    };
  };

  ### Snapshots (rolled our own; sanoid-style retention) ##################

  nixnas.snapshots = {
    enable = true;
    datasets = {
      "world/media".hourly = 24;
      "world/media".daily = 30;
      "world/media".weekly = 8;
      "world/media".monthly = 12;
      "world/photos".daily = 30;
      "world/photos".weekly = 8;
      "world/photos".monthly = 12;
      "world/users/andrew".hourly = 24;
      "world/users/andrew".daily = 30;
      "world/users/andrew".weekly = 8;
      "world/users/andrew".monthly = 12;
    };
  };

  ### Services ###########################################################

  nixnas.versitygw = {
    enable = true;
    buckets = [
      "bronze"
      "cloudnative-pg"
      "forgejo"
      "hermes-sessions"
      "kopiur"
    ];
  };

  nixnas.backup = {
    jobs = {
      kopiur = {
        source = "/mnt/world/versitygw/data/kopiur";
        remote = "r2";
        bucket = "kopiur";
        onCalendar = "*-*-* 04:30:00";
        excludes = [
          ".sgwtmp/**"
          ".vgwlocks/**"
          ".DS_Store"
        ];
      };
      cloudnative-pg = {
        source = "/mnt/world/versitygw/data/cloudnative-pg";
        remote = "r2";
        bucket = "cloudnative-pg";
        onCalendar = "*-*-* 05:30:00";
        excludes = [
          ".sgwtmp/**"
          ".vgwlocks/**"
          ".DS_Store"
        ];
      };
      hermes-sessions = {
        source = "/mnt/world/versitygw/data/hermes-sessions";
        remote = "r2";
        bucket = "hermes-sessions";
        onCalendar = "*-*-* 07:30:00";
        excludes = [
          ".sgwtmp/**"
          ".vgwlocks/**"
          ".DS_Store"
        ];
      };
      # OpenBao Raft snapshot dumps (already age-encrypted) -> B2
      openbao = {
        source = "/mnt/world/openbao-backups";
        remote = "b2";
        bucket = "goyangi-edge/openbao";
        onCalendar = "*-*-* 03:40:00";
      };
    };
  };

  nixnas.secrets.enable = true;

  nixnas.openbao = {
    enable = true;
    backup.enable = true;
  };

  nixnas.apps = {
    envoy.enable = true;
    tailscale.enable = true;
    fluentBit.enable = true;
    exporters.enable = true;
    zot.enable = true;
  };

  ### Nix ################################################################

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  nixnas.gc.enable = true;
  nixnas.alerts.enable = true;
  nixnas.deploy.enable = true;

  # public ingress for NAS hostnames: Cloudflare Tunnel, not Towonel/cluster.
  nixnas.apps.cloudflareTunnel = {
    enable = true;
    ingress = {
      # OpenBao listener is bound to the LAN IP (no tailnet, no 0.0.0.0).
      "bao.goyangi.io" = "http://192.168.42.9:8200";
    };
  };

  system.stateVersion = "26.11";
}
