# TREK: collaborative travel planner (https://github.com/liketrek/TREK).
# Public at trek.<domain> (nix-nginx), login only via Keycloak (client
# "trek"; group trek-admins = TREK admin). No NixOS package, so the upstream
# image runs under Docker in this container (privileges in
# hosts/homelab/containers.nix), pinned by digest: `nix run .#update-images`.
#
# Data: Postgres on nix-postgres (database + role "trek"), uploads and
# TREK's own files under /var/lib/trek (container root, borg backs it up).
#
# Secrets:
#   secrets.enc.yaml   encryption-key  at-rest key for stored API keys etc.;
#                                      `openssl rand -hex 32`, never rotate
#                                      (TREK's migrate-encryption script only)
#                      unsplash-access-key  Unsplash "Access Key" (not the
#                                      Secret Key; free app at
#                                      unsplash.com/developers) for cover/place
#                                      image search; the anonymous endpoint
#                                      refuses this server. Overrides (and
#                                      locks) Admin → Settings → API Keys.
#                      mcp-token-hash  sha256 of the Claude bot's TREK token
#                                      (the token itself: services/claude
#                                      trek-token); both set by the one-liner
#                                      in CLAUDE.md
#   oidc.enc.yaml      trek            Keycloak client secret
#   postgres.enc.yaml  password        DB password (alphanumeric: it goes
#                                      into TREK_DB_URL unescaped)
#
# MCP for the Claude bot (services/claude), no clicking: trek-mcp-setup turns
# on the MCP addon and registers the bot's static token for `mcpUser` straight
# in TREK's database (TREK has no env var for either). That user must have
# logged in once; until then the unit retries.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (config.homelab) nodes sso;
  self = nodes.nix-trek;
  pg = nodes.nix-postgres;

  images = lib.importJSON ./images.json;
  image = name: let i = images.${name}; in "${i.image}:${i.tag}@${i.digest}";

  stateDir = "/var/lib/trek";

  # TREK username (Keycloak preferred_username) the bot works as
  mcpUser = "johann";
  mcpTokenName = "claude (homelab, managed by nix)";
