{
  config,
  pkgs,
  ...
}:

let
  inherit (config.homelab) nodes;
in
{

  users.users.listmonk = {
    isSystemUser = true;
    group = "listmonk";
  };
  users.groups.listmonk = { };

  # DB password: ./postgres.enc.yaml (the one nix-postgres sets). OIDC client
  # secret: ./oidc.enc.yaml key `listmonk` (also set in Keycloak by
  # keycloak-oidc-sync). The rest: vars.listmonk-env.* in ./secrets.enc.yaml.
  sops.secrets."db-password" = {
    sopsFile = ./postgres.enc.yaml;
    key = "password";
  };
  sops.secrets."oidc-client-secret" = {
    sopsFile = ./oidc.enc.yaml;
    key = "listmonk";
  };
  homelab.sopsEnv.listmonk-env = {
    sopsFile = ./secrets.enc.yaml;
    vars = [
      "LISTMONK_auth__oidc__enabled"
      "LISTMONK_auth__oidc__auth_url"
      "LISTMONK_auth__oidc__token_url"
      "LISTMONK_auth__oidc__user_info_url"
      "LISTMONK_auth__oidc__roles_claim"
      "LISTMONK_auth__oidc__admin_role"
    ];
    extra = {
      LISTMONK_db__password = config.sops.placeholder."db-password";
      LISTMONK_auth__oidc__client_id = "listmonk"; # = inventory/oidc.nix
      LISTMONK_auth__oidc__client_secret = config.sops.placeholder."oidc-client-secret";
    };
    owner = "listmonk";
    restartUnits = [ "listmonk.service" ];
  };

  services.listmonk.database.mutableSettings = true;
  services.listmonk = {
    enable = true;

    # Static settings (config.toml)
    settings = {
      app.address = "0.0.0.0:9000";
      app.root_url = nodes.nix-listmonk.url;
      db = {
        host = nodes.nix-postgres.ip;
        port = nodes.nix-postgres.port;
        user = "listmonk";
        database = "listmonk";
        ssl_mode = "disable";
        # Password should be in secretFile as LISTMONK_db__password
      };
    };

    secretFile = config.sops.templates."listmonk-env.env".path;

    database.settings = {
      "auth.enabled" = true;
      "auth.method" = "oidc";
      smtp = [
      ];
    };
  };

  systemd.services.listmonk.serviceConfig.Environment = [
    "PGHOST=${nodes.nix-postgres.ip}"
    "PGPORT=${toString nodes.nix-postgres.port}"
    "PGUSER=listmonk"
    "PGDATABASE=listmonk"
  ];
}
