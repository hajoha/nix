# draw.io web editor (https://github.com/jgraph/drawio): the release's
# prebuilt webapp (src/main/webapp), served as static files by nix-nginx at
# drawio.<domain> for OpenCloud's draw.io extension (pkgs/opencloud-drawio).
# No server part: the editor's cloud sign-ins, /proxy and server-side export
# need jgraph's docker image, embedding in OpenCloud needs none of them.
# js/PreConfig.js (instance settings) is replaced by nginx.
#
# Bump: new version, hash = `nix hash path` of the unpacked tag tarball
# (or build once and copy the "got:").
{ stdenvNoCC, fetchFromGitHub }:
stdenvNoCC.mkDerivation (finalAttrs: {
  pname = "drawio-web";
  version = "33.0.9";

  src = fetchFromGitHub {
    owner = "jgraph";
    repo = "drawio";
    rev = "v${finalAttrs.version}";
    hash = "sha256-b/Ib1Ob+ApPVuPCIRBr6bn/NE2TKZoSH7Oci8nD81m4=";
  };

  dontConfigure = true;
  dontBuild = true;
  dontFixup = true;
  # WEB-INF/META-INF are Tomcat's (jgraph's image drops them too)
  installPhase = ''
    cp -r src/main/webapp $out
    rm -rf $out/WEB-INF $out/META-INF
  '';
})
