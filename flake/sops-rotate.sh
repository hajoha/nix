# sops-rotate: new values for every secret that can be changed from this repo
# alone, plus cleanup of the keys the split / OIDC refactor made obsolete.
#
#   nix run .#sops-rotate            dry run: list what would change
#   nix run .#sops-rotate -- --apply write it (needs an admin age identity)
#
# Not touched (listed at the end): values that encrypt data at rest, values
# that live at a third party, and values only a running service can change.
# After --apply: deploy keycloak and the services in one go
# (keycloak-oidc-sync pushes the new client secrets), then `sops-rekey`.
#
# Provided by the flake: OIDC_CLIENTS (json from inventory/oidc.nix),
# SOPS_YAML (the generated .sops.yaml).

apply=0
[ "${1:-}" = "--apply" ] && apply=1
[ -f .sops.yaml ] || { echo "run this from the repo root" >&2; exit 1; }

tmp=$(mktemp -d -p "${XDG_RUNTIME_DIR:-/tmp}")
trap 'rm -rf "$tmp"' EXIT

# 96 random bytes -> ~124 alphanumerics; cut (not head) so pipefail can't trip
rand_alnum() { openssl rand -base64 96 | LC_ALL=C tr -dc 'A-Za-z0-9' | cut -c "1-$1"; }
rand_hex() { openssl rand -hex "$1"; }
rand_b64() { openssl rand -base64 "$1" | tr -d '\n'; }

has_key() { sops decrypt --extract "$2" "$1" >/dev/null 2>&1; }

set_key() {
  local file=$1 path=$2 value=$3
  echo "  new   $file $path"
  [ "$apply" = 1 ] || return 0
  sops set "$file" "$path" "$(printf '%s' "$value" | jq -Rs .)"
}

drop_key() {
  local file=$1 path=$2
  [ -f "$file" ] && has_key "$file" "$path" || return 0
  echo "  drop  $file $path"
  [ "$apply" = 1 ] || return 0
  sops unset "$file" "$path"
}

[ "$apply" = 1 ] || echo "DRY RUN — nothing is written. Re-run with --apply."

# creation rules must know the oidc.enc.yaml files before they are created
if [ "$apply" = 1 ]; then
  cp --no-preserve=mode "$SOPS_YAML" .sops.yaml
fi

echo
echo "== OIDC client secrets (services/<svc>/oidc.enc.yaml, key = client ID)"
jq -r 'to_entries[] | "\(.value.service) \(.key)"' "$OIDC_CLIENTS" | while read -r svc id; do
  file=services/$svc/oidc.enc.yaml
  val=$(rand_alnum 48)
  if [ -f "$file" ]; then
    set_key "$file" "[\"$id\"]" "$val"
  else
    echo "  new   $file [\"$id\"] (new file)"
    if [ "$apply" = 1 ]; then
      jq -n --arg k "$id" --arg v "$val" '{($k): $v}' >"$tmp/plain.json"
      sops encrypt --filename-override "$file" --input-type json --output-type yaml \
        "$tmp/plain.json" >"$tmp/enc.yaml"
      install -m 644 "$tmp/enc.yaml" "$file"
      rm -f "$tmp/plain.json"
      git add "$file"
    fi
  fi
done

