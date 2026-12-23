# Services (containers)

Every row is an entry in `inventory/nodes.nix`. That file is the source of
truth, so if this table and the file disagree, the file is right. The
configuration of each container is in `services/<service>/default.nix`.
The service directory is the node name without `nix-`, unless the table
says otherwise.

All IPs are on the service VLAN `10.60.1.0/24`. The public name is
`<sub or hostname>.<domain>`, if nix-nginx has a vhost for it.

| Node | IP | Port | Service dir | DB | SSO | Notes |
|---|---|---|---|---|---|---|
| **Edge and infrastructure** |
| nix-nginx | .17 | 443 | nginx | | | reverse proxy and TLS, default route via the DMZ (`10.60.50.17`); also serves static apps itself: Element Web, OpenSpeedTest (`openspeedtest.<domain>`, LAN/VPN only) |
| nix-adguard | .16 | 3000 | adguardhome | | | DNS for the containers (53 tcp/udp) |
| nix-postgres | .20 | 5432 | postgres | | | databases for every `db = true` node |
| nix-keycloak | .22 | 8080 | keycloak | yes | | SSO (`sso.<domain>`), issuer for every `sso = true` node |
| nix-netbird | .30 | 8011 | netbird | | yes | NetBird VPN: management, signal, relay, dashboard (`netbird.<domain>`), STUN 3478/udp |
| nix-hooks | .18 | 9000 | hooks | | | GitHub webhooks → host CI ([deploy.md](deploy.md)) |
| **Observability** ([monitoring.md](monitoring.md)) |
| nix-loki | .27 | 3100 | loki | | | logs, 30 days, no default gateway |
| nix-thanos | .28 | 10902 | thanos | | | metrics, remote write on 19291 |
| nix-grafana | .25 | 3000 | grafana | | yes | dashboards and alerts |
| **Apps** |
| nix-hedgedoc | .23 | 3005 | hedgedoc | yes | yes | |
| nix-listmonk | .24 | 9000 | listmonk | yes | | newsletter (`newsletter.<domain>`) |
| nix-paperless | .32 | 28981 | paperless | yes | yes | |
| nix-immich | .35 | 2283 | immich | yes | yes | photos (`photo.<domain>`), data on the HDD pool |
| nix-commafeed | .36 | 8082 | commafeed | yes | | RSS (`rss.<domain>`) |
| nix-sure | .37 | 3000 | sure | yes | yes | finance |
| nix-opencloud | .14 | 9200 | opencloud | | yes | files, data on the HDD pool, Collabora on 9980 |
| nix-tranquil | .39 | 3000 | tranquil | yes | yes | ATProto PDS (`pds.<domain>`), `autoStart = false` |
| nix-arr | .31 | 8096 | nixarr | | yes | Jellyfin and the *arr stack, data on the HDD pool |
| nix-homebox | .41 | 7745 | homebox | yes | yes | home inventory (`homebox.<domain>`), LAN/VPN only |
| nix-vikunja | .42 | 3456 | vikunja | yes | yes | tasks + ideas (`todo.<domain>`), public, Keycloak only; CalDAV feeds HA todo lists |
| nix-trek | .44 | 3000 | trek | yes | yes | travel planner (`trek.<domain>`), public, Keycloak only (`trek-admins` = admin); upstream OCI image under Docker, `nix run .#update-images` |
| nix-kitchenowl | .47 | 8080 | kitchenowl | yes | yes | shopping lists, recipes, meal plan (`kitchenowl.<domain>`), public, Keycloak only; upstream OCI image under Docker, `nix run .#update-images`; built-in MCP server for nix-claude (token handed over by the host, not public) |
| nix-homepage | .43 | 4180 | homepage | | yes | start page (`start.<domain>`), public behind oauth2-proxy (Keycloak login), Homepage on 8082 container-local |
| nix-silverbullet | .48 | 3000 | silverbullet | | yes | markdown notes (`notes.<domain>`), public, Keycloak only (built-in OIDC; `authentication.json` + first admin in `users.json` written from Nix/sops); spaces and further accounts in its Dashboard |
| nix-matrix | .46 | 8008 | matrix | | yes | Matrix (Continuwuity) for `@…:hackler.io`, no federation; Element Web + API at `chat.<domain>`, Keycloak login (next-gen auth) |
| nix-claude | .45 | 8080 | claude | | | Claude Code over Matrix (`@claude:hackler.io`): `mode = "channel"` = one interactive session in tmux via the claude-channel-matrix MCP channel, one room, permission prompts in Matrix (`claude-attach`); `"bridge"` = `claude -p` per message, any room. Headless Chromium via the Playwright MCP server (+ Python playwright); travel kit (Kiwi, Airbnb MCP; fli, Google Flights/Hotels, transit/weather/currency skills, `services/claude/travel`). Egress: public internet + nix-matrix + nix-trek (TREK MCP, `trek-token`) + nix-kitchenowl (MCP, token from services/kitchenowl) only, public DNS; 8080 = health, 8765 open for Claude (`https://claude.<domain>`, LAN/VPN only) |
| nix-flathunter | .40 | 8080 | flathunter | | | outbound crawler, notifies a Matrix room (apprise, `matrix-url` secret) |
| **Smart home and network** |
| nix-homeassistant | .33 | 8123 | hass | yes | yes | also on the IoT VLAN (`10.60.60.33`), IPv6, Music Assistant |
| nix-unifi-controller | .34 | 8443 | unifi-controller | | | UniFi controller, device inform on 8080 |
| **Retired** (no container, IP reserved) |
| nix-zitadel | .21 | | | | | replaced by Keycloak |
| nix-influx | .26 | | | | | replaced by nix-thanos |
| nix-build | .15 | | | | | the host builds for itself |

