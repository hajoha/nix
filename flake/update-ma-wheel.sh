# update-ma-wheel: pin services/hass/music-assistant-wheel.json to the
# official release wheel of the music-assistant version nixpkgs (flake.lock)
# currently builds for nix-homeassistant. Run after `nix flake update`; the
# weekly update-flake-lock workflow does this itself.

git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "run this inside the repo" >&2; exit 1; }
cd "$(git rev-parse --show-toplevel)"
file=services/hass/music-assistant-wheel.json

version=$(nix eval --raw '.#nixosConfigurations.homelab.config.containers.nix-homeassistant.config.services.music-assistant.package.version')
old=$(jq -r .version "$file")
if [ "$version" = "$old" ]; then
  echo "music-assistant wheel already pinned to $version"
  exit 0
fi
url="https://github.com/music-assistant/server/releases/download/$version/music_assistant-$version-py3-none-any.whl"
hash=$(nix store prefetch-file --json "$url" | jq -r .hash)
jq -n --arg v "$version" --arg h "$hash" '{version: $v, hash: $h}' >"$file"
echo "music-assistant wheel: $old -> $version ($hash)"
