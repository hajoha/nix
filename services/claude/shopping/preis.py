"""preis: German price comparison via billiger.de (plain HTTP, no browser).

  preis search <query> [-n 10]   products: name, lowest price, offer count, url
  preis offers <product url>     all offers of one product (shop, price,
                                 availability), cheapest first, + GTIN

billiger.de answers scripts; Geizhals (Cloudflare challenge) and idealo
(bot block) don't, they need the browser (see the preisvergleich skill).
Prices exclude shipping unless the shop says otherwise.
"""

import argparse
import html
import json
import re
import sys
import time
import urllib.parse
import urllib.request

BASE = "https://www.billiger.de"
UA = "Mozilla/5.0 (X11; Linux x86_64; rv:133.0) Gecko/20100101 Firefox/133.0"


def get(url: str) -> str:
    req = urllib.request.Request(
        url, headers={"User-Agent": UA, "Accept-Language": "de-DE,de;q=0.9"}
    )
    with urllib.request.urlopen(req, timeout=30) as r:
        return r.read().decode("utf-8", "replace")


def text(s: str) -> str:
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", s))).strip()


def euro(s: str):
    m = re.search(r"(\d{1,3}(?:\.\d{3})*,\d{2})\s*€", s)
    return float(m.group(1).replace(".", "").replace(",", ".")) if m else None


def search(query: str, n: int):
    url = f"{BASE}/search?" + urllib.parse.urlencode({"searchstring": query})
    page = get(url)
    tiles = page.split("data-test-item-view-tile")[1:]
    out = []
    for t in tiles:
        a = re.search(r'<a href="(/(?:products|pricelist|baseproducts)/[^"?]+)[^"]*"[^>]*title="([^"]*)"', t)
        if not a:
            continue
        price = re.search(r"data-price[^>]*>(.*?)</strong>", t, re.S)
        count = re.search(r"(\d+)\s+Preise? vergleichen", t)
        out.append(
            {
                "name": html.unescape(a.group(2)),
                "from_eur": euro(text(price.group(1))) if price else None,
                "offers": int(count.group(1)) if count else None,
                "url": BASE + a.group(1),
            }
        )
        if len(out) >= n:
            break
    return {"query": query, "source": url, "results": out}


def collect(d, info, offers):
    for k in ("name", "gtin13", "gtin", "brand", "category", "size"):
        if k in d and k not in info:
            info[k] = d[k]["name"] if isinstance(d[k], dict) else d[k]
    o = d.get("offers")
    if isinstance(o, dict) and "offers" in o:
        info.update(
            low_eur=o.get("lowPrice"),
            high_eur=o.get("highPrice"),
            offer_count=o.get("offerCount"),
        )
        for x in o["offers"]:
            offers.append(
                {
                    "shop": (x.get("seller") or {}).get("name"),
                    "eur": x.get("price"),
                    "in_stock": (x.get("availability") or "").endswith("InStock"),
                    "condition": (x.get("itemCondition") or "").rsplit("/", 1)[-1].removesuffix("Condition"),
                }
            )


def offers(url: str):
    if not url.startswith("http"):
        url = BASE + "/" + url.lstrip("/")
    page = get(url)
    info, offers = {}, []
    for m in re.finditer(
        r'<script[^>]*type="application/ld\+json"[^>]*>(.*?)</script>', page, re.S
    ):
        try:
            data = json.loads(m.group(1))
        except ValueError:
            continue
        for d in data if isinstance(data, list) else [data]:
            if isinstance(d, dict) and d.get("@type") == "Product":
                collect(d, info, offers)
    if not info:
        sys.exit(f"no product data on {url} (not a product page? try `preis search`)")
    offers.sort(key=lambda x: (x["eur"] is None, x["eur"] or 0))
    return {
        "url": url,
        "seen": time.strftime("%Y-%m-%d %H:%M %Z"),
        **info,
        "offers": offers,
        "note": "prices without shipping; shop links and shipping on the url",
    }


def main():
    p = argparse.ArgumentParser(prog="preis", description=__doc__.split("\n")[0])
    sub = p.add_subparsers(dest="cmd", required=True)
    s = sub.add_parser("search")
    s.add_argument("query", nargs="+")
    s.add_argument("-n", type=int, default=10)
    o = sub.add_parser("offers")
    o.add_argument("url")
    a = p.parse_args()
    try:
        r = search(" ".join(a.query), a.n) if a.cmd == "search" else offers(a.url)
    except urllib.error.HTTPError as e:
        sys.exit(f"billiger.de answered HTTP {e.code} (blocked or changed?)")
    json.dump(r, sys.stdout, ensure_ascii=False, indent=1)
    print()


if __name__ == "__main__":
    main()
