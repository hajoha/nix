# Turns the plain data in ./nodes.nix into `nodes` (one per container on the
# homelab host). Each node keeps its original fields (ip, hostname, sub,
# port, …) and gains a generated `networking`.
{ lib }:
let
  inherit (lib) optionalAttrs recursiveUpdate foldl';

  baseDomain = "hackler.io";
  keycloakRealm = "main";

  # Alerts also via Signal (Grafana + Gatus -> signal-cli bridge on the
  # VPS). Needs signal/{number,recipients,token} in the VPS secrets and
  # SIGNAL_TOKEN in services/grafana/secrets.enc.yaml, then registering the
  # number (docs/monitoring.md, "Signal"). Off: no Signal secrets needed.
  signalAlerts = false;
  # Alerts also via mail (Grafana's SMTP + Gatus). Needs mail/{host,user,
  # password,from,to} in the VPS secrets and in
  # services/grafana/secrets.enc.yaml. Off: no mail secrets needed.
  mailAlerts = false;

  # The "service" VLAN every container sits on.
  serviceNet = {
    interface = "service";
    prefixLength = 24;
    gateway = "10.60.1.1";
  };

  raw = import ./nodes.nix;

  # adguard resolves for everyone else
  defaultDns = [ raw.nix-adguard.ip ];

  mkNetworking =
    n:
    let
      dns = n.dns or defaultDns;
      tcp = n.tcp or [ ];
      udp = n.udp or [ ];
    in
    foldl' recursiveUpdate { } [
      {
        interfaces.${serviceNet.interface}.ipv4.addresses = [
          {
            address = n.ip;
            inherit (serviceNet) prefixLength;
          }
        ];
      }
      (optionalAttrs (n.gateway or true) {
        defaultGateway.address = serviceNet.gateway;
        defaultGateway.interface = serviceNet.interface;
      })
      (optionalAttrs (dns != null) { nameservers = dns; })
      (optionalAttrs (tcp != [ ]) { firewall.allowedTCPPorts = tcp; })
      (optionalAttrs (udp != [ ]) { firewall.allowedUDPPorts = udp; })
      (n.extraNetworking or { })
    ];

  mkNode =
    name: n:
    removeAttrs n [
      "db"
      "sso"
      "tcp"
      "udp"
      "gateway"
      "dns"
      "extraNetworking"
      "autoStart"
    ]
    // {
      inherit name;
      networking = mkNetworking n;
      service = if n ? service then n.service else lib.removePrefix "nix-" name;
      autoStart = n.autoStart or true;
      # nodes that must be up first (see `needs` in nodes.nix)
      needs = lib.unique (
        lib.optional (n.db or false) "nix-postgres"
        ++ lib.optionals (n.sso or false) [
          "nix-keycloak"
          "nix-nginx"
          "nix-adguard"
        ]
        ++ (n.needs or [ ])
      );
    };
  nodes = lib.mapAttrs mkNode raw;

  # Service names that get a database on nix-postgres (see `db` in nodes.nix).
  databases = lib.mapAttrsToList (name: _: nodes.${name}.service) (
    lib.filterAttrs (_: n: n.db or false) raw
  );

  # Keycloak OIDC clients (./oidc.nix) with absolute redirect URIs and the
  # service dir that holds their secret.
  oidcClients = lib.mapAttrs (
    clientId: c:
    let
      n = raw.${c.node};
      host = c.host or (n.sub or n.hostname);
      absolute = r: if lib.hasPrefix "/" r then "https://${host}.${baseDomain}${r}" else r;
    in
    {
      inherit clientId;
      inherit (c) node;
      public = c.public or false;
      groups = c.groups or [ ];
      service = nodes.${c.node}.service;
      redirectUris = map absolute c.redirects;
      logoutRedirectUris = map absolute (c.logoutRedirects or [ ]);
    }
  ) (import ./oidc.nix);
in
{
  inherit
    baseDomain
    keycloakRealm
    signalAlerts
    mailAlerts
    nodes
    databases
    oidcClients
    ;

  # Module that fills the typed `homelab.*` options (modules/nixos/homelab.nix)
  # in every container.
  homelabConfig.homelab = {
    domain = baseDomain;
    sso.realm = keycloakRealm;
    inherit databases oidcClients;
    nodes = lib.mapAttrs (
      _: n:
      {
        inherit (n) ip port hostname;
      }
      // lib.optionalAttrs (n ? sub) { inherit (n) sub; }
    ) nodes;
  };
}
