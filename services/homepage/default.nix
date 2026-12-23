# Homepage (gethomepage.dev): start page linking every service, split into
# Public / VPN / Admin. Public at start.<domain> (nix-nginx), but only after
# a Keycloak login: oauth2-proxy (:4180, the node port) sits in front and
# Homepage itself only listens inside the container (:8082).
# Keycloak client "homepage", redirect URI https://start.<domain>/oauth2/callback
{ config, ... }:

let
  inherit (config.homelab) nodes sso domain;
  self = nodes.nix-homepage;
  homepagePort = 8082;

  # One tile. `sub` is the subdomain (or a full https:// URL); the
  # description doubles as search keywords (quicklaunch searches it).
  app = name: sub: icon: description: {
    ${name} =
      let
        href = if builtins.substring 0 8 sub == "https://" then sub else "https://${sub}.${domain}";
      in
      {
        inherit href icon description;
        # status dot, checked from this container
        siteMonitor = href + (monitorPath.${name} or "");
      };
  };

  # Homepage's monitor shows a redirect on / as down: check an endpoint
  # that answers 200 directly
  monitorPath = {
    Jellyfin = "/health";
    Seerr = "/api/v1/status";
    SilverBullet = "/.ping"; # / redirects to the login
  };

  # display order of the groups below
  order = [
    "Public"
    "Admin"
    "VPN"
  ];

  groups = {
    # Reachable from the internet (most still ask for the Keycloak login)
    Public = [
      (app "Jellyfin" "stream" "jellyfin.png" "Movies, series & music streaming · film, tv, watch, media")
      (app "Seerr" "requests" "jellyseerr.png" "Request movies & series · wishlist, add, download")
      (app "Audiobookshelf" "audiobooks" "audiobookshelf.png" "Audiobooks & podcasts · listen, hörbuch")
      (app "Grimmory" "books" "mdi-bookshelf" "E-book library & reader · epub, read, kindle")
      (app "Shelfmark" "shelfmark" "mdi-book-search" "Find & fetch books · search, download, ebook")
      (app "Immich" "photo" "immich.png" "Photos & videos · gallery, backup, albums, pictures")
      (app "OpenCloud" "opencloud" "open-cloud.png" "Files, sync & office documents · drive, share, upload")
      (app "Vikunja" "todo" "vikunja.png" "Tasks, ideas & projects · todo, kanban, reminders")
      (app "TREK" "trek" "mdi-airplane" "Trip planning · travel, itinerary, map, packing list")
      (app "KitchenOwl" "kitchenowl" "kitchenowl.png" "Shopping list, recipes & meal plan · groceries, einkaufen, cooking")
      (app "Chat" "chat" "element.png" "Matrix chat (Element), also @claude · messages, rooms, matrix")
      (app "SilverBullet" "notes" "silverbullet.png" "Markdown notes & knowledge base · wiki, journal, pkm")
      (app "HedgeDoc" "hedgedoc" "hedgedoc.png" "Collaborative markdown notes · pad, write, share")
      (app "CommaFeed" "rss" "commafeed.png" "RSS feed reader · news, blogs, subscribe")
      (app "Account" "${nodes.nix-keycloak.url}/realms/${sso.realm}/account" "keycloak.png"
        "Your login: password, 2FA, sessions · sso, profile, security"
      )
    ];

    # LAN or VPN (NetBird) only
    VPN = [
      (app "Home Assistant" "homeassistant" "home-assistant.png" "Smart home · lights, heating, automations, voice")
      (app "Music Assistant" "musicassistant" "music-assistant.png" "Music in every room · speakers, spotify, play")
      (app "Paperless" "paperless" "paperless-ngx.png" "Scanned documents & letters · pdf, ocr, archive, bills")
      (app "Homebox" "homebox" "homebox.png" "Home inventory · stuff, where is, warranty, boxes")
      (app "Sure" "sure" "mdi-cash-multiple" "Personal finance · budget, money, accounts, spending")
      (app "Aurral" "aurral" "mdi-music-note-plus" "Request music · artists, albums, add")
      (app "OpenSpeedTest" "openspeedtest" "openspeedtest.png" "Network speed test to the homelab · speedtest, bandwidth, wifi, ping")
      (app "Internet speed test" "https://speedtest.monitor.${domain}" "openspeedtest.png"
        "Speed test to the VPS (data centre), status-page login · speedtest, internet, bandwidth, upload"
      )
    ];

    # Infrastructure and the machinery behind the apps
    Admin = [
      (app "Keycloak" "${nodes.nix-keycloak.url}/admin/${sso.realm}/console" "keycloak.png"
        "Users, groups & SSO clients · login, oidc, identity"
      )
      (app "NetBird" "netbird" "netbird.png" "VPN peers, groups & access rules · vpn, devices, wireguard")
      (app "Grafana" "grafana" "grafana.png" "Metrics, logs & alerts · monitoring, dashboards")
      (app "Status" "https://status.monitor.${domain}" "gatus.png" "Uptime checks from outside · status, probes, down")
      (app "ntfy" "https://notify.monitor.${domain}" "ntfy.png" "Push notifications & alerts · notify, phone")
      (app "AdGuard" "adguard" "adguard-home.png" "DNS & ad blocking · dns, filter, rewrites")
      (app "OpenWrt" "openwrt" "openwrt.png" "Router & firewall · network, wifi, vlan, wireguard")
      (app "UniFi" "unifi" "unifi.png" "Access points & switches · wifi, network")
      (app "Matter Server" "matter" "mdi-hub" "Matter devices of Home Assistant · nodes, pairing")
      (app "OpenThread" "otbr" "mdi-access-point-network" "Thread border router · thread, mesh")
      (app "Listmonk" "${nodes.nix-listmonk.url}/admin" "listmonk.png" "Newsletter admin · mail, subscribers, campaigns")
      (app "Radarr" "radarr" "radarr.png" "Movie downloads · film, library")
      (app "Sonarr" "sonarr" "sonarr.png" "Series downloads · tv, episodes")
      (app "Lidarr" "lidarr" "lidarr.png" "Music downloads · albums, artists")
      (app "Bazarr" "bazarr" "bazarr.png" "Subtitles · srt, languages")
      (app "Prowlarr" "prowlarr" "prowlarr.png" "Indexers for the *arrs · trackers, usenet")
      (app "Profilarr" "profilarr" "mdi-tune-variant" "Quality profiles for the *arrs · formats")
      (app "SABnzbd" "sabnzbd" "sabnzbd.png" "Usenet downloads · nzb, queue")
      (app "Transmission" "transmission" "transmission.png" "Torrent downloads · bittorrent, queue")
      (app "Bitmagnet" "bitmagnet" "mdi-magnet" "DHT torrent search · index, crawl")
    ];
  };
