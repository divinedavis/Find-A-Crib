#!/usr/bin/env python3
"""
Daily sweep of the 14 agent re-rental pages -> an emailed digest.

check_rerentals.py answers "is this page still real?" for the public site. This
answers the question you actually care about every morning: what showed up
overnight. It renders each page, fingerprints the listings, diffs against
yesterday's snapshot, and mails the difference in the same format as the growth
report.

  python3 pipeline/rerental_daily.py                        # print the report
  python3 pipeline/rerental_daily.py --email me@x.com       # ...and send it
  python3 pipeline/rerental_daily.py --email me@x.com --quiet-if-same
                                                   # send only when something moved
  python3 pipeline/rerental_daily.py --dry-run [--only HDC] # sweep + print; writes and sends nothing

Pages with a "feed" key in rerental_pages.json (NYC HDC) are read from the JSON
their page is built from (rerental_feeds.py), not rendered.

Two kinds of page live in this list and the report keeps them apart:
  * unit boards   - specific apartments with rents (Affordable for NY, MGNY, ...)
  * waitlists     - buildings taking applications, no per-unit rent
                    (TF Cornerstone, Wavecrest)
Counting a waitlist's marketing copy as "units" is how you get a report that
says 164 apartments are available at TF Cornerstone. There are none; there is a
wait list.
"""
import argparse
import datetime
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

import bed_sizes

HERE = os.path.dirname(os.path.abspath(__file__))
if os.path.basename(HERE) == "pipeline":  # in the repo, data and growth/ live one level up; flat copies keep them beside the script
    HERE = os.path.dirname(HERE)
# Tracked data files live in data/ in the repo (flat copies keep them beside the script).
DATA = os.path.join(HERE, "data") if os.path.basename(os.path.dirname(os.path.abspath(__file__))) == "pipeline" else HERE
RERENTALS = os.path.join(DATA, "rerental_pages.json")
HISTORY = os.path.join(HERE, "rerental_history.json")
# address -> {"hood": ..., "boro": ...}, so the same building is geocoded once
# ever rather than every morning it stays listed.
PLACES = os.path.join(HERE, "rerental_places.json")
SITE = "https://findacrib.com/marketing-agents/"
UA = ("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
      "(KHTML, like Gecko) Chrome/126.0 Safari/537.36")

# Pages that take applications for a building rather than listing priced units.
# Extracting "rents" from these yields the surrounding marketing copy.
WAITLIST = {"TF Cornerstone", "The Wavecrest Management Team Ltd.", "Restored Homes",
            "Phipps Houses", "Bronx Pro Group LLC", "Breaking Ground",
            "Highbridge Community Development Corporation (HCDC)",
            # A gallery of three HPD/HDC buildings, each "Coming Soon...", and
            # "Search listing coming soon" above them: buildings, no units, no
            # rents (checked 2026-09-29).
            "INFINITE HORIZONS, LLC"}

# ---------------------------------------------------------------- place names
# "2754 Creston Avenue" says nothing about where it is unless you already know
# the Bronx street grid. The neighbourhood and borough are what make a listing
# worth opening or skipping, and NYC Planning's GeoSearch gives both, free, no
# key, from the city's own address file.
GEOSEARCH = "https://geosearch.planninglabs.nyc/v2/search"

# Everything from the first unit marker onwards is the apartment, not the
# building, and the geocoder does not want it: "147-35 95th Ave Apartment –
# Unit 1012" has to be asked for as "147-35 95th Ave". The leading \s+ is what
# keeps the hyphen alternative from cutting Queens house numbers in half.
UNIT_MARK = re.compile(
    r'\s+(?:apartments?\b|apt\.?\b|units?\b|suites?\b|ste\.?\b|residences?\b'
    r'|floor\b|fl\.?\b|#|[\u2013\u2014-]\s)', re.I)

STREET_ABBR = {"ave": "avenue", "av": "avenue", "st": "street", "str": "street",
               "rd": "road", "blvd": "boulevard", "pl": "place", "dr": "drive",
               "ln": "lane", "ct": "court", "pkwy": "parkway", "ter": "terrace",
               "hwy": "highway", "sq": "square", "plz": "plaza",
               "w": "west", "e": "east", "n": "north", "s": "south"}


def street_of(label):
    """The building address inside a listing label, ready to geocode."""
    m = UNIT_MARK.search(label)
    base = label[:m.start()] if m else label
    return re.sub(r'[\s.,;:\-\u2013\u2014]+$', '', base).strip()


def _house_no(s):
    m = re.match(r'\s*(\d+(?:-\d+)?)', s)
    return m.group(1).lstrip("0") if m else ""


