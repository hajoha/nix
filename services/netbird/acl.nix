# NetBird account configuration: groups, networks, exit node, access
# policies, DNS, account settings. Applied by netbird-sync (./sync.nix)
# through the REST API on every deploy. Everything is matched BY NAME and
# created or updated; nothing is ever deleted, so objects made in the
# dashboard stay (rename or delete them there if they duplicate something
# here). To switch off something that exists: `<name>.enabled = false;`.
#
# Groups: every group named anywhere below is created. `peers` ADDS those
# peers (by peer name as shown in the dashboard) to the group; members added
# in the dashboard or by setup keys are kept.
#
# Who is admin or user comes from Keycloak: the groups claim of the
# "netbird" client (inventory/oidc.nix) becomes NetBird groups, and a user's
# devices join their groups. Keycloak -> realm -> Groups -> netbird-admins /
# netbird-users -> Members.
{ nodes }:
let
  admins = "netbird-admins";
  users = "netbird-users";
in
{
  # Created by NetBird from the login token, never by the sync (NetBird
  # ignores claim groups that already exist as API groups). Objects using
  # them are skipped until a member has logged in once.
  jwtGroups = [
    admins
    users
  ];

  settings = {
    # Devices added by an SSO login must log in again after this (default
    # 24h). Kept long: after a power loss Keycloak waits for the ZFS unlock,
    # which is done over NetBird, so an expired device could not get in.
    peer_login_expiration_enabled = true;
    peer_login_expiration = 30 * 24 * 3600; # 30 days, in seconds
    jwt_groups_enabled = true;
    jwt_groups_claim_name = "groups";
    # group changes in Keycloak also move the user's existing devices
    groups_propagation_enabled = true;
    # only members of these Keycloak groups may log in to NetBird
    jwt_allow_groups = [
      admins
      users
    ];
  };

  groups = {
    # routing peers for the LAN (the router)
    routers.peers = [ "home-openwrt" ];
    exit-nodes.peers = [ "home-openwrt" ];
  };

  # Everything goes through the router (home-openwrt), which masquerades.
  networks.homelab = {
    description = "Homelab VLANs (10.60.0.0/16)";
    resources = {
      lan = {
        address = "10.60.0.0/16";
        groups = [ "homelab-lan" ];
      };
      # every web app, public or LAN-only, is behind nix-nginx
      web = {
        address = "${nodes.nix-nginx.ip}/32";
        groups = [ "homelab-web" ];
      };
      dns = {
        address = "${nodes.nix-adguard.ip}/32";
        groups = [ "homelab-dns" ];
      };
    };
    routers = [
      {
        peerGroups = [ "routers" ];
        masquerade = true;
        metric = 9999;
      }
    ];
  };

  # Exit node (0.0.0.0/0). Not applied automatically: pick it in the client
  # (netbird-ui "Exit Node", iOS app "Networks", `netbird networks select`).
  # Admins only: the router forwards exit traffic into every VLAN too, so a
  # user on the exit node would get around the restrictions above.
  routes.exit-node = {
    description = "Internet via home";
    network = "0.0.0.0/0";
    peerGroups = [ "exit-nodes" ];
    groups = [ admins ]; # who gets offered the route
    masquerade = true;
    skipAutoApply = true;
  };

  policies = {
    # NetBird's built-in All -> All: would let every device reach every
    # other one (incl. the router and nix-netbird)
    Default.enabled = false;
    # superseded by the policies below
    lan-access.enabled = false;

    # admins: the whole LAN and every peer
    admins-lan = {
      description = "Admins -> homelab LAN";
      sources = [ admins ];
      destinations = [ "homelab-lan" ];
    };
    admins-peers = {
      description = "Admins -> all peers";
      sources = [ admins ];
      destinations = [ "All" ];
    };

    # users: web apps through nginx and DNS
    users-web = {
      description = "Users -> web apps (nginx)";
      sources = [ users ];
      destinations = [ "homelab-web" ];
      protocol = "tcp";
      ports = [
        "80"
        "443"
      ];
    };
    users-dns = {
      description = "Users -> DNS (adguard)";
      sources = [ users ];
      destinations = [ "homelab-dns" ];
      protocol = "udp";
      ports = [ "53" ];
    };
  };

  # *.hackler.io through adguard, like Headscale's split DNS did
  nameservers.adguard = {
    description = "hackler.io via adguard";
    ips = [ nodes.nix-adguard.ip ];
    domains = [ "hackler.io" ];
    groups = [ "All" ];
  };
}