Columns:

- **DB**: nix-postgres creates a database and user named after the service
  and syncs the password from `services/<service>/postgres.enc.yaml`. The
  container starts after nix-postgres.
- **SSO**: logs in through Keycloak and starts after nix-keycloak,
  nix-nginx and nix-adguard.

Other machines in this repo:

| Host | What | Config |
|---|---|---|
| `homelab` | the server, NixOS on bare metal, runs all of the above | `hosts/homelab/`, [homelab-host.md](homelab-host.md) |
| `hetzner-vps-01` | WireGuard hub (tunnel to home-openwrt), ssh with fail2ban, `monitor.<domain>`: ntfy (`notify.`), Gatus status page (`status.`) behind Traefik; probes from outside | `hosts/hetzner-vps-01/` |
| `nixmaschine` | desktop (NixOS + home-manager) | `hosts/nixmaschine/` |

## NetBird (VPN)

`nix-netbird` runs the whole NetBird server (management, signal, relay with
STUN, dashboard) behind nix-nginx at `netbird.<domain>`. Login is Keycloak,
public PKCE client `netbird` (created by keycloak-oidc-sync). The routing
peer for the LAN and the exit node is the OpenWrt router (`home-openwrt`).

The router must forward **3478/udp** (STUN) to `10.60.1.30`. That was already
done for Headscale. 

One-time setup:

1. Secrets: `sops services/netbird/secrets.enc.yaml` with
   `data-store-encryption-key: <openssl rand -base64 32>` (never rotate) and
   `relay-auth-secret: <openssl rand -base64 32>`.
2. Deploy, then log in at `https://netbird.<domain>`. The first user
   becomes the owner.
3. Routing peer: the router, enrolled by hand with a setup key
   (`netbird up --management-url https://netbird.<domain> --setup-key …
   --disable-client-routes --disable-dns`).
4. API token for netbird-sync: dashboard → Team → Service Users → new user
   with role admin → create a token, then
   `sops set services/netbird/secrets.enc.yaml '["api-token"]' '"nbp_…"'`.
5. Groups, the `homelab` network (10.60.0.0/16), the exit node route,
   access policies and the `hackler.io` → adguard nameserver come from
   `services/netbird/acl.nix`. netbird-sync applies them on every deploy:
   it creates and updates by name and never deletes anything.
   Check with `journalctl -M nix-netbird -u netbird-sync`.
6. Clients: `netbird up` (nixmaschine has the management URL preset),
   otherwise `netbird up --management-url https://netbird.<domain>`.
