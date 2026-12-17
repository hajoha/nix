{
  config,
  pkgs,
  lib,
  ...
}:

let
  inherit (config.homelab) nodes;
  flathunter = pkgs.callPackage ./package.nix { };

  # Non-secret configuration. This is rendered through a sops template below
  # rather than pkgs.formats.yaml, because the apprise URL carries the Matrix
  # bot's access token and must not land in the world-readable Nix store.
  settings = {
    verbose = false;

    loop = {
      active = true;
      # Kleinanzeigen will rate-limit your IP below ~600s. 900 is polite.
      sleeping_time = 900;
      random_jitter = true;
    };

    database_location = "/var/lib/flathunter";

    # Configure the search on each portal in your browser, then paste the
    # result URL here. Sort by newest — most crawlers only read page 1.
    # Criteria: >= 2 rooms; Berlin west <= 650 warm, Falkensee <= 700 cold.
    urls = [
      # ImmoScout24 saved searches (crawled via the mobile API, all pages)
      # Falkensee, 5 km radius, <= 700 cold
      "https://www.immobilienscout24.de/Suche/radius/wohnung-mieten?centerofsearchaddress=Havelland%20(Kreis);;;;;Falkensee;&numberofrooms=2.0-&price=-700.0&pricetype=rentpermonth&geocoordinates=52.56501;13.08367;5.0&saveSearchId=202118375&enteredFrom=saved_search"
      # Charlottenburg-Wilmersdorf, Steglitz-Zehlendorf, Schöneberg; <= 650 warm
      "https://www.immobilienscout24.de/Suche/de/berlin/berlin/wohnung-mieten?numberofrooms=2.0-&price=-650.0&pricetype=calculatedtotalrent&geocodes=1100000004,110000000702,1100000006&saveSearchId=202117828&enteredFrom=saved_search"
      # Charlottenburg-Wilmersdorf; <= 650 warm
      "https://www.immobilienscout24.de/Suche/de/berlin/berlin/charlottenburg-wilmersdorf/wohnung-mieten?numberofrooms=2.0-&price=-650.0&pricetype=calculatedtotalrent&saveSearchId=202117824&enteredFrom=saved_search"

      # Similar searches
      # ImmoScout24 Spandau (between Falkensee and Charlottenburg); <= 650 warm
      "https://www.immobilienscout24.de/Suche/de/berlin/berlin/spandau/wohnung-mieten?numberofrooms=2.0-&price=-650.0&pricetype=calculatedtotalrent&sorting=2"
      # ImmoScout24 around Falkensee, wider: 10 km (Dallgow, Brieselang, Schönwalde, Spandau)
      "https://www.immobilienscout24.de/Suche/radius/wohnung-mieten?centerofsearchaddress=Havelland%20(Kreis);;;;;Falkensee;&numberofrooms=2.0-&price=-700.0&pricetype=rentpermonth&geocoordinates=52.56501;13.08367;10.0&sorting=2"
      # WG-Gesucht, whole flats in Berlin, <= 650, >= 2 rooms
      "https://www.wg-gesucht.de/wohnungen-in-Berlin.8.2.1.0.html?offer_filter=1&city_id=8&sort_order=0&noDeact=1&categories%5B%5D=2&rMax=650&rmMin=2"
      # Kleinanzeigen Spandau, <= 650 (its room filter does not work: min_rooms below does that)
      "https://www.kleinanzeigen.de/s-wohnung-mieten/spandau/preis::650/c203l3430"
    ];

    # Applied to every URL above.
    filters = {
      min_rooms = 2;
      max_price = 700;
      excluded_titles = [
        "(?i)zwischenmiete"
        "(?i)tausch"
        "(?i)möbliert"
      ];
    };

    message = ''
      {title}
      Zimmer: {rooms}
      Größe: {size}
      Preis: {price}
      Ort: {address}
      {url}
    '';
    title = "{crawler}: {title}";

    notifiers = [ "apprise" ];
    apprise_notify_with_images = true;
    apprise_image_limit = 6;

    captcha = {
      # If you crawl ImmoScout24, add a capmonster secret and splice its
      # placeholder into the template below, next to the apprise URL.
      # Chromium inside an unprivileged LXC cannot use its own sandbox.
      driver_arguments = [
        "--headless=new"
        "--no-sandbox"
        "--disable-dev-shm-usage"
        "--disable-gpu"
      ];
    };
  };

  # JSON is a subset of YAML, so flathunter's yaml.safe_load reads this fine.
  configFile = config.sops.templates."config.yaml".path;
in
{
  # 1. SOPS Configuration
  # matrix-url: the full apprise Matrix URL of the bot account and room, e.g.
  #   matrixs://<access-token>@matrix.example.org/!roomid:example.org
  #   matrixs://<bot-user>:<password>@matrix.example.org/#flats:example.org
  # The bot account must be invited to (and have joined) the room.
  sops.defaultSopsFile = ./secrets.enc.yaml;
  sops.secrets."matrix-url" = { };

  sops.templates."config.yaml" = {
    owner = "flathunter";
    content = builtins.toJSON (
      settings
      // {
        apprise = [ config.sops.placeholder."matrix-url" ];
      }
    );
  };

  users.users.flathunter = {
    isSystemUser = true;
    group = "flathunter";
    home = "/var/lib/flathunter";
  };
  users.groups.flathunter = { };

  systemd.services.flathunter = {
    description = "Flathunter rental listing bot";
    wantedBy = [ "multi-user.target" ];
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];

    environment = {
      HOME = "/var/lib/flathunter";
      PYTHONUNBUFFERED = "1";
      FLATHUNTER_DATABASE_LOCATION = "/var/lib/flathunter";
      FLATHUNTER_HEADLESS_BROWSER = "1";
    };

    serviceConfig = {
      ExecStart = "${lib.getExe flathunter} --config ${configFile}";

      User = "flathunter";
      Group = "flathunter";
      StateDirectory = "flathunter";
      StateDirectoryMode = "0750";
      WorkingDirectory = "/var/lib/flathunter";

      # It crawls in a loop and dies on transient network errors; just come back.
      Restart = "on-failure";
      RestartSec = 60;

      # Hardening. If Chromium misbehaves, relax MemoryDenyWriteExecute and
      # RestrictNamespaces first — the renderer needs both.
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ProtectKernelTunables = true;
      ProtectControlGroups = true;
      RestrictSUIDSGID = true;
      LockPersonality = true;
      SystemCallArchitectures = "native";
    };
  };

  # --- Optional: the Flask web UI -----------------------------------------
  # Only worth it if you want to manage searches from a browser. Its login is
  # the Telegram widget, which needs a public hostname — so it would have to go
  # through nix-nginx, and it is Telegram-bound even though notifications are not.
  #
  # systemd.services.flathunter-web = {
  #   description = "Flathunter web interface";
  #   wantedBy = [ "multi-user.target" ];
  #   after = [ "network-online.target" ];
  #   environment = {
  #     HOME = "/var/lib/flathunter";
  #     FLATHUNTER_WEBSITE_DOMAIN = nodes.nix-flathunter.fqdn;
  #   };
  #   serviceConfig = {
  #     ExecStart = "${flathunter}/bin/flathunter-web --config ${configFile}";
  #     User = "flathunter";
  #     Group = "flathunter";
  #     StateDirectory = "flathunter";
  #     Restart = "on-failure";
  #   };
  # };

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
