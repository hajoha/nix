# Travel assistant kit for the Claude bot (imported by ../default.nix):
#
#   MCP servers (user scope in ~/.claude.json, written on every start)
#     kiwi      Kiwi.com's official remote server (https://mcp.kiwi.com, no
#               key): flight search incl. virtual interlining, booking links
#     airbnb    Airbnb search + listing details (./airbnb), no key
#   Skills (copied into ~/.claude/skills/<name> on every start; Claude's own
#   skills there are left alone)
#     fli-flights                     ./skills: Google Flights through the
#                                     `fli` CLI (./fli.nix), no key, no browser
#     google-flights, google-hotels   skillhq, drive Google Flights/Hotels with
#                                     the agent-browser CLI (pinned commits)
#     travel-basics                   ./skills: transit (Transitous, Europe-wide
#                                     incl. DB + ÖPNV), weather (Open-Meteo),
#                                     currency (open.er-api.com) via curl
#   Tools: agent-browser (nixpkgs), wrapped to use the Playwright Chromium.
#
# Bump a skill: new `rev`, hash from
#   nix hash path <unpacked tarball dir>   (or build once, copy the "got:")
{
  lib,
  pkgs,
  browsers,
}:
let
  fli = pkgs.callPackage ./fli.nix { };
  airbnb = pkgs.callPackage ./airbnb/package.nix { };

  skillhq =
    repo: rev: hash:
    pkgs.fetchFromGitHub {
      owner = "skillhq";
      inherit repo rev hash;
    };

  # name in ~/.claude/skills = the skill's `name:` frontmatter
  skills = {
    google-flights =
      skillhq "flight-search" "49ed0d291fef933d52e3722e1e99ec710786f01d"
        "sha256-i/VSfBoCTLCCGgGPDvbDiRgba/eMZevk9vckxm7vl6c=";
    google-hotels =
      skillhq "hotel-search" "21fccbc2c60b531cd1fd90a17f0ed63cf9eea818"
        "sha256-t2VpkYNN8tA27jn4SxzWs+fucxl7mNGRSPO5QKEW7mY=";
    travel-basics = ./skills/travel-basics;
    fli-flights = ./skills/fli-flights;
  };

  # agent-browser looks for Chrome itself (or downloads one: not possible
  # here). Point it at the Playwright Chromium; the container is the sandbox.
  agentBrowser = pkgs.writeShellScriptBin "agent-browser" ''
    if [ -z "''${AGENT_BROWSER_EXECUTABLE_PATH:-}" ]; then
      for c in ${browsers}/chromium-*/chrome-linux*/chrome; do
        AGENT_BROWSER_EXECUTABLE_PATH=$c
      done
      export AGENT_BROWSER_EXECUTABLE_PATH
    fi
    export AGENT_BROWSER_ARGS=''${AGENT_BROWSER_ARGS:---no-sandbox}
    exec ${lib.getExe pkgs.agent-browser} "$@"
  '';
in
{
  tools = [
    agentBrowser
    fli # `fli` CLI (fli-flights skill)
  ];

  mcpServers = {
    kiwi = {
      type = "http";
      url = "https://mcp.kiwi.com";
    };
    airbnb.command = lib.getExe airbnb;
  };

  # bash: replace each managed skill in $sk (~/.claude/skills) by the pinned copy
  installSkills = lib.concatStrings (
    lib.mapAttrsToList (name: src: ''
      rm -rf "$sk/${name}"
      cp -rL --no-preserve=mode ${src} "$sk/${name}"
    '') skills
  );

  prompt = ''
    You are also Johann's travel assistant. For trips: flights via the
    `kiwi` MCP tools and the fli-flights skill (compare both;
    google-flights skill as a browser fallback), hotels via the google-hotels skill, holiday rentals
    via the `airbnb` tools, trains/ÖPNV, weather and currency via the
    travel-basics skill, anything else (Booking.com, airline or hotel
    sites) via the browsers. Plan options as separate trips in TREK when
    asked. Prices are snapshots: give the date/time you saw them and the
    booking link, never book or pay yourself.
  '';
}
