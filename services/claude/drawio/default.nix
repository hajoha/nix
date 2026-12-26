# draw.io diagrams for the Claude bot (imported by ../default.nix):
#
#   Skill drawio: jgraph's official one (jgraph/drawio-mcp,
#   plugins/claude-code/skills/drawio, pinned): Mermaid or XML -> .drawio,
#   ELK layout, export to PNG/SVG/PDF with the CLI.
#   drawio        the draw.io desktop CLI the skill calls, headless (Xvfb),
#                 with the flags a container needs
#   drawio-link   link that opens a .drawio in the self-hosted editor
#                 (drawio.<domain>, nix-nginx), the diagram in the #fragment;
#                 replaces the skill's app.diagrams.net URL
#
# Bump the skill: new `rev`, hash = `nix hash path` of the unpacked tarball.
{ pkgs, editorUrl }:
let
  skillSrc = pkgs.fetchFromGitHub {
    owner = "jgraph";
    repo = "drawio-mcp";
    rev = "05210d75036ba8ab47374d4bea2f8ff76f565e49"; # 2026-12-24
    hash = "sha256-kEWOrfg8UJHwSnWv6NwrUpZZBqtdlz+9qVHuMQZwOWs=";
  };

  # npm-lockfile-fix (a build tool of drawio) 0.1.1 fails nixpkgs'
  # pythonMetadataCheckPhase (its METADATA says 0.1.0); the tool works.
  # Drop once nixpkgs fixes it.
  drawioHeadless = pkgs.drawio-headless.override {
    drawio = pkgs.drawio.override {
      npm-lockfile-fix = pkgs.npm-lockfile-fix.overridePythonAttrs {
        dontCheckPythonMetadata = true;
      };
    };
  };

  # Electron's sandbox needs user namespaces (the container is the sandbox);
  # no GPU here
  drawio = pkgs.writeShellScriptBin "drawio" ''
    exec ${pkgs.lib.getExe drawioHeadless} "$@" --no-sandbox --disable-gpu
  '';

  drawioLink = pkgs.writeShellScriptBin "drawio-link" ''
    exec ${pkgs.python3}/bin/python3 -I ${./drawio-link.py} ${editorUrl} "$@"
  '';
in
{
  tools = [
    drawio
    drawioLink
  ];

  installSkills = ''
    rm -rf "$sk/drawio"
    cp -rL --no-preserve=mode ${skillSrc}/plugins/claude-code/skills/drawio "$sk/drawio"
  '';

  prompt = ''
    Diagrams: the drawio skill, with these differences here: nothing can be
    opened (no desktop, nobody at the terminal), so deliver instead. Default
    for a chat request: export a PNG (`-e -b 10 -s 2`), look at it yourself
    with Read and fix layout problems, send it with `matrix-send-file`, plus
    an edit link from `drawio-link <file.drawio> [title]` (the self-hosted
    editor, ${editorUrl}; never app.diagrams.net). Keep the .drawio in the
    workspace. The skill's mermaid-to-drawio.js is not needed: the `drawio`
    CLI is on PATH.
  '';
}
