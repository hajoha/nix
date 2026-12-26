# CLAUDE.md

NixOS + home-manager config; the homelab runs every service as a NixOS
container. Start with README.md (layout) and docs/ (add-service.md,
secrets.md, services.md, deploy.md).

## Working here

- One container = one entry in `inventory/nodes.nix` + `services/<name>/`.
  Follow docs/add-service.md; mirror an existing service rather than
  inventing structure.
- Claude usually runs in `dev-vm` (pkgs/dev-vm): no nix-daemon, no sops/age,
  no admin age key. It cannot build, deploy, create keys or encrypt secrets.
  Write the config, then hand the user the exact commands (below) instead of
  trying.
- New files must be visible to the flake (flakes only see files git knows):
  `git add -N <path>`; new `*.enc.yaml` too, or eval fails with "does not
  exist in Git repository".
- Never put secret values in Nix or the store; use sops (`*.enc.yaml`) and
  sops templates / `homelab.sopsEnv`.

## Secrets: one-liners

The node's key must exist first (`nix run .#new-node-key <node>`, it also
regenerates `.sops.yaml`), otherwise sops has no recipient for the file.

Create a NEW file (plaintext only on a pipe; refuses to overwrite):

```bash
nix shell nixpkgs#sops nixpkgs#jq nixpkgs#openssl -c bash -c 'f=services/<svc>/secrets.enc.yaml; [ ! -e $f ] || { echo "$f exists"; exit 1; }; jq -n --arg s "$(openssl rand -hex 32)" "{key:\$s}" | sops encrypt --filename-override $f /dev/stdin > $f.tmp && mv $f.tmp $f && git add $f && echo done'
```

Set/replace ONE key in an existing file (value is JSON, so strings need
inner quotes):

```bash
nix shell nixpkgs#sops -c bash -c 'read -rsp "value: " v; echo; sops set services/<svc>/secrets.enc.yaml "[\"key\"]" "\"$v\"" && echo done'
```

`homelab.sopsEnv` vars live under `vars.<group>.<VAR>`; `nix run .#sops-split-env`
(flake.nix) converts env-file values. Interactive editing: `sops <file>`.

### Matrix + Claude bot (services/matrix, services/claude)

```bash
# keys for both containers
nix run .#new-node-key nix-matrix && nix run .#new-node-key nix-claude

# Keycloak client secret for Continuwuity (key = client ID "matrix")
nix shell nixpkgs#sops nixpkgs#jq nixpkgs#openssl -c bash -c 'f=services/matrix/oidc.enc.yaml; [ ! -e $f ] || { echo "$f exists"; exit 1; }; jq -n --arg s "$(openssl rand -hex 32)" "{matrix:\$s}" | sops encrypt --filename-override $f /dev/stdin > $f.tmp && mv $f.tmp $f && git add $f && echo done'

# Claude bot: your Matrix ID + Claude token (`claude setup-token`); the bot's
# Matrix token does not exist yet, so it starts as "later"
nix shell nixpkgs#sops nixpkgs#jq -c bash -c 'f=services/claude/secrets.enc.yaml; [ ! -e $f ] || { echo "$f exists"; exit 1; }; read -rp "Your Matrix ID (@you:hackler.io): " me; [[ $me == @*:* ]] || { echo "need a full Matrix ID like @johann:hackler.io"; exit 1; }; read -rsp "CLAUDE_CODE_OAUTH_TOKEN (from claude setup-token): " t; echo; [ -n "$t" ] || { echo "empty token"; exit 1; }; jq -n --arg me "$me" --arg t "$t" "{\"matrix-token\":\"later\",\"matrix-allowed\":\$me,vars:{claude:{CLAUDE_CODE_OAUTH_TOKEN:\$t}}}" | sops encrypt --filename-override $f /dev/stdin > $f.tmp && mv $f.tmp $f && git add $f && echo done'

# in #admins:hackler.io: `!admin users create claude` (prints a password),
# then `!admin users issue-token claude <password>` -> paste the token here
nix shell nixpkgs#sops -c bash -c 'read -rsp "@claude access token: " t; echo; sops set services/claude/secrets.enc.yaml "[\"matrix-token\"]" "\"$t\"" && echo done'

# TREK MCP token for the bot, no TREK UI: a random "trek_…" token goes to
# services/claude (trek-token), its sha256 to services/trek (mcp-token-hash);
# trek-mcp-setup registers it in TREK's DB. Rerun to rotate.
nix shell nixpkgs#sops nixpkgs#openssl -c bash -c 't="trek_$(openssl rand -hex 24)"; h=$(printf %s "$t" | sha256sum | cut -d" " -f1); sops set services/claude/secrets.enc.yaml "[\"trek-token\"]" "\"$t\"" && sops set services/trek/secrets.enc.yaml "[\"mcp-token-hash\"]" "\"$h\"" && echo done'

# Instagram cookies for reel-fetch (services/claude/reels): log in to a
# throwaway Instagram account in a browser, export instagram.com cookies as
# Netscape cookies.txt (e.g. "Get cookies.txt LOCALLY"), then; "later" = none
nix shell nixpkgs#sops nixpkgs#jq -c bash -c 'read -rp "cookies.txt path: " c; grep -q instagram.com "$c" || { echo "no instagram.com cookies in $c"; exit 1; }; sops set services/claude/secrets.enc.yaml "[\"instagram-cookies\"]" "$(jq -Rs . < "$c")" && echo done && echo "now delete $c"'

# replace the Claude token (e.g. after "401 OAuth access token is invalid")
nix shell nixpkgs#sops -c bash -c 'read -rsp "CLAUDE_CODE_OAUTH_TOKEN: " t; echo; t=$(printf %s "$t" | tr -d "[:space:]"); [[ $t == sk-ant-oat01-* ]] || { echo "does not look like a setup-token (sk-ant-oat01-…)"; exit 1; }; echo "length ${#t}"; sops set services/claude/secrets.enc.yaml "[\"vars\"][\"claude\"][\"CLAUDE_CODE_OAUTH_TOKEN\"]" "\"$t\"" && echo done'
```

### KitchenOwl (services/kitchenowl)

```bash
nix run .#new-node-key nix-kitchenowl
# JWT key, Keycloak client secret (key = client ID), DB password: all random
nix shell nixpkgs#sops nixpkgs#jq nixpkgs#openssl -c bash -c 'd=services/kitchenowl; for x in "secrets jwt-secret" "oidc kitchenowl" "postgres password"; do set -- $x; f=$d/$1.enc.yaml; [ ! -e $f ] || { echo "$f exists"; continue; }; jq -n --arg k "$2" --arg s "$(openssl rand -hex 32)" "{(\$k):\$s}" | sops encrypt --filename-override $f /dev/stdin > $f.tmp && mv $f.tmp $f && git add $f && echo "$f done"; done'
```

The bot's MCP token needs no secret: log in to KitchenOwl once (as
`mcpUser` in services/kitchenowl), kitchenowl-mcp-setup does the rest.

Bootstrap order (admin account before Keycloak login) is in the header of
services/matrix/default.nix.

services/claude has two front ends (`mode` in its default.nix): "channel"
(interactive Claude Code in tmux + the pinned claude-channel-matrix MCP
channel; ./channel-accept.sh answers the startup dialogs, which Claude Code
shows on every start) and "bridge" (bridge.py, `claude -p` per message).
Channel facts checked on 2.1.332: the channel only registers via the
workspace .mcp.json (not --mcp-config); trust and MCP-consent dialogs
preselect the reject option.
