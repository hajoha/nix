{
  config,
  pkgs,
  lib,
  ...
}:

let
  inherit (config.homelab) nodes sso;
in
{
  # 1. SOPS Configuration
  sops.defaultSopsFile = ./secrets.enc.yaml;
  # Session secret: vars.env.CMD_SESSION_SECRET in ./secrets.enc.yaml.
  # OIDC client secret: ./oidc.enc.yaml key `hedgedoc` (also set in Keycloak
  # by keycloak-oidc-sync). DB password: ./postgres.enc.yaml.
  sops.secrets."pg-password" = {
    owner = "hedgedoc";
    key = "password";
    sopsFile = ./postgres.enc.yaml;
  };
  sops.secrets."oidc-client-secret" = {
    sopsFile = ./oidc.enc.yaml;
    key = "hedgedoc";
  };
  homelab.sopsEnv.hedgedoc = {
    sopsFile = ./secrets.enc.yaml;
    group = "env";
    vars = [ "CMD_SESSION_SECRET" ];
    extra = {
      CMD_DB_PASSWORD = config.sops.placeholder."pg-password";
      CMD_OAUTH2_CLIENT_ID = "hedgedoc";
      CMD_OAUTH2_CLIENT_SECRET = config.sops.placeholder."oidc-client-secret";
      CMD_OAUTH2_PROVIDERNAME = "SSO";
    };
    owner = "hedgedoc";
    restartUnits = [ "hedgedoc.service" ];
  };

  services.hedgedoc = {
    enable = true;
    # Decrypted environment file containing secrets
    environmentFile = config.sops.templates."hedgedoc.env".path;

    settings = {
      # Networking & Branding
      host = "0.0.0.0";
      port = nodes.nix-hedgedoc.port;
      domain = nodes.nix-hedgedoc.fqdn;

      # SSL handled by Nginx proxy
      protocolUseSSL = true;
      useSSL = false;
      urlAddPort = false;

      # Access Controls
      allowEmailRegister = false;
      allowGravatar = false;
      allowAnonymous = true;
      allowAnonymousEdits = true;
      allowFreeURL = true;
      disableNoteCreation = false;
      defaultPermission = "freely";

      allowOrigin = [
        "localhost"
        nodes.nix-hedgedoc.fqdn
      ];

      # Database connection using the nix-postgres node
      db = {
        database = "hedgedoc";
        dialect = "postgresql";
        host = nodes.nix-postgres.ip;
        port = nodes.nix-postgres.port;
        username = "hedgedoc";
        # Password is injected via CMD_DB_PASSWORD in environmentFile
      };

      # OAuth2 (Zitadel Integration)
      oauth2 = {
        enabled = true;
        provider = "generic";
        # Public URLs require the FQDN for browser redirects via Nginx
        baseURL = sso.issuer;
        authorizationURL = "${sso.issuer}/protocol/openid-connect/auth";
        tokenURL = "${sso.issuer}/protocol/openid-connect/token";
        userProfileURL = "${sso.issuer}/protocol/openid-connect/userinfo";
        scope = "openid email profile";

        userProfileIdAttr = "sub";
        userProfileDisplayNameAttr = "preferred_username";
        userProfileEmailAttr = "email";
        userProfileUsernameAttr = "preferred_username";
      };

      debug = false;
      email = false;
    };
  };

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
