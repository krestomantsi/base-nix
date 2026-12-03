# Shell with oh-my-pi (`omp`), independent of your channel.
#
#   nix-shell ~/base-nix/shells/omp/shell.nix --run "omp --version"
#   nix-shell ~/base-nix/shells/omp/shell.nix          # interactive: run `omp`
{ pkgs ? import <nixpkgs> { } }:

let
  omp = pkgs.callPackage ../../hosts/common/omp.nix { };
in
pkgs.mkShell {
  packages = [ omp ];
}
