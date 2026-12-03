# Shared CLI packages and quiet Nushell startup for every host.
{ pkgs, ... }:
let
  omp = pkgs.callPackage ./omp.nix { };
  quietNu = pkgs.runCommand "nushell-quiet-startup" { } ''
    mkdir -p "$out/share/nushell/vendor/autoload"
    echo '$env.config.show_banner = false' > "$out/share/nushell/vendor/autoload/00-quiet.nu"
  '';
in
{
  environment.systemPackages = [ omp quietNu ];
}
