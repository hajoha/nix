# Internet speed test: OpenSpeedTest (pkgs/openspeedtest) on the VPS, so it
# measures your connection to a data centre. The homelab's
# openspeedtest.<domain> measures LAN/Wi-Fi instead.
#
#   internet ──443──▶ Traefik speedtest.monitor.<domain> (./notify.nix:
#                     Let's Encrypt, the status page's basic-auth login)
#                ──▶ nginx 127.0.0.1:8091 (static files)
#
# Login required: public, it would be free bandwidth off the VPS's traffic
# allowance. DNS needs nothing: *.monitor.<domain> already points here
# (also inside, via AdGuard's exception).
{
  pkgs,
  baseDomain,
  ...
}:
let
  fqdn = "speedtest.monitor.${baseDomain}";
  listen = {
    addr = "127.0.0.1";
    port = 8091;
  };
  backend = "http://${listen.addr}:${toString listen.port}";
in
{
  services.nginx = {
    enable = true;
    virtualHosts.${fqdn} = {
      listen = [ listen ];
      root = pkgs.callPackage ../../pkgs/openspeedtest { };
      extraConfig = ''
        client_max_body_size 35m;
        access_log off;
        gzip off;
        sendfile on;
        tcp_nodelay on;
      '';
      locations."/".extraConfig = ''
        index index.html;
        # Chrome caches the test files otherwise
        add_header Cache-Control "no-store, no-cache, max-age=0, no-transform" always;
        if_modified_since off;
        expires off;
        etag off;
      '';
      # Uploads (POST /upload): answer only after the whole body is in, by
      # proxying it (nginx buffers request bodies before proxying, here in
      # RAM) to a sink. A static 405 -> 200 would answer early, Traefik would
      # pass that on mid-upload, and uploads would look impossibly fast.
      locations."= /upload".extraConfig = ''
        client_body_buffer_size 35m;
        proxy_pass ${backend}/dev-null;
      '';
      locations."= /dev-null".return = "200";
    };
  };

  services.traefik.dynamicConfigOptions = {
    http.routers.speedtest = {
      rule = "Host(`${fqdn}`)";
      entryPoints = [ "websecure" ];
      service = "speedtest";
      middlewares = [ "status-auth" ];
      tls = {
        certResolver = "letsencrypt";
        options = "http1";
      };
    };
    http.services.speedtest.loadBalancer.servers = [ { url = backend; } ];
    # HTTP/1.1 like upstream's reference setup: browsers then test over
    # several parallel connections instead of one multiplexed HTTP/2 one
    tls.options.http1.alpnProtocols = [ "http/1.1" ];
  };
}
