# Matrix homeserver: Continuwuity, server name hackler.io (user IDs
# @…:hackler.io), federation off. Clients use https://chat.<domain>
# (nix-nginx: Element Web on /, /_matrix + /_continuwuity proxied here);
# hackler.io itself only serves /.well-known/matrix/client pointing there.
# Data: RocksDB in /var/lib/private/continuwuity (container root, borg backs
# it up). No Postgres: Continuwuity only supports RocksDB.
#
# Login is delegated to Keycloak (client "matrix", inventory/oidc.nix).
# With that on, Continuwuity disables password login: only clients with
# OAuth ("next-gen auth") support log in, e.g. Element Web / Element X; Cinny
# cannot yet. Bots: `!admin users create` + `issue-token` (works with OIDC
# on; accounts made in the admin room keep a local password, usable only
# there).
#
# The first account to register becomes the admin, and that registration
# needs password login, so bring the server up in two steps:
#   1. `oidc = false` below, deploy. The log prints a one-time registration
#      token: journalctl -M nix-matrix -u continuwuity | grep -i token
#      Register your account with it at https://chat.<domain> (Element Web),
#      you land in #admins:hackler.io. Create the bot there:
#        !admin users create claude                (prints a password)
#        !admin users issue-token claude <password>  (see services/claude)
#   2. `oidc = true`, deploy. Log in via Keycloak; at the "choose a user ID"
#      prompt enter your existing user ID and password to link the account.
#
# Secrets: oidc.enc.yaml  matrix  Keycloak client secret
{ config, lib, ... }:
let
  inherit (config.homelab) nodes sso domain;
  self = nodes.nix-matrix;

  # step 2 of the bootstrap above
  oidc = true;
in
{
  # LoadCredential: readable by the service's DynamicUser, no owner games
  sops.secrets.oidc-client-secret = {
    sopsFile = ./oidc.enc.yaml;
    key = "matrix";
    restartUnits = [ "continuwuity.service" ];
  };
  systemd.services.continuwuity.serviceConfig.LoadCredential = [
    "oidc-client-secret:${config.sops.secrets.oidc-client-secret.path}"
  ];

  services.matrix-continuwuity = {
    enable = true;
    settings.global = {
      server_name = domain;
      address = [ "0.0.0.0" ]; # nix-nginx connects to the service IP
      port = [ self.port ];
      max_request_size = 50 * 1000 * 1000; # matches client_max_body_size in nix-nginx

      allow_federation = false;
      trusted_servers = [ ];
      allow_registration = false; # accounts: Keycloak, or the admin room
      new_user_displayname_suffix = "";

      # what Continuwuity itself serves on chat.<domain>/.well-known; the
      # hackler.io copy is in services/nginx
      well_known.client = self.url;
    }
    // lib.optionalAttrs oidc {
      oauth.oidc = {
        discovery_url = sso.issuer;
        client_id = "matrix";
        client_secret_file = "/run/credentials/continuwuity.service/oidc-client-secret";
        provider_name = "Keycloak";
        # first login asks for the localpart, so existing accounts can be linked
        prompt_for_localpart = true;
        profile_key_map.displayname = "name";
      };
    };
  };

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