def _street_key(s):
    """First two words of the street name, spelling-normalised.

    Compared between what was asked for and what came back, because GeoSearch
    answers a house number it does not have with the nearest one it does:
    "1010 Washington Avenue" returns 1010 Washington in the Bronx first and
    573 Washington in Brooklyn second, and those are different buildings in
    different boroughs. Without checking the answer against the question, a
    fallback match puts a confident, wrong neighbourhood next to an address.
    """
    toks = re.sub(r'[^a-z0-9 ]+', ' ', s.split(",")[0].lower()).split()
    if toks and toks[0][0].isdigit():
        toks = toks[1:]
    out = []
    for t in toks:
        t = re.sub(r'^(\d+)(?:st|nd|rd|th)$', r'\1', t)
        out.append(STREET_ABBR.get(t, t))
    return " ".join(out[:2])


def load_places():
    try:
        return json.load(open(PLACES))
    except (FileNotFoundError, ValueError):
        return {}


def place_of(label, cache, timeout=8):
    """{'hood': ..., 'boro': ...} for a listing label, or None.

    None whenever the city's own geocoder cannot confirm the exact building —
    an address with no place beside it is fine, an address with the wrong
    neighbourhood beside it is worse than the bare address was.
    """
    street = street_of(label)
    if not street or not _house_no(street):
        return None
    if street in cache:
        return cache[street] or None
    hit = None
    try:
        q = urllib.parse.urlencode({"text": street + ", New York, NY", "size": "1"})
        req = urllib.request.Request(f"{GEOSEARCH}?{q}", headers={"User-Agent": UA})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            feats = json.load(r).get("features") or []
        if feats:
            pr = feats[0].get("properties") or {}
            label_out = pr.get("label") or ""
            if (_house_no(label_out) == _house_no(street)
                    and _street_key(label_out) == _street_key(street)
                    and (pr.get("neighbourhood") or pr.get("borough"))):
                hit = {"hood": pr.get("neighbourhood"), "boro": pr.get("borough")}
    except Exception:
        # A geocoder that is down must not hold up the digest. Not cached
        # either — a failed lookup should be retried tomorrow.
        return None
    cache[street] = hit
    return hit


def place_words(pl):
    if not pl:
        return None
    bits = [b for b in (pl.get("hood"), pl.get("boro")) if b]
    # Planning names a few neighbourhoods after the borough ("Bronx" in the
    # Bronx); saying it twice reads like a bug.
    if len(bits) == 2 and bits[0].lower() == bits[1].lower():
        bits = bits[:1]
    return ", ".join(bits) or None


def link_ok(url, timeout=8):
    """Does this href actually resolve? Bounded to the handful in the digest."""
    try:
        req = urllib.request.Request(url, headers={"User-Agent": UA}, method="HEAD")
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return 200 <= r.status < 400
    except urllib.error.HTTPError as e:
        # Plenty of these sites refuse HEAD but serve the page fine.
        if e.code in (403, 405, 501):
            return True
        return False
    except Exception:
        return False


MONEY = re.compile(r'\$\s?[\d,]+(?:\.\d\d)?')
COUNT = re.compile(r'(\d+)\s+(?:results?|units?\s+(?:available|found)|listings?)', re.I)
EMPTY = re.compile(r'no (?:results|units|listings|vacancies|apartments)|0 results|'
                   r'check back|currently (?:no|none)|nothing (?:available|posted)', re.I)
ADDR = re.compile(r'^\s*\d{1,5}(?:[-–]\d{1,4})?\s+[A-Za-z0-9.\'&\- ]{2,60}?'
                  r'(?:street|st|avenue|ave|road|rd|boulevard|blvd|place|pl|drive|dr|'
                  r'lane|ln|court|ct|parkway|pkwy|terrace|way|plaza|broadway)\b\.?',
                  re.I)


DIRS = {"w": "west", "e": "east", "n": "north", "s": "south"}
STREET = re.compile(r'\b(street|st|avenue|ave|road|rd|boulevard|blvd|place|pl|drive|dr|'
                    r'lane|ln|court|ct|parkway|pkwy|terrace|way|plaza)\b\.?', re.I)


def key_of(label):
    """Collapse the many spellings of one building into a single key.

    Sites print the same address two or three ways on one page — '211 W. 29th
    St' next to '211 West 29th Street, New York, NY 10001', or the building name
    above its postal address. Without this, one listing counts as two and shows
    up as 'new' the day a site changes its formatting.
    """
    s = label.lower()
    s = re.sub(r',.*$', '', s)                        # drop city/state/zip tail
    # "1182 Ogden Ave - Highbridge, Bronx" is Sterling23's heading for the same
    # building its next line spells "1182 Ogden Ave, Bronx, NY 10452". A
    # spaced dash followed by words only is a neighbourhood, not part of the
    # address. Anything with a digit after the dash ("... – Unit 1012",
    # "1740 - 1760 Prospect Place") is kept: that IS the address.
    s = re.sub(r'\s[-\u2013\u2014]\s[^0-9]*$', '', s)
    s = re.sub(r'\b(apartments?|apt|unit\(?s?\)?|available|floor|fl)\b', ' ', s)
    s = re.sub(r'\b\d{4}\b', ' ', s)                  # posting codes like 0726
    s = STREET.sub(' ', s)                            # street-type is noise once parsed
    s = re.sub(r'[^a-z0-9]+', ' ', s).strip()
    parts = []
    for p in s.split():
        p = DIRS.get(p, p)                            # w -> west
        p = re.sub(r'^(\d+)(st|nd|rd|th)$', r'\1', p)  # 29th -> 29
        parts.append(p)
    return " ".join(parts[:3]) if parts else s