in
{
  sops.defaultSopsFile = ./secrets.enc.yaml;
  # root-only: read by docker (as root) via --env-file
  sops.secrets =
    let
      root = {
        owner = "root";
        mode = "0400";
        restartUnits = [ "docker-trek.service" ];
      };
    in
    {
      "encryption-key" = root;
      "mcp-token-hash" = root // {
        restartUnits = [ "trek-mcp-setup.service" ];
      };
      "unsplash-access-key" = root;
      "oidc-client-secret" = root // {
        sopsFile = ./oidc.enc.yaml;
        key = "trek";
      };
      "pg-password" = root // {
        sopsFile = ./postgres.enc.yaml;
        key = "password";
      };
    };

  sops.templates."trek.env" = {
    owner = "root";
    mode = "0400";
    restartUnits = [ "docker-trek.service" ];
    content = ''
      ENCRYPTION_KEY=${config.sops.placeholder."encryption-key"}
      UNSPLASH_ACCESS_KEY=${config.sops.placeholder."unsplash-access-key"}
      OIDC_CLIENT_SECRET=${config.sops.placeholder."oidc-client-secret"}
      TREK_DB_URL=postgres://trek:${
        config.sops.placeholder."pg-password"
      }@${pg.ip}:${toString pg.port}/trek?sslmode=disable
    '';
  };

  # Docker's containerd image store can't extract some layers inside the
  # nspawn container; the classic overlay2 graph driver works (as nix-arr).
  virtualisation.docker = {
    enable = true;
    daemon.settings.features.containerd-snapshotter = false;
    autoPrune = {
      enable = true; # old images after an update-images bump
      flags = [ "--all" ];
    };
  };

  # The image's entrypoint chowns these to its `node` user (uid 1000)
  systemd.tmpfiles.rules = [
    "d ${stateDir} 0750 root root -"
    "d ${stateDir}/data 0750 1000 1000 -"
    "d ${stateDir}/uploads 0750 1000 1000 -"
  ];

  virtualisation.oci-containers = {
    backend = "docker";
    containers.trek = {
      image = image "trek";
      autoStart = true;
      environment = {
        PORT = toString self.port;
        TZ = "Europe/Berlin";
        LOG_LEVEL = "info";
        APP_URL = self.url;
        ALLOWED_ORIGINS = self.url;
        TRUST_PROXY = "1"; # nix-nginx

        # SSO only; the first login becomes admin, then trek-admins decides
        OIDC_ISSUER = sso.issuer;
        OIDC_CLIENT_ID = "trek";
        OIDC_DISPLAY_NAME = "Keycloak";
        OIDC_ONLY = "true";
        OIDC_ADMIN_CLAIM = "groups";
        OIDC_ADMIN_VALUE = "trek-admins";
        OIDC_USERNAME_CLAIM = "preferred_username";
      };
      environmentFiles = [ config.sops.templates."trek.env".path ];
      volumes = [
        "${stateDir}/data:/app/data"
        "${stateDir}/uploads:/app/uploads"
      ];
      # Host network: listens on the container's service IP directly, no
      # Docker NAT. Hardening as in upstream's docker-compose.yml.
      extraOptions = [
        "--network=host"
        "--read-only"
        "--tmpfs=/tmp:noexec,nosuid,size=128m"
        "--security-opt=no-new-privileges:true"
        "--cap-drop=ALL"
        "--cap-add=CHOWN"
        "--cap-add=SETUID"
        "--cap-add=SETGID"
        "--cap-add=KILL"
      ];
    };
  };

  # Postgres + Keycloak are up before the container starts (inventory
  # `needs`), but Docker can come up before the network is routable.
  systemd.services.docker-trek = {
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
  };

  # Schema from TREK 5.3.0 (addons, mcp_tokens: token_hash = sha256 hex of the
  # raw "trek_…" token, kind 'mcp'). Idempotent; replaces an older token of
  # the same name when the hash changes. TREK reads both per request.
  systemd.services.trek-mcp-setup = {
    description = "TREK: MCP addon on + Claude bot token";
    wantedBy = [ "multi-user.target" ];
    # TREK creates/migrates the tables on start
    after = [ "docker-trek.service" ];
    requires = [ "docker-trek.service" ];
    path = [ pkgs.postgresql ];
    unitConfig.StartLimitIntervalSec = 0;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      Restart = "on-failure";
      RestartSec = 60;
    };
    script = ''
      set -euo pipefail
      PGPASSWORD=$(cat ${config.sops.secrets."pg-password".path})
      export PGPASSWORD PGHOST=${pg.ip} PGPORT=${toString pg.port} PGUSER=trek PGDATABASE=trek
      hash=$(tr -d '[:space:]' < ${config.sops.secrets."mcp-token-hash".path})
      [[ $hash =~ ^[0-9a-f]{64}$ ]] || { echo "mcp-token-hash is not a sha256 hex"; exit 1; }
      q() { psql -X -q -t -A -v ON_ERROR_STOP=1 "$@"; }

      for _ in $(seq 60); do
        [ "$(q -c "SELECT to_regclass('public.mcp_tokens') IS NOT NULL AND to_regclass('public.addons') IS NOT NULL")" = t ] && break
        sleep 5
      done

      q -c "UPDATE addons SET enabled = 1 WHERE id = 'mcp'"
      uid=$(q -v u=${lib.escapeShellArg mcpUser} <<'SQL'
      SELECT id FROM users WHERE username = :'u';
      SQL
      )
      if [ -z "$uid" ]; then
        echo "TREK user ${mcpUser} does not exist yet (log in to TREK once); retrying"
        exit 1
      fi
      q -v uid="$uid" -v h="$hash" -v n=${lib.escapeShellArg mcpTokenName} <<'SQL'
      DELETE FROM mcp_tokens WHERE name = :'n' AND token_hash <> :'h';
      INSERT INTO mcp_tokens (user_id, name, token_hash, token_prefix, created_at, kind, scope_mode)
      SELECT :uid, :'n', :'h', 'trek_(nix)', now(), 'mcp', 'all'
      WHERE NOT EXISTS (SELECT 1 FROM mcp_tokens WHERE token_hash = :'h');
      SQL
      echo "MCP addon on, token '${mcpTokenName}' registered for ${mcpUser} (uid $uid)"
    '';
  };

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
