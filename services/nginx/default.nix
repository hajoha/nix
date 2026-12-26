{
  config,
  lib,
  pkgs,
  inputs,
  ...
}:

let
  inherit (config.homelab) nodes;
  baseDomain = config.homelab.domain;
  # nginx and its modules from the same nixpkgs
  nginxPkgs = inputs.nixpkgs-freecad.legacyPackages.${pkgs.stdenv.hostPlatform.system};

  commonProxy = {
    proxyWebsockets = true;
    extraConfig = ''
      proxy_set_header Host ''$host;
      proxy_set_header X-Real-IP ''$remote_addr;
      proxy_set_header X-Forwarded-For ''$proxy_add_x_forwarded_for;
      proxy_set_header X-Forwarded-Proto ''$scheme;
      proxy_set_header X-Forwarded-Host ''$host;
    '';
  };

  lanOnly = ''
    allow 10.60.0.0/16;
    allow 100.64.0.0/10;
    allow 127.0.0.1;
    deny all;
    error_page 403 =444 /;
  '';

  # A TLS vhost on the wildcard cert. `lan = true` restricts it to LAN/VPN;
  # its own `extraConfig` is appended after the allow/deny rules.
  vhost =
    {
      lan ? false,
      ...
    }@args:
    let
      extra = (if lan then lanOnly else "") + (args.extraConfig or "");
    in
    {
      useACMEHost = baseDomain;
      forceSSL = true;
    }
    // removeAttrs args [
      "lan"
      "extraConfig"
    ]
    // lib.optionalAttrs (extra != "") { extraConfig = extra; };

  # A location proxying to `to` with the shared headers + websockets;
  # `extra` is appended to the shared headers.
  proxy =
    to: extra:
    commonProxy
    // {
      proxyPass = to;
    }
    // lib.optionalAttrs (extra != "") { extraConfig = commonProxy.extraConfig + extra; };

  # Nixarr's apps all live on nix-arr, one port each.
  arr = port: "http://${nodes.nix-arr.ip}:${toString port}";
  hass = port: "http://${nodes.nix-homeassistant.ip}:${toString port}";

  # Matrix (services/matrix): server name = baseDomain, clients go to
  # chat.<domain>. New rooms default to unencrypted (Element reads
  # io.element.e2ee), so the Claude bot (services/claude) can read them.
  matrixClient = builtins.toJSON {
    "m.homeserver".base_url = nodes.nix-matrix.url;
    "io.element.e2ee".default = false;
  };
  element = pkgs.element-web.override {
    conf = {
      default_server_config."m.homeserver" = {
        base_url = nodes.nix-matrix.url;
        server_name = baseDomain;
      };
      disable_custom_urls = true;
      disable_guests = true;
      room_directory.servers = [ baseDomain ];
      default_theme = "dark";
    };
  };

  # OpenSpeedTest, served by this nginx directly (no container)
  openspeedtest = pkgs.callPackage ../../pkgs/openspeedtest { };

  # draw.io editor for OpenCloud (pkgs/drawio-web), static. PreConfig.js is
  # the instance's settings, replacing the webapp's own: stealth = no
  # requests to draw.io's servers, no export server (PDF via print dialog).
  drawio = pkgs.callPackage ../../pkgs/drawio-web { };
  drawioPreConfig = pkgs.writeText "drawio-PreConfig.js" ''
    window.DRAWIO_PUBLIC_BUILD = true;
    window.DRAWIO_BASE_URL = 'https://drawio.${baseDomain}';
    window.EXPORT_URL = null;
    window.DRAWIO_VIEWER_URL = null;
    window.DRAWIO_LIGHTBOX_URL = null;
    window.DRAW_MATH_URL = 'math4/es5';
    window.DRAWIO_CONFIG = null;
    urlParams['sync'] = 'manual';
    urlParams['stealth'] = '1';
  '';

  # LAN-only *arr UIs that are proxied without the shared headers.
  arrLanPlain = {
    radarr = 7878;
    profilarr = 6868;
    sonarr = 8989;
    sabnzbd = 6336;
    lidarr = 8686;
    bitmagnet = 3333;
    aurral = 3001;
    prowlarr = 9696;
    bazarr = 6767; # subtitles
  };

  # Home Assistant add-ons (matter, otbr) behind LAN-only vhosts.
  hassAddon =
    port:
    vhost {
      lan = true;
      locations."/" = commonProxy // {
        proxyPass = hass port;
        proxyWebsockets = true;
        extraConfig = ''
          proxy_set_header Host $server_name;
          proxy_redirect http:// https://;
          proxy_buffering off;
          proxy_set_header X-Real-IP $remote_addr;
          proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        '';
      };
    };
