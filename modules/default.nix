{ ... }:
{
  imports = [
    ./datasets.nix
    ./shares.nix
    ./snapshots.nix
    ./backup.nix
    ./openbao.nix
    ./secrets.nix
    ./versitygw.nix
    ./oci.nix
    ./apps.nix
    ./envoy.nix
    ./maintenance.nix
    ./gc.nix
    ./alerts.nix
    ./deploy.nix
    ./cloudflared.nix
  ];
}
