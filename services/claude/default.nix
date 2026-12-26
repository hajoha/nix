# Claude Code you chat with over Matrix, as @claude:hackler.io on nix-matrix.
# Two front ends, pick one with `mode` below (they share the bot account):
#
#   "channel"  ONE interactive Claude Code session in tmux, fed by the
#              claude-channel-matrix MCP channel (./matrix-channel). Bound to
#              ONE room (`channelRoom`). Claude answers with its reply tool and
#              Permission mode bypassPermissions: nothing waits for a choice
#              in the terminal; Claude is told to ask in the chat before
#              irreversible outside effects (mails, deleting, payments).
#              The session survives restarts via --continue.
#              Claude Code shows a "development channels" warning on EVERY start;
#              ./channel-accept.sh answers it (and the first-start trust/MCP
#              dialogs) so the bot comes back after a deploy by itself.
#              Look at / type into the session: `claude-attach` (detach: C-b d).
#              From the room: `!` commands go to the terminal, not to Claude
#              (!help, !esc = interrupt, !restart, !screen, !key …, !compact,
#              !clear, !model sonnet …); see matrix-channel/homelab.patch.
#   "bridge"   ./bridge.py: every message from an allowed user -> `claude -p`,
#              one resumed session per room, any number of rooms, no prompts
#              (--dangerously-skip-permissions). In the chat: !new, !stop, !help.
#
# Browser: headless Chromium (Playwright's build from nixpkgs, no Firefox/WebKit)
# through the Playwright MCP server (`playwright`, user scope / --mcp-config; profile with
# logins in /var/lib/claude/browser, screenshots etc. in workspace/playwright),
# and for scripts: Python `playwright` (python3 on PATH), PLAYWRIGHT_BROWSERS_PATH
# set. npm's playwright only works in the same version as nixpkgs' driver.
#
# Travel assistant (./travel): MCP servers kiwi, airbnb; skills fli-flights
# (Google Flights CLI), google-flights, google-hotels (agent-browser) and
# travel-basics (transit/ÖPNV, weather, currency). Channel mode only for the
# skills (installed by the start script), MCP servers in both modes.
#
# Instagram (./reels): `reel-fetch` (yt-dlp, ffmpeg, whisper.cpp) and
# `kitchenowl-photo` on PATH, skill insta-recipe (reel -> KitchenOwl recipe
# with the thumbnail as photo). Caption + thumbnail need no account; only
# the video fallback needs `instagram-cookies` (below).
#
# Either way rooms must be unencrypted (no E2EE support), and Claude runs as
# the unprivileged user `claude`: it can do what that user can inside this
# container (its home, the workspace, outbound network to the public internet
# and nix-matrix only, see the firewall below). No sudo, and no packages
# beyond `tools`: /nix/store is the host's and read-only.
#
#   /var/lib/claude             home: ~/.claude (sessions), ~/.claude.json
#   /var/lib/claude/workspace   Claude's working directory (bridge: inbox/ =
#                               files sent; channel: .mcp.json written on start)
#   /var/lib/claude/bridge      bridge: sessions.json (room -> session), sync.json
#   /var/lib/claude/channel     channel: access.json (written on start, static)
#
# Secrets (secrets.enc.yaml):
#   matrix-token    access token of @claude:hackler.io; in #admins:hackler.io
#                   (services/matrix): `!admin users create claude` (prints
#                   a password), then `!admin users issue-token claude <pw>`
#   matrix-allowed  "@you:hackler.io,…"  who may talk to it / invite it
#   trek-token      static TREK MCP token ("trek_…"), made with its sha256 in
#                   services/trek by the one-liner in CLAUDE.md; TREK
#                   registers it itself (trek-mcp-setup). "later" = no TREK.
#                   Acts as `mcpUser` in services/trek.
#   (KitchenOwl's MCP token is no sops secret: KitchenOwl mints it itself and
#   the host hands it over, see `kitchenowlToken` below and services/kitchenowl)
#   instagram-cookies  Netscape cookies.txt of a logged-in (throwaway)
#                   Instagram account, only for `reel-fetch --video`;
#                   "later" = none. See CLAUDE.md for the one-liner.
#   vars.claude.CLAUDE_CODE_OAUTH_TOKEN   from `claude setup-token` (uses your
#                   Claude subscription). For an API key instead, change the
#                   var below to ANTHROPIC_API_KEY.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.homelab) nodes domain;
  self = nodes.nix-claude;
  matrix = nodes.nix-matrix;
  trek = nodes.nix-trek;
  kitchenowl = nodes.nix-kitchenowl;

  # "channel" or "bridge", see above
  mode = "channel";
  # channel mode: the room's internal ID (Element: Room settings → Advanced),
  # e.g. "!AbCdEf:hackler.io". Invite @claude:hackler.io there.
  channelRoom = "!swHLTznCnHq5n-tcVgE83l8_e63kRbUfuyCrJjnnVw0";

  home = "/var/lib/claude";
  workdir = "${home}/workspace";
  botId = "@claude:${domain}";
  claude = lib.getExe pkgs.claude-code;
  unit = if mode == "channel" then "claude-channel" else "claude-matrix";
  envFile = config.sops.templates."claude.env".path;

  # Chromium for Playwright, nothing else (the default bundle adds Firefox and
  # WebKit). Must come from the same playwright-driver as the Python/MCP side.
  browsers = pkgs.playwright-driver.browsers.override {
    withFirefox = false;
    withWebkit = false;
  };
  # its wrapper --set's PLAYWRIGHT_BROWSERS_PATH from playwright-driver.browsers
  playwrightMcp = pkgs.playwright-mcp.override {
    playwright-driver = pkgs.playwright-driver // {
      inherit browsers;
    };
  };
  # Claude Code starts it from ~/.claude.json (channel) / --mcp-config (bridge)
  playwrightServer = {
    command = lib.getExe playwrightMcp;
    args = [
      "--headless"
      "--browser"
      "chromium"
      # the container is the sandbox; Chromium's own needs user namespaces
      "--no-sandbox"
      "--output-dir"
      "${workdir}/playwright"
    ];
    # persistent profile: cookies/logins survive restarts. Via the env var,
    # not --user-data-dir: nixpkgs' wrapper turns on isolated mode unless
    # this var is set, and isolated + --user-data-dir refuses to start.
    env.PLAYWRIGHT_MCP_USER_DATA_DIR = "${home}/browser";
  };

  # flights/hotels/Airbnb/transit/weather MCP servers + skills, see ./travel
  travel = import ./travel { inherit lib pkgs browsers; };

  # Instagram reels -> KitchenOwl recipes, see ./reels
  reels = import ./reels {
    inherit lib pkgs kitchenowlToken;
    cookies = config.sops.secrets.instagram-cookies.path;
    kitchenowlUrl = kitchenowl.addr;
  };

  # German price comparison (billiger.de tool + Geizhals/idealo), see ./shopping
  shopping = import ./shopping { inherit pkgs; };

  # draw.io: jgraph's skill + headless CLI, links to the self-hosted editor
  drawio = import ./drawio {
    inherit pkgs;
    editorUrl = "https://drawio.${domain}";
  };

  # The channel's reply tool sends text only: images/files go through the
  # homeserver API with the bot's token (channel room by default)
  matrixSendFile = pkgs.writeShellApplication {
    name = "matrix-send-file";
    excludeShellChecks = [ "SC2016" ]; # jq programs in single quotes
    runtimeInputs = with pkgs; [
      curl
      jq
      file
      coreutils
      gnused
    ];
    text = ''
      f=''${1:?usage: matrix-send-file <file> [room id]  (images show inline)}
      room=''${2:-${toString channelRoom}}
      [ -n "$room" ] || { echo "no room: pass the room id" >&2; exit 1; }
      [ -s "$f" ] || { echo "no such file: $f" >&2; exit 1; }
      tok=$(sed -n 's/^MATRIX_TOKEN=//p' ${envFile})
      auth="Authorization: Bearer $tok"
      name=$(basename "$f")
      mime=$(file --mime-type -b "$f")
      size=$(stat -c %s "$f")
      uri=$(curl -sSf -H "$auth" -H "Content-Type: $mime" --data-binary @"$f" \
        "${matrix.addr}/_matrix/media/v3/upload?filename=$(jq -rn --arg n "$name" '$n|@uri')" \
        | jq -r .content_uri)
      case $mime in image/*) type=m.image ;; video/*) type=m.video ;; *) type=m.file ;; esac
      jq -n --arg t "$type" --arg n "$name" --arg u "$uri" --arg m "$mime" --argjson s "$size" \
        '{msgtype: $t, body: $n, url: $u, info: {mimetype: $m, size: $s}}' \
        | curl -sSf -X PUT -H "$auth" -H 'Content-Type: application/json' --data-binary @- \
          "${matrix.addr}/_matrix/client/v3/rooms/$(jq -rn --arg r "$room" '$r|@uri')/send/m.room.message/file$(date +%s%N)" \
        | jq -r '"sent " + .event_id'
    '';
  };

  # What Claude's Bash tool finds on PATH
  tools = with pkgs; [
    bashInteractive
    coreutils
    findutils
    diffutils
    gnugrep
    gnused
    gawk
    gnutar
    gzip
    unzip
    file
    which
    procps
    git
    openssh
    ripgrep
    fd
    jq
    curl
    wget
    (python3.withPackages (p: [ p.playwright ])) # uses `browsers` (common env)
    nodejs
    config.systemd.package # systemctl --user / journalctl --user (lingering below)
  ]
  ++ travel.tools
  ++ reels.tools
  ++ shopping.tools
  ++ drawio.tools
  ++ [ matrixSendFile ];

  environmentPrompt = travel.prompt + reels.prompt + shopping.prompt + drawio.prompt + ''
    You run in an isolated NixOS container (homelab, nix-claude) as the
    unprivileged user `claude`, without sudo. Your working directory is
    ${workdir}; keep files there. You cannot install packages (/nix/store is
    read-only, no nix-daemon); use what is on PATH. Only the public internet
    is reachable, not the LAN.
    For anything that must keep running (servers, loops), don't leave
    background processes: they die with this session. Write a user unit to
    ~/.config/systemd/user/<name>.service (WorkingDirectory=${workdir},
    Restart=always, WantedBy=default.target), then
    `systemctl --user daemon-reload && systemctl --user enable --now <name>`.
    These survive restarts and reboots (lingering is on). Logs:
    `journalctl --user -u <name>`.
    To send the user an image or file (screenshot, diagram, PDF): save it in
    the workspace and run `matrix-send-file <path>`; mention it in your reply.
    Web browsing: use the `playwright` MCP tools (headless Chromium, the
    profile with logins persists). For scripts use Python's `playwright`
    (sync_api, chromium, headless); browsers are preinstalled via
    PLAYWRIGHT_BROWSERS_PATH, never run `playwright install`.
    Groceries, recipes, meal plan and shared household expenses: the
    `kitchenowl` MCP tools (Johann's KitchenOwl; add to the shopping list
    when asked, recipes can be imported from a URL with scrape_recipe).
    If the kitchenowl or trek tools are missing or their calls fail with
    "connection refused", the session started before those services were
    up: it restarts by itself within a few minutes once they are; if not,
    ask the user to send `!restart`. Don't fall back to curl on their URLs.
  '';

  common = {
    HOME = home;
    # the Nix store copy can't update itself
    DISABLE_AUTOUPDATER = "1";
    PLAYWRIGHT_BROWSERS_PATH = "${browsers}";
    PLAYWRIGHT_SKIP_VALIDATE_HOST_REQUIREMENTS = "true";
    # Playwright's Chromium ships an empty font config: text in screenshots
    # would be boxes (its wrapper only --set-default's this)
    FONTCONFIG_FILE = "${
      pkgs.makeFontsConf {
        fontDirectories = with pkgs; [
          dejavu_fonts
          liberation_ttf
          noto-fonts-color-emoji
        ];
      }
    }";
  };

  hardening = {
    User = "claude";
    Group = "claude";
    WorkingDirectory = home;
    Restart = "always";
    RestartSec = 15;
    NoNewPrivileges = true;
    PrivateTmp = true;
    ProtectSystem = "strict";
    ReadWritePaths = [ home ];
  };

  # ── bridge ──────────────────────────────────────────────────────────────
  python = pkgs.python3.withPackages (p: [ p.markdown ]);

  # ── channel ─────────────────────────────────────────────────────────────
  channelPkg = pkgs.callPackage ./matrix-channel/package.nix { };
  channelState = "${home}/channel";
  tmuxSock = "/run/claude-tmux/sock";
  tmux = "${lib.getExe pkgs.tmux} -S ${tmuxSock}";

  # The MCP server Claude Code starts (from .mcp.json). Its settings come from
  # here, not from Claude's environment; the token from the sops env file.
  channelServer = pkgs.writeShellScript "claude-channel-matrix-run" ''
    MATRIX_ACCESS_TOKEN=$(${lib.getExe pkgs.gnused} -n 's/^MATRIX_TOKEN=//p' ${envFile})
    export MATRIX_ACCESS_TOKEN
    export MATRIX_HOMESERVER_URL=${matrix.addr}
    export MATRIX_ROOM_ID='${toString channelRoom}'
    export MATRIX_USER_ID='${botId}'
    export MATRIX_STATE_DIR=${channelState}
    export MATRIX_ACCESS_MODE=static # access.json read once: Claude can't widen it
    # "!" commands (homelab.patch) type into this tmux session
    export MATRIX_TMUX_BIN=${lib.getExe pkgs.tmux}
    export MATRIX_TMUX_SOCKET=${tmuxSock}
    export MATRIX_TMUX_SESSION=claude
    exec ${lib.getExe channelPkg}
  '';
  mcpJson = pkgs.writeText "mcp.json" (
    builtins.toJSON { mcpServers.matrix.command = "${channelServer}"; }
  );
  # TREK's MCP endpoint, straight to the container (plain HTTP, no Host or
  # Origin check on /mcp; not via nix-nginx, which lets 10.60/16 into the
  # LAN-only vhosts). The token is added at start from the sops env file.
  trekMcpUrl = "${trek.addr}/mcp";
  # KitchenOwl's built-in MCP server, also straight to the container. Its
  # token (a long-lived KitchenOwl JWT, minted by kitchenowl-mcp-setup there)
  # arrives through a read-only, root-only bind mount from the host
  # (hosts/homelab/containers.nix); copied for `claude` on every start.
  kitchenowlMcpUrl = "${kitchenowl.addr}/mcp";
  kitchenowlHandoff = "/run/kitchenowl-handoff/kitchenowl-token";
  kitchenowlToken = "/run/claude-tmux/kitchenowl-token";
  mcpPending = "/run/claude-tmux/mcp-pending";
  kitchenowlTokenCopy = pkgs.writeShellScript "claude-kitchenowl-token" ''
    if [ -s ${kitchenowlHandoff} ]; then
      ${pkgs.coreutils}/bin/install -o claude -g claude -m 400 ${kitchenowlHandoff} ${kitchenowlToken}
    else
      ${pkgs.coreutils}/bin/rm -f ${kitchenowlToken}
    fi
  '';

  bridgeMcpJson = pkgs.writeText "mcp.json" (
    builtins.toJSON { mcpServers = { playwright = playwrightServer; } // travel.mcpServers; }
  );

  channelPrompt = ''
    You are reached over Matrix through the `matrix` channel, usually from a
    phone. The user only sees what you send with the reply tool; reply to
    every message that way. The reply tool sends text only: to send an image
    or file (screenshot, diagram, PDF), run the shell command
    `matrix-send-file <path>` with Bash (it is on PATH, not an MCP tool or
    skill), then mention it in a reply. Replies are rendered as Markdown; keep them short
    and skimmable. Send a new reply (not an edit) when a long task is done.
    Nobody watches the terminal: never wait for input there. To ask the user
    something, send it with the reply tool (numbered options are fine) and
    wait for their next message.
    You run without permission prompts. Still ask in the chat and wait for an
    explicit ok before anything with outside effects that can't be undone:
    sending mails or messages to others, deleting data you did not create,
    payments, public posts. Reading, working in your workspace and managing
    your own user services need no ok.
    ${environmentPrompt}
  '';

  # Runs inside tmux. Resumes the last conversation in the workspace, if any.
  channelSession = pkgs.writeShellScript "claude-channel-session" ''
    # the channel is registered in the workspace's .mcp.json, and --continue
    # and the trust entry are per directory too (tmux starts in $HOME)
    cd ${workdir} || exit 1
    unset MATRIX_TOKEN MATRIX_ALLOWED TREK_MCP_TOKEN
    export XDG_RUNTIME_DIR=/run/user/$(id -u)
    export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
    cont=
    if ls ${home}/.claude/projects/${lib.replaceStrings [ "/" ] [ "-" ] workdir}/*.jsonl >/dev/null 2>&1; then
      cont=--continue
    fi
    run() {
      ${claude} --dangerously-load-development-channels server:matrix \
        --permission-mode bypassPermissions \
        --disallowedTools AskUserQuestion \
        --append-system-prompt ${lib.escapeShellArg channelPrompt} "$@"
    }
    started=$(date +%s)
    if [ -n "$cont" ]; then
      run --continue
      rc=$?
      # "No conversation found to continue" (e.g. only `claude -p` sessions
      # from the bridge): quits right away -> start a fresh session instead
      if [ "$rc" -ne 0 ] && [ $(($(date +%s) - started)) -lt 60 ]; then
        echo "nothing to continue (exit $rc), starting a new session"
        cont=
      fi
    fi
    if [ -z "$cont" ]; then
      run
      rc=$?
    fi
    # keep Claude's last output on screen for channel-accept / the journal
    echo
    echo "claude exited with code $rc (flags: $cont)"
    sleep 5
    exit $rc
  '';

  channelPrepare = pkgs.writeShellScript "claude-channel-prepare" ''
    set -eu
    PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.jq
      ]
    }
    install -d -m 700 ${channelState} ${workdir} ${workdir}/.claude ${home}/browser
    install -m 644 ${mcpJson} ${workdir}/.mcp.json
    # use the matrix server from .mcp.json without asking; merged, so rules
    # saved via "Yes, and don't ask again" in this file survive restarts
    s=${workdir}/.claude/settings.local.json
    [ -s "$s" ] || echo '{}' > "$s"
    jq '.enabledMcpjsonServers = ((.enabledMcpjsonServers // []) + ["matrix"] | unique)' \
      "$s" > "$s.tmp" && mv "$s.tmp" "$s"
    jq -n --arg a "$MATRIX_ALLOWED" \
      '{policy: "allowlist", allowFrom: ($a | split(",") | map(gsub("^\\s+|\\s+$"; "")) | map(select(. != "")))}' \
      > ${channelState}/access.json
    # bypassPermissions: skip its one-time warning dialog (documented setting)
    u=${home}/.claude/settings.json
    install -d -m 700 ${home}/.claude
    [ -s "$u" ] || echo '{}' > "$u"
    jq '.skipDangerousModePermissionPrompt = true' "$u" > "$u.tmp" && mv "$u.tmp" "$u"
    # skip first-run onboarding and the trust dialog for the workspace
    # (undocumented keys; ./channel-accept.sh answers the dialog otherwise)
    f=${home}/.claude.json
    [ -s "$f" ] || echo '{}' > "$f"
    jq --arg w ${workdir} '.hasCompletedOnboarding = true | .projects[$w].hasTrustDialogAccepted = true' \
      "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    # playwright as a user-scope server: no project-.mcp.json consent dialog
    # (a second server there turns it into a multi-select channel-accept
    # doesn't know)
    jq --argjson s ${
      lib.escapeShellArg (builtins.toJSON ({ playwright = playwrightServer; } // travel.mcpServers))
    } \
      '.mcpServers = ((.mcpServers // {}) + $s)' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    # skills (travel): managed ones replaced, Claude's own left alone
    sk=${home}/.claude/skills
    install -d -m 700 "$sk"
    ${travel.installSkills}
    ${reels.installSkills}
    ${shopping.installSkills}
    ${drawio.installSkills}
    # TREK (user scope too); "later"/empty token = not configured
    if [[ ''${TREK_MCP_TOKEN:-later} == trek_* ]]; then
      jq --arg u ${trekMcpUrl} --arg t "$TREK_MCP_TOKEN" \
        '.mcpServers.trek = {type: "http", url: $u, headers: {Authorization: ("Bearer " + $t)}}' \
        "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    else
      jq 'del(.mcpServers.trek)' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    fi
    # KitchenOwl: only once it has handed over a token
    if [ -s ${kitchenowlToken} ]; then
      jq --arg u ${kitchenowlMcpUrl} --rawfile t ${kitchenowlToken} \
        '.mcpServers.kitchenowl = {type: "http", url: $u, headers: {Authorization: ("Bearer " + $t)}}' \
        "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    else
      jq 'del(.mcpServers.kitchenowl)' "$f" > "$f.tmp" && mv "$f.tmp" "$f"
    fi
    chmod 600 "$f"
    # Claude Code connects to HTTP MCP servers once at start: one that is
    # down now (TREK/KitchenOwl still booting after a reboot or deploy) stays
    # missing for the whole session. Note it; claude-mcp-recheck restarts the
    # session once they answer.
    down=
    for u in $(jq -r '.mcpServers[] | select(.type? == "http") | .url | select(startswith("http://10."))' "$f"); do
      ${lib.getExe pkgs.curl} -s -m 5 -o /dev/null "$u" || down="$down $u"
    done
    if [ -n "$down" ]; then
      echo "MCP endpoints not up yet:$down"
      echo "$down" > ${mcpPending}
    else
      rm -f ${mcpPending}
    fi
  '';

  # root, from the timer: restart the session when the endpoints noted by
  # channelPrepare are reachable now
  mcpRecheck = pkgs.writeShellScript "claude-mcp-recheck" ''
    [ -s ${mcpPending} ] || exit 0
    for u in $(cat ${mcpPending}); do
      ${lib.getExe pkgs.curl} -s -m 5 -o /dev/null "$u" || { echo "still down: $u"; exit 0; }
    done
    echo "MCP endpoints up now, restarting ${unit}"
    rm -f ${mcpPending}
    ${config.systemd.package}/bin/systemctl try-restart ${unit}.service
  '';

  channelAccept = pkgs.writeShellApplication {
    name = "claude-channel-accept";
    runtimeInputs = [
      pkgs.tmux
      pkgs.gnugrep
      pkgs.gnused
      pkgs.coreutils
    ];
    text = builtins.readFile ./channel-accept.sh;
  };

  channelHealth = pkgs.writeText "claude-channel-health.py" ''
    import subprocess
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    class H(BaseHTTPRequestHandler):
        def do_GET(self):
            ok = subprocess.run(["${lib.getExe pkgs.tmux}", "-S", "${tmuxSock}",
                                 "has-session", "-t", "claude"]).returncode == 0
            body = b"ok\n" if ok else b"no session\n"
            self.send_response(200 if ok else 503)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass

    ThreadingHTTPServer(("0.0.0.0", ${toString self.port}), H).serve_forever()
  '';

  attach = pkgs.writeShellScriptBin "claude-attach" ''
    exec ${pkgs.util-linux}/bin/runuser -u claude -- ${tmux} attach -t claude
  '';
in
{
  assertions = [
    {
      assertion = mode == "bridge" || mode == "channel";
      message = "services/claude: mode must be \"bridge\" or \"channel\"";
    }
    {
      assertion = mode != "channel" || channelRoom != null;
      message = "services/claude: channel mode needs `channelRoom` (the room's internal ID)";
    }
  ];

  nixpkgs.config.allowUnfreePredicate = pkg: lib.getName pkg == "claude-code";

  users.users.claude = {
    isSystemUser = true;
    group = "claude";
    inherit home;
    shell = pkgs.bashInteractive;
    # own systemd user manager from boot on: Claude runs its long-lived jobs
    # as user units (~/.config/systemd/user), no sudo needed
    linger = true;
  };
  users.groups.claude = { };

  sops.defaultSopsFile = ./secrets.enc.yaml;
  sops.secrets = {
    matrix-token.restartUnits = [ "${unit}.service" ];
    matrix-allowed.restartUnits = [ "${unit}.service" ];
    trek-token.restartUnits = [ "${unit}.service" ];
    # read by reel-fetch at run time: no restart needed
    instagram-cookies = {
      owner = "claude";
      mode = "0400";
    };
  };

  homelab.sopsEnv.claude = {
    sopsFile = ./secrets.enc.yaml;
    vars = [ "CLAUDE_CODE_OAUTH_TOKEN" ];
    extra = {
      MATRIX_TOKEN = config.sops.placeholder.matrix-token;
      MATRIX_ALLOWED = config.sops.placeholder.matrix-allowed;
      TREK_MCP_TOKEN = config.sops.placeholder.trek-token;
    };
    owner = "claude";
    restartUnits = [ "${unit}.service" ];
  };

  systemd.services = lib.mkMerge [
    (lib.mkIf (mode == "bridge") {
      claude-matrix = {
        description = "Matrix chat bridge to Claude Code";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = tools;
        environment = common // {
          # straight to the container, not via nix-nginx (the firewall below
          # allows exactly this)
          MATRIX_HOMESERVER = matrix.addr;
          CLAUDE_BIN = claude;
          CLAUDE_WORKDIR = workdir;
          CLAUDE_APPEND_PROMPT = ''
            You are being chatted with over Matrix, often from a phone. Replies
            are rendered as Markdown; keep them short and skimmable, ask before
            long-running work. Files the user sends are saved under
            ${workdir}/inbox and referenced by path in the message.
            ${environmentPrompt}
          '';
          CLAUDE_TIMEOUT = toString (30 * 60);
          CLAUDE_MCP_CONFIG = "${bridgeMcpJson}";
          BRIDGE_STATE = "${home}/bridge";
          HEALTH_PORT = toString self.port;
        };
        serviceConfig = hardening // {
          ExecStart = "${pkgs.writeShellScript "claude-matrix-bridge" ''
            export XDG_RUNTIME_DIR=/run/user/$(id -u)
            export DBUS_SESSION_BUS_ADDRESS=unix:path=$XDG_RUNTIME_DIR/bus
            exec ${python}/bin/python3 ${./bridge.py}
          ''}";
          EnvironmentFile = envFile;
          StateDirectory = [
            "claude"
            "claude/bridge"
            "claude/browser"
          ];
          StateDirectoryMode = "0700";
          KillMode = "mixed"; # SIGTERM the bridge, then clean up running claude calls
        };
      };
    })

    (lib.mkIf (mode == "channel") {
      claude-channel = {
        description = "Claude Code session with the Matrix channel (tmux)";
        wantedBy = [ "multi-user.target" ];
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = tools ++ [ pkgs.tmux ];
        # tmux hands this environment to the session
        environment = common // {
          TERM = "xterm-256color";
        };
        serviceConfig = hardening // {
          Type = "forking";
          EnvironmentFile = envFile;
          StateDirectory = "claude";
          StateDirectoryMode = "0700";
          RuntimeDirectory = "claude-tmux";
          RuntimeDirectoryMode = "0700";
          # "+": as root, the handed-over token is root-only
          ExecStartPre = [
            "+${kitchenowlTokenCopy}"
            "${channelPrepare}"
          ];
          # Claude exits -> session ends -> tmux server exits -> restart
          ExecStart = "${tmux} new-session -d -s claude -x 200 -y 50 ${channelSession}";
          # in the background: answering the dialogs can take a while and
          # must not hold up the container's boot (deploys wait for it)
          ExecStartPost = "${pkgs.writeShellScript "claude-channel-accept-bg" ''
            ${lib.getExe channelAccept} ${tmuxSock} claude &
          ''}";
          ExecStop = "-${tmux} kill-server"; # nothing left to stop is fine
          TimeoutStartSec = 180;
        };
      };

      # a new KitchenOwl token (first login, rotation) -> pick it up
      claude-kitchenowl-token = {
        description = "Restart the Claude session for a new KitchenOwl token";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${config.systemd.package}/bin/systemctl try-restart ${unit}.service";
        };
      };

      claude-mcp-recheck = {
        description = "Restart the Claude session once TREK/KitchenOwl MCP are up";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${mcpRecheck}";
        };
      };

      claude-channel-health = {
        description = "Health endpoint for the Claude channel session";
        wantedBy = [ "multi-user.target" ];
        serviceConfig = {
          ExecStart = "${lib.getExe pkgs.python3} ${channelHealth}";
          User = "claude";
          Group = "claude";
          Restart = "always";
          RestartSec = 15;
        };
      };
    })
  ];

  systemd.timers.claude-mcp-recheck = lib.mkIf (mode == "channel") {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnBootSec = "2min";
      OnUnitActiveSec = "1min";
    };
  };

  systemd.paths.claude-kitchenowl-token = lib.mkIf (mode == "channel") {
    wantedBy = [ "paths.target" ];
    pathConfig.PathChanged = kitchenowlHandoff;
  };

  # Public internet only: no new outbound connections to private, CGNAT
  # (NetBird) or link-local ranges, for every user in the container, except
  # the homeserver's API port, TREK and KitchenOwl (their MCP endpoints). Replies (monitoring probe on the health port)
  # still go out. DNS is public (inventory `dns`), adguard is unreachable on
  # purpose.
  networking.firewall.extraCommands =
    let
      blocked4 = [
        "10.0.0.0/8"
        "172.16.0.0/12"
        "192.168.0.0/16"
        "100.64.0.0/10"
        "169.254.0.0/16"
      ];
      blocked6 = [ "fc00::/7" ];
      chain = ipt: allow: blocked: ''
        ${ipt} -N claude-egress 2>/dev/null || ${ipt} -F claude-egress
        ${ipt} -D OUTPUT -j claude-egress 2>/dev/null || true
        ${ipt} -I OUTPUT -j claude-egress
        ${ipt} -A claude-egress -o lo -j RETURN
        ${ipt} -A claude-egress -m conntrack --ctstate ESTABLISHED,RELATED -j RETURN
        ${allow}
        ${lib.concatMapStrings (net: ''
          ${ipt} -A claude-egress -d ${net} -j REJECT
        '') blocked}
      '';
    in
    chain "iptables"
      ''
        iptables -A claude-egress -p tcp -d ${matrix.ip} --dport ${toString matrix.port} -j RETURN
        iptables -A claude-egress -p tcp -d ${trek.ip} --dport ${toString trek.port} -j RETURN
        iptables -A claude-egress -p tcp -d ${kitchenowl.ip} --dport ${toString kitchenowl.port} -j RETURN
      ''
      blocked4
    + lib.optionalString config.networking.enableIPv6 (chain "ip6tables" "" blocked6);

  networking.firewall.extraStopCommands = ''
    iptables -D OUTPUT -j claude-egress 2>/dev/null || true
    ip6tables -D OUTPUT -j claude-egress 2>/dev/null || true
  '';

  environment.systemPackages = [
    pkgs.claude-code # e.g. `runuser -u claude -- claude` in /var/lib/claude/workspace
  ]
  ++ lib.optional (mode == "channel") attach;

  # Firewall ports come from the inventory (tcp/udp in nodes.nix)
  system.stateVersion = "25.11";
}
