# Vikunja: tasks, ideas (kanban), reminders. Public at todo.<domain>
# (nix-nginx), login only via Keycloak (client "vikunja", see
# docs/services.md). Home Assistant reads/writes the task lists over CalDAV
# (todo entities, voice "add … to my <list> list").
{ config, ... }:

let
  inherit (config.homelab) nodes sso;
  self = nodes.nix-vikunja;
in
{
  sops.defaultSopsFile = ./secrets.enc.yaml;
  # root-only: systemd reads the EnvironmentFile before DynamicUser kicks in
  sops.secrets =
    let
      root = {
        owner = "root";
        mode = "0400";
      };
    in
    {
      # Keycloak client "vikunja" (set there by keycloak-oidc-sync)
      "oidc-client-secret" = root // {
        sopsFile = ./oidc.enc.yaml;
        key = "vikunja";
      };
      "service-secret" = root; # signs JWTs; random default = logout on every restart
      "pg-password" = root // {
        sopsFile = ./postgres.enc.yaml;
        key = "password";
      };
    };

  # Vikunja maps VIKUNJA_<PATH> onto config keys; the provider key
  # ("keycloak") has to exist in config.yaml for its env var to be read.
  sops.templates."vikunja.env" = {
    owner = "root";
    mode = "0400";
    content = ''
      VIKUNJA_SERVICE_SECRET=${config.sops.placeholder."service-secret"}
      VIKUNJA_DATABASE_PASSWORD=${config.sops.placeholder."pg-password"}
      VIKUNJA_AUTH_OPENID_PROVIDERS_KEYCLOAK_CLIENTSECRET=${
        config.sops.placeholder."oidc-client-secret"
      }
    '';
  };

  services.vikunja = {
    enable = true;
    address = "0.0.0.0";
    inherit (self) port;
    frontendScheme = "https";
    frontendHostname = self.fqdn;
    environmentFiles = [ config.sops.templates."vikunja.env".path ];

    # Database on nix-postgres (no TLS on the service VLAN)
    database = {
      type = "postgres";
      host = "${nodes.nix-postgres.ip}:${toString nodes.nix-postgres.port}";
      user = "vikunja";
      database = "vikunja";
    };

    settings = {
      database.sslmode = "disable";
      service = {
        timezone = "Europe/Berlin";
        enablecaldav = true;
        # OIDC creates the account on the first login regardless
        enableregistration = false;
      };
      files.maxsize = "20MB"; # nginx allows the same

      # SSO only. Keycloak redirect URI: https://todo.<domain>/auth/openid/keycloak
      auth.local.enabled = false;
      auth.openid = {
        enabled = true;
        providers.keycloak = {
          name = "Keycloak";
          authurl = sso.issuer;
          logouturl = "${sso.issuer}/protocol/openid-connect/logout";
          clientid = "vikunja";
          scope = "openid email profile";
        };
      };
    };
  };

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
