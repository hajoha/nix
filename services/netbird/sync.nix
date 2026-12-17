# netbird-sync: applies ./acl.nix to the NetBird account through the
# management REST API (create or update by name, never delete), the same
# way keycloak-oidc-sync handles the OIDC clients.
#
# Needs an API token of a NetBird service user with the admin role:
#   dashboard -> Team -> Service Users -> new (admin) -> Create token
#   sops services/netbird/secrets.enc.yaml  ->  api-token: nbp_…
{
  config,
  lib,
  pkgs,
  ...
}:

let
  inherit (config.homelab) nodes;
  spec = pkgs.writeText "netbird-acl.json" (builtins.toJSON (import ./acl.nix { inherit nodes; }));
  api = "http://127.0.0.1:${toString config.services.netbird.server.management.port}/api";
in
{
  sops.secrets."api-token" = {
    owner = "root";
    mode = "0400";
    restartUnits = [ "netbird-sync.service" ];
  };

  systemd.services.netbird-sync = {
    description = "NetBird groups, networks and policies from Nix";
    after = [ "netbird-management.service" ];
    requires = [ "netbird-management.service" ];
    wantedBy = [ "multi-user.target" ];
    partOf = [ "netbird-management.service" ];
    path = [
      pkgs.curl
      pkgs.jq
    ];
    # `exec`, not oneshot, so a failing sync never holds up the container
    # boot (see keycloak-oidc-sync); it retries in the background.
    serviceConfig = {
      Type = "exec";
      Restart = "on-failure";
      RestartSec = "60s";
    };
    # again every 10 minutes: policies on JWT groups (see below) appear
    # shortly after the first login of a member
    startAt = "*:0/10";
    script = ''
      set -euo pipefail
      spec=${spec}
      token=$(cat ${config.sops.secrets."api-token".path})
      failed=0

      # api METHOD PATH [JSON]  -> response body on stdout; non-2xx fails
      api() {
        local out data=()
        [ $# -ge 3 ] && data=(--data-binary "$3")
        if ! out=$(curl -sS --fail-with-body -X "$1" \
            -H "Authorization: Token $token" -H "Content-Type: application/json" \
            "''${data[@]}" "${api}$2" 2>&1); then
          echo "  $1 $2 failed: $out" >&2
          return 1
        fi
        # the API answers `null` for empty lists
        if [ "$out" = null ]; then out='[]'; fi
        printf '%s' "$out"
      }
      # upsert KIND PATH NAME ID JSON: PUT PATH/ID if ID is set, else POST PATH
      upsert() {
        local kind=$1 path=$2 name=$3 id=$4 body=$5
        if [ -n "$id" ]; then
          echo "$kind $name: update"
          api PUT "$path/$id" "$body" >/dev/null || failed=1
        else
          echo "$kind $name: create"
          api POST "$path" "$body" >/dev/null || failed=1
        fi
      }

      # management needs a moment after start
      for i in $(seq 60); do
        api GET /groups >/dev/null 2>&1 && break
        [ "$i" = 60 ] && { echo "NetBird API not reachable or token rejected:" >&2; api GET /groups >/dev/null; exit 1; }
        sleep 5
      done

      # --- groups ---------------------------------------------------------
      peers=$(api GET /peers)
      groups=$(api GET /groups)
      wanted=$(jq -c '(.jwtGroups // []) as $jwt | [
          (.groups // {} | keys[]),
          (.networks // {} | .[] | (.resources // {} | .[] | .groups[]?), (.routers // [] | .[] | .peerGroups[])),
          (.routes // {} | .[] | .peerGroups[], .groups[]),
          (.policies // {} | .[] | .sources[]?, .destinations[]?),
          (.nameservers // {} | .[] | .groups[])
        ] | unique | map(select(. != "All")) - $jwt' "$spec")

      # JWT groups (from the Keycloak `groups` claim) must be created by
      # NetBird itself on login: it ignores claim names that match a group
      # made through the API (issued "api"). Remove such stale groups, and
      # the policies/routes that reference them (re-created below).
      for name in $(jq -r '.jwtGroups // [] | .[]' "$spec"); do
        gid=$(jq -r --arg n "$name" '[.[] | select(.name == $n and .issued != "jwt")][0].id // empty' <<<"$groups")
        [ -n "$gid" ] || continue
        echo "group $name: made through the API, replacing it with the one from the login"
        for pid in $(api GET /policies | jq -r --arg g "$gid" '.[] | select([.rules[] | (.sources // [])[], (.destinations // [])[] | .id] | index($g)) | .id'); do
          echo "  policy $pid: delete (references it)"; api DELETE "/policies/$pid" >/dev/null || failed=1
        done
        for rid in $(api GET /routes | jq -r --arg g "$gid" '.[] | select(((.groups // []) + (.peer_groups // [])) | index($g)) | .id'); do
          echo "  route $rid: delete (references it)"; api DELETE "/routes/$rid" >/dev/null || failed=1
        done
        api DELETE "/groups/$gid" >/dev/null || failed=1
      done
      groups=$(api GET /groups)

      for name in $(jq -r '.[]' <<<"$wanted"); do
        declared=$(jq -c --arg n "$name" '.groups[$n].peers // []' "$spec")
        ids=$(jq -c --argjson want "$declared" '[.[] | select(.name as $n | $want | index($n)) | .id]' <<<"$peers")
        for p in $(jq -r --argjson have "$(jq -c '[.[].name]' <<<"$peers")" '.[] | select(. as $p | $have | index($p) | not)' <<<"$declared"); do
          echo "group $name: peer '$p' not enrolled (yet), skipped"
        done
        existing=$(jq -c --arg n "$name" '[.[] | select(.name == $n)][0] // empty' <<<"$groups")
        if [ -z "$existing" ]; then
          upsert group /groups "$name" "" "$(jq -nc --arg n "$name" --argjson p "$ids" '{name: $n, peers: $p}')"
        else
          missing=$(jq -c --argjson e "$existing" '[.[] | select(. as $i | [($e.peers // [])[].id] | index($i) | not)]' <<<"$ids")
          if [ "$missing" != "[]" ]; then
            upsert group /groups "$name" "$(jq -r .id <<<"$existing")" "$(jq -nc --argjson e "$existing" --argjson m "$missing" '{
              name: $e.name,
              peers: ([($e.peers // [])[].id] + $m),
              resources: [($e.resources // [])[] | {id, type}]
            }')"
          fi
        fi
      done

      groups=$(api GET /groups)

      # names -> ids (JSON array of names on stdin)
      gids() { jq -c --argjson g "$groups" '[.[] as $n | $g[] | select(.name == $n) | .id]'; }
      # objects whose groups don't exist yet (JWT groups before anyone of
      # them logged in) are skipped until a later run
      waiting() { echo "$1: skipped, its groups don't exist yet (JWT groups appear on a member's first login)"; }

      # --- networks: resources + routers ------------------------------------
      networks=$(api GET /networks)
      for name in $(jq -r '.networks // {} | keys[]' "$spec"); do
        net=$(jq -c --arg n "$name" '.networks[$n]' "$spec")
        id=$(jq -r --arg n "$name" '[.[] | select(.name == $n)][0].id // empty' <<<"$networks")
        body=$(jq -c --arg n "$name" '{name: $n, description: (.description // "")}' <<<"$net")
        if [ -z "$id" ]; then
          echo "network $name: create"
          id=$(api POST /networks "$body" | jq -r .id) || { failed=1; continue; }
        else
          upsert network /networks "$name" "$id" "$body"
        fi

        resources=$(api GET "/networks/$id/resources")
        for r in $(jq -r '.resources // {} | keys[]' <<<"$net"); do
          res=$(jq -c --arg r "$r" '.resources[$r]' <<<"$net")
          rid=$(jq -r --arg r "$r" '[.[] | select(.name == $r)][0].id // empty' <<<"$resources")
          if jq -e '.delete == true' <<<"$res" >/dev/null; then
            if [ -n "$rid" ]; then
              echo "network $name resource $r: delete"
              api DELETE "/networks/$id/resources/$rid" >/dev/null || failed=1
            fi
            continue
          fi
          upsert "network $name resource" "/networks/$id/resources" "$r" "$rid" "$(jq -c --arg r "$r" --argjson g "$(jq -c .groups <<<"$res" | gids)" '{
            name: $r, description: (.description // ""), address, enabled: true, groups: $g
          }' <<<"$res")"
        done

        routers=$(api GET "/networks/$id/routers")
        while read -r rt; do
          pg=$(jq -c .peerGroups <<<"$rt" | gids)
          rtid=$(jq -r --argjson pg "$pg" '[.[] | select((.peer_groups // []) | sort == ($pg | sort))][0].id // empty' <<<"$routers")
          upsert "network $name router" "/networks/$id/routers" "$(jq -r '.peerGroups | join(",")' <<<"$rt")" "$rtid" "$(jq -c --argjson pg "$pg" '{
            peer_groups: $pg, metric: (.metric // 9999), masquerade: (.masquerade // true), enabled: true
          }' <<<"$rt")"
        done < <(jq -c '.routers // [] | .[]' <<<"$net")
      done

      # --- routes (exit node) ---------------------------------------------
      routes=$(api GET /routes)
      for name in $(jq -r '.routes // {} | keys[]' "$spec"); do
        rt=$(jq -c --arg n "$name" '.routes[$n]' "$spec")
        id=$(jq -r --arg n "$name" '[.[] | select(.network_id == $n)][0].id // empty' <<<"$routes")
        pg=$(jq -c .peerGroups <<<"$rt" | gids); g=$(jq -c .groups <<<"$rt" | gids)
        if [ "$pg" = "[]" ] || [ "$g" = "[]" ]; then waiting "route $name"; continue; fi
        upsert route /routes "$name" "$id" "$(jq -c --arg n "$name" --arg id "$id" \
          --argjson pg "$pg" --argjson g "$g" '{
            network_id: $n, description: (.description // ""), enabled: true,
            network, peer_groups: $pg, groups: $g,
            metric: (.metric // 9999), masquerade: (.masquerade // true),
            keep_route: false, skip_auto_apply: (.skipAutoApply // false)
          } + (if $id != "" then {id: $id} else {} end)' <<<"$rt")"
      done

      # --- policies -------------------------------------------------------
      policies=$(api GET /policies)
      for name in $(jq -r '.policies // {} | keys[]' "$spec"); do
        p=$(jq -c --arg n "$name" '.policies[$n]' "$spec")
        id=$(jq -r --arg n "$name" '[.[] | select(.name == $n)][0].id // empty' <<<"$policies")
        # `enabled = false` without rules: switch off an existing policy as is
        if jq -e '.enabled == false and (has("sources") | not)' <<<"$p" >/dev/null; then
          cur=$(jq -c --arg n "$name" '[.[] | select(.name == $n)][0] // empty' <<<"$policies")
          if [ -n "$cur" ] && jq -e '.enabled' <<<"$cur" >/dev/null; then
            upsert policy /policies "$name (disable)" "$id" "$(jq -c '{
              name, description: (.description // ""), enabled: false,
              source_posture_checks: (.source_posture_checks // []),
              rules: [(.rules // [])[] | . + {
                sources: [.sources[]?.id], destinations: [.destinations[]?.id]
              } | with_entries(select(.value != null))]
            }' <<<"$cur")"
          fi
          continue
        fi
        src=$(jq -c .sources <<<"$p" | gids); dst=$(jq -c .destinations <<<"$p" | gids)
        if [ "$src" = "[]" ] || [ "$dst" = "[]" ]; then waiting "policy $name"; continue; fi
        upsert policy /policies "$name" "$id" "$(jq -c --arg n "$name" \
          --argjson s "$src" --argjson d "$dst" '{
            name: $n, description: (.description // ""), enabled: true,
            rules: [({
              name: $n, enabled: true, action: "accept",
              bidirectional: (.bidirectional // false),
              protocol: (.protocol // "all"),
              sources: $s, destinations: $d
            } + (if .ports then {ports: .ports} else {} end))]
          }' <<<"$p")"
      done

      # --- DNS nameservers ------------------------------------------------
      nameservers=$(api GET /dns/nameservers)
      for name in $(jq -r '.nameservers // {} | keys[]' "$spec"); do
        ns=$(jq -c --arg n "$name" '.nameservers[$n]' "$spec")
        id=$(jq -r --arg n "$name" '[.[] | select(.name == $n)][0].id // empty' <<<"$nameservers")
        g=$(jq -c .groups <<<"$ns" | gids)
        if [ "$g" = "[]" ]; then waiting "nameservers $name"; continue; fi
        upsert nameservers /dns/nameservers "$name" "$id" "$(jq -c --arg n "$name" \
          --argjson g "$g" '{
            name: $n, description: (.description // ""), enabled: true,
            nameservers: [.ips[] | {ip: ., ns_type: "udp", port: 53}],
            groups: $g, primary: false, domains, search_domains_enabled: false
          }' <<<"$ns")"
      done

      # --- account settings (merged into the current ones) -----------------
      if jq -e 'has("settings")' "$spec" >/dev/null; then
        account=$(api GET /accounts | jq -c '.[0]')
        body=$(jq -c --slurpfile s "$spec" '{settings: (.settings + $s[0].settings)}' <<<"$account")
        if [ "$(jq -c .settings <<<"$account")" != "$(jq -c .settings <<<"$body")" ]; then
          upsert settings /accounts account "$(jq -r .id <<<"$account")" "$body"
        fi
      fi

      [ "$failed" = 0 ] || { echo "some changes failed, see above" >&2; exit 1; }
      echo "NetBird is in sync with acl.nix"
    '';
  };
}