def slug_key(href):
    """key_of() over the address inside a URL path.

    The host is dropped first (one of these sites is served from a cPanel
    hostname made of digits, which would otherwise look like a house number),
    then the key starts at the path's first numeric token so the routing prefix
    — /property/, /listing/, /rental/ — is skipped rather than keyed.
    """
    path = href.split("?")[0].split("#")[0]
    path = path.split("//", 1)[-1]
    path = path.split("/", 1)[1] if "/" in path else ""
    words = re.sub(r'[^a-z0-9]+', ' ', path.lower()).split()
    for i, w in enumerate(words):
        if w[0].isdigit():
            return key_of(" ".join(words[i:]))
    return ""


def link_index(anchors):
    """key_of(anchor text) -> href, for matching a listing to its own page.

    Three passes, because these sites wrap the address three different ways:

      * MNS makes the anchor text the address itself -> exact key match.
      * Reside New York labels every card "VIEW LISTING" and identifies the
        unit ONLY in the href — /property/56-w-125-st-apartment-unit-810/ — so
        the slug is keyed with the same function as the label and matched the
        same way. Without this, 8 of 9 listings in a morning digest had no link.
      * Anything that wraps a whole card gets a containment match on the
        anchor's normalised text, last because it is the loosest.

    Anchor text shorter than two words is never keyed ("View", "Details"):
    it identifies nothing and would match everything.
    """
    exact, slug, loose = {}, {}, []
    for a in anchors:
        t = re.sub(r'\s+', ' ', (a.get("t") or "")).strip()
        h = (a.get("h") or "").strip()
        if not h.lower().startswith(("http://", "https://")):
            continue
        sk = slug_key(h)
        if sk and sk not in slug:
            slug[sk] = h
        if not t or len(t.split()) < 2 or len(t) > 160:
            continue
        k = key_of(t)
        if k and k not in exact:
            exact[k] = h
        m = NAME_AT.match(t)                  # "The Westport at 500 W. 56th ..."
        if m:
            k2 = key_of(t[m.end():])
            if k2 and k2 not in exact:
                exact[k2] = h
        loose.append((re.sub(r'[^a-z0-9]+', ' ', t.lower()), h))
    return exact, slug, loose


def find_link(key, index):
    exact, slug, loose = index
    if key in exact:
        return exact[key]
    if key in slug:
        return slug[key]
    if not key:
        return None
    # The first two tokens are house number + street name — enough to identify
    # a building, and present however the card is worded around it.
    stem = " ".join(key.split()[:2])
    if len(stem.split()) < 2:
        return None
    for norm, href in loose:
        if stem in norm:
            return href
    return None


# "The Westport at 500 W. 56th Street, New York, NY 10019" — Affordable
# Housing Group names the building first, so the line never opens with a house
# number and ADDR never sees it. A short name (at most four words) then "at"
# then something ADDR accepts; the address after "at" is what gets keyed. A
# long prose sentence that happens to contain "at 12 Main St" is not matched:
# the name part stops it, and so does anything but a city/state/ZIP tail
# after the address (see listings_from).
NAME_AT = re.compile(r"^\s*[A-Za-z0-9][\w'&.\-]*(?:\s+[\w'&.\-]+){0,3}\s+at\s+(?=\d)", re.I)


def listings_from(text, waitlist, own_office=None, index=None):
    """(items, stated_count). items are display labels, deduped by key_of.

    `own_office` is the agent's own address from the HPD list. Every one of
    these sites puts it in the footer, where it reads exactly like a listing —
    Housing Partnership's '253 West 35th Street' and MHANY's '470 Vanderbilt
    Avenue' were both being counted as available apartments. A list is
    accepted too, for a site whose footer prints a different office than HPD
    has on file (rerental_pages.json "offices").
    """
    if EMPTY.search(text):
        return [], 0
    m = COUNT.search(text)
    stated = int(m.group(1)) if m else 0
    # Match the office on house-number + street only. The HPD record carries a
    # suite ("481 Wythe Ave Unit 101") that the site's footer omits ("481 Wythe
    # Ave"), so a whole-key comparison misses it and the office lands in the
    # listings. Two tokens is enough to identify a building.
    def stem(k):
        return " ".join(k.split()[:2])
    offices = own_office if isinstance(own_office, (list, tuple)) else [own_office]
    skip = {stem(key_of(o)) for o in offices if o}
    items, seen = [], set()
    for line in (l.strip() for l in text.split("\n")):
        if not line or len(line) > 90:
            continue
        geo = None
        if not ADDR.match(line):
            m = NAME_AT.match(line)
            a = m and ADDR.match(line[m.end():])
            # ...and nothing after the address but a city/state/ZIP tail, so
            # "Applications are accepted at 553 W. 30th Street on a first come
            # basis" stays prose.
            if not a or not re.fullmatch(r'\s*(?:,.*)?', line[m.end() + a.end():]):
                continue
            geo = line[m.end():]               # the address, for key and geocoder
        k = key_of(geo or line)
        if not k or k in seen or stem(k) in skip:
            continue
        seen.add(k)
        item = {"key": k, "label": re.sub(r'\s+', ' ', line)[:64],
                "url": find_link(k, index) if index else None}
        if geo:
            item["geo"] = geo
        items.append(item)
    if waitlist:
        # buildings, not units - a stated "N results" would be about something else
        stated = 0
    return items, stated


