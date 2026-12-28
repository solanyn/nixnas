# nixnas installer live ISO — boot, SSH in from the Mac mini, run `nixnas-install`.
{
  config,
  lib,
  pkgs,
  nasToplevel,
  diskoPkg,
  flakeInputs,
  ...
}:
{
  networking.hostName = "nixnas-installer";
  # NetworkManager comes from the minimal ISO profile and does DHCP itself.

  # Same admin key as the target host, so the installer is reachable over SSH
  # the moment DHCP hands out an address (no passwd / sshd dance on the console).
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "yes";
      PasswordAuthentication = false;
    };
  };
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJmLeED0vULl2cOz9pKhxXSBhl8PGY2KnXmqFtrgqYO/"
  ];
  users.users.andrew = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJmLeED0vULl2cOz9pKhxXSBhl8PGY2KnXmqFtrgqYO/"
    ];
  };
  security.sudo.wheelNeedsPassword = false;

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];

  # everything the install needs, baked in: the flake itself, disko, and the
  # target system closure (no rebuild / network needed on the installer).
  environment.etc."nixnas-src".source = ../.;
  environment.systemPackages = [
    diskoPkg
    pkgs.util-linux
    pkgs.e2fsprogs
    pkgs.dosfstools
    pkgs.parted
    pkgs.curl
    pkgs.iputils
    pkgs.tcpdump
    (pkgs.writeShellScriptBin "nixnas-install" ''
      set -euo pipefail
      if [ ! -d /sys/firmware/efi ]; then
        echo "ERROR: not booted in UEFI mode — systemd-boot needs EFI. Reboot the USB via the UEFI boot entry." >&2
        exit 1
      fi
      echo "== disks (verify the target is the 447 GB Crucial SSD, NOT the 10.9 TB world disk or 2.7 TB Hitachi) =="
      lsblk -d -o NAME,SIZE,MODEL,SERIAL
      lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINTS | sed -n '1,40p'
      echo
      echo "disko will WIPE the disk named in disko.devices.disk (hosts/nas)."
      if grep -q 'nixnas.auto=1' /proc/cmdline; then
        echo "nixnas.auto=1 on kernel cmdline — skipping confirmation"
      else
        read -r -p "type WIPE to continue: " ans
        [ "$ans" = "WIPE" ] || { echo "aborted"; exit 1; }
      fi
      echo "== running disko =="
      disko --mode disko --flake /etc/nixnas-src#nas
      echo "== installing =="
      nixos-install --flake /etc/nixnas-src#nas --no-root-password
      # Optional: seed the target's opnix token so the first boot fetches the
      # nas-vault secrets without a console trip. Typed, never stored on the USB.
      opt=""
      if [ -t 0 ]; then
        read -r -s -p "paste opnix service-account token (Enter to skip): " opt; echo
        if [ -n "$opt" ]; then
          printf '%s' "$opt" > /mnt/etc/opnix-token
          chmod 600 /mnt/etc/opnix-token
          echo "opnix token written to target /etc/opnix-token"
        fi
        opt=""
      fi
      echo "done — remove the USB and reboot into nixnas"
    '')
  ];
  environment.etc."motd".text = ''
    nixnas installer ISO
      ssh root@<dhcp-ip>   (key-only; console autologin is nixos/root)
      nixnas-install       disko + nixos-install from the embedded flake
  '';

  isoImage.storeContents = [ nasToplevel ] ++ flakeInputs;

  system.stateVersion = "26.11";
}
