# Departure board card for the berlin_transport sensors.
# https://github.com/vas3k/lovelace-berlin-transport-card
{
  stdenvNoCC,
  fetchurl,
}:

stdenvNoCC.mkDerivation rec {
  pname = "berlin-transport-card";
  version = "0.1.1";
  src = fetchurl {
    url = "https://raw.githubusercontent.com/vas3k/lovelace-berlin-transport-card/v${version}/dist/berlin-transport-card.js";
    hash = "sha256-Gdu6pPHmsPq6nN3OT0Lq44sLk3caR2/ZY3wiJxPxixU=";
  };
  dontUnpack = true;
  installPhase = ''
    install -Dm644 $src $out/${pname}.js
  '';
}
