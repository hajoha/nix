# Instagram reels -> KitchenOwl recipes, for the Claude bot (imported by
# ../default.nix):
#
#   reel-fetch URL           caption + thumbnail (JPEG) from Instagram's link
#                            preview, no login, into ~/workspace/reels/<id>/
#   reel-fetch --video URL   additionally the video, a transcript of the audio
#                            (whisper.cpp, small multilingual model) and a
#                            handful of frames for Claude to look at
#                            (yt-dlp; usually needs the cookies below)
#   kitchenowl-photo ID IMG  uploads IMG to KitchenOwl and makes it recipe
#                            ID's photo (KitchenOwl's MCP tools can't set
#                            photos; this uses its REST API with the same
#                            token)
#   Skill insta-recipe (./skills) ties it together.
#
# Only the video needs a login: `instagram-cookies` in ../secrets.enc.yaml,
# a Netscape cookies.txt of a (throwaway) logged-in account; anything without
# a `sessionid` cookie (e.g. "later") = none, then --video tries anonymously
# and mostly fails. The caption path works without it.
{
  lib,
  pkgs,
  cookies, # path of the decrypted cookies.txt (sops)
  kitchenowlUrl,
  kitchenowlToken, # file with KitchenOwl's long-lived token (may be missing)
}:
let
  # ggml-small: multilingual (German reels), ~470 MB, fine on CPU for a
  # minute of audio. Pinned to a commit of the model repo.
  whisperModel = pkgs.fetchurl {
    url = "https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-small.bin";
    sha256 = "1be3a9b2063867b937e64e2ec7483364a79917e157fa98c5d94b5c1fffea987b";
  };

  # Instagram hands link-preview crawlers (Facebook's UA) a page with the
  # full caption (og:description) and the thumbnail (og:image), no login.
  # No video there: --video still goes through yt-dlp (+ cookies).
  parsePreview = pkgs.writeText "reel-preview.py" ''
    import html, json, re, sys
    page, url, rid = open(sys.argv[1], encoding="utf-8").read(), sys.argv[2], sys.argv[3]
    og = {k: html.unescape(v) for k, v in
          re.findall(r'<meta property="og:([a-z:_]+)" content="([^"]*)"', page)}
    desc, uploader, date = og.get("description", ""), None, None
    # 30K likes, 127 comments - user on December 21, 2026: "caption"
    m = re.match(r'^.*? - ([A-Za-z0-9._]+) on ([^:]+): "(.*)"\.?\s*$', desc, re.S)
    if m:
        uploader, date, desc = m.groups()
    elif m := re.search(r'instagram\.com/([A-Za-z0-9._]+)/', og.get("url", "")):
        uploader = m.group(1)
    json.dump({"id": rid, "url": url, "uploader": uploader, "upload_date": date,
               "title": og.get("title"), "thumbnail": og.get("image"),
               "description": desc}, sys.stdout, ensure_ascii=False, indent=1)
  '';

  reelFetch = pkgs.writeShellApplication {
    name = "reel-fetch";
    excludeShellChecks = [ "SC2016" ]; # jq programs in single quotes
    runtimeInputs = with pkgs; [
      curl
      python3
      yt-dlp
      ffmpeg-headless
      whisper-cpp
      jq
      coreutils
      gawk
      gnused
      gnugrep
    ];
    text = ''
      video=
      if [ "''${1:-}" = --video ]; then video=1; shift; fi
      url=''${1:?usage: reel-fetch [--video] <instagram reel/post url>}
      id=$(sed -nE 's#.*instagram\.com/([^/]+/)?(reels?|p|tv)/([A-Za-z0-9_-]+).*#\3#p' <<<"$url")
      [ -n "$id" ] || { echo "not an Instagram reel/post URL: $url" >&2; exit 1; }
      url=https://www.instagram.com/reel/$id/
      out=''${REEL_DIR:-$HOME/workspace/reels}/$id
      mkdir -p "$out"
      tmp=$(mktemp -d)
      trap 'rm -rf "$tmp"' EXIT

      # 1. caption + thumbnail from the link preview (no account needed)
      curl -sSfL -m 30 -A 'facebookexternalhit/1.1' "$url" -o "$tmp/page.html"
      python3 -I ${parsePreview} "$tmp/page.html" "$url" "$id" > "$out/info.json"
      jq -r '.description // ""' "$out/info.json" > "$out/description.txt"
      [ -s "$out/description.txt" ] || echo "no caption in the link preview" >&2
      thumb=$(jq -r '.thumbnail // empty' "$out/info.json")
      if [ -n "$thumb" ]; then
        if ! { curl -sSfL -m 30 "$thumb" -o "$tmp/thumb" &&
               ffmpeg -nostdin -loglevel error -y -i "$tmp/thumb" "$out/thumbnail.jpg"; }; then
          echo "thumbnail download failed" >&2
        fi
      fi

      # 2. only on request: video, transcript, frames (yt-dlp, cookies if set)
      if [ -n "$video" ]; then
        args=(--no-progress --no-playlist)
        # yt-dlp writes the cookie jar back: give it a copy, not the secret
        if [ -r ${cookies} ] && grep -q sessionid ${cookies}; then
          cp ${cookies} "$tmp/cookies.txt"
          args+=(--cookies "$tmp/cookies.txt")
        else
          echo "note: no Instagram login cookies, trying the video anonymously" >&2
        fi
        rm -f "$out"/video.*
        yt-dlp "''${args[@]}" -f 'b[height<=720]/bv*[height<=720]+ba/b' \
          --merge-output-format mp4 -o "$out/video.%(ext)s" "$url" >&2
        vids=("$out"/video.*)
        v=''${vids[0]}
        if ffmpeg -nostdin -loglevel error -y -i "$v" -vn -ac 1 -ar 16000 "$tmp/audio.wav"; then
          whisper-cli -m ${whisperModel} -l auto -t "$(nproc)" -nt \
            -otxt -of "$out/transcript" -f "$tmp/audio.wav" >/dev/null 2>&1 \
            || echo "transcription failed" >&2
        else
          echo "no audio track" >&2
        fi
        # ~12 frames spread over the clip, small enough to read as images
        dur=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$v" || echo 60)
        fps=$(awk -v d="$dur" 'BEGIN { if (d < 1) d = 60; printf "%.4f", 12 / d }')
        rm -rf "$out/frames"; mkdir -p "$out/frames"
        ffmpeg -nostdin -loglevel error -y -i "$v" -vf "fps=$fps,scale=640:-2" \
          "$out/frames/%02d.jpg"
      fi

      jq --arg dir "$out" '{dir: $dir} + del(.thumbnail)' "$out/info.json"
      find "$out" -mindepth 1 -maxdepth 1 >&2
    '';
  };

  kitchenowlPhoto = pkgs.writeShellApplication {
    name = "kitchenowl-photo";
    excludeShellChecks = [ "SC2016" ];
    runtimeInputs = with pkgs; [
      curl
      jq
    ];
    text = ''
      id=''${1:?usage: kitchenowl-photo <recipe id> <image (jpg/png/webp)>}
      img=''${2:?usage: kitchenowl-photo <recipe id> <image (jpg/png/webp)>}
      [ -s ${kitchenowlToken} ] || { echo "no KitchenOwl token (not set up yet)" >&2; exit 1; }
      auth="Authorization: Bearer $(tr -d '[:space:]' < ${kitchenowlToken})"
      fn=$(curl -sSf -H "$auth" -F "file=@$img" ${kitchenowlUrl}/api/upload | jq -r '.filename // empty')
      [ -n "$fn" ] || { echo "upload failed" >&2; exit 1; }
      jq -n --arg p "$fn" '{photo: $p}' \
        | curl -sSf -H "$auth" -H 'Content-Type: application/json' \
            --data-binary @- ${kitchenowlUrl}/api/recipe/"$id" \
        | jq '{id, name, photo}'
    '';
  };
in
{
  tools = [
    reelFetch
    kitchenowlPhoto
  ];

  # bash, like travel's: replace the managed skill in $sk (~/.claude/skills)
  installSkills = ''
    rm -rf "$sk/insta-recipe"
    cp -rL --no-preserve=mode ${./skills/insta-recipe} "$sk/insta-recipe"
  '';

  prompt = ''
    Instagram reels/posts (recipes or anything else): the insta-recipe skill
    (`reel-fetch`; the playwright browser can't see Instagram without login).
  '';
}
