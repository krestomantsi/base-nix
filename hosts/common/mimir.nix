# Mimir coding agent harness built from source via upstream package.nix.
{
  pkgs,
  fetchFromGitHub,
}:
let
  src = fetchFromGitHub {
    owner = "krestomantsi";
    repo = "mimir";
    rev = "5fc1f00e88c587f3067fc2463eb677e24b5d0efa";
    hash = "sha256-fnc8/omuDqFp21vlPPVZ0SqFkwto1F2VGCrZ4dZ4B30=";
  };
in
pkgs.callPackage "${src}/package.nix" {
  version = "0-unstable-2026-12-03";
}
