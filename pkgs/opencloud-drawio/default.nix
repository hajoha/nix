# OpenCloud web extension "draw-io" (opencloud-eu/web-extensions): opens,
# creates and edits .drawio files (and imports .vsdx) in OpenCloud, with the
# editor embedded from `url`: here the self-hosted one (pkgs/drawio-web),
# written into manifest.json instead of upstream's embed.diagrams.net.
# OpenCloud loads it from WEB_ASSET_APPS_PATH (services/opencloud).
#
# Bump: new version, hash = `nix hash path` of the zip's draw-io/ folder.
{
  stdenvNoCC,
  fetchzip,
  jq,
  url,
}:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "opencloud-drawio";
  version = "2.3.0";

  src = fetchzip {
    url = "https://github.com/opencloud-eu/web-extensions/releases/download/draw-io-v${finalAttrs.version}/draw-io-${finalAttrs.version}.zip";
    hash = "sha256-lhOOc1HN0FOo3aioubuveZ2fPycPhm0Ppus3WG/gQ2E=";
  };

  nativeBuildInputs = [ jq ];
  dontConfigure = true;
  dontBuild = true;
  installPhase = ''
    cp -r . $out
    chmod -R u+w $out
    jq --arg u "${url}" '.config.url = $u' manifest.json > $out/manifest.json
    # its CSP file names embed.diagrams.net; services/opencloud's csp has ours
    rm -f $out/csp.defaults.yaml
  '';
})
