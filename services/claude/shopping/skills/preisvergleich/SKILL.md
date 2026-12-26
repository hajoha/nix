---
name: preisvergleich
description: Compare prices for a product in Germany (cheapest shops, price range, availability) using billiger.de, Geizhals and idealo, then check the best offers' shipping and seller. Use for "wo gibt es X am günstigsten", "Preisvergleich", "was kostet X", "lohnt sich das Angebot", a geizhals.de / idealo.de / billiger.de link, or when a purchase decision needs current German prices.
allowed-tools: Bash(preis:*), Bash(jq:*), Bash(curl:*)
---

# Preisvergleich (Germany)

Prices are snapshots: always say when you looked (`seen`) and link the
source. Never buy, add to a cart with an account, or give payment data.

## 1. billiger.de first: `preis` (fast, no browser)

```bash
preis search 'samsung 990 pro 2tb' -n 8
preis offers '<url from the search>'
```

- `search` gives products with their lowest price (`from_eur`) and number
  of offers. Pick the exact model: variants (colour, storage, "CW" vs "BW",
  heatsink, bundle) differ in price. If several fit, ask or list them.
- `offers` gives the cheapest offers (up to ~20) with shop, price, stock,
  plus `gtin13` (EAN) and the full range (`low_eur`..`high_eur`,
  `offer_count`). Prices are **without shipping**.

If `preis` fails (HTTP 403, no results, "no product data"), billiger.de
changed or blocks: continue with the browser on billiger.de or step 2.

## 2. Cross-check: Geizhals and idealo (browser)

Both block plain HTTP. Use the `playwright` MCP tools (or `agent-browser`)
and read the page:

- **Geizhals**: `https://geizhals.de/?fs=<query>&hloc=de` (search), or search
  by EAN: `https://geizhals.de/?fs=<gtin13>`. Product pages list offers
  with shipping ("inkl. Versand" toggle) and a price history ("Preisverlauf").
  Geizhals sits behind a Cloudflare check; if it stays on "Sichere
  Verbindung wird überprüft" / "Verifying you are human" after ~10 s, give
  up on it and say so. Don't try to solve challenges.
- **idealo**: `https://www.idealo.de/preisvergleich/MainSearchProductCategory.html?q=<query>`.
  Often blocked for automated browsers ("Sorry! Something has gone
  wrong"); then skip it and say so.

Use the EAN (`gtin13`) to make sure all sites mean the same product.

## 3. Check the top 2-3 offers

On the shop's own page (curl or browser), look for:
- shipping costs to Germany and the total price,
- delivery time / actual stock,
- seller: the shop itself vs. a marketplace seller (Amazon, eBay, Kaufland,
  Otto marketplace). Unknown marketplace sellers far below the rest are a
  red flag: mention it, don't recommend them blindly,
- condition: new vs. "B-Ware"/refurbished/used.

## 4. Answer (short, for a phone)

- the exact product (name + EAN),
- the cheapest **sensible** offer: total price incl. shipping, shop, link,
- 2-3 alternatives (e.g. big trusted shops like Amazon, MediaMarkt, Alternate,
  Mindfactory, Cyberport, notebooksbilliger) with total prices,
- the price range and, if Geizhals worked, whether the current price is low
  or high compared to its history,
- when you looked and which sites failed.
