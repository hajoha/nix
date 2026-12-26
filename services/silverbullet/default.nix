# SilverBullet (silverbullet.md, >= 2.11): markdown notes / PKM,
# offline-capable PWA, public at notes.<domain> (nix-nginx). Login
# only via its built-in OIDC SSO against Keycloak (client "silverbullet",
# callback /.auth/central/oidc/callback, inventory/oidc.nix). No auth proxy
# in front: upstream warns it breaks PWA/sync.
#
# SilverBullet has no env vars for any of this, only files in its data
# folder (/var/lib/silverbullet, container root, borg backs it up); checked
# against the 2.12.1 and 3.0.1 source (server/src/auth/oidc/store.rs,
# multi/users.rs, multi/setup.rs; same file formats). Its own e2e tests set
# OIDC up through the Dashboard too (e2e/oidc/core-fixture.ts; the OIDC_*
# vars in e2e/oidc/environment.ts are for the Pocket ID test provider).
# preStart writes:
#   spaces.json          `{}` if missing. Without it SilverBullet guesses
#                        single-space mode (no login at all) as soon as the
#                        folder is non-empty, i.e. after the files below.
#   authentication.json  the Keycloak provider, from sops, on EVERY start:
#                        Nix owns it, Dashboard -> Settings -> Authentication
#                        changes are reverted on restart. `providerId` is
#                        fixed: SSO accounts in users.json are bound to it.
#   users.json           only if missing (= first boot): `adminUser` as SSO
#                        admin, matched to Keycloak by `admin-email` (must be
#                        verified in Keycloak). Its existence also skips the
#                        setup wizard, which would otherwise let whoever
#                        opens the site first create the admin.
# Everything else (spaces, more accounts, members) in the Dashboard
# (/.dashboard). SSO does not auto-enrol: add an account per person with
# their Keycloak email.
#
# Secrets:
#   oidc.enc.yaml     silverbullet  Keycloak client secret (also read by
#                                   keycloak-oidc-sync)
#   secrets.enc.yaml  admin-email   email of adminUser in Keycloak
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (config.homelab) nodes sso;
  self = nodes.nix-silverbullet;
  cfg = config.services.silverbullet;

  adminUser = "johann";
  providerId = "keycloak"; # never change: binds the SSO accounts

  provider = {
    inherit providerId;
    issuer = sso.issuer;
    centralOrigin = self.url;
    clientId = "silverbullet";
    workspaceDomain = "";
    buttonLabel = "Sign in with Keycloak";
  };
in
{
  sops.defaultSopsFile = ./secrets.enc.yaml;
  # Keycloak client "silverbullet" (set there by keycloak-oidc-sync)
  sops.secrets."oidc-client-secret" = {
    sopsFile = ./oidc.enc.yaml;
    key = "silverbullet";
    owner = cfg.user;
    restartUnits = [ "silverbullet.service" ];
  };
  sops.secrets."admin-email".owner = cfg.user;

  services.silverbullet = {
    enable = true;
    listenAddress = "0.0.0.0";
    listenPort = self.port;
    # positional arg = the data folder since 2.11 (default /var/lib/silverbullet)
  };

  systemd.services.silverbullet = {
    after = [ "sops-nix.service" ];
    path = [ pkgs.jq ];
    preStart = ''
      umask 077
      cd ${lib.escapeShellArg cfg.spaceDir}

      # Boot mode is guessed from this folder (bin/silverbullet/src/boot.rs):
      # without spaces.json a non-empty folder means single-space mode with
      # NO login, serving this very folder (secrets included). spaces.json
      # forces multi-space mode (accounts); {} = no spaces yet.
      [ -e spaces.json ] || echo '{}' > spaces.json

      jq -n --rawfile secret ${config.sops.secrets."oidc-client-secret".path} \
        --argjson p ${lib.escapeShellArg (builtins.toJSON provider)} '
        { revision: 1, enabled: true,
          active: ($p + { clientSecret: ($secret | gsub("\\s"; "")) }),
          draft: null, testedRevision: null }' > authentication.json.tmp
      mv authentication.json.tmp authentication.json

      if [ ! -e users.json ]; then
        jq -n --rawfile email ${config.sops.secrets."admin-email".path} \
          --arg user ${lib.escapeShellArg adminUser} \
          --arg provider ${lib.escapeShellArg providerId} \
          --arg gen "$(cat /proc/sys/kernel/random/uuid)" '
          { ($user): {
              sso: { providerId: $provider, expectedEmail: ($email | gsub("\\s"; "")) },
              admin: true,
              email: ($email | gsub("\\s"; "")),
              accountGeneration: $gen } }' > users.json.tmp
        mv users.json.tmp users.json
      fi
    '';
  };

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
