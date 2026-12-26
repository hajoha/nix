# Keycloak OIDC clients (confidential, realm of `sso.issuer`), one entry per
# client ID. The single source of truth for each client secret:
#
#   services/<service of node>/oidc.enc.yaml   key = client ID
#
# encrypted to the service node AND nix-keycloak (inventory/sops.nix).
# nix-keycloak's keycloak-oidc-sync creates missing clients and sets their
# secret + redirect URIs from it; the service reads the same key. Rotating =
# new value in oidc.enc.yaml, deploy keycloak + the service.
#
#   node       inventory node whose service dir holds oidc.enc.yaml
#   host       subdomain for relative redirects (default: the node's sub/hostname)
#   redirects  "/path" -> https://<host>.<domain>/path; anything else verbatim.
#              Added to the client, never removed (hand-made ones survive).
#   public     true -> public client with PKCE (S256), no secret: for apps
#              that keep their OIDC settings in their own UI/database, so a
#              sops secret could not reach them anyway. No oidc.enc.yaml key.
#   logoutRedirects  allowed post-logout redirects (same syntax as
#              `redirects`); without them Keycloak answers a logout that
#              redirects back with "Invalid redirect uri". Set, not added to.
#   groups     realm groups the sync creates (members are set by hand in
#              Keycloak); the client then gets a `groups` claim (group names,
#              ID + access token + userinfo).
#
# Home Assistant and OpenCloud web are public clients too, still hand-made.
{
  grafana-oauth = {
    node = "nix-grafana";
    redirects = [ "/login/generic_oauth" ];
  };
  hedgedoc = {
    node = "nix-hedgedoc";
    redirects = [ "/auth/oauth2/callback" ];
  };
  homebox = {
    node = "nix-homebox";
    redirects = [ "/api/v1/users/login/oidc/callback" ];
  };
  homepage = {
    node = "nix-homepage";
    redirects = [ "/oauth2/callback" ];
  };
  immich = {
    node = "nix-immich";
    redirects = [
      "/auth/login"
      "/user-settings"
      "app.immich:///oauth-callback"
    ];
  };
  listmonk = {
    node = "nix-listmonk";
    redirects = [ "/auth/oidc" ];
  };
  # public: Swift Paperless (iOS) does the code exchange itself, with PKCE
  # and no secret, against this same client (docs/oidc.md in its repo)
  paperless = {
    node = "nix-paperless";
    public = true;
    redirects = [
      "/accounts/oidc/keycloak/login/callback/"
      "x-paperless://oidc-callback"
    ];
  };
  sure = {
    node = "nix-sure";
    redirects = [ "/auth/openid_connect/callback" ];
  };
  tranquil = {
    node = "nix-tranquil";
    redirects = [ ];
  };
  vikunja = {
    node = "nix-vikunja";
    redirects = [ "/auth/openid/keycloak" ];
  };
  # Members of trek-admins get TREK's admin role on their next login
  # (OIDC_ADMIN_VALUE in services/trek).
  # Continuwuity's delegated auth (services/matrix); Element Web/X log in
  # through it ("next-gen auth"), legacy password login is off.
  matrix = {
    node = "nix-matrix";
    redirects = [ "/_continuwuity/oidc/complete" ];
  };
  trek = {
    node = "nix-trek";
    redirects = [ "/api/auth/oidc/callback" ];
    groups = [ "trek-admins" ];
  };
  # Web app + the mobile apps (custom scheme); client_secret_post
  kitchenowl = {
    node = "nix-kitchenowl";
    redirects = [
      "/signin/redirect"
      "kitchenowl:/signin/redirect"
    ];
  };
  silverbullet = {
    node = "nix-silverbullet";
    # built-in SSO (Dashboard -> Settings -> Authentication)
    redirects = [ "/.auth/central/oidc/callback" ];
  };
  # Dashboard + `netbird up` / netbird-ui (local PKCE callback ports).
  netbird = {
    node = "nix-netbird";
    public = true;
    # admin / user ACLs in services/netbird/acl.nix
    groups = [
      "netbird-admins"
      "netbird-users"
    ];
    redirects = [
      "/nb-auth"
      "/nb-silent-auth"
      "http://localhost:53000"
      "http://localhost:54000"
    ];
    logoutRedirects = [ "/*" ];
  };
  seerr = {
    node = "nix-arr";
    host = "requests";
    redirects = [ ];
  };
  # OIDC settings live in Grimmory's admin UI (no env vars): Client ID
  # "grimmory", Issuer https://sso.<domain>/realms/<realm>, no secret.
  grimmory = {
    node = "nix-arr";
    host = "books";
    public = true;
    redirects = [
      "/oauth2-callback"
      "/login"
    ];
  };
  aurral = {
    node = "nix-arr";
    host = "aurral";
    redirects = [ "/sso/callback" ];
  };
}
