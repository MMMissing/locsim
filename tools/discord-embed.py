#!/usr/bin/env python3
"""Discord link previews with buttons (component embeds) for every page of the website.

Writes <script id="discord:component-embed" type="application/json"> into the <head> of each
page in site/public, built from the page's own og:title and og:description and the link texts
of its language, so all languages are covered without new translations. Running it again
replaces the block it wrote before. The Open Graph tags stay as the fallback.

  python3 tools/discord-embed.py           write the pages
  python3 tools/discord-embed.py --check   exit 1 if a page is out of date or too large
"""

import html
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PUBLIC = ROOT / "site" / "public"
SITE = "https://locsim.rockykln.com"
ICON = f"{SITE}/apple-touch-icon.png"
BETA = "https://testflight.apple.com/join/vyrbctky"
REPO = "https://github.com/Rockykln/locsim"
# The site's accent in the light appearance.
ACCENT = 0xC7362B
# Discord refuses a larger payload, escapes counted in full.
LIMIT = 3000
# The phones of the home page, light versions.
GALLERY = ["1-map", "6-route", "2-search"]
LANGS = ["", "de", "fr", "es", "it", "nl", "pt"]
BLOCK = re.compile(r'\n?<script id="discord:component-embed" type="application/json">.*?</script>', re.S)


def meta(page, prop):
    m = re.search(rf'<meta property="{prop}" content="([^"]*)"', page)
    if not m:
        raise SystemExit(f"missing {prop}")
    return html.unescape(m.group(1))


def text_of(fragment):
    return html.unescape(re.sub(r"<[^>]+>", "", fragment)).strip()


def link_text(page, href):
    m = re.search(rf'<a [^>]*href="{re.escape(href)}"[^>]*>(.*?)</a>', page, re.S)
    if not m:
        raise SystemExit(f"no link to {href}")
    return text_of(m.group(1))


def labels(lang):
    """Button texts from the language's home page: what the site itself says there."""
    prefix = f"/{lang}" if lang else ""
    home = (PUBLIC / lang / "index.html").read_text(encoding="utf-8")
    beta = re.search(rf'<a class="button" href="{re.escape(BETA)}"[^>]*>(.*?)</a>', home, re.S)
    if not beta:
        raise SystemExit(f"no beta button on the home page of {lang or 'en'}")
    return {
        "beta": (text_of(beta.group(1)), BETA),
        "setup": (link_text(home, f"{prefix}/setup/"), f"{SITE}{prefix}/setup/"),
        "support": (link_text(home, f"{prefix}/support/"), f"{SITE}{prefix}/support/"),
        "github": ("GitHub", REPO),
    }


def payload(page, lang, kind):
    title = meta(page, "og:title")
    description = meta(page, "og:description")
    parts = [{
        "type": 9,
        "components": [{"type": 10, "content": f"## {title}\n{description}"}],
        "accessory": {"type": 11, "media": {"url": ICON}, "description": "LocSim"},
    }]
    if kind == "home":
        code = lang or "en"
        parts.append({"type": 12, "items": [
            {"media": {"url": f"{SITE}/img/phone-{name}-{code}-light.webp"}} for name in GALLERY]})
    buttons = [label for key, label in labels(lang).items() if key != kind]
    parts.append({"type": 1, "components": [
        {"type": 2, "style": 5, "label": text, "url": url} for text, url in buttons]})
    data = {"component": {"type": 17, "accent_color": ACCENT, "components": parts}}
    raw = json.dumps(data, ensure_ascii=False, separators=(",", ":"))
    # Nothing in the JSON may end the script element.
    return raw.replace("<", "\\u003c").replace(">", "\\u003e").replace("&", "\\u0026")


def pages():
    for lang in LANGS:
        for path in sorted((PUBLIC / lang).glob("*index.html")) + sorted((PUBLIC / lang).glob("*/index.html")):
            rel = path.relative_to(PUBLIC / lang).parts
            if lang == "" and len(rel) > 1 and rel[0] in LANGS:
                continue
            yield path, lang, "home" if len(rel) == 1 else rel[0]


def main():
    check = sys.argv[1:] == ["--check"]
    if sys.argv[1:] not in ([], ["--check"]):
        raise SystemExit(__doc__)
    stale = []
    for path, lang, kind in pages():
        page = path.read_text(encoding="utf-8")
        body = payload(page, lang, kind)
        size = len(body.encode("utf-8"))
        if size > LIMIT:
            raise SystemExit(f"{path.relative_to(ROOT)}: {size} bytes, Discord takes at most {LIMIT}")
        block = f'\n<script id="discord:component-embed" type="application/json">{body}</script>'
        new = BLOCK.sub("", page).replace("\n</head>", f"{block}\n</head>", 1)
        if new == page:
            continue
        stale.append(path)
        if not check:
            path.write_text(new, encoding="utf-8")
        print(f"{'out of date' if check else 'wrote'} {path.relative_to(ROOT)} ({size} bytes)")
    if check and stale:
        sys.exit(1)


if __name__ == "__main__":
    main()
