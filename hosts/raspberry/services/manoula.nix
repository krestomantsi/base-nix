# Declarative systemd service for ~/manoula on the Pi 5.
#
# Build and stage artifacts with:
#   cd ~/manoula && ./deploy_nix.sh
#
# Runtime state stays outside the Nix store on purpose:
#   binary   ~/.local/share/manoula/manoula_server
#   web      ~/.local/share/manoula/web
#   data     ~/.local/share/manoula/data/manoula.db
{ config, pkgs, lib, ... }:

let
  user = "nick";
  home = "/home/${user}";
  installDir = "${home}/.local/share/manoula";
  bin = "${installDir}/manoula_server";
  webDir = "${installDir}/web";
  db = "${installDir}/data/manoula.db";
  runtimeLibPath = lib.makeLibraryPath [
    pkgs.stdenv.cc.cc.lib
    pkgs.sqlite
  ];
in
{
  systemd.services.manoula = {
    description = "Manoula baby tracker (Odin server + web)";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];

    environment.LD_LIBRARY_PATH = runtimeLibPath;

    # Do not fail boot before ~/manoula/deploy_nix.sh has staged the binary.
    unitConfig.ConditionPathExists = bin;

    serviceConfig = {
      Type = "simple";
      User = user;
      Group = "users";
      WorkingDirectory = installDir;
      ExecStart = "${bin} --host 127.0.0.1 --port 8181 --dir ${webDir} --db ${db}";
      Restart = "always";
      RestartSec = 2;
    };
  };
}
