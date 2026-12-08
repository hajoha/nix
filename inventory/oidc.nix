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
#
# Public clients (Home Assistant, OpenCloud web) have no secret and are not here.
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
  paperless = {
    node = "nix-paperless";
    redirects = [ "/accounts/oidc/keycloak/login/callback/" ];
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
  headplane = {
    node = "nix-headscale";
    redirects = [
      "/oidc/callback"
      "/admin/oidc/callback"
    ];
  };
  seerr = {
    node = "nix-arr";
    host = "requests";
    redirects = [ ];
  };
  aurral = {
    node = "nix-arr";
    host = "aurral";
    redirects = [ "/sso/callback" ];
  };
}
