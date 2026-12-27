{
  description = "nixnas — declarative NixOS NAS appliance for nas.goyangi.io";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/*";
    opnix.url = "github:brizzbuzz/opnix";
    disko.url = "git+https://github.com/nix-community/disko?ref=master";
  };

  outputs =
    {
      self,
      nixpkgs,
      determinate,
      opnix,
      disko,
      ...
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
        "aarch64-darwin"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f nixpkgs.legacyPackages.${system});
    in
    {
      nixosConfigurations.nas = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          ./hosts/nas
          determinate.nixosModules.default
          opnix.nixosModules.default
          disko.nixosModules.disko
        ];
      };

      # Bootable installer ISO: SSH + embedded flake + prebuilt target closure.
      nixosConfigurations.installer = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        specialArgs = {
          nasToplevel = self.nixosConfigurations.nas.config.system.build.toplevel;
          diskoPkg = disko.packages.x86_64-linux.disko;
          # flake input sources baked into the ISO so `nixos-install --flake`
          # can evaluate without hitting the network
          flakeInputs = map (i: i.outPath) [
            nixpkgs
            determinate
            opnix
            disko
          ];
        };
        modules = [
          "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
          ./installer
        ];
      };

      packages = forAllSystems (pkgs: {
        nixnas-ctl = pkgs.callPackage ./packages/nixnas-ctl.nix { };
      });

      formatter = forAllSystems (pkgs: pkgs.nixfmt-rfc-style);
    };
}