def offices():
    """agent name -> their own office address, so it can be filtered out."""
    try:
        agents = json.load(open(os.path.join(DATA, "marketing_agents.json")))["agents"]
    except (FileNotFoundError, ValueError, KeyError):
        return {}
    return {a["name"]: a.get("address", "") for a in agents}


def sweep_feeds(pages):
    """The sources that publish JSON (rerental_feeds.py), in the same record
    shape the browser pass produces. A feed that fails is an error on that
    source only — same rule as a page that times out."""
    import rerental_feeds
    out = {}
    for name, meta in pages.items():
        if not meta.get("feed"):
            continue
        recs, err = rerental_feeds.feed_records(name, meta)
        items = [] if err else rerental_feeds.daily_items(recs)
        out[name] = {"url": meta["url"], "status": None if err else 200, "error": err,
                     "items": items, "stated": 0, "waitlist": name in WAITLIST}
    return out


def wp_items(name, meta, own=None):
    """A WordPress board read over its REST API (rerental_feeds.wp_board),
    turned into the same items a rendered page gives: the titles go through
    listings_from() exactly as the page's lines would, so keys, the office
    filter and the address rules are unchanged. Each item also carries the
    date the agent posted it. Raises rerental_feeds.FeedError on any failure,
    and the caller renders the page instead."""
    import rerental_feeds
    rows = rerental_feeds.wp_board(**meta["wp"])
    text = "\n".join(r["title"] for r in rows)
    anchors = [{"t": r["title"], "h": r["link"]} for r in rows if r.get("link")]
    office = [own.get(name) if own else None] + list(meta.get("offices") or [])
    items, stated = listings_from(text, name in WAITLIST, office, link_index(anchors))
    by_label = {re.sub(r'\s+', ' ', r["title"])[:64]: r for r in rows}
    for it in items:
        r = by_label.get(it["label"])
        if r:
            it["posted"] = r.get("posted")
            if r.get("link"):
                it["url"] = r["link"]
    return items, stated


# Boards read over the WordPress REST API instead of a browser: the list
# lives in rerental_feeds since 2026-11-30, where the featured tiles read it too.
from rerental_feeds import WP_BOARDS  # noqa: E402


def sweep_wp(pages, own):
    """Pages with a "wp" entry, read over REST. A page whose REST read fails is
    left out of the result, so sweep() renders it like any other board."""
    import rerental_feeds
    out = {}
    for name, meta in pages.items():
        wp = meta.get("wp") or WP_BOARDS.get(name)
        if not wp or meta.get("feed"):
            continue
        meta = dict(meta, wp=wp)
        try:
            items, stated = wp_items(name, meta, own)
        except rerental_feeds.FeedError as e:
            print(f"  {name}: REST read failed ({e}) — rendering the board instead")
            continue
        except Exception as e:  # noqa: BLE001 — a parser bug must not cost the sweep
            print(f"  {name}: REST read failed ({type(e).__name__}: {str(e)[:60]}) — rendering the board instead")
            continue
        out[name] = {"url": meta["url"], "status": 200, "error": None, "items": items,
                     "stated": stated, "waitlist": name in WAITLIST, "source": "wp"}
    return out


def sweep(pages):
    out = sweep_feeds(pages)
    out.update(sweep_wp(pages, offices()))
    rendered = {n: m for n, m in pages.items() if not m.get("feed") and n not in out}
    if not rendered:
        return out
    from playwright.sync_api import sync_playwright
    own = offices()
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        ctx = browser.new_context(viewport={"width": 1280, "height": 1600}, user_agent=UA)
        for name, meta in rendered.items():
            rec = {"url": meta["url"], "status": None, "error": None,
                   "items": [], "stated": 0, "waitlist": name in WAITLIST}
            page = ctx.new_page()
            try:
                resp = page.goto(meta["url"], wait_until="domcontentloaded", timeout=35000)
                rec["status"] = resp.status if resp else None
                page.wait_for_timeout(3500)
                # several of these lazy-load the listing grid on scroll
                for _ in range(5):
                    page.mouse.wheel(0, 1600)
                    page.wait_for_timeout(700)
                page.wait_for_timeout(1500)
                text = page.evaluate("document.body ? document.body.innerText : ''")
                # Collected in the same pass as the text so the listing label
                # and its href come from one render of one page.
                anchors = page.evaluate(
                    "Array.from(document.querySelectorAll('a[href]'))"
                    ".slice(0,600).map(function(a){return {t:a.innerText,h:a.href}})")
                office = [own.get(name)] + list(meta.get("offices") or [])
                rec["items"], rec["stated"] = listings_from(
                    text, rec["waitlist"], office, link_index(anchors))
            except Exception as e:
                rec["error"] = f"{type(e).__name__}: {str(e)[:60]}"
            finally:
                try: page.close()
                except Exception: pass
            out[name] = rec
        browser.close()
    return out


