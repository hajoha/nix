# OpenSpeedTest (https://openspeedtest.com): static HTML5 speed test, served
# by nginx without an app server. Upstream has no releases, so a commit is
# pinned. Used by nix-nginx (openspeedtest.<domain>, LAN/Wi-Fi) and the VPS
# (speedtest.monitor.<domain>, internet). Server settings follow
# https://github.com/openspeedtest/Nginx-Configuration.
{ fetchFromGitHub }:
fetchFromGitHub {
  owner = "openspeedtest";
  repo = "Speed-Test";
  rev = "f4263546f50694a154fdd27a03000390949068df"; # 2026-04-22
  hash = "sha256-CkVFfG2LS7tWS0hycGK/py5cvDqmFQbm5AoKsMDrC10=";
}
