{ pkgs, ... }:

pkgs.writeShellApplication {
  name = "nixnas-ctl";
  runtimeInputs = [
    pkgs.python3
    pkgs.zfs
  ];
  text = ''
    exec python3 ${pkgs.writeText "nixnas_ctl.py" (builtins.readFile ../scripts/nixnas_ctl.py)} "$@"
  '';
}
