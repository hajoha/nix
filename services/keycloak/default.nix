# Keycloak (sso.<domain>). Besides the server, keycloak-oidc-sync makes the
# OIDC clients of inventory/oidc.nix match sops: for each client it reads the
# secret from services/<service>/oidc.enc.yaml (key = client ID), creates the
# client if missing, sets its secret and adds its redirect URIs.
#
# The sync logs in as the master-realm user `sops-sync` (realm role
# `admin`), password in ./secrets.enc.yaml under `sync-user-password`.
# A user, not a service-account client: this Keycloak answers the admin API
# with 401 for client-credentials tokens (no session), even with `admin`.
#
# ./secrets.enc.yaml: vars.keycloak-env.KC_BOOTSTRAP_ADMIN_PASSWORD,
# sync-user-password. The DB password is ./postgres.enc.yaml (nix-postgres).
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (config.homelab) nodes sso oidcClients;
  kcadm = "${config.services.keycloak.package}/bin/kcadm.sh";
  oidcSecret = id: "oidc/${id}";
  confidentialClients = lib.filterAttrs (_: c: !c.public) oidcClients;
in
{

  users.users.keycloak = {
    group = "keycloak";
    isNormalUser = true;
  };
  users.groups.keycloak = { };
  # 1. SOPS Secret Configuration
  sops.secrets = {
    "db-password" = {
      sopsFile = ./postgres.enc.yaml;
      key = "password";
      owner = "keycloak";
      group = "keycloak";
      mode = "0440";
      restartUnits = [ "keycloak.service" ];
    };
    "sync-user-password" = {
      sopsFile = ./secrets.enc.yaml;
      restartUnits = [ "keycloak-oidc-sync.service" ];
    };
  }
  # every client secret, from the service's own oidc.enc.yaml
  // lib.mapAttrs' (
    id: c:
    lib.nameValuePair (oidcSecret id) {
      sopsFile = ../. + "/${c.service}/oidc.enc.yaml";
      key = id;
      restartUnits = [ "keycloak-oidc-sync.service" ];
    }
  ) confidentialClients;

  homelab.sopsEnv.keycloak-env = {
    sopsFile = ./secrets.enc.yaml;
    vars = [ "KC_BOOTSTRAP_ADMIN_PASSWORD" ];
    extra.KC_DB_PASSWORD = config.sops.placeholder."db-password";
    owner = "keycloak";
    restartUnits = [ "keycloak.service" ];
  };

  # 2. Keycloak Service Configuration
  services.keycloak = {
    enable = true;
    package = pkgs.keycloak;

    database = {
      type = "postgresql";
      host = nodes.nix-postgres.ip;
      port = nodes.nix-postgres.port;
      name = "keycloak";
      username = "keycloak";

      passwordFile = config.sops.secrets."db-password".path;

      createLocally = false;
      useSSL = false;
    };

    settings = {
      http-host = "0.0.0.0";
      http-port = nodes.nix-keycloak.port;

      hostname = nodes.nix-keycloak.url;
      http-relative-path = "/";

      proxy-headers = "xforwarded";
      http-enabled = true;
      hostname-strict = true;
      hostname-backchannel-dynamic = true;

      bootstrap-admin-username = "admin";

      # Logging
      log-level = "info";
    };
  };

  # 3. Systemd Override for LXC Compatibility
  systemd.services.keycloak = {
    # This creates the directory before the service starts
    preStart = ''
      mkdir -p /var/lib/keycloak
      chown keycloak:keycloak /var/lib/keycloak
    '';

    serviceConfig = {
      # 1. Keep our previous LXC fix
      LoadCredential = [ "" ];
      EnvironmentFile = [ config.sops.templates."keycloak-env.env".path ];
      BindReadOnlyPaths = [ "/run/secrets" ];
      Environment = [ "CREDENTIALS_DIRECTORY=/run/secrets" ];

      # 2. Fix the NAMESPACE error
      # Tell systemd not to try and create a private /tmp or mount namespace
      # which often fails in unprivileged LXC containers.
      PrivateTmp = false;
      ProtectSystem = "full";
      ProtectHome = "read-only";

      # Ensure the state directory is handled simply
      StateDirectory = "keycloak";
      StateDirectoryMode = "0700";
    };
  };

  # 4. OIDC clients from sops (see the header)
  systemd.services.keycloak-oidc-sync = {
    description = "Keycloak OIDC clients from sops";
    after = [
      "keycloak.service"
      "network-online.target"
    ];
    wants = [ "network-online.target" ];
    requires = [ "keycloak.service" ];
    wantedBy = [ "multi-user.target" ];
    # re-run whenever Keycloak restarts (its secrets or package changed)
    partOf = [ "keycloak.service" ];
    path = [ pkgs.jq ];
    serviceConfig = {
      # Not oneshot: the container counts as booted only once every start job
      # is done, so a oneshot waiting for Keycloak (or failing to log in)
      # held up container@nix-keycloak and with it every deploy. `exec` is
      # "started" as soon as the script runs; failures retry in the background.
      Type = "exec";
      Restart = "on-failure";
      RestartSec = "60s";
      RuntimeDirectory = "keycloak-oidc-sync";
      RuntimeDirectoryMode = "0700";
      UMask = "0077";
    };
    script = ''
      set -euo pipefail
      kc() { ${kcadm} "$@" --config "$RUNTIME_DIRECTORY/kcadm.config"; }

      # Keycloak needs a while after start; retry the login for ~5 minutes
      for i in $(seq 60); do
        if err=$(kc config credentials --server ${lib.escapeShellArg nodes.nix-keycloak.url} \
          --realm master --user sops-sync \
          --password "$(cat ${config.sops.secrets."sync-user-password".path})" 2>&1); then
          echo "logged in as sops-sync (master realm)"
          break
        fi
        [ "$i" = 60 ] && { echo "cannot log in as sops-sync: $err" >&2; exit 1; }
        sleep 5
      done
      # a 401/403 here means sops-sync lacks admin rights on the realm
      if ! err=$(kc get "realms/${sso.realm}" --fields realm 2>&1); then
        echo "sops-sync is logged in but may not manage realm ${sso.realm}: $err" >&2
        echo "fix: master realm -> Users -> sops-sync -> Role mapping -> assign realm role 'admin'" >&2
        exit 1
      fi

      sync_client() {
        local id=$1 secret_file=$2 redirects=$3 uuid current
        uuid=$(kc get clients -r ${sso.realm} -q "clientId=$id" --fields id --format csv --noquotes)
        if [ -z "$uuid" ]; then
          echo "$id: creating"
          jq -n --arg id "$id" --rawfile s "$secret_file" --argjson r "$redirects" '{
            clientId: $id, enabled: true, protocol: "openid-connect",
            publicClient: false, clientAuthenticatorType: "client-secret",
            standardFlowEnabled: true, secret: ($s | rtrimstr("\n")),
            redirectUris: $r, webOrigins: ["+"]
          }' | kc create clients -r ${sso.realm} -f -
        else
          echo "$id: secret + redirect URIs"
          current=$(kc get "clients/$uuid" -r ${sso.realm} --fields redirectUris | jq -c '.redirectUris // []')
          jq -n --rawfile s "$secret_file" --argjson a "$current" --argjson b "$redirects" \
            '{ secret: ($s | rtrimstr("\n")), redirectUris: ($a + $b | unique) }' \
            | kc update "clients/$uuid" -r ${sso.realm} -f -
        fi
      }

      # public clients (PKCE, no secret): create or make public, add redirects
      sync_public() {
        local id=$1 redirects=$2 uuid current
        uuid=$(kc get clients -r ${sso.realm} -q "clientId=$id" --fields id --format csv --noquotes)
        if [ -z "$uuid" ]; then
          echo "$id: creating (public, PKCE)"
          jq -n --arg id "$id" --argjson r "$redirects" '{
            clientId: $id, enabled: true, protocol: "openid-connect",
            publicClient: true, standardFlowEnabled: true,
            redirectUris: $r, webOrigins: ["+"],
            attributes: { "pkce.code.challenge.method": "S256" }
          }' | kc create clients -r ${sso.realm} -f -
        else
          echo "$id: public + PKCE + redirect URIs"
          current=$(kc get "clients/$uuid" -r ${sso.realm} --fields redirectUris | jq -c '.redirectUris // []')
          jq -n --argjson a "$current" --argjson b "$redirects" '{
            publicClient: true, redirectUris: ($a + $b | unique),
            attributes: { "pkce.code.challenge.method": "S256" }
          }' | kc update "clients/$uuid" -r ${sso.realm} -f -
        fi
      }

      # realm groups + a `groups` claim on the client
      sync_groups() {
        local id=$1 groups=$2 uuid have g
        have=$(kc get groups -r ${sso.realm} --fields name | jq -c '[.[].name]')
        for g in $(jq -r '.[]' <<<"$groups"); do
          if ! jq -e --arg g "$g" 'index($g)' <<<"$have" >/dev/null; then
            echo "group $g: creating"
            kc create groups -r ${sso.realm} -s name="$g"
          fi
        done
        uuid=$(kc get clients -r ${sso.realm} -q "clientId=$id" --fields id --format csv --noquotes)
        if ! kc get "clients/$uuid/protocol-mappers/models" -r ${sso.realm} |
            jq -e 'any(.[]; .name == "groups")' >/dev/null; then
          echo "$id: adding groups claim"
          jq -n '{
            name: "groups", protocol: "openid-connect",
            protocolMapper: "oidc-group-membership-mapper",
            config: {
              "claim.name": "groups", "full.path": "false",
              "id.token.claim": "true", "access.token.claim": "true",
              "userinfo.token.claim": "true"
            }
          }' | kc create "clients/$uuid/protocol-mappers/models" -r ${sso.realm} -f -
        fi
      }

      ${lib.concatMapStrings (
        c:
        if c.public then
          ''
            sync_public ${lib.escapeShellArg c.clientId} ${lib.escapeShellArg (builtins.toJSON c.redirectUris)}
          ''
        else
          ''
            sync_client ${lib.escapeShellArg c.clientId} \
              ${config.sops.secrets.${oidcSecret c.clientId}.path} \
              ${lib.escapeShellArg (builtins.toJSON c.redirectUris)}
          ''
      ) (lib.attrValues oidcClients)}

      # post-logout redirect URIs (Keycloak keeps them as one attribute, "##"-joined)
      sync_logout() {
        local id=$1 uris=$2 uuid
        uuid=$(kc get clients -r ${sso.realm} -q "clientId=$id" --fields id --format csv --noquotes)
        echo "$id: post-logout redirect URIs"
        # -s sets only this attribute (a JSON `attributes` map could replace all)
        kc update "clients/$uuid" -r ${sso.realm} -s "attributes.\"post.logout.redirect.uris\"=$uris"
      }

      ${lib.concatMapStrings (c: ''
        sync_logout ${lib.escapeShellArg c.clientId} ${lib.escapeShellArg (lib.concatStringsSep "##" c.logoutRedirectUris)}
      '') (lib.filter (c: c.logoutRedirectUris != [ ]) (lib.attrValues oidcClients))}

      ${lib.concatMapStrings (c: ''
        sync_groups ${lib.escapeShellArg c.clientId} ${lib.escapeShellArg (builtins.toJSON c.groups)}
      '') (lib.filter (c: c.groups != [ ]) (lib.attrValues oidcClients))}
    '';
  };

  system.stateVersion = "25.11";
}
