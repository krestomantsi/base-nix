# Mimir coding agent harness built from the latest upstream `main` via package.nix.
{
  pkgs,
}:
let
  src = builtins.fetchTarball "https://github.com/krestomantsi/mimir/archive/main.tar.gz";
in
pkgs.callPackage "${src}/package.nix" {
  version = "0-unstable";
}
