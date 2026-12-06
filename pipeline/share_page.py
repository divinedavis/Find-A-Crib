"""A shared listing's page: findacrib.com/s/<kind>/<key> (owner, 2026-12-06:
"The share button in the lottery sections should take users to our app with
no text in the message body. The image in the message should be of the
building").

The link opens the listing in the iPhone app (apple-app-site-association
claims /s/*). Messages, Slack and the rest read this page's Open Graph tags
for the preview: the building's photo, its address and rent. Someone without
the app gets the same photo and facts, the App Store button, and the listing
at its source.

  kind l  a Housing Connect lottery, key = its id         (housing_connect.json)
  kind v  a Section 8 listing, key = rr_key(its id)       (vouchers.json)
  kind r  a re-rental, key = rr_key(its agent link)       (featured.json)

Everything here is someone else's text (an agent's address, a landlord's
headline): every value is HTML-escaped where it is written.
"""
import hashlib
import html
import json
import os
import re
import urllib.parse

SITE = "https://findacrib.com"
APP_STORE = "https://apps.apple.com/us/app/find-a-crib/id6807549249"
APP_ID = "6807549249"
FALLBACK_IMAGE = SITE + "/og-image.png?v=3"
KEY = re.compile(r"[A-Za-z0-9-]{1,64}")
_cache = {}


def rr_key(href):
    """A short link key: the first 12 hex of SHA-1 of a re-rental's agent
    link or a voucher listing's id. The app makes the same key
    (DeepLink.shareKey)."""
    return hashlib.sha1(href.encode("utf-8")).hexdigest()[:12]


def _load(data_dir, name):
    path = os.path.join(data_dir, name)
    try:
        mtime = os.path.getmtime(path)
    except OSError:
        return None
    hit = _cache.get(path)
    if not hit or hit[0] != mtime:
        with open(path) as f:
            _cache[path] = (mtime, json.load(f))
    return _cache[path][1]


def _money(n):
    return f"${int(n):,}"


def _abs(url):
    if not url or not isinstance(url, str):
        return None
    if url.startswith("https://"):
        return url
    if url.startswith("/"):
        return SITE + url
    return None


def _boro(code):
    return {"M": "Manhattan", "Bx": "Bronx", "Bk": "Brooklyn", "Q": "Queens", "SI": "Staten Island"}.get(code, code or "")


def find(kind, key, data_dir):
    """The page's facts, or None when the listing is gone or the key is bad."""
    if kind not in ("l", "v", "r") or not KEY.fullmatch(key or ""):
        return None
    if kind == "l":
        d = _load(data_dir, "housing_connect.json") or {}
        lot = next((x for x in d.get("lotteries", []) if str(x.get("id")) == key), None)
        if not lot:
            return None
        rent = f"From {_money(lot['rent_low'])}/mo" if lot.get("rent_low") else None
        where = ", ".join(x for x in (lot.get("neighborhood"), lot.get("borough")) if x)
        closes = f"apply by {lot['closes']}" if lot.get("closes") else None
        return {"title": lot.get("name") or "Housing Connect lottery",
                "line": " · ".join(x for x in (rent, where) if x),
                "kind": "Housing Connect lottery",
                "detail": " · ".join(x for x in ("Housing Connect lottery", closes) if x),
                "image": _abs(lot.get("image")) or next((_abs(u) for u in lot.get("images") or [] if _abs(u)), None),
                "source": lot.get("href"), "source_label": "Apply on Housing Connect",
                "web": SITE + "/alerts/"}
    if kind == "v":
        d = _load(data_dir, "vouchers.json") or {}
        # Keyed like a re-rental: some ids carry spaces ("928979-1 R").
        v = next((x for x in d.get("listings", []) if x.get("id") and rr_key(x["id"]) == key), None)
        if not v:
            return None
        lo, hi = v.get("rent_low"), v.get("rent_high")
        rent = (f"{_money(lo)}–{_money(hi)}/mo" if hi and lo and hi > lo else f"{_money(lo)}/mo") if lo else None
        unit = f"Apt {v['unit']}" if v.get("unit") else None
        return {"title": v.get("address") or "Section 8 listing",
                "line": " · ".join(x for x in (rent, unit, _boro(v.get("borough"))) if x),
                "kind": "Accepts Section 8",
                "detail": "Accepts Section 8 vouchers" + (" · rent-stabilized building" if v.get("stabilized") else ""),
                "image": next((_abs(u) for u in v.get("photos") or [] if _abs(u)), None),
                "source": v.get("url"), "source_label": "View the listing",
                "web": None}
    d = _load(data_dir, "featured.json") or {}
    f = next((x for x in d.get("listings", []) if x.get("href") and rr_key(x["href"]) == key), None)
    if not f:
        return None
    rent = None
    if f.get("money_kind") == "rent" and f.get("money_low"):
        lo, hi = f["money_low"], f.get("money_high") or f["money_low"]
        rent = f"{_money(lo)}–{_money(hi)}/mo" if hi > lo else f"{_money(lo)}/mo"
    street = (f.get("address") or "").split(",")[0].strip() or "Re-rental"
    return {"title": street,
            "line": " · ".join(x for x in (rent, f.get("borough")) if x),
            "kind": "Re-rental",
            "detail": "Income-restricted re-rental" + (f" · listed by {f['agent']}" if f.get("agent") else ""),
            "image": _abs(f.get("image")) or next((_abs(u) for u in f.get("images") or [] if _abs(u)), None),
            "source": f.get("href"), "source_label": "Apply on their site",
            "web": SITE + "/?rr=" + urllib.parse.quote(f["href"], safe="")}


