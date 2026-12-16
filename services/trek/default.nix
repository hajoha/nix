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
#   oidc.enc.yaml      trek            Keycloak client secret
#   postgres.enc.yaml  password        DB password (alphanumeric: it goes
#                                      into TREK_DB_URL unescaped)
{ config, lib, ... }:

let
  inherit (config.homelab) nodes sso;
  self = nodes.nix-trek;
  pg = nodes.nix-postgres;

  images = lib.importJSON ./images.json;
  image = name: let i = images.${name}; in "${i.image}:${i.tag}@${i.digest}";

  stateDir = "/var/lib/trek";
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

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
