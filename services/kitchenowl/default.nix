# KitchenOwl: shopping lists, recipes, meal planner, expenses
# (https://github.com/TomBursch/kitchenowl). Public at kitchenowl.<domain>
# (nix-nginx), login only via Keycloak (client "kitchenowl"; the mobile apps
# use the same server URL and "Sign in with OIDC"). No NixOS package, so the
# all-in-one upstream image (web app + API on 8080) runs under Docker in this
# container (privileges in hosts/homelab/containers.nix), pinned by digest:
# `nix run .#update-images`.
#
# Data: Postgres on nix-postgres (database + role "kitchenowl"), uploads
# under /var/lib/kitchenowl (container root, borg backs it up).
#
# Secrets:
#   secrets.enc.yaml   jwt-secret   signs sessions and the bot's token;
#                                   changing it logs everyone out (the bot
#                                   gets a new token by itself)
#   oidc.enc.yaml      kitchenowl   Keycloak client secret
#   postgres.enc.yaml  password     DB password
#
# MCP for the Claude bot (services/claude), no clicking: KitchenOwl's
# built-in MCP server (/mcp, KITCHENOWL_MCP_ENABLED) takes a long-lived
# access token, a JWT that only KitchenOwl can sign. kitchenowl-mcp-setup
# makes one for `mcpUser` (inside the app, like Settings → Sessions → long-lived
# token) and drops it into a root-only directory the host shares with
# nix-claude (hosts/homelab/containers.nix), which picks it up on start and
# restarts when it changes. That user must have logged in once (and be in
# the household the bot should see); until then the unit retries. Hourly it
# checks the token still exists (revoked in the UI -> a new one).
# /mcp is not exposed publicly (nix-nginx), the bot goes to the container.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (config.homelab) nodes sso;
  self = nodes.nix-kitchenowl;
  pg = nodes.nix-postgres;

  images = lib.importJSON ./images.json;
  image = name: let i = images.${name}; in "${i.image}:${i.tag}@${i.digest}";

  stateDir = "/var/lib/kitchenowl";

  # KitchenOwl username (= Keycloak preferred_username) the bot works as;
  # also made server admin (onboarding, which would create one, is off)
  mcpUser = "johann";
  mcpTokenName = "claude (homelab, managed by nix)";
  # Household language (code from SUPPORTED_LANGUAGES in KitchenOwl's
  # config.py): names of the built-in items/categories and the target
  # language of recipe import. The UI follows the browser/phone instead.
  householdLanguage = "de";

  # Runs inside the app container: every household whose language differs is
  # switched and gets that language's items/categories (built-in ones are
  # renamed, your own stay; the app only lets you pick it once, at creation)
  setLanguage = ''
    import sys
    from app import app
    from app.models import Household
    from app.service.import_language import importLanguage
    lang = sys.argv[1]
    with app.app_context():
        for h in Household.query.all():
            if h.language != lang:
                print(f"household {h.id} ({h.name}): {h.language} -> {lang}")
                h.language = lang
                h.save()
                importLanguage(h.id, lang)
  '';

  # host directory shared with nix-claude (hosts/homelab/containers.nix)
  handoff = "/run/claude-handoff";

  # Runs inside the app container: prints "TOKEN:<jwt>". Keeps the token
  # from stdin while it is valid, still registered and the user's; otherwise
  # replaces this name's tokens by a new one. Makes the user server admin.
  # Exit 3 = user not there yet.
  mintToken = ''
    import os, sys
    from app import app, db
    from app.models import Token, User
    from flask_jwt_extended import decode_token

    def done(code, out=None):
        if out:
            print("TOKEN:" + out)
        sys.stdout.flush()
        os._exit(code)  # the app's scheduler thread must not keep us alive

    username, name = sys.argv[1], sys.argv[2]
    old = sys.stdin.read().strip()
    with app.app_context():
        user = User.find_by_username(username)
        if user is None:
            done(3)
        if not user.admin:
            user.admin = True
            user.save()
        if old:
            try:
                claims = decode_token(old)
                t = Token.find_by_jti(claims["jti"])
                if t and t.type == "llt" and t.user_id == user.id and claims["sub"] == str(user.id):
                    done(0, old)
            except Exception:
                pass
        for t in Token.query.filter_by(user_id=user.id, type="llt", name=name).all():
            db.session.delete(t)
        db.session.commit()
        token, _ = Token.create_longlived_token(user, name)
        done(0, token)
  '';