def render(item, url):
    e = lambda s: html.escape(s or "", quote=True)
    image = item.get("image") or FALLBACK_IMAGE
    title = item["title"] + (f" · {item['line']}" if item.get("line") else "")
    src = item.get("source") if (item.get("source") or "").startswith(("https://", "http://")) else None
    buttons = f'<a class="b primary" href="{e(APP_STORE)}">Open in the Find A Crib app</a>'
    if src:
        buttons += f'<a class="b" href="{e(src)}" rel="noopener nofollow">{e(item["source_label"])}</a>'
    if item.get("web"):
        buttons += f'<a class="b" href="{e(item["web"])}">See it on findacrib.com</a>'
    return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>{e(title)} — Find A Crib</title>
<meta property="og:type" content="website">
<meta property="og:site_name" content="Find A Crib">
<meta property="og:url" content="{e(url)}">
<meta property="og:title" content="{e(title)}">
<meta property="og:description" content="{e(item.get('detail'))}">
<meta property="og:image" content="{e(image)}">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:image" content="{e(image)}">
<meta name="apple-itunes-app" content="app-id={APP_ID}, app-argument={e(url)}">
<meta name="robots" content="noindex">
<style>
body{{margin:0;font:16px/1.5 -apple-system,BlinkMacSystemFont,"Helvetica Neue",Arial,sans-serif;background:#f2f2f7;color:#111}}
.c{{max-width:480px;margin:0 auto;padding:16px}}
.card{{background:#fff;border-radius:24px;overflow:hidden;box-shadow:0 2px 12px rgba(0,0,0,.08)}}
.ph{{height:240px;background:#ddd center/cover}}
.in{{padding:16px 18px 18px}} .k{{font-size:13px;font-weight:700;color:#2a7889}}
h1{{font-size:24px;margin:4px 0 2px}} .l{{color:#444}} .d{{color:#666;font-size:14px;margin-top:6px}}
.b{{display:block;text-align:center;text-decoration:none;font-weight:700;padding:13px;border-radius:14px;margin-top:10px;color:#2a7889;background:#e9f3f5}}
.b.primary{{background:#2a7889;color:#fff}}
@media (prefers-color-scheme:dark){{body{{background:#0f1416;color:#eef0f2}}.card{{background:#182023}}.l{{color:#c6cccf}}.d{{color:#9ba4a8}}.b{{background:#1f2a2e;color:#8fd3e0}}}}
</style></head>
<body><div class="c"><div class="card">
<div class="ph" style="background-image:url('{e(image)}')"></div>
<div class="in"><div class="k">{e(item['kind'])}</div><h1>{e(item['title'])}</h1>
<div class="l">{e(item.get('line'))}</div><div class="d">{e(item.get('detail'))}</div>
{buttons}</div></div></div></body></html>"""
