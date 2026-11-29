# BVG/VBB departures as sensors (data for berlin-transport-card.nix).
# https://github.com/vas3k/home-assistant-berlin-transport
{
  fetchFromGitHub,
  buildHomeAssistantComponent,
}:

buildHomeAssistantComponent rec {
  owner = "vas3k";
  domain = "berlin_transport";
  version = "0.5.1";
  src = fetchFromGitHub {
    inherit owner;
    repo = "home-assistant-berlin-transport";
    tag = "v${version}";
    hash = "sha256-dZ1MeIC9DxFxW/nTQiA3iaZ/k9VkGpR4CioUvqZrZkg=";
  };
}