def update_site(results, today, outdir=None):
    """Push the same sweep into the public data files.

    Kept here rather than calling check_rerentals (which imports this module)
    so there's one daily browser pass, not two, and no import cycle. A page that
    failed keeps its previous units_seen — a timeout is not evidence the units
    went away, and flapping the public page on a blip is worse than a day stale.
    """
    data = json.load(open(RERENTALS))
    for name, rec in results.items():
        page = data["pages"].get(name)
        if page is None:
            continue
        if not rec["error"]:
            n = max(rec["stated"], len(rec["items"]))
            page["units_seen"] = bool(n) and not rec["waitlist"]
            page["waitlist"] = rec["waitlist"] or None
            if page["waitlist"] is None:
                page.pop("waitlist", None)
            if n and not rec["waitlist"]:
                page["unit_count"] = n
            else:
                page.pop("unit_count", None)
            page["last_ok"] = today
    data["checked"] = today
    json.dump(data, open(RERENTALS, "w"), indent=1, ensure_ascii=False)

    agents_path = os.path.join(DATA, "marketing_agents.json")
    try:
        agents = json.load(open(agents_path))
    except (FileNotFoundError, ValueError):
        print("  marketing_agents.json missing — skipped")
        return
    by_name = {a["name"]: a for a in agents["agents"]}
    n = 0
    for name, page in data["pages"].items():
        if name in by_name:
            by_name[name]["rerentals"] = dict(page, checked=today)
            n += 1
    agents["rerental_count"] = n
    json.dump(agents, open(agents_path, "w"), indent=1, ensure_ascii=False)
    print(f"  updated site data ({n} agents)")
    # The docroot copy is NOT this file. marketing_agents.json holds every
    # firm's phone, email, postal address and re-rental URL, and those are the
    # Plus half of /marketing-agents/ — publishing them here would hand the
    # paywall's contents to anyone who fetched the JSON directly. Splitting is
    # publish_lottery_agents.py's job: public fields to the docroot, contact
    # block to the private lottery_agent_contacts table.
    try:
        import publish_lottery_agents as pla
        data_pub, rows = pla.split(json.load(open(agents_path)))
        pla.push(rows, pla.keychain("rent-map-supabase-service-role"))
        print(f"  pushed {len(rows)} contact rows to lottery_agent_contacts")
        if outdir:
            dest = os.path.join(outdir, "marketing_agents.json")
            tmp = dest + ".tmp"
            with open(tmp, "w") as d:
                json.dump(data_pub, d, indent=1, ensure_ascii=False)
            os.replace(tmp, dest)
            print(f"  wrote {dest} (public fields only)")
    except Exception as e:
        # Loud, and without falling back to copying the private file out.
        print(f"  PUBLISH FAILED — docroot left unchanged: {e}")


NEW_FEED = os.path.join(HERE, "rerental_new.json")
# The agents this run added to NEW_FEED, one per line (empty when none).
# rerental_daily.sh refreshes just their tiles on the intraday runs, so an
# alert's listing is on the app's list when the alert lands (owner,
# 2026-11-30: "touch the address ... it should take me to the listing on our app").
NEW_AGENTS = os.path.join(HERE, "rerental_new_agents.txt")
NEW_FEED_DAYS = 45


def figures_of(feats):
    """(agent, key) -> the rent, income and bedroom sizes a set of tiles states."""
    out = {}
    for f in feats:
        k = key_of(f.get("address") or "")
        if not k or not f.get("agent"):
            continue
        rec = {"boro": f.get("borough")}
        if f.get("money_kind") == "rent" and f.get("money_low"):
            rec["rent_low"] = f["money_low"]
        if f.get("income_1p_max"):
            rec["income_max"] = f["income_1p_max"]
        # Every size the card names when we still have its text (a sweep made
        # just now); the tile's single printed size otherwise.
        sizes = bed_sizes.sizes_in(f.get("_card") or []) or bed_sizes.sizes_of(f.get("beds"))
        if sizes:
            rec["beds"] = sizes
        out.setdefault((f["agent"], k), rec)
    return out


