# nixnas installer live ISO — boot, SSH in from the Mac mini, run `nixnas-install`.
{ config, lib, pkgs, nasToplevel, diskoPkg, ... }:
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
    (pkgs.writeShellScriptBin "nixnas-install" ''
      set -euo pipefail
      echo "== available disks =="
      lsblk -d -o NAME,SIZE,MODEL,SERIAL
      echo "== running disko (wipes the Hitachi boot disk only) =="
      disko --mode disko --flake /etc/nixnas-src#nas
      echo "== installing =="
      nixos-install --flake /etc/nixnas-src#nas --no-root-password
      echo "done — remove the USB and reboot into nixnas"
    '')
  ];
  isoImage.storeContents = [ nasToplevel ];

  system.stateVersion = "26.11";
}