echo
echo "== DB passwords (postgres.enc.yaml; nix-postgres applies them)"
for file in services/*/postgres.enc.yaml; do
  set_key "$file" '["password"]' "$(rand_alnum 40)"
done

echo
echo "== session / signing secrets (users get logged out, nothing else)"
set_key services/hedgedoc/secrets.enc.yaml '["vars"]["env"]["CMD_SESSION_SECRET"]' "$(rand_alnum 48)"
set_key services/homepage/secrets.enc.yaml '["cookie-secret"]' "$(rand_hex 16)"
set_key services/vikunja/secrets.enc.yaml '["service-secret"]' "$(rand_alnum 48)"
set_key services/tranquil/secrets.enc.yaml '["jwt_secret"]' "$(rand_b64 48)"
set_key services/tranquil/secrets.enc.yaml '["dpop_secret"]' "$(rand_b64 48)"
set_key services/opencloud/secrets.enc.yaml '["vars"]["opencloud-env"]["OC_JWT_SECRET"]' "$(rand_alnum 48)"
set_key services/opencloud/secrets.enc.yaml '["vars"]["opencloud-env"]["COLLABORATION_WOPI_SECRET"]' "$(rand_alnum 48)"
set_key services/headscale/secrets.enc.yaml '["headplane"]["serverCookieSecret"]' "$(rand_alnum 32)"

echo
echo "== obsolete keys (blobs that were split, OIDC secrets now in oidc.enc.yaml)"
drop_key services/listmonk/secrets.enc.yaml '["listmonk-env"]'
drop_key services/listmonk/secrets.enc.yaml '["vars"]["listmonk-env"]["LISTMONK_db__password"]'
drop_key services/listmonk/secrets.enc.yaml '["vars"]["listmonk-env"]["LISTMONK_auth__oidc__client_secret"]'
drop_key services/listmonk/secrets.enc.yaml '["vars"]["listmonk-env"]["LISTMONK_auth__oidc__client_id"]'
drop_key services/sure/secrets.enc.yaml '["sure-env"]'
drop_key services/sure/secrets.enc.yaml '["vars"]["sure-env"]["OIDC_CLIENT_SECRET"]'
drop_key services/sure/secrets.enc.yaml '["ing-sync-env"]'
drop_key services/opencloud/secrets.enc.yaml '["opencloud-env"]'
drop_key services/hedgedoc/secrets.enc.yaml '["env"]'
drop_key services/hedgedoc/secrets.enc.yaml '["vars"]["env"]["CMD_OAUTH2_CLIENT_ID"]'
drop_key services/hedgedoc/secrets.enc.yaml '["vars"]["env"]["CMD_OAUTH2_CLIENT_SECRET"]'
drop_key services/hedgedoc/secrets.enc.yaml '["vars"]["env"]["CMD_OAUTH2_PROVIDERNAME"]'
drop_key services/keycloak/secrets.enc.yaml '["keycloak-env"]'
drop_key services/keycloak/secrets.enc.yaml '["vars"]["keycloak-env"]["KC_DB_PASSWORD"]'
drop_key services/paperless/secrets.enc.yaml '["paperless-creds"]'
drop_key services/paperless/secrets.enc.yaml '["vars"]["paperless-env"]'
drop_key services/nginx/secrets.enc.yaml '["acme-inwx-env"]'
drop_key services/grafana/secrets.enc.yaml '["GRAFANA_KEYCLOAK_SECRET"]'
drop_key services/homebox/secrets.enc.yaml '["oidc-client-secret"]'
drop_key services/homepage/secrets.enc.yaml '["oidc-client-secret"]'
drop_key services/vikunja/secrets.enc.yaml '["oidc-client-secret"]'
drop_key services/immich/secrets.enc.yaml '["immich-oauth-client-secret"]'
drop_key services/tranquil/secrets.enc.yaml '["sso_client_secret"]'
drop_key services/headscale/secrets.enc.yaml '["headplane"]["OIDC_CLIENT_SECRET"]'
drop_key services/nixarr/secrets.enc.yaml '["oidc_client_secret"]'
drop_key services/nixarr/secrets.enc.yaml '["aurral_oidc_client_secret"]'

echo
if ! has_key services/keycloak/secrets.enc.yaml '["sync-user-password"]'; then
  echo "!! services/keycloak/secrets.enc.yaml has no sync-user-password yet:"
  echo "   see services/keycloak/default.nix (master-realm user sops-sync, role admin)"
  echo
fi

cat <<'EOF'
== NOT rotated here, by hand:
  encrypt data at rest (rotating = data loss unless migrated):
    sure ACTIVE_RECORD_ENCRYPTION_*, sure-secret-key-base, tranquil master_key,
    commafeed tt-rss-feed-crypt-key, grafana GRAFANA_SECRET_KEY,
    borg_passphrase (borg key change-passphrase first)
  at a third party (new value there first, then sops):
    nginx INWX_*, homelab github token, hooks webhook-secret (GitHub webhook),
    sure SMTP_* / tranquil smtp_*, ing-sync FINTS_* / SURE_API_KEY,
    router + ddns credentials, grafana dsp25-ssh,
    hetzner wireguard keys (both ends), ntfy hashes/token (VPS), headplane api key
  only the service can change them:
    Keycloak admin password (UI), keycloak sync-user-password (user sops-sync), grafana admin password (Grafana UI), adguard password,
    opencloud OC_SERVICE_ACCOUNT_*, grimmory_db_password (MariaDB), postgres/unifi POSTGRES_*
  ssh host keys of the containers (= their age identities): leave them
EOF
