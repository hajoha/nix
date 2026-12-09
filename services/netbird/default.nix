# NetBird: WireGuard mesh VPN, replaces Headscale/Tailscale.
# Public at netbird.<domain> (nix-nginx terminates TLS and routes by path:
# dashboard, management gRPC + REST API, signal gRPC, relay websocket).
# STUN runs in the relay on 3478/udp, forwarded straight to this container.
# There is no coturn: the relay (over 443) replaces TURN.
#
# Login via Keycloak, public PKCE client "netbird" (inventory/oidc.nix). The
# dashboard and the CLI use the ID token, so its audience is the client ID.
#
# The routing peer for the LAN and the exit node is the router
# (home-openwrt), not this container.
{ config, ... }:

let
  inherit (config.homelab) nodes sso domain;
  self = nodes.nix-netbird;
  clientId = "netbird";

  mgmtPort = 8011;
  signalPort = 8012;
  relayPort = 33080;

  root = {
    owner = "root";
    mode = "0400";
  };
in
{
  imports = [ ./sync.nix ]; # groups, networks, policies, DNS from ./acl.nix

  sops.defaultSopsFile = ./secrets.enc.yaml;
  sops.secrets = {
    # encrypts the store at rest: never rotate (data loss)
    "data-store-encryption-key" = root;
    # shared between management (hands out relay credentials) and relay
    "relay-auth-secret" = root;
  };

  services.netbird.server = {
    enable = true;
    domain = self.fqdn;

    # Only the static dashboard is served from here (port 80, behind
    # nix-nginx); management, signal and relay are proxied by nix-nginx.
    dashboard = {
      enableNginx = true;
      settings = {
        AUTH_AUTHORITY = sso.issuer;
        AUTH_CLIENT_ID = clientId;
        AUTH_AUDIENCE = clientId;
        AUTH_SUPPORTED_SCOPES = "openid profile email offline_access";
        AUTH_REDIRECT_URI = "/nb-auth";
        AUTH_SILENT_REDIRECT_URI = "/nb-silent-auth";
        NETBIRD_TOKEN_SOURCE = "idToken";
      };
    };

    management = {
      port = mgmtPort;
      metricsPort = 9090;
      turnDomain = self.fqdn;
      dnsDomain = "vpn.${domain}";
      singleAccountModeDomain = domain;
      # Empty on purpose: with a discovery endpoint management fetches it at
      # startup and exits if Keycloak is down -- and Keycloak (postgres) waits
      # for the ZFS unlock after a power loss, which is done over NetBird.
      # Issuer, JWKS and the PKCE endpoints are set statically below instead.
      oidcConfigEndpoint = "";

      settings = {
        Datadir = "/var/lib/netbird-mgmt/data";
        DataStoreEncryptionKey._secret = config.sops.secrets."data-store-encryption-key".path;

        Stuns = [
          {
            Proto = "udp";
            URI = "stun:${self.fqdn}:3478";
            Username = "";
            Password = null;
          }
        ];
        # no TURN server; relay below instead
        TURNConfig = {
          Turns = [ ];
          Secret._secret = config.sops.secrets."relay-auth-secret".path;
        };
        Relay = {
          Addresses = [ "rels://${self.fqdn}:443" ];
          CredentialsTTL = "24h";
          Secret._secret = config.sops.secrets."relay-auth-secret".path;
        };
        Signal = {
          Proto = "https";
          URI = "${self.fqdn}:443";
          Username = "";
          Password = null;
        };

        ReverseProxy = {
          TrustedHTTPProxies = [ "${nodes.nix-nginx.ip}/32" ];
          TrustedHTTPProxiesCount = 0;
          TrustedPeers = [ "0.0.0.0/0" ];
        };

        HttpConfig = {
          Address = "0.0.0.0:${toString mgmtPort}";
          AuthIssuer = sso.issuer;
          # fetched lazily: if Keycloak is down, retried on the next request
          AuthKeysLocation = "${sso.issuer}/protocol/openid-connect/certs";
          AuthAudience = clientId;
          AuthUserIDClaim = "sub";
          IdpSignKeyRefreshEnabled = true;
        };

        # no service account in Keycloak: users are known from their tokens
        IdpManagerConfig.ManagerType = "none";

        DeviceAuthorizationFlow.Provider = "none";

        # `netbird up` / netbird-ui login on the clients
        PKCEAuthorizationFlow.ProviderConfig = {
          Audience = clientId;
          ClientID = clientId;
          ClientSecret = "";
          AuthorizationEndpoint = "${sso.issuer}/protocol/openid-connect/auth";
          TokenEndpoint = "${sso.issuer}/protocol/openid-connect/token";
          Scope = "openid profile email offline_access";
          RedirectURLs = [
            "http://localhost:53000"
            "http://localhost:54000"
          ];
          UseIDToken = true;
        };
      };
    };

    signal = {
      port = signalPort;
      metricsPort = 9091;
    };
  };

  services.netbird.relay = {
    enable = true;
    authSecretFile = config.sops.secrets."relay-auth-secret".path;
    openFirewall = true; # STUN 3478/udp
    settings = {
      listen-address = ":${toString relayPort}";
      exposed-address = "rels://${self.fqdn}:443";
      enable-stun = true;
      stun-ports = [ 3478 ];
      metrics-port = 9092;
    };
  };

  # The dashboard's nginx vhost is only reached through nix-nginx.
  services.nginx.virtualHosts.${self.fqdn}.listen = [
    {
      addr = "0.0.0.0";
      port = 80;
    }
  ];
}