def featured_money():
    """(agent, key) -> rent / income figures from the last featured pass.

    The digest pass keeps only a key per listing; the money lives in
    featured.json, which the once-a-day photo pass writes. It is a day stale
    for an intraday sweep, so this only helps a listing that was already on
    the board this morning. A listing that is new right now gets its figures
    from fresh_figures() instead.
    """
    for base in (os.environ.get("GROWTH_DOCROOT") or "", HERE):
        try:
            feats = json.load(open(os.path.join(base, "featured.json"))).get("listings") or []
            break
        except (FileNotFoundError, ValueError, OSError):
            feats = []
    return figures_of(feats)


# Boards re-read for a new listing's figures in one sweep. A board-change
# sweep can turn up a dozen agents at once; the alert must not wait on all of
# them, and the ones past the cap simply go out without figures, as before.
FRESH_MAX = 6


def fresh_figures(names, pages=None, sweep=None):
    """(agent, key) -> figures read off the agents' boards right now.

    2026-11-24: a studio was sent to someone who had asked for 1-bedrooms.
    The sweep that found it keeps only an address per listing, and
    featured.json had never seen it, so the alert knew neither its size nor
    its rent and no filter could apply. For the agents that just posted
    something, read their cards once more with the same parser that builds
    the tiles. Any failure here means "no figures", never "no alert".
    """
    names = sorted(names)[:FRESH_MAX]
    if not names:
        return {}
    try:
        if pages is None:
            pages = json.load(open(RERENTALS))["pages"]
        chosen = {n: pages[n] for n in names if n in pages}
        if sweep is None:
            import featured_rerentals as fr
            sweep = lambda pg: (fr.feed_sweep(pg)[0] + (fr.sweep(pg)[0] if any(not m.get("feed") for m in pg.values()) else []))
        return figures_of(sweep(chosen)) if chosen else {}
    except Exception as e:
        print(f"  fresh figures unavailable ({type(e).__name__}: {str(e)[:80]})")
        return {}


def record_new(deltas, results, today, fresh=None):
    """Append this sweep's new listings to rerental_new.json.

    `fresh` (main() passes fresh_figures) re-reads the boards of agents whose
    new listings have no bedroom size yet, so the alert's filters have
    something to go on. Left out, nothing extra is fetched.

    lottery_alerts.py reads that file every 10 minutes and mails whoever is
    subscribed to the borough, so the sweep itself never has to know about
    subscribers or SMTP. Each row carries the borough the geocoder confirmed
    (or nothing — the dispatcher only sends an unplaced listing to people
    watching the whole city). Rows age out after NEW_FEED_DAYS; the
    dispatcher keeps its own seen-set, so the window only has to outlast the
    gap between two of its runs.
    """
    try:
        feed = json.load(open(NEW_FEED))
        items = feed.get("items") or []
    except (FileNotFoundError, ValueError):
        items = []
    cutoff = (datetime.date.fromisoformat(today)
              - datetime.timedelta(days=NEW_FEED_DAYS)).isoformat()
    items = [i for i in items if i.get("seen", "") >= cutoff]
    have = {(i.get("agent"), i.get("key")) for i in items}
    places = load_places()
    money = featured_money()
    # Agents with a listing nobody has figures for yet: read their boards now.
    lacking = {name for name, d in deltas.items() for it in d.get("new") or []
               if (name, it["key"]) not in have
               and not ((money.get((name, it["key"])) or {}).get("beds") or it.get("beds"))}
    fresh = fresh(lacking) if (fresh and lacking) else {}
    added = 0
    new_agents = set()
    for name, d in deltas.items():
        for it in d.get("new") or []:
            if (name, it["key"]) in have:
                continue
            pl = place_of(it.get("geo") or it["label"], places) or {}
            fm = dict(money.get((name, it["key"])) or {})
            fm.update(fresh.get((name, it["key"])) or {})   # read just now beats this morning's
            sizes = bed_sizes.sizes_of(it.get("beds")) or fm.get("beds")
            # A feed item (rerental_feeds) brings its own borough and rent from
            # the source; those beat both the geocoder and yesterday's tiles.
            items.append({"agent": name, "key": it["key"], "label": it["label"],
                          "url": it.get("url") or results[name]["url"],
                          "boro": it.get("boro") or pl.get("boro") or fm.get("boro"),
                          "hood": pl.get("hood"),
                          "rent_low": it.get("rent_low") or fm.get("rent_low"),
                          "income_max": it.get("income_max") or fm.get("income_max"),
                          # Sizes the listing states, 0 = studio … 4 = four or
                          # more; absent when it states none (bed_sizes).
                          **({"beds": sizes} if sizes else {}),
                          # When the agent posted it (WordPress boards), and
                          # whether it arrived in a batch-guard sweep: the
                          # alert says "new" only when it really is.
                          **({"posted": it["posted"]} if it.get("posted") else {}),
                          **({"board_change": True} if it.get("board_change") else {}),
                          "seen": today, "seen_at": datetime.datetime.now(
                              datetime.timezone.utc).isoformat(timespec="seconds")})
            new_agents.add(name)
            added += 1
    try:
        json.dump(places, open(PLACES, "w"), indent=1, ensure_ascii=False)
    except OSError:
        pass
    tmp = NEW_FEED + ".tmp"
    json.dump({"updated": today, "items": items}, open(tmp, "w"), indent=1, ensure_ascii=False)
    os.replace(tmp, NEW_FEED)
    try:
        with open(NEW_AGENTS, "w") as f:
            f.write("".join(n + "\n" for n in sorted(new_agents)))
    except OSError:
        pass
    if added:
        print(f"  {added} new listing{'s' if added != 1 else ''} queued for borough alerts")


