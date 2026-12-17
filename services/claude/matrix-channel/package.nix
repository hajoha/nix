# claude-channel-matrix (github.com/metalchef1/Claude-Connect-Matrix-Integration):
# an MCP "channel" that pushes messages from one Matrix room into a running,
# interactive Claude Code session and gives Claude reply/react/edit tools,
# plus permission prompts relayed to the room ("yes abcde" / "no abcde").
#
# Pinned to the commit whose server.ts was reviewed (only talks to
# MATRIX_HOMESERVER_URL; the startup PowerShell call is Windows-only and
# fails harmlessly here). Upstream ships no lockfile: ./package.json is
# upstream's plus `marked`, ./package-lock.json generated from it
# (npm install --package-lock-only); bump them together with `rev`.
# ./homelab.patch:
#  - replies/edits also carry Matrix HTML (formatted_body) rendered from
#    Markdown, so Element shows formatting
#  - "!" messages drive the Claude Code TUI in tmux instead of reaching Claude
#    (!esc, !restart, !screen, !key …, !<cmd> -> /<cmd>; MATRIX_TMUX_* env)
#  - a dialog that stays on the terminal for ~10 s (selection, confirmation)
#    is posted to the room once, to be answered with !key
# Runs on Node (type stripping), not Bun.
{
  lib,
  buildNpmPackage,
  fetchFromGitHub,
  importNpmLock,
  nodejs_24,
  makeWrapper,
}:
buildNpmPackage {
  pname = "claude-channel-matrix";
  version = "0.0.1-unstable-2026-06-20";

  src = fetchFromGitHub {
    owner = "metalchef1";
    repo = "Claude-Connect-Matrix-Integration";
    rev = "094bbbdc66755becb98323aee2fe1ba2839b136b";
    hash = "sha256-NtCpqp2Vy0MXye/OMRXxmB1lIdAwljDxXXdOgbKu4xE=";
  };

  nodejs = nodejs_24;
  patches = [ ./homelab.patch ];
  postPatch = ''
    cp ${./package.json} package.json
    cp ${./package-lock.json} package-lock.json
  '';
  npmDeps = importNpmLock { npmRoot = ./.; };
  npmConfigHook = importNpmLock.npmConfigHook;
  dontNpmBuild = true;

  nativeBuildInputs = [ makeWrapper ];
  installPhase = ''
    runHook preInstall
    mkdir -p $out/lib/claude-channel-matrix $out/bin
    cp -r server.ts package.json node_modules $out/lib/claude-channel-matrix/
    makeWrapper ${lib.getExe nodejs_24} $out/bin/claude-channel-matrix \
      --add-flags --no-warnings \
      --add-flags $out/lib/claude-channel-matrix/server.ts
    runHook postInstall
  '';

  meta = {
    description = "Matrix channel for Claude Code";
    license = lib.licenses.asl20;
    mainProgram = "claude-channel-matrix";
  };
}