in
{
  sops.defaultSopsFile = ./secrets.enc.yaml;
  # read via LoadCredential, so root-only is enough
  # Keycloak client "homepage" (set there by keycloak-oidc-sync)
  sops.secrets."oidc-client-secret" = {
    sopsFile = ./oidc.enc.yaml;
    key = "homepage";
  };
  sops.secrets."cookie-secret" = { }; # 32 random bytes: openssl rand -hex 16

  services.oauth2-proxy = {
    enable = true;
    provider = "keycloak-oidc";
    clientID = "homepage";
    clientSecretFile = config.sops.secrets."oidc-client-secret".path;
    cookie.secretFile = config.sops.secrets."cookie-secret".path;
    oidcIssuerUrl = sso.issuer;
    redirectURL = "${self.url}/oauth2/callback";
    email.domains = [ "*" ]; # every Keycloak user
    httpAddress = "http://0.0.0.0:${toString self.port}";
    reverseProxy = true; # behind nix-nginx
    trustedProxyIP = [ nodes.nix-nginx.ip ]; # only it may set X-Forwarded-*
    upstream = [ "http://127.0.0.1:${toString homepagePort}" ];
    extraConfig = {
      code-challenge-method = "S256"; # Keycloak client may require PKCE
      skip-provider-button = true; # straight to Keycloak
    };
  };

  services.homepage-dashboard = {
    enable = true;
    listenPort = homepagePort;
    # oauth2-proxy passes the Host header through
    allowedHosts = self.fqdn;

    settings = {
      title = "hackler.io";
      theme = "dark";
      color = "slate";
      headerStyle = "clean";
      statusStyle = "dot";
      hideVersion = true;
      quicklaunch = {
        searchDescriptions = true; # type a keyword, e.g. "photos"
        hideInternetSearch = true;
      };
      # one tab per group, in `order` (a list: a Nix attrset would be
      # alphabetical); the tab is in the URL, e.g. start.<domain>/#admin
      layout = map (g: {
        ${g} = {
          tab = g;
          style = "row";
          columns = 4;
        };
      }) order;
    };

    widgets = [
      {
        datetime = {
          text_size = "xl";
          format = {
            dateStyle = "long";
            timeStyle = "short";
          };
        };
      }
    ];

    services = map (g: { ${g} = groups.${g}; }) order;
  };

  # Firewall ports come from the inventory (tcp/udp in nodes.nix); only
  # oauth2-proxy is open, Homepage stays container-local.
  system.stateVersion = "25.11";
}
