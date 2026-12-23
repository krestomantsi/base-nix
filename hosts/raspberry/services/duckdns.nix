# Declarative DuckDNS updater using a systemd oneshot service + 5-minute timer.
#
# Runtime secrets stay outside the Nix store and git:
#   ~/.config/duckdns/duckdns.env  (mode 600)
#
# Format:
#   DUCKDNS_DOMAIN=nlampri
#   DUCKDNS_TOKEN=<your-token>
{ config, pkgs, lib, ... }:

let
  user = "nick";
  home = "/home/${user}";
  envFile = "${home}/.config/duckdns/duckdns.env";

  updateScript = pkgs.writeShellScript "duckdns-update" ''
    set -euo pipefail
    : "''${DUCKDNS_DOMAIN:?DUCKDNS_DOMAIN is not set}"
    : "''${DUCKDNS_TOKEN:?DUCKDNS_TOKEN is not set}"

    response="$(
      printf 'url="https://www.duckdns.org/update?domains=%s&token=%s&ip="\n' \
        "$DUCKDNS_DOMAIN" "$DUCKDNS_TOKEN" \
      | ${pkgs.curl}/bin/curl -fsS -K -
    )"

    printf '%s\n' "$response"
    if [ "$response" != "OK" ]; then
      exit 1
    fi
  '';
in
{
  systemd.services.duckdns = {
    description = "Update DuckDNS dynamic DNS record";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    unitConfig.ConditionPathExists = envFile;

    serviceConfig = {
      Type = "oneshot";
      User = user;
      Group = "users";
      EnvironmentFile = envFile;
      ExecStart = updateScript;
    };
  };

  systemd.timers.duckdns = {
    description = "Update DuckDNS every 5 minutes";
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "1m";
      OnUnitActiveSec = "5m";
      Persistent = true;
    };
  };
}