in
{

  sops.defaultSopsFile = ./secrets.enc.yaml;

  services.fail2ban = {
    enable = true;
    # Max retry attempts before banning
    maxretry = 5;
    # Ban for 1 hour
    bantime = "1h";

    # Whitelist your local LAN so you don't lock yourself out
    ignoreIP = [
      "127.0.0.1"
      "10.60.0.0/16"
      "100.64.0.0/10" # NetBird range (CGNAT)
    ];

    jails = {
      # Standard SSH protection
      sshd.settings = {
        enabled = true;
      };

      # Nginx protection - looks for 4xx and 5xx errors
      nginx-http-auth = {
        settings = {
          enabled = true;
          filter = "nginx-http-auth";
          port = "http,https";
          logpath = "/var/log/nginx/error.log";
        };
      };

      # Custom jail for your "lanOnly" 444 returns (unauthorized access)
      nginx-unauthorized = {
        settings = {
          enabled = true;
          port = "http,https";
          filter = "nginx-botsearch";
          logpath = "/var/log/nginx/access.log";
          maxretry = 3;
        };
      };
    };
  };
  # 2. Tell sops-nix which keys to decrypt
  # INWX login for the DNS-01 challenge, vars.acme-inwx-env.* in ./secrets.enc.yaml
  homelab.sopsEnv.acme-inwx-env = {
    sopsFile = ./secrets.enc.yaml;
    vars = [
      "INWX_USERNAME"
      "INWX_PASSWORD"
    ];
    owner = "acme";
  };
  services.nginx = {
    enable = true;
    recommendedGzipSettings = true;
    recommendedOptimisation = true;
    recommendedTlsSettings = true;
    package = nginxPkgs.nginxMainline;
    # package = pkgs.nginxMainline;
    # Traffic counters per vhost / backend (VTS), served on :9913 below.
    additionalModules = [ nginxPkgs.nginxModules.vts ];
    appendHttpConfig = ''
      map ''$http_upgrade ''$connection_upgrade {
          default upgrade;
          # Escaped empty string for Nginx
          '''       close;
      }

      # --- access logs (docs/monitoring.md, "nginx") ---------------------
      # combined: for fail2ban (nginx-unauthorized below)
      access_log /var/log/nginx/access.log combined;
      # JSON: Alloy on the host tails it from the container root, adds
      # GeoIP and sends it to Loki. Without the monitoring probes. The path
      # without the query string: tokens in URLs stay out of Loki.
      map ''$http_user_agent ''$homelab_loggable {
          ~*^(blackbox|gatus) 0;
          default 1;
      }
      log_format json escape=json
        '{"time":"$time_iso8601",'
        '"client_ip":"$remote_addr",'
        '"server":"$server_name",'
        '"host":"$host",'
        '"method":"$request_method",'
        '"path":"$uri",'
        '"protocol":"$server_protocol",'
        '"status":$status,'
        '"bytes_sent":$bytes_sent,'
        '"request_length":$request_length,'
        '"request_time":$request_time,'
        '"upstream":"$upstream_addr",'
        '"upstream_time":"$upstream_response_time",'
        '"referer":"$http_referer",'
        '"user_agent":"$http_user_agent",'
        '"tls":"$ssl_protocol",'
        '"connection":$connection,'
        '"connection_requests":$connection_requests}';
      access_log /var/log/nginx/access.json.log json if=''$homelab_loggable;

      # --- traffic metrics (VTS) -------------------------------------------
      vhost_traffic_status_zone shared:vhost_traffic_status:16m;
      vhost_traffic_status_histogram_buckets 0.005 0.01 0.025 0.05 0.1 0.25 0.5 1 2.5 5 10;
    '';

    virtualHosts =
      lib.mapAttrs' (
        name: port:
        lib.nameValuePair "${name}.${baseDomain}" (vhost {
          lan = true;
          locations."/".proxyPass = arr port;
        })
      ) arrLanPlain
      // {
        # --- Root domain: OIDC webfinger pointing at Keycloak ---
        "${baseDomain}" = vhost {
          locations."/.well-known/webfinger".extraConfig = ''
            default_type application/jrd+json;
            return 200 '{"subject":"acct:info@${baseDomain}","links":[{"rel":"http://openid.net/specs/connect/1.0/issuer","href":"${nodes.nix-keycloak.url}"}]}';
          '';
          # Matrix delegation (no federation, so no /.well-known/matrix/server)
          locations."= /.well-known/matrix/client".extraConfig = ''
            default_type application/json;
            add_header Access-Control-Allow-Origin "*";
            return 200 '${matrixClient}';
          '';
        };

        "default" = {
          default = true; # catch-all
          rejectSSL = true; # drop TLS handshakes for unknown names
          locations."/".extraConfig = ''
            return 444; # "Connection Closed Without Response"
          '';
        };

        # --- Traffic metrics (VTS, Prometheus format) for Alloy ---
        # Only on the service VLAN, only for the homelab host (management
        # net, routed); not a ".${baseDomain}" vhost, so no probe / cert.
        "vts-metrics" = {
          listen = [
            {
              addr = nodes.nix-nginx.ip;
              port = 9913;
            }
          ];
          extraConfig = ''
            vhost_traffic_status off; # do not count the scrapes
            access_log off;
          '';
          locations."= /metrics".extraConfig = ''
            allow 10.60.0.0/24;
            deny all;
            vhost_traffic_status_display;
            vhost_traffic_status_display_format prometheus;
          '';
          locations."/".return = "404";
        };

        # --- Nixarr: public ---
        # Jellyfin is sensitive to these for OIDC and streaming.
        "stream.${baseDomain}" = vhost {
          locations."/" = proxy (arr 8096) ''
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_buffering off;
          '';
        };
        "audiobooks.${baseDomain}" = vhost { locations."/" = proxy (arr 9292) ""; };
        "shelfmark.${baseDomain}" = vhost { locations."/" = proxy (arr 8084) ""; };
        "requests.${baseDomain}" = vhost { locations."/" = proxy (arr 5055) ""; };
        "musicrequests.${baseDomain}" = vhost { locations."/" = proxy (arr 8688) ""; };
        "books.${baseDomain}" = vhost {
          extraConfig = ''
            client_max_body_size 500M;   # BookDrop / web uploads
          '';
          locations."/" = proxy (arr 6060) ''
            proxy_buffering off;       # smoother epub/audio streaming
            proxy_read_timeout 600s;
            proxy_send_timeout 600s;
          '';
        };

        # --- Nixarr: LAN/VPN only (plus arrLanPlain above) ---
        "bindery.${baseDomain}" = vhost {
          lan = true;
          locations."/" = proxy (arr 8787) "";
        };
        "transmission.${baseDomain}" = vhost {
          lan = true;
          locations."/" = proxy (arr 9091) "";
        };

        "${nodes.nix-sure.fqdn}" = vhost {
          lan = true;
          locations."/" = proxy nodes.nix-sure.addr ''
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_buffering off;
          '';
        };

        "${nodes.nix-commafeed.fqdn}" = vhost {
          locations."/" = proxy nodes.nix-commafeed.addr ''
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_set_header X-Forwarded-Port 443;

            # Standard optimization for RSS feed content
            client_max_body_size 20M;
          '';
        };

        "${nodes.nix-adguard.fqdn}" = vhost {
          lan = true;
          locations."/".proxyPass = nodes.nix-adguard.addr;
        };

        "${nodes.nix-keycloak.fqdn}" = vhost {
          locations."/" = proxy nodes.nix-keycloak.addr "proxy_set_header X-Forwarded-Port 443;";
        };

        "collabora.${baseDomain}" = vhost {
          locations."/" = {
            proxyPass = "http://${nodes.nix-opencloud.ip}:9980";
            proxyWebsockets = true;
            extraConfig = ''
              proxy_set_header Host $host;
              proxy_set_header X-Real-IP $remote_addr;
              proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
              proxy_set_header X-Forwarded-Proto https; # Force https here
              proxy_hide_header X-Frame-Options;
            '';
          };
          # COOL and admin websockets
          locations."~ ^/(cool|browser)/.*ws$" = {
            proxyPass = "http://${nodes.nix-opencloud.ip}:9980";
            proxyWebsockets = true;
            extraConfig = ''
              proxy_set_header Upgrade $http_upgrade;
              proxy_set_header Connection "Upgrade";
              proxy_set_header Host $host;
              proxy_read_timeout 36000s;
            '';
          };
        };

        # Public for subscribers; contains admin controls too.
        "${nodes.nix-listmonk.fqdn}" = vhost {
          http2 = false;
          # per location: a location's own proxy_set_header drops the server's
          locations."/" = proxy nodes.nix-listmonk.addr "proxy_set_header X-Forwarded-Port $server_port;";
          # media/template uploads
          locations."/uploads" = proxy nodes.nix-listmonk.addr ''
            proxy_set_header X-Forwarded-Port $server_port;
            client_max_body_size 100M;
          '';
        };

        "${nodes.nix-grafana.fqdn}" = vhost {
          http2 = true;
          locations."/" = proxy nodes.nix-grafana.addr "proxy_set_header X-Forwarded-Port 443;";
        };

        # Settings follow the Immich reverse-proxy docs.
        "${nodes.nix-immich.fqdn}" = vhost {
          extraConfig = ''
            client_max_body_size 50000M;
            proxy_request_buffering off;
            client_body_buffer_size 1024k;
          '';
          locations."/" = {
            proxyPass = nodes.nix-immich.addr;
            proxyWebsockets = true;
            extraConfig = ''
              # These are the 4 headers the doc says MUST be forwarded
              proxy_set_header Host $host;
              proxy_set_header X-Real-IP $remote_addr;
              proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
              proxy_set_header X-Forwarded-Proto $scheme;

              # Timeouts from the doc
              proxy_read_timeout 600s;
              proxy_send_timeout 600s;
              send_timeout 600s;

              # The doc uses proxy_redirect off
              proxy_redirect off;
            '';
          };
        };

        # --- GitHub webhooks → nix-hooks (services/hooks) ---
        # Public (GitHub calls it); nix-hooks checks the signature.
        "${nodes.nix-hooks.fqdn}" =
          let
            hook = proxy nodes.nix-hooks.addr ''
              client_max_body_size 25m;
              limit_except POST { deny all; }
            '';
          in
          vhost {
            locations."= /hooks/deploy" = hook;
            locations."= /hooks/preview" = hook;
            locations."/".return = "444";
          };

        "${nodes.nix-hedgedoc.fqdn}" = vhost {
          http2 = true;
          locations."/" = proxy nodes.nix-hedgedoc.addr "";
          locations."/socket.io/" = proxy nodes.nix-hedgedoc.addr ''
            proxy_set_header Upgrade ''$http_upgrade;
            proxy_set_header Connection ''$connection_upgrade;
          '';
        };

        "${nodes.nix-paperless.fqdn}" = vhost {
          lan = true;
          locations."/" = proxy nodes.nix-paperless.addr "";
        };

        # Whatever Claude serves on nix-claude:8765 (its own web apps), over
        # HTTPS so PWAs/service workers work. LAN/VPN only: no auth in front.
        "${nodes.nix-claude.fqdn}" = vhost {
          lan = true;
          locations."/" = proxy "http://${nodes.nix-claude.ip}:8765" "";
        };

        "${nodes.nix-homebox.fqdn}" = vhost {
          lan = true;
          extraConfig = ''
            client_max_body_size 100M; # attachments, matches HBOX_WEB_MAX_FILE_UPLOAD
          '';
          locations."/" = proxy nodes.nix-homebox.addr "";
        };

        # Start page; oauth2-proxy in the container does the Keycloak login
        "${nodes.nix-homepage.fqdn}" = vhost {
          # Session cookie holds Keycloak's tokens (incl. groups), several KB
          # of Set-Cookie: the default 4k/8k header buffer is too small
          locations."/" = proxy nodes.nix-homepage.addr ''
            proxy_buffer_size 128k;
            proxy_buffers 4 256k;
            proxy_busy_buffers_size 256k;
          '';
        };

        "${nodes.nix-vikunja.fqdn}" = vhost {
          extraConfig = ''
            client_max_body_size 20M; # task attachments, matches files.maxsize
          '';
          locations."/" = proxy nodes.nix-vikunja.addr "";
        };

        # Matrix: Element Web on /, the homeserver's APIs proxied
        "${nodes.nix-matrix.fqdn}" = vhost {
          root = element;
          extraConfig = ''
            client_max_body_size 50M;
            add_header X-Frame-Options SAMEORIGIN;
            add_header X-Content-Type-Options nosniff;
            add_header Content-Security-Policy "frame-ancestors 'self'";
          '';
          locations."/_matrix" = proxy nodes.nix-matrix.addr "proxy_read_timeout 120s;";
          locations."/_continuwuity" = proxy nodes.nix-matrix.addr "";
          locations."/.well-known/matrix" = proxy nodes.nix-matrix.addr "";
        };

        "${nodes.nix-trek.fqdn}" = vhost {
          extraConfig = ''
            client_max_body_size 100M; # photos, documents, GPX/KML imports
          '';
          locations."/" = proxy nodes.nix-trek.addr "";
        };

        "${nodes.nix-kitchenowl.fqdn}" = vhost {
          extraConfig = ''
            client_max_body_size 32M; # recipe photos (the app's own limit)
          '';
          locations."/" = proxy nodes.nix-kitchenowl.addr "";
          # MCP is for the Claude bot only, which talks to the container
          locations."/mcp".return = "404";
        };

        # Notes; SilverBullet does the Keycloak login itself (built-in SSO,
        # configured from Nix, services/silverbullet)
        "${nodes.nix-silverbullet.fqdn}" = vhost {
          extraConfig = ''
            client_max_body_size 100M; # attachments
          '';
          locations."/" = proxy nodes.nix-silverbullet.addr "";
        };

        # draw.io editor, embedded by OpenCloud's draw.io app (iframe from
        # opencloud.<domain> only). Public like OpenCloud: static files, the
        # diagrams themselves stay in OpenCloud (postMessage).
        "drawio.${baseDomain}" = vhost {
          root = drawio;
          extraConfig = ''
            add_header Content-Security-Policy "frame-ancestors 'self' https://opencloud.${baseDomain}" always;
            add_header X-Content-Type-Options nosniff always;
          '';
          locations."/".extraConfig = "index index.html;";
          locations."= /js/PreConfig.js".alias = drawioPreConfig;
        };

        # Speed test between a LAN/VPN client and the homelab (OpenSpeedTest,
        # static files from the store). Download = GET /downloading (30 MB of
        # random data), upload = POST /upload (body discarded, 405 -> 200).
        # HTTP/1.1 only: over HTTP/2 nginx answers the POST before the body
        # has arrived and uploads look impossibly fast (upstream's note).
        "openspeedtest.${baseDomain}" = vhost {
          lan = true; # internet-wide it would just be free bandwidth
          http2 = false;
          root = openspeedtest;
          extraConfig = ''
            client_max_body_size 35m;
            error_page 405 =200 $uri;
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
        };

        # --- Home Assistant + add-ons ---
        "${nodes.nix-homeassistant.fqdn}" = vhost {
          lan = true;
          locations."/" = commonProxy // {
            proxyPass = nodes.nix-homeassistant.addr;
            proxyWebsockets = true;
            extraConfig = ''
              proxy_set_header Upgrade $http_upgrade;
              proxy_set_header Connection $connection_upgrade;
              proxy_set_header Host $server_name;
              proxy_redirect http:// https://;
              proxy_buffering off;
              proxy_set_header X-Real-IP $remote_addr;
              proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
              proxy_set_header X-Forwarded-Proto $scheme;
              add_header Strict-Transport-Security "max-age=15552000; includeSubDomains" always;
            '';
          };
          # Redirect from the content phase (try_files misses -> error_page),
          # not `return`, which would run before the LAN allow/deny above.
          # (error_page here replaces the server's, so lanOnly's 403 one again)
          locations."/login".extraConfig = ''
            error_page 403 =444 /;
            error_page 404 =301 ${nodes.nix-homeassistant.url}/auth/oidc/welcome;
            try_files /nonexistent =404;
          '';
        };
        "matter.${baseDomain}" = hassAddon 5580;
        "otbr.${baseDomain}" = hassAddon 8082;
        "musicassistant.${baseDomain}" = vhost {
          lan = true;
          locations."/" = commonProxy // {
            proxyPass = hass 8095;
            proxyWebsockets = true;
            extraConfig = ''
              proxy_set_header Host $server_name;
              proxy_redirect http:// https://;
              proxy_buffering off;
              proxy_set_header X-Real-IP $remote_addr;
              proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
              proxy_set_header X-Forwarded-Proto $scheme;
              proxy_read_timeout 3600s;
              proxy_send_timeout 3600s;
              add_header Strict-Transport-Security "max-age=15552000; includeSubDomains" always;
            '';
          };
        };

        # --- atproto PDS (Tranquil) ---
        # Must stay public (no lanOnly): relays, appviews and OAuth clients such as
        # tangled.org reach it from the internet. User handles are subdomains
        # (<name>.pds.<domain>) and resolve via /.well-known/atproto-did on the
        # same backend, hence the wildcard alias.
        "${nodes.nix-tranquil.fqdn}" = vhost {
          serverAliases = [ "*.${nodes.nix-tranquil.fqdn}" ];
          extraConfig = ''
            # Blob uploads and repo imports (Tranquil accepts imports up to 1 GiB).
            client_max_body_size 1G;
            proxy_request_buffering off;
          '';
          locations."/" = proxy nodes.nix-tranquil.addr ''
            # com.atproto.sync.subscribeRepos is a long-lived websocket that
            # relays hold open; a quiet single-user PDS would hit nginx's
            # default 60s read timeout and get disconnected over and over.
            proxy_read_timeout 3600s;
            proxy_send_timeout 3600s;
          '';
        };

        # --- NetBird (layout of upstream's infrastructure_files/nginx.tmpl.conf) ---
        "${nodes.nix-netbird.fqdn}" =
          let
            nb = port: "${nodes.nix-netbird.ip}:${toString port}";
            # long-lived gRPC streams of every peer
            grpc = port: {
              extraConfig = ''
                client_body_timeout 1d;
                grpc_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
                grpc_set_header X-Real-IP $remote_addr;
                grpc_pass grpc://${nb port};
                grpc_read_timeout 1d;
                grpc_send_timeout 1d;
                grpc_socket_keepalive on;
              '';
            };
            ws = port: proxy "http://${nb port}" ''
              proxy_read_timeout 1d;
              proxy_send_timeout 1d;
            '';
          in
          vhost {
            extraConfig = ''
              client_header_timeout 1d;
            '';
            locations."/" = proxy "http://${nb 80}" "";
            locations."/api" = proxy "http://${nb 8011}" "";
            locations."/management.ManagementService/" = grpc 8011;
            locations."/ws-proxy/management" = ws 8011;
            locations."/signalexchange.SignalExchange/" = grpc 8012;
            locations."/ws-proxy/signal" = ws 8012;
            locations."/relay" = ws 33080;
          };

        "${nodes.nix-opencloud.fqdn}" = vhost {
          http2 = false;
          extraConfig = ''
            client_max_body_size 50000M;
            proxy_buffering off;
            proxy_request_buffering off;
            proxy_read_timeout 3600s;
            proxy_send_timeout 3600s;
            keepalive_requests 100000;
            keepalive_timeout 5m;
            http2_max_concurrent_streams 512;
            proxy_next_upstream off;
          '';
          locations."/" = {
            proxyPass = nodes.nix-opencloud.addr;
            proxyWebsockets = true;
            # here, not on the server: the location's headers drop the server's
            extraConfig = commonProxy.extraConfig + "proxy_set_header X-Forwarded-Port 443;\n";
          };
        };

        # --- Non-container hosts ---
        "openwrt.${baseDomain}" = vhost {
          lan = true;
          locations."/".proxyPass = "http://10.60.1.1";
        };
        "${nodes.nix-unifi-controller.fqdn}" = vhost {
          lan = true;
          locations."/" =
            proxy "https://${nodes.nix-unifi-controller.ip}:${toString nodes.nix-unifi-controller.port}" "";
        };
      };
  };

  # ... (ACME and Firewall remain the same) ...
  security.acme = {
    acceptTerms = true;
    defaults.group = "nginx"; # This allows the nginx group to read the certs
    defaults.enableDebugLogs = true;
    # P-384 instead of the default P-256 (ec256); see NSA PQC advisory 2026-12.
    # Changing keyType changes the cert hash, so the next acme run re-issues.
    defaults.keyType = "ec384";
    certs."${baseDomain}" = {
      extraDomainNames = [
        "*.${baseDomain}"
        "*.${nodes.nix-tranquil.fqdn}"
      ];
      dnsProvider = "inwx";
      email = "acme@hackler.io";

      # This ensures Nginx reloads whenever the certificate is renewed
      reloadServices = [ "nginx.service" ];

      environmentFile = config.sops.templates."acme-inwx-env.env".path;
      dnsAuthoritativePropagationCheck = false;
      dnsRecursivePropagationCheck = false;
    };
  };
  networking.firewall.allowedTCPPorts = [
    80
    443
  ];
}
