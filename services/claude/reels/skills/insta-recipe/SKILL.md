---
name: insta-recipe
description: Read an Instagram reel or post (caption, thumbnail, and only if needed the video itself) and turn it into a KitchenOwl recipe with the thumbnail as photo. Use whenever the user sends an instagram.com link (/reel/, /reels/, /p/, /tv/), e.g. "leg das Rezept an", "speicher das Rezept", "was wird da gekocht", or asks what a reel shows.
allowed-tools: Bash(reel-fetch:*), Bash(kitchenowl-photo:*), Bash(jq:*), Bash(cat:*), Bash(ls:*)
---

# Instagram reel -> KitchenOwl recipe

Don't use the browser or plain curl on instagram.com: without a login it
only shows a login wall. `reel-fetch` gets the caption and thumbnail from
Instagram's link preview (no account needed), and the video via yt-dlp.

## 1. Caption and thumbnail first (cheap)

```bash
reel-fetch '<url>'
```

Prints JSON (`dir`, `url`, `uploader`, `upload_date`, `title`,
`description` = the caption) and writes `<dir>/info.json`,
`<dir>/description.txt`, `<dir>/thumbnail.jpg`.

If it fails or the caption is empty (private account, deleted reel, or
Instagram changed the preview), ask the user for the caption as text or a
screenshot.

## 2. Decide whether the video is needed

Read the caption. It is **enough** if it says what the dish is and has the
ingredients (amounts are nice, not required) and roughly the steps. Many
creators write "Rezept in den Kommentaren", "link in bio", "comment RECIPE
for the recipe" or only hashtags: then it is **not enough**.

Only when it is not enough (or doesn't even say what the dish is):

```bash
reel-fetch --video '<url>'
```

Errors here ("login required", "rate-limit", "empty media response") mean
Instagram wants a login for the video: no `instagram-cookies` configured or
they expired. Then work with the caption you have, say what's missing, and
mention that video analysis needs fresh Instagram cookies.

Adds `<dir>/transcript.txt` (spoken audio, whisper, any language; can be
empty for music-only reels) and `<dir>/frames/NN.jpg` (about 12 stills).
Read the transcript, then look at the frames with the Read tool (they are
images) for on-screen text, ingredients and steps. Say in the recipe
description which parts you inferred from the video ("Mengen geschätzt aus
dem Video").

If neither gives a usable recipe, say so and ask the user; don't invent one.

## 3. Create the recipe in KitchenOwl

With the `kitchenowl` MCP tools:

1. `list_households` (use the only one, or ask which).
2. `search_recipes` for the dish name: if it already exists, ask before
   creating a duplicate.
3. `create_recipe` with
   - `name`: the dish, in the language of the caption (short, no emojis or
     hashtags),
   - `description`: the steps as a numbered Markdown list, plus anything
     useful (tips, oven temperature), then a last line
     `Quelle: <reel url> (@<uploader>)`,
   - `source`: the reel URL (`url` from reel-fetch),
   - `items`: one per ingredient, `name` = the plain ingredient ("Mehl",
     "Zwiebel"), `description` = the amount ("200 g", "1 große"),
     `optional: true` for "optional"/"nach Belieben",
   - `yields`, `time` / `prep_time` / `cook_time` (minutes) when stated or
     clearly inferable.
4. Tags with `add_recipe_tag` if they help (e.g. "vegetarisch", "Pasta"),
   preferring existing ones from `list_tags`.

## 4. Thumbnail as the recipe photo

```bash
kitchenowl-photo <recipe id> <dir>/thumbnail.jpg
```

If there's no thumbnail but you fetched the video, use the frame that
shows the finished dish best. A failing photo upload doesn't fail the task:
report it and keep the recipe.

## 5. Reply

Short: recipe name, number of ingredients, whether the video was needed,
and that the photo is set. Ask whether to put the ingredients on the
shopping list only if the user hinted at cooking it soon.

Files stay in `~/workspace/reels/<id>/`; delete the video and frames
(`video.*`, `frames/`) once the recipe is saved, they're large.
