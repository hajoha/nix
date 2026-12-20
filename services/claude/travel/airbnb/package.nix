# @openbnb/mcp-server-airbnb (github.com/openbnb-org/mcp-server-airbnb, MIT):
# MCP server for Airbnb search + listing details, scrapes airbnb.com (no key).
# Built from the npm release (dist/ is prebuilt JS). Upstream's tarball has
# no lockfile: ./package.json is upstream's minus scripts/devDependencies,
# ./package-lock.json generated from it (npm install --package-lock-only);
# bump them together with `version` and the tarball hash (dist.integrity).
# Respects Airbnb's robots.txt by default; each tool call can override that
# (ignoreRobotsText), the server-wide switch (--ignore-robots-txt) is off.
{
  lib,
  buildNpmPackage,
  fetchurl,
  importNpmLock,
  nodejs_24,
  makeWrapper,
}:
buildNpmPackage rec {
  pname = "mcp-server-airbnb";
  version = "0.4.0";

  src = fetchurl {
    url = "https://registry.npmjs.org/@openbnb/mcp-server-airbnb/-/mcp-server-airbnb-${version}.tgz";
    hash = "sha512-JUZQrp+VUAHYa9pjmZGGSKPhexyXcTAxKJwnFvoA5dzo7k6ltHffxGUf6T7yZuLxMQl8y44HmN5c94/ISaNjVg==";
  };
  sourceRoot = "package";

  nodejs = nodejs_24;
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
    mkdir -p $out/lib/${pname} $out/bin
    cp -r dist package.json node_modules $out/lib/${pname}/
    makeWrapper ${lib.getExe nodejs_24} $out/bin/${pname} \
      --add-flags $out/lib/${pname}/dist/index.js
    runHook postInstall
  '';

  meta = {
    description = "MCP server for Airbnb search and listing details";
    homepage = "https://github.com/openbnb-org/mcp-server-airbnb";
    license = lib.licenses.mit;
    mainProgram = pname;
  };
}