def load_history():
    try:
        return json.load(open(HISTORY))
    except (FileNotFoundError, ValueError):
        return {"last": {}, "date": None}


def diff(prev, results):
    """Per agent: which listing keys are new, which disappeared."""
    d = {}
    for name, rec in results.items():
        if rec["error"]:
            d[name] = {"new": [], "gone": [], "failed": True}
            continue
        before = set(prev.get(name, []))
        now = {i["key"] for i in rec["items"]}
        # The whole item travels, not just key/label/url: a feed item also
        # carries its borough, rent and geocoding address (record_new).
        by_key = {i["key"]: i for i in rec["items"]}
        new = [dict(by_key[k], url=by_key[k].get("url")) for k in sorted(now - before)] if before else []
        # Batch guard (2026-11-13): Reside's board went from 7 to 17 listings
        # in one sweep because the page finally rendered fully, not because 17
        # apartments opened, and every one of them was mailed as "new". When a
        # board grows by more than it held before (and by more than 5), and
        # nothing says when those listings were posted, it is a change in what
        # we can see. They are still recorded and still sent, as "still open",
        # never as "new".
        board_change = (len(new) > max(BOARD_CHANGE_MIN, len(before))
                        and not any(i.get("posted") for i in new))
        if board_change:
            new = [dict(i, board_change=True) for i in new]
        d[name] = {"new": new,
                   "gone": sorted(before - now) if before else [],
                   "failed": False,
                   "board_change": board_change,
                   "first_seen": not before}
    return d


BOARD_CHANGE_MIN = 5


def build_report(results, deltas, today, had_history):
    live = {n: r for n, r in results.items()
            if not r["error"] and (r["items"] or r["stated"])}
    boards = {n: r for n, r in live.items() if not r["waitlist"]}
    total_units = sum(max(r["stated"], len(r["items"])) for r in boards.values())
    new_total = sum(len(d["new"]) for d in deltas.values())
    failed = [n for n, r in results.items() if r["error"]]

    tiles = [
        {"label": "Pages with listings", "value": f"{len(live)}/{len(results)}",
         "tone": "good" if live else "warn"},
        {"label": "Units on unit boards", "value": str(total_units)},
        {"label": "New since last sweep",
         "value": ("—" if not had_history else str(new_total)),
         "tone": "good" if new_total else "mute"},
        {"label": "Pages failing", "value": str(len(failed)),
         "tone": "bad" if failed else "mute"},
    ]

    # The per-agent "Every page" table was removed on 2026-08-29: it repeated
    # yesterday's answer every morning, and what the reader acts on is the new
    # listings and the failures, both of which are below.
    blocks = [{"type": "tiles", "items": tiles}]

    if new_total:
        # Truncate BEFORE enriching. Each surviving row costs one geocode and
        # one link check, so building all of them and then showing 20 would let
        # a day with a hundred new listings fire two hundred requests to render
        # twenty rows.
        raw = [(name, it) for name, d in deltas.items() for it in d["new"]][:20]
        lines = []
        places = load_places()
        for name, it in raw:
            # Straight to the listing where it was posted. With no href the
            # reader gets whatever the mail client guesses from the address,
            # which is a map pin. Checked before it ships, because a link that
            # 404s is the same to the reader as no link at all: the agent's own
            # board is a worse destination but a live one.
            url, board = it.get("url"), results[name]["url"]
            if url and url != board and not link_ok(url):
                url = None
            where = place_words(place_of(it.get("geo") or it["label"], places)
                                or ({"boro": it["boro"]} if it.get("boro") else None))
            lines.append({"text": it["label"],
                          "sub": " · ".join(
                              [w for w in (where, name) if w]
                              + ([] if url else ["listing page gone — opens the agent's board"])),
                          "url": url or board})
        try:
            json.dump(places, open(PLACES, "w"), indent=1, ensure_ascii=False)
        except OSError:
            pass
        blocks.insert(1, {"type": "callout", "tone": "good",
                          "heading": f"{new_total} new listing{'s' if new_total != 1 else ''}",
                          "items": lines})
    elif had_history:
        blocks.insert(1, {"type": "callout", "tone": "mute",
                          "heading": "Nothing new overnight",
                          "body": "Same listings as yesterday. These pages are "
                                  "first-come, first-served, so a quiet day is normal."})

    changed = sorted(n for n, d in deltas.items() if d.get("board_change"))
    if changed:
        blocks.append({"type": "callout", "tone": "warn",
                       "heading": "Board change at " + ", ".join(changed),
                       "items": [f"{n}: {len(deltas[n]['new'])} listings appeared at once. "
                                 "Subscribers get them as \"still open\", not \"new\"."
                                 for n in changed]})

    if failed:
        blocks.append({"type": "callout", "tone": "bad",
                       "heading": f"{len(failed)} page could not be loaded"
                                  if len(failed) == 1 else
                                  f"{len(failed)} pages could not be loaded",
                       "items": [f"{n}: {results[n]['error']}" for n in failed]})

    blocks.append({"type": "note",
                   "text": "Counts come from each site. Waitlist pages (TF Cornerstone, "
                           "Wavecrest, Restored Homes) take applications for a building "
                           "rather than listing priced units, so they are not counted as "
                           "units. Listing detection is best-effort — always open the page "
                           "before acting."})
    return blocks, new_total, failed


