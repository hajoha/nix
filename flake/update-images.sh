# update-images: pin the OCI images in every tracked images.json to the
# digest their tag currently points to, so a rebuild restarts (and pulls)
# exactly the containers whose image changed.
#
#   nix run .#update-images             refresh digests, report newer versions
#   nix run .#update-images -- --bump   also move version tags to the newest
#                                       release with the same major version
#
# images.json: { "<container>": { "image": "registry/repo", "tag": "...",
#   (Docker Hub images as docker.io/<user>/<repo>)
#                                  "digest": "sha256:..." } }
# Major-version bumps are only reported; change "tag" by hand for those.

bump=0
[ "${1:-}" = "--bump" ] && bump=1
git rev-parse --show-toplevel >/dev/null 2>&1 || { echo "run this inside the repo" >&2; exit 1; }
cd "$(git rev-parse --show-toplevel)"

accept='application/vnd.oci.image.index.v1+json,application/vnd.docker.distribution.manifest.list.v2+json,application/vnd.oci.image.manifest.v1+json,application/vnd.docker.distribution.manifest.v2+json'
declare -A tokens

# registry GET/HEAD with anonymous bearer-token auth; $1 registry, $2 repo,
# rest: curl args (path given as last arg, relative to /v2/<repo>/)
reg() {
  local registry=$1 repo=$2
  shift 2
  local path=${*: -1} args=("${@:1:$#-1}")
  # Docker Hub's API lives on its own host
  local host=$registry
  [ "$host" = docker.io ] && host="registry-1.docker.io"
  local url="https://$host/v2/$repo/$path" key="$registry/$repo"
  if [ -z "${tokens[$key]:-}" ]; then
    local hdr realm service
    hdr=$(curl -sS -o /dev/null -D - "https://$host/v2/" | tr -d '\r' | grep -i '^www-authenticate:' || true)
    realm=$(sed -nE 's/.*realm="([^"]+)".*/\1/p' <<<"$hdr")
    service=$(sed -nE 's/.*service="([^"]+)".*/\1/p' <<<"$hdr")
    if [ -n "$realm" ]; then
      tokens[$key]=$(curl -sSfL -G "$realm" --data-urlencode "service=$service" \
        --data-urlencode "scope=repository:$repo:pull" | jq -r '.token // .access_token')
    else
      tokens[$key]=none
    fi
  fi
  local auth=()
  [ "${tokens[$key]}" != none ] && auth=(-H "Authorization: Bearer ${tokens[$key]}")
  curl -sSfL "${auth[@]}" "${args[@]}" "$url"
}

digest() { # $1 registry $2 repo $3 tag
  reg "$1" "$2" -I -H "Accept: $accept" "manifests/$3" |
    tr -d '\r' | sed -nE 's/^docker-content-digest: *//Ip' | tail -1
}

tags() { # all tags, following pagination
  local path="tags/list?n=1000" out
  while [ -n "$path" ]; do
    out=$(reg "$1" "$2" -D "$tmp/hdr" "$path")
    jq -r '.tags[]?' <<<"$out"
    path=$(tr -d '\r' <"$tmp/hdr" | sed -nE 's/^link: *<[^>]*\/v2\/[^?]*(\?[^>]*)>.*/tags\/list\1/Ip' | tail -1)
  done
}

tmp=$(mktemp -d -p "${XDG_RUNTIME_DIR:-/tmp}")
trap 'rm -rf "$tmp"' EXIT
changed=0

while IFS= read -r -d "" file; do
  echo "== $file"
  for name in $(jq -r 'keys[]' "$file"); do
    image=$(jq -r --arg n "$name" '.[$n].image' "$file")
    tag=$(jq -r --arg n "$name" '.[$n].tag' "$file")
    old=$(jq -r --arg n "$name" '.[$n].digest // ""' "$file")
    registry=${image%%/*}
    repo=${image#*/}

    # newer release? only for plain [v]X.Y.Z tags
    if [[ $tag =~ ^(v?)([0-9]+)\.[0-9]+\.[0-9]+$ ]]; then
      prefix=${BASH_REMATCH[1]} major=${BASH_REMATCH[2]}
      all=$(tags "$registry" "$repo" | grep -E "^${prefix}[0-9]+\.[0-9]+\.[0-9]+$" || true)
      newest=$(printf '%s\n%s\n' "$tag" "$all" | sort -V | tail -1)
      same=$(printf '%s\n%s\n' "$tag" "$all" | grep -E "^${prefix}${major}\." | sort -V | tail -1)
      if [ "$same" != "$tag" ]; then
        if [ "$bump" = 1 ]; then
          echo "  $name: $tag -> $same"
          tag=$same
        else
          echo "  $name: $same available (rerun with --bump)"
        fi
      fi
      [ "$newest" != "$same" ] && echo "  $name: new major $newest available (change tag by hand)"
    fi

    new=$(digest "$registry" "$repo" "$tag")
    [ -n "$new" ] || { echo "  $name: could not resolve $image:$tag" >&2; exit 1; }
    if [ "$new" != "$old" ] || [ "$tag" != "$(jq -r --arg n "$name" '.[$n].tag' "$file")" ]; then
      echo "  $name: $image:$tag ${old:0:19} -> ${new:0:19}"
      jq --arg n "$name" --arg t "$tag" --arg d "$new" '.[$n].tag = $t | .[$n].digest = $d' \
        "$file" >"$tmp/out" && cat "$tmp/out" >"$file"
      changed=1
    fi
  done
done < <(git ls-files -z -co --exclude-standard -- '*images.json')

if [ "$changed" = 1 ]; then
  echo "updated; review with git diff, then rebuild"
else
  echo "all images up to date"
fi