in
{
  sops.defaultSopsFile = ./secrets.enc.yaml;
  # root-only: read by docker (as root) via --env-file
  sops.secrets =
    let
      root = {
        owner = "root";
        mode = "0400";
        restartUnits = [ "docker-kitchenowl.service" ];
      };
    in
    {
      "jwt-secret" = root;
      "oidc-client-secret" = root // {
        sopsFile = ./oidc.enc.yaml;
        key = "kitchenowl";
      };
      "pg-password" = root // {
        sopsFile = ./postgres.enc.yaml;
        key = "password";
      };
    };

  sops.templates."kitchenowl.env" = {
    owner = "root";
    mode = "0400";
    restartUnits = [ "docker-kitchenowl.service" ];
    content = ''
      JWT_SECRET_KEY=${config.sops.placeholder."jwt-secret"}
      OIDC_CLIENT_SECRET=${config.sops.placeholder."oidc-client-secret"}
      DB_PASSWORD=${config.sops.placeholder."pg-password"}
    '';
  };

  # Docker's containerd image store can't extract some layers inside the
  # nspawn container; the classic overlay2 graph driver works (as nix-trek).
  virtualisation.docker = {
    enable = true;
    daemon.settings.features.containerd-snapshotter = false;
    autoPrune = {
      enable = true; # old images after an update-images bump
      flags = [ "--all" ];
    };
  };

  # The entrypoint chowns it to its `kitchenowl` user (uid 1000)
  systemd.tmpfiles.rules = [
    "d ${stateDir} 0750 1000 1000 -"
  ];

  virtualisation.oci-containers = {
    backend = "docker";
    containers.kitchenowl = {
      image = image "kitchenowl";
      autoStart = true;
      environment = {
        TZ = "Europe/Berlin";
        FRONT_URL = self.url;
        STORAGE_PATH = "/data";

        DB_DRIVER = "postgresql";
        DB_HOST = pg.ip;
        DB_PORT = toString pg.port;
        DB_NAME = "kitchenowl";
        DB_USER = "kitchenowl";

        # SSO only (also turns off open registration); first login creates
        # the account (username = preferred_username)
        OIDC_ISSUER = sso.issuer;
        OIDC_CLIENT_ID = "kitchenowl";
        DISABLE_USERNAME_PASSWORD_LOGIN = "true";
        # otherwise whoever comes first on the empty, public instance creates
        # the (password) admin account; admin = `mcpUser`, set by
        # kitchenowl-mcp-setup
        DISABLE_ONBOARDING = "true";

        KITCHENOWL_MCP_ENABLED = "true";
      };
      environmentFiles = [ config.sops.templates."kitchenowl.env".path ];
      volumes = [ "${stateDir}:/data" ];
      # Host network: listens on the container's service IP directly (8080
      # is fixed in the image; 5000, uwsgi's internal socket, stays closed in
      # the firewall). Not --read-only: the entrypoint edits its wsgi.ini.
      extraOptions = [
        "--network=host"
        "--security-opt=no-new-privileges:true"
        "--cap-drop=ALL"
        "--cap-add=CHOWN"
        "--cap-add=SETUID"
        "--cap-add=SETGID"
        "--cap-add=DAC_OVERRIDE" # entrypoint (root) mkdirs in /data before chowning it
      ];
    };
  };

  # Postgres + Keycloak are up before the container starts (inventory
  # `needs`), but Docker can come up before the network is routable; the app
  # fetches the OIDC discovery document at start.
  systemd.services.docker-kitchenowl = {
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
  };

  systemd.services.kitchenowl-mcp-setup = {
    description = "KitchenOwl: long-lived MCP token for the Claude bot";
    # only from its timer: waiting for the app must not hold up the
    # container's boot (deploys wait for that)
    # not `requires`: a crashing app would stop/restart this every second;
    # the script waits for the container itself
    after = [ "docker-kitchenowl.service" ];
    wants = [ "docker-kitchenowl.service" ];
    startAt = "hourly";
    path = [
      config.virtualisation.docker.package
      pkgs.coreutils
      pkgs.gnused
    ];
    unitConfig.StartLimitIntervalSec = 0;
    serviceConfig = {
      Type = "oneshot";
      Restart = "on-failure";
      RestartSec = 60;
      UMask = "0077";
    };
    script = ''
      set -euo pipefail
      f=${handoff}/kitchenowl-token
      old=$(cat "$f" 2>/dev/null || true)
      # first start: image pull + DB migration take a while
      for i in $(seq 60); do
        [ "$(docker inspect -f '{{.State.Running}}' kitchenowl 2>/dev/null)" = true ] && break
        [ "$i" = 60 ] && { echo "container kitchenowl not running (journalctl -u docker-kitchenowl); retrying"; exit 1; }
        sleep 10
      done
      # fails while the app is still migrating -> retried in 60s
      rc=0
      out=$(printf %s "$old" | docker exec -i -u kitchenowl kitchenowl python -c ${lib.escapeShellArg mintToken} \
        ${lib.escapeShellArg mcpUser} ${lib.escapeShellArg mcpTokenName}) || rc=$?
      if [ "$rc" = 3 ]; then
        echo "KitchenOwl user ${mcpUser} does not exist yet (log in to KitchenOwl once); retrying"
        exit 1
      fi
      [ "$rc" = 0 ] || { echo "minting failed (exit $rc)"; exit 1; }
      token=$(printf '%s\n' "$out" | sed -n 's/^TOKEN://p' | tail -1)
      [ -n "$token" ] || { echo "no token in the output"; exit 1; }
      if [ "$token" = "$old" ]; then
        echo "token for ${mcpUser} still valid"
      else
        printf %s "$token" > "$f.tmp"
        mv "$f.tmp" "$f"
        echo "new token '${mcpTokenName}' for ${mcpUser} handed to nix-claude"
      fi
    '';
  };

  # households created later (no language, or another one) are caught hourly
  systemd.services.kitchenowl-language = {
    description = "KitchenOwl: household language ${householdLanguage}";
    after = [ "docker-kitchenowl.service" ];
    wants = [ "docker-kitchenowl.service" ];
    startAt = "hourly";
    path = [ config.virtualisation.docker.package ];
    unitConfig.StartLimitIntervalSec = 0;
    serviceConfig = {
      Type = "oneshot";
      Restart = "on-failure"; # app still starting/migrating
      RestartSec = 60;
    };
    script = ''
      [ "$(docker inspect -f '{{.State.Running}}' kitchenowl 2>/dev/null)" = true ] ||
        { echo "container kitchenowl not running yet"; exit 1; }
      docker exec -u kitchenowl kitchenowl python -c ${lib.escapeShellArg setLanguage} ${householdLanguage}
    '';
  };
  systemd.timers.kitchenowl-language.timerConfig.OnActiveSec = "45s";

  # 30s after boot / a deploy, then hourly
  systemd.timers.kitchenowl-mcp-setup.timerConfig.OnActiveSec = "30s";

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