def to_text(results, deltas, today, new_total, failed):
    out = [f"RE-RENTAL SWEEP — {today}", ""]
    for name, rec in sorted(results.items()):
        if rec["error"]:
            out.append(f"  FAIL   {name[:38]:38s} {rec['error']}")
        else:
            n = max(rec["stated"], len(rec["items"]))
            kind = "waitlist" if rec["waitlist"] else (f"{n} units" if n else "empty")
            d = deltas.get(name, {})
            mark = (f"  (+{len(d['new'])} at once — board change, sent as still open)"
                    if d.get("board_change") else
                    f"  (+{len(d['new'])} new)" if d.get("new") else "")
            if rec.get("source") == "wp":
                mark += "  [REST]"
            out.append(f"  {kind:12s} {name[:38]:38s}{mark}")
    out += ["", f"new since yesterday: {new_total}", f"failing: {len(failed)}"]
    changed = sorted(n for n, d in deltas.items() if d.get("board_change"))
    if changed:
        out.append("board change at: " + ", ".join(changed))
    return "\n".join(out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--email", help="comma-separated recipients")
    ap.add_argument("--quiet-if-same", action="store_true",
                    help="only send when something changed or broke")
    ap.add_argument("--only-if-new", action="store_true",
                    help="only send when there are new listings (intraday sweeps: "
                         "a site that is down at 3pm is not worth a second email)")
    ap.add_argument("--update-site", action="store_true",
                    help="also write rerental_pages.json + marketing_agents.json")
    ap.add_argument("--out", help="docroot to copy marketing_agents.json into")
    ap.add_argument("--dry-run", action="store_true",
                    help="sweep and print only: no history, no rerental_new.json, no "
                         "site data, no email")
    ap.add_argument("--only", help="sweep only the pages whose name contains this")
    args = ap.parse_args()

    pages = json.load(open(RERENTALS))["pages"]
    if args.only:
        pages = {n: m for n, m in pages.items() if args.only.lower() in n.lower()}
    today = datetime.date.today().isoformat()
    hist = load_history()
    had_history = bool(hist.get("last"))

    results = sweep(pages)
    deltas = diff(hist.get("last", {}), results)
    blocks, new_total, failed = build_report(results, deltas, today, had_history)
    text = to_text(results, deltas, today, new_total, failed)
    print(text)

    if args.dry_run:
        for name, rec in sorted(results.items()):
            for it in rec["items"]:
                extra = " · ".join(str(x) for x in (it.get("boro"),
                                   it.get("rent_low") and f"${it['rent_low']:,}/mo") if x)
                print(f"    {name[:28]:28} {it['label'][:60]:60} {extra}")
        print("\n(dry run — nothing written, nothing sent)")
        return

    # snapshot for tomorrow — only for pages that loaded, so a failed fetch
    # doesn't erase yesterday's listings and re-announce them all as "new"
    snap = dict(hist.get("last", {}))
    for name, rec in results.items():
        if not rec["error"]:
            snap[name] = [i["key"] for i in rec["items"]]
    json.dump({"last": snap, "date": today}, open(HISTORY, "w"), indent=1)

    if had_history:
        record_new(deltas, results, today, fresh=fresh_figures)

    if args.update_site:
        update_site(results, today, args.out)

    if not args.email:
        return
    if args.quiet_if_same and had_history and not new_total and not failed:
        print("\nnothing moved — no email sent")
        return
    if args.only_if_new and not new_total:
        print("\nnothing new — no email sent")
        return

    sys.path.insert(0, HERE)
    from growth import emailkit
    subject = (f"Find A Crib re-rentals — {new_total} new" if new_total
               else f"Find A Crib re-rentals — {today}")
    html, txt = emailkit.render(
        title="Re-rental sweep",
        eyebrow=today,
        blocks=blocks,
        cta=("Open the agent directory", SITE),
        footer_note="Sent by rerental_daily.py. Covers the HPD marketing agents "
                    "that publish a re-rental page.",
        width=640)
    for addr in [a.strip() for a in args.email.split(",") if a.strip()]:
        emailkit.send(addr, subject, html, txt)
    print(f"\nemailed {args.email}")


if __name__ == "__main__":
    main()
