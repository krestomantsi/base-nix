# Shared CLI packages and quiet Nushell startup for every host.
{ pkgs, ... }:
let
  mimir = pkgs.callPackage ./mimir.nix { };
  omp = pkgs.callPackage ./omp.nix { };
  quietNu = pkgs.runCommand "nushell-quiet-startup" { } ''
    mkdir -p "$out/share/nushell/vendor/autoload"
    echo '$env.config.show_banner = false' > "$out/share/nushell/vendor/autoload/00-quiet.nu"
  '';
in
{
  environment.systemPackages = [ mimir omp quietNu ];
}
