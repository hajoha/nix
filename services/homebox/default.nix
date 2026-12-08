# Homebox: home inventory. LAN/VPN only (lanOnly vhost on nix-nginx),
# login only via Keycloak (client "homebox", see docs/services.md).
{ config, ... }:

let
  inherit (config.homelab) nodes sso;
  self = nodes.nix-homebox;
in
{
  sops.defaultSopsFile = ./secrets.enc.yaml;
  # Client secret of the Keycloak client "homebox"
  # Keycloak client "homebox" (set there by keycloak-oidc-sync)
  sops.secrets."oidc-client-secret" = {
    sopsFile = ./oidc.enc.yaml;
    key = "homebox";
  };
  sops.secrets."pg-password" = {
    sopsFile = ./postgres.enc.yaml;
    key = "password";
  };

  services.homebox = {
    enable = true;

    settings = {
      HBOX_WEB_HOST = "0.0.0.0";
      HBOX_WEB_PORT = toString self.port;
      HBOX_WEB_MAX_FILE_UPLOAD = "100"; # MB, nginx allows the same

      # behind nix-nginx: take https + host from X-Forwarded-*
      HBOX_OPTIONS_TRUST_PROXY = "true";
      HBOX_OPTIONS_HOSTNAME = self.fqdn;

      # Database on nix-postgres (no TLS on the service VLAN)
      HBOX_DATABASE_DRIVER = "postgres";
      HBOX_DATABASE_HOST = nodes.nix-postgres.ip;
      HBOX_DATABASE_PORT = toString nodes.nix-postgres.port;
      HBOX_DATABASE_USERNAME = "homebox";
      HBOX_DATABASE_DATABASE = "homebox";
      HBOX_DATABASE_SSL_MODE = "disable";
      HBOX_DATABASE_SQLITE_PATH = null;

      # SSO only: OIDC creates the user on the first login, no local
      # accounts, no self-registration
      HBOX_OIDC_ENABLED = "true";
      HBOX_OIDC_ISSUER_URL = sso.issuer;
      HBOX_OIDC_CLIENT_ID = "homebox";
      HBOX_OIDC_AUTO_REDIRECT = "true";
      HBOX_OIDC_BUTTON_TEXT = "Sign in with SSO";
      HBOX_OPTIONS_ALLOW_LOCAL_LOGIN = "false";
      HBOX_OPTIONS_ALLOW_REGISTRATION = "false";
    };

    # read by systemd (LoadCredential), exported as env vars
    secrets = {
      HBOX_OIDC_CLIENT_SECRET = config.sops.secrets."oidc-client-secret".path;
      HBOX_DATABASE_PASSWORD = config.sops.secrets."pg-password".path;
    };
  };

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
