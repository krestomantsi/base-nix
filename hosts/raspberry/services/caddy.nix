# Declarative Caddy HTTPS reverse proxy for Manoula (see ~/manoula/caddy.md).
#
# Terminates TLS for https://nlampri.duckdns.org:30003 (router forwards
# external 30003 -> internal 8080) using Let's Encrypt DNS-01 via DuckDNS, and
# proxies to Manoula on 127.0.0.1:8181.
#
# Reuses ~/.config/duckdns/duckdns.env (mode 600, managed outside the store).
# Systemd reads EnvironmentFile as root before dropping to the `caddy` user.
{ config, pkgs, lib, ... }:

{
  services.caddy = {
    enable = true;
    package = pkgs.caddy.withPlugins {
      plugins = [ "github.com/caddy-dns/duckdns@v0.5.0" ];
      hash = "sha256-nRCfz4tNTP6wQZShcFzZX7y3r8T71gq8WEQZ4MViY7U=";
    };
    environmentFile = "/home/nick/.config/duckdns/duckdns.env";
    globalConfig = ''
      admin off
      auto_https disable_redirects
    '';
    virtualHosts."https://nlampri.duckdns.org:8080".extraConfig = ''
      tls {
        dns duckdns {env.DUCKDNS_TOKEN} {
          override_domain nlampri.duckdns.org
        }
      }
      reverse_proxy 127.0.0.1:8181
    '';
  };
}
