# DHL Packstation availability (sensors per station) + its dashboard cards,
# which the integration serves and loads itself (no Lovelace resource needed).
# https://github.com/TimMixedIt/dhl-packstation
{
  fetchFromGitHub,
  buildHomeAssistantComponent,
}:

buildHomeAssistantComponent rec {
  owner = "TimMixedIt";
  domain = "dhl_packstation";
  version = "0.5.0";
  src = fetchFromGitHub {
    inherit owner;
    repo = "dhl-packstation";
    tag = version;
    hash = "sha256-anVXV9y4O7WB8Xu4x61Zu8XfdkPyRizQ/L6vm1brVVI=";
  };
}
