"""drawio-link FILE [TITLE]: URL that opens FILE (.drawio XML) in the
self-hosted draw.io editor. The diagram travels in the URL's #R fragment
(deflate-raw + base64, as draw.io's Graph.compress does), so it never
reaches a server; the user edits it and saves it (File > Save as / Export).
"""

import base64
import sys
import urllib.parse
import zlib


def js_encode(s: str) -> str:
    # JavaScript's encodeURIComponent
    return urllib.parse.quote(s, safe="-_.!~*'()")


def main():
    if len(sys.argv) < 3:
        sys.exit("usage: drawio-link <editor url> <file.drawio> [title]")
    base, path = sys.argv[1].rstrip("/"), sys.argv[2]
    title = sys.argv[3] if len(sys.argv) > 3 else path.rsplit("/", 1)[-1]
    xml = open(path, encoding="utf-8").read()
    c = zlib.compressobj(9, zlib.DEFLATED, -15)
    raw = c.compress(js_encode(xml).encode("ascii")) + c.flush()
    data = base64.b64encode(raw).decode("ascii")
    print(f"{base}/?title={js_encode(title)}#R{js_encode(data)}")


if __name__ == "__main__":
    main()
