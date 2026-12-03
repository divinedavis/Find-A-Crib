#!/usr/bin/env python3
"""Email subscribers when a new housing lottery or re-rental opens in
their borough.

Sign-ups come from /alerts/ (findacrib-api writes lottery_alert_subs). This
runs every 10 minutes on the droplet (lottery_alerts.sh, /etc/cron.d/
rentmap-alerts) and reads the three feeds the site already builds:

  housing_connect.json  NYC Housing Connect lotteries (HPD's public API — the
                        wrapper refreshes it right before this runs, so a
                        lottery that opened at 9:04 is mailed by 9:10)
  hcr.json              HousingSearch.ny.gov lotteries + Mitchell-Lama
                        waitlists (scrape_hcr.py --incremental, hourly)
  rerental_new.json     what rerental_daily.py found new on the HPD marketing
                        agents' re-rental boards (swept every 2 hours by day)

Anything not in lottery_alerts_state.json is new. No state file = seed only,
send nothing — the first run must not announce every open lottery in the
city as "just opened". A feed that is missing or unreadable is skipped and its
seen-set is left alone, so a bad morning does not re-announce it all later.

One email per subscriber per run, however many items there are, and the run
itself is capped (MAX_SENDS_PER_RUN, HOURLY_CAP) under the mailbox's 500/hour
domain ceiling at Namecheap.

Nobody gets more than FIVE Find A Crib emails a day, from any job (owner rule:
one a day from 2026-09-05, five from 2026-11-17, db/0078; growth/mailcap.py is
the shared ledger). Each new item goes out the minute it appears; once the
day's five are used it is HELD per subscriber (state["held"]) and rides the
next email, so nothing is dropped and nothing arrives twice.

Since 2026-10-06 that minute-it-appears send is Find A Crib Plus only (owner:
"users who pay 4.99 can get real time alerts ... otherwise once a day at
8AM"). Without Plus every match is held and goes out in the 8 AM digest
(`--digest`), whose email and push both carry a "get real-time alerts" call.
For Plus the email goes with the push (owner, 2026-11-17: "emails should come
in real time for plus users"); past the day's five, the push still goes and
the email waits.

Two more entry points share the list, the sender and the opt-out:

  --nudge    first-week round-up. A subscriber who signed up 2–8 days ago and
             has had nothing but the welcome gets "open right now in your
             boroughs" once, so the first week is never silent.
  --weekly   fixed-day digest (Tuesday mornings, deploy/cron-rentmap-alerts):
             what opened this week in their boroughs and what closes in the
             next seven days. Its own opt-out (digest_off) so stopping it
             never stops the alerts.

    python3 pipeline/lottery_alerts.py               # normal run
    python3 pipeline/lottery_alerts.py --dry-run     # print who would get what
    python3 pipeline/lottery_alerts.py --seed        # (re)build state, send nothing
    python3 pipeline/lottery_alerts.py --test-email you@x.com [--test-match "Ocean Ave"]
                                            # one sample from today's feeds
    python3 pipeline/lottery_alerts.py --nudge [--dry-run]
    python3 pipeline/lottery_alerts.py --weekly [--dry-run] [--test-email you@x.com]
"""
import argparse
import re
import datetime
import json
import os
import sys
import urllib.error
import urllib.request

from zoneinfo import ZoneInfo
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))   # growth/ lives at the repo root
from growth.emailkit import mask_email   # addresses never reach the cron log in full
import apns   # the phone side of an alert (APNs); no-op until growth.env names the key
import bed_sizes  # which sizes a listing states / a subscriber asked for (2026-11-24)
import alert_photos  # the building photo in a one-listing email (2026-11-18)
import webpush  # the browser side (Web Push, 2026-11-10); no-op until webpush.env names the key

HERE = os.path.dirname(os.path.abspath(__file__))
if os.path.basename(HERE) == "pipeline":  # in the repo, data and growth/ live one level up; flat copies keep them beside the script
    HERE = os.path.dirname(HERE)
sys.path.insert(0, HERE)
DATA_DIR = os.environ.get("GROWTH_DOCROOT") or os.environ.get("DATA_DIR") or HERE
STATE = os.path.join(HERE, "lottery_alerts_state.json")
SITE = "https://findacrib.com"
NY = ZoneInfo("America/New_York")
SUPABASE_URL = os.environ.get("SUPABASE_URL", "https://dbaifotzwlxjvsxjohjt.supabase.co")

MAX_ITEMS_PER_EMAIL = 12
MAX_SENDS_PER_RUN = 300
HOURLY_CAP = 400          # Namecheap Private Email: 500/hour per domain (Starter)
SEEN_TTL_DAYS = 240
# A record must be missing this long before it is forgotten (and a return
# alerts again). 2026-10-16: Housing Connect's API drops a still-open lottery
# from some answers and flips a closing-day one between endIn 0 and 1, so
# 1 Gouverneur Lane and 664-672 Beck Street each re-alerted every other run
# overnight (the owner's phone got Gouverneur ~13 times).
GONE_GRACE_DAYS = 3
HELD_MAX = 30             # per subscriber; older held items fall off the front
# Real-time is Plus (owner, 2026-10-06). Everyone else hears once a day, in the
# 8 AM digest (`--digest`, cron 0 8 * * * New York). A Plus subscriber is
# pushed and emailed the moment an item appears, while they have one of the
# day's five emails left; past that the push still goes and the next email
# carries the items.
UPSELL_URL = SITE + "/?plus=realtime&src=digest"
NUDGE_MIN_DAYS, NUDGE_MAX_DAYS = 2, 8
WEEK_DAYS = 7

BORO_CODE = {"manhattan": "M", "brooklyn": "Bk", "queens": "Q", "bronx": "Bx",
             "the bronx": "Bx", "staten island": "SI", "new york": "M"}
BORO_NAME = {"M": "Manhattan", "Bk": "Brooklyn", "Q": "Queens", "Bx": "the Bronx",
             "SI": "Staten Island"}
ALL_BOROS = set(BORO_NAME)


def boro_code(name):
    if not name:
        return None
    n = str(name).strip().lower()
    if n in BORO_CODE:
        return BORO_CODE[n]
    if n in BORO_NAME:
        return n
    for k, v in BORO_CODE.items():
        if k in n:
            return v
    return None


def money(v):
    try:
        return f"${int(v):,}"
    except (TypeError, ValueError):
        return None


def iso_date(v):
    """'2026-09-08' or '9/7/2026' -> '2026-09-08'; anything else -> None."""
    if not v:
        return None
    v = str(v).strip()
    for fmt in ("%Y-%m-%d", "%m/%d/%Y", "%m/%d/%y"):
        try:
            return datetime.datetime.strptime(v[:10] if fmt == "%Y-%m-%d" else v, fmt).date().isoformat()
        except ValueError:
            continue
    return None


def load_json(name):
    for base in (DATA_DIR, os.path.join(HERE, "data"), HERE):
        p = os.path.join(base, name)
        try:
            with open(p) as f:
                return json.load(f)
        except (FileNotFoundError, ValueError, OSError):
            continue
    return None


# ------------------------------------------------------------------ items
# Every item: id, kind ('lottery' | 'rerental'), boro (code or None), text,
# sub, url. `text`/`sub`/`url` are exactly what the email row shows.

def hc_items(d):
    out = []
    for l in (d or {}).get("lotteries") or []:
        if not l.get("id"):
            continue
        rent = None
        if l.get("rent_low") and l.get("rent_high") and l["rent_low"] != l["rent_high"]:
            rent = f"{money(l['rent_low'])}–{money(l['rent_high'])}/mo"
        elif l.get("rent_low"):
            rent = f"{money(l['rent_low'])}/mo"
        bits = [b for b in (
            " · ".join(x for x in (l.get("neighborhood"), l.get("borough")) if x),
            rent, " / ".join(l.get("beds") or []),
            (f"closes {l['closes']}" if l.get("closes") else None)) if b]
        out.append({"id": f"hc:{l['id']}", "kind": "lottery",
                    "boro": boro_code(l.get("borough")),
                    "label": "Housing Connect lottery",
                    "text": l.get("name") or l.get("address") or "Housing Connect lottery",
                    "sub": " · ".join(bits), "url": l.get("href"),
                    # The email's list row: price and beds on the right, the
                    # rest under the name (owner, 2026-10-27, design #2).
                    "meta": " · ".join(b for b in (" · ".join(x for x in (l.get("neighborhood"), l.get("borough")) if x),
                                                   (f"closes {l['closes']}" if l.get("closes") else None)) if b),
                    "price": rent.replace("/mo", "") if rent else None, "beds": " / ".join(l.get("beds") or []) or None,
                    "closes": iso_date(l.get("closes")),
                    "hood": l.get("neighborhood"), "image_src": l.get("image") or None,
                    "rent_low": l.get("rent_low"),
                    "income_min": l.get("income_min"), "income_max": l.get("income_max"),
                    "household_min": l.get("household_min"), "household_max": l.get("household_max"),
                    "bed_sizes": bed_sizes.sizes_of(l.get("beds"))})
    return out


_MIXED = re.compile(r"not senior|non-senior|general population|all ages", re.I)


def senior_only(l):
    """HCR flags senior developments (`senior`). Some flagged ones also have
    units for anyone ("4 units at 80% AMI that are not senior specific"), so
    those still go to everybody (owner, 2026-10-06: alerted about Luna Green,
    62+ only)."""
    if not l.get("senior"):
        return False
    return not _MIXED.search(f"{l.get('desc') or ''} {l.get('info') or ''}")


def hcr_items(d):
    out = []
    for l in (d or {}).get("listings") or []:
        if not l.get("id") or str(l.get("status", "")).lower() != "open":
            continue
        if str(l.get("ptype") or "Rental").lower() != "rental":
            continue
        kind = l.get("kind") or "Lottery"
        inc = None
        if l.get("min_income") and l.get("max_income"):
            inc = f"income {money(l['min_income'])}–{money(l['max_income'])}"
        street = ((l.get("buildings") or [{}])[0].get("street"))
        bits = [b for b in (
            " · ".join(x for x in (street, BORO_NAME.get(l.get("boro"), "").replace("the ", "")) if x),
            kind if kind.lower() != "lottery" else None, inc,
            (f"due {l['due']}" if l.get("due") else None)) if b]
        out.append({"id": f"hcr:{l['id']}", "kind": "lottery", "boro": l.get("boro"),
                    "senior_only": senior_only(l),
                    "label": ("Mitchell-Lama waitlist" if "mitchell" in kind.lower()
                              else "waitlist" if "wait" in kind.lower()
                              else "HCR lottery"),
                    "text": l.get("name") or "HCR listing",
                    "sub": " · ".join(bits), "url": l.get("url"),
                    "meta": " · ".join(bits), "price": None, "beds": None,
                    "closes": iso_date(l.get("due")),
                    "hood": None, "image_src": l.get("image") or None,
                    "rent_low": None,
                    "income_min": l.get("min_income"), "income_max": l.get("max_income")})
    return out


def board_fragment(url, label):
    """An agent board shared by several listings, scrolled to this one with a
    text fragment (the same rule as featured_rerentals.board_link)."""
    import re as _re
    import urllib.parse as _up
    m = _re.match(r'\s*(\d+[\w-]*\s+[A-Za-z0-9]+)', label or "")
    if not url or "#" in url or not m:
        return url
    return url + "#:~:text=" + _up.quote(m.group(1), safe="")


def bed_label(sizes):
    """[0] -> "Studio"; [1, 2] -> "1-bed / 2-bed" — how Housing Connect rows read."""
    if not sizes:
        return None
    return " / ".join("Studio" if n == 0 else "4+ bed" if n == bed_sizes.TOP else f"{n}-bed" for n in sizes)


def rerental_items(d):
    out = []
    feed = (d or {}).get("items") or []
    shared = {}
    for e in feed:
        if e.get("url"):
            shared[e["url"]] = shared.get(e["url"], 0) + 1
    for e in feed:
        if not e.get("key") or not e.get("agent"):
            continue
        rent = money(e["rent_low"]) + "/mo" if e.get("rent_low") else None
        bits = [b for b in (
            " · ".join(x for x in (e.get("hood"), e.get("boro")) if x),
            rent, bed_label(bed_sizes.sizes_of(e.get("beds"))), f"listed by {e['agent']}") if b]
        out.append({"id": f"rr:{e['agent']}|{e['key']}", "kind": "rerental",
                    "boro": boro_code(e.get("boro")), "label": "re-rental",
                    "text": e.get("label") or e["key"],
                    "sub": " · ".join(bits),
                    "meta": " · ".join(b for b in (" · ".join(x for x in (e.get("hood"), e.get("boro")) if x),
                                                   f"listed by {e['agent']}",
                                                   posted_words(e.get("posted"))) if b),
                    "posted": e.get("posted") if valid_date(e.get("posted")) else None,
                    "board_change": bool(e.get("board_change")),
                    "hood": e.get("hood"), "agent": e.get("agent"),
                    "price": money(e["rent_low"]) if e.get("rent_low") else None,
                    "beds": bed_label(bed_sizes.sizes_of(e.get("beds"))),
                    "bed_sizes": bed_sizes.sizes_of(e.get("beds")),
                    "url": (board_fragment(e["url"], e.get("label") or e["key"]) if shared.get(e.get("url"), 0) > 1
                            else e.get("url")) or f"{SITE}/marketing-agents/",
                    "rent_low": e.get("rent_low"),
                    "income_min": None, "income_max": e.get("income_max")})
    return out


BBL_BORO = {"1": "M", "2": "Bx", "3": "Bk", "4": "Q", "5": "SI"}


# ------------------------------------------------------------ what is "new"
# 2026-11-13: an email said "18 new re-rentals" when the agent had posted them
# Nov 5-11; we had only just seen them. A re-rental is "new" to a subscriber
# only if the agent posted it since that subscriber's last email (or in the
# last two days when we don't know). Anything older is "still open": still
# sent, never counted as new. A listing with no posting date is new unless it
# came in a board-change sweep (rerental_daily's batch guard).
FRESH_DAYS = 2


def valid_date(v):
    return bool(v) and bool(re.fullmatch(r"\d{4}-\d{2}-\d{2}", str(v)))


def posted_words(v):
    if not valid_date(v):
        return None
    try:
        return "posted " + datetime.date.fromisoformat(v).strftime("%b %-d")
    except ValueError:
        return None


def fresh_since(sub, now=None):
    """The date a listing must be posted on or after to count as new."""
    now = now or datetime.datetime.now(NY)
    last = parse_ts((sub or {}).get("last_sent_at"))
    if last:
        return last.astimezone(NY).date()
    return (now.astimezone(NY) - datetime.timedelta(days=FRESH_DAYS)).date()


def is_new(item, since):
    if item.get("kind") != "rerental":
        return True
    if item.get("posted"):
        return item["posted"] >= since.isoformat()
    return not item.get("board_change")


def split_new(items, sub, now=None):
    """(new, still_open) — still_open is only ever re-rentals."""
    since = fresh_since(sub, now)
    new = [i for i in items if is_new(i, since)]
    return new, [i for i in items if not is_new(i, since)]


def voucher_items(d):
    """s8.json `avail`: one entry per building where a landlord is currently
    soliciting Section 8 / voucher tenants on AffordableHousing.com. The
    borough is the BBL's first digit; the address comes from the listing URL's
    slug ("/140-w-133rd-st-1029236/") so the dispatcher need not load the
    17MB building file every ten minutes."""
    out = []
    for bbl, e in ((d or {}).get("avail") or {}).items():
        if not isinstance(e, dict) or not str(bbl).isdigit():
            continue
        url = e.get("url") or f"{SITE}/?s8=1"
        slug = url.rstrip("/").split("/")[-1]
        words = [w for w in slug.split("-") if not w.isdigit() or slug.startswith(w + "-")]
        addr = " ".join(w.upper() if w in ("w", "e", "n", "s", "ne", "nw", "se", "sw") else w.capitalize()
                        for w in words) or "Voucher listing"
        n = e.get("n") or 1
        rent = money(e["p"]) + "/mo" if e.get("p") else None
        boro = BBL_BORO.get(str(bbl)[0])
        bits = [b for b in (BORO_NAME.get(boro, "").replace("the ", ""), rent,
                            f"{n} unit{'' if n == 1 else 's'}", "on AffordableHousing.com") if b]
        out.append({"id": f"s8:{bbl}", "kind": "voucher", "boro": boro,
                    "label": "voucher listing", "text": addr,
                    "sub": " · ".join(bits), "url": url,
                    "meta": " · ".join(b for b in (BORO_NAME.get(boro, "").replace("the ", ""), "on AffordableHousing.com") if b),
                    "price": money(e["p"]) if e.get("p") else None, "beds": f"{n} unit{'' if n == 1 else 's'}",
                    "rent_low": e.get("p"), "income_min": None, "income_max": None})
    return out


def gather():
    """{source: [items] or None}. None = feed unreadable, leave its seen-set."""
    hc = load_json("housing_connect.json")
    hcr = load_json("hcr.json")
    rr = load_json("rerental_new.json")
    s8 = load_json("s8.json")
    rr_items = rerental_items(rr) if rr is not None else None
    if rr_items:
        enrich_rerentals(rr_items, (load_json("featured_units.json") or {}).get("listings") or {})
        rr_items = hold_for_tiles(rr_items, (rr or {}).get("items") or [],
                                  ((load_json("featured.json") or {}).get("listings") or []))
    return {"hc": hc_items(hc) if hc is not None else None,
            "hcr": hcr_items(hcr) if hcr is not None else None,
            "rr": rr_items,
            "s8": voucher_items(s8) if s8 is not None else None}


# A re-rental alert waits for its listing to be on the app's re-rentals list
# (featured.json), so tapping its address opens the listing in the app (owner,
# 2026-12-03: "When I touch on a listing it doesn't open the exact listing in
# the app"). The 1:45 AM sweep queued 237 Ralph Ave; this sender pushed it ten
# minutes later; the tiles pass that adds it was still running 20 minutes after
# that. Matched the way the app matches (AlertPushSheet.listing): the same
# link, else the same street. After RR_TILE_WAIT it goes out anyway, so a
# listing the tiles pass cannot read never loses its alert.
RR_TILE_WAIT = 2 * 3600


def _norm_url(u):
    u = (u or "").lower().split("?")[0].rstrip("/")
    return u.replace("http://", "https://").replace("://www.", "://")


def hold_for_tiles(items, feed, featured, now=None):
    import rerental_address
    now = now or datetime.datetime.now(datetime.timezone.utc)
    urls = {_norm_url(f.get("href")) for f in featured if f.get("href")}
    streets = {rerental_address.street_key(f.get("address") or "") for f in featured}
    seen_at = {f"rr:{e.get('agent')}|{e.get('key')}": e.get("seen_at") for e in feed}
    out = []
    for i in items:
        if _norm_url(i.get("url")) in urls or rerental_address.street_key(i.get("text") or "") in streets:
            out.append(i)
            continue
        try:
            t = datetime.datetime.fromisoformat(str(seen_at.get(i["id"])))
            if t.tzinfo is None:
                t = t.replace(tzinfo=datetime.timezone.utc)
        except ValueError:
            t = None
        if t is None or (now - t).total_seconds() >= RR_TILE_WAIT:
            out.append(i)                 # waited long enough (or can't tell): send it
    return out


def enrich_rerentals(items, units_by_href):
    """Smarter alerts (2026-10-03): give each re-rental the unit table the
    flyer reader pulled off its own page — income limits per household size,
    first come first served — so the income filter can finally bite on
    re-rentals (the boards themselves "mostly state nothing")."""
    for i in items:
        t = units_by_href.get(i.get("url") or "")
        if not t:
            continue
        # The flyer's own unit table also says which sizes there are; it only
        # fills a gap, never overrides what the board itself printed.
        table_sizes = bed_sizes.sizes_of([u.get("beds") for u in t.get("units") or []])
        if table_sizes and not i.get("bed_sizes"):
            i["bed_sizes"] = table_sizes
            i["beds"] = i.get("beds") or bed_label(table_sizes)
        rows = [u for u in t.get("units") or [] if u.get("income_min") or u.get("income_max")]
        if rows:
            i["units"] = rows
            lo = [u["income_min"] for u in rows if u.get("income_min")]
            hi = [u["income_max"] for u in rows if u.get("income_max")]
            i["income_min"] = min(lo) if lo else i.get("income_min")
            i["income_max"] = max(hi) if hi else i.get("income_max")
        if t.get("first_come_first_served"):
            i["fcfs"] = True
            i["sub"] = (i.get("sub") or "") + " · first come, first served"


def qualifies(sub, item):
    """True/False when the subscriber's income (and household, if given) can
    be checked against the listing's own table; None when it can't."""
    inc, hh = sub.get("income"), sub.get("household_size")
    rows = item.get("units")
    if not inc or not rows:
        return None
    if hh:
        rows = [u for u in rows if (u.get("household_size_min") or 1) <= hh <= (u.get("household_size_max") or 99)] or rows
    return any((not u.get("income_min") or inc >= u["income_min"]) and (not u.get("income_max") or inc <= u["income_max"]) for u in rows)


# ------------------------------------------------------------------ state

def load_state():
    try:
        return json.load(open(STATE))
    except (FileNotFoundError, ValueError):
        return None


def save_state(st):
    alert_photos.prune(st.get("photos") or {})
    tmp = STATE + ".tmp"
    json.dump(st, open(tmp, "w"), indent=0)
    os.replace(tmp, STATE)


def prune(st, now):
    cutoff = (now - datetime.timedelta(days=SEEN_TTL_DAYS)).isoformat()
    st["seen"] = {k: v for k, v in st["seen"].items() if v >= cutoff}
    st["gone"] = {k: v for k, v in st.get("gone", {}).items() if k in st["seen"]}
    hour_ago = (now - datetime.timedelta(hours=1)).isoformat()
    st["sends"] = [t for t in st.get("sends", []) if t >= hour_ago]
    st.pop("per_sub", None)          # pre-ledger daily counter, superseded
    st.pop("plus_mail", None)        # 2026-11-17 Plus counter, superseded by db/0078
    st.setdefault("held", {})


def prune_held(st, feeds):
    """Drop held items whose record has left its feed (a lottery that closed
    while it waited is not news). A feed that was unreadable this run keeps
    its held items — absence of data is not absence of the listing."""
    live, readable = set(), set()
    for src, items in feeds.items():
        if items is None:
            continue
        readable.add(src)
        live.update(i["id"] for i in items)
    for sid, items in list(st.get("held", {}).items()):
        keep = [i for i in items if i["id"] in live or i["id"].split(":", 1)[0] not in readable]
        if keep:
            st["held"][sid] = keep[-HELD_MAX:]
        else:
            st["held"].pop(sid, None)


# ------------------------------------------------------------------ supabase

def rpc(name, body, key):
    req = urllib.request.Request(
        f"{SUPABASE_URL}/rest/v1/rpc/{name}", data=json.dumps(body).encode(),
        headers={"apikey": key, "Authorization": f"Bearer {key}",
                 "Content-Type": "application/json", "User-Agent": "fac-lottery-alerts"},
        method="POST")
    with urllib.request.urlopen(req, timeout=20) as r:
        raw = r.read()
        return json.loads(raw) if raw else None


# ------------------------------------------------------------------ email

def unsub_urls(token):
    return (f"{SITE}/alerts/#unsub={token}",
            f"{SITE}/api/alerts/unsubscribe?t={token}")


# Click counting (2026-09-12). Every link in the HTML part goes through
# findacrib.com/api/alerts/go, which records (subscriber, email kind, target
# host) and 302s on. The link is HMAC-signed so the redirect can't be used to
# bounce anyone to an arbitrary site; the key is derived from the service-role
# key both this job and findacrib-api already hold, so there is no new secret
# to keep in step. api_server.py:_alert_link_sig must match this exactly.
# Unsubscribe and digest-off links are left alone — they aren't engagement.
LINK_KINDS = ("alert", "welcome", "nudge", "weekly")
_UNTRACKED = ("/alerts/unsubscribe", "#unsub=", "/alerts/digest-off", "#digestoff=",
              # App links count their own click (app_link below): a redirect
              # in front of them would stop the iPhone opening the app.
              "findacrib.com/?rr=")


def alert_link_sig(sub_id, kind, url):
    import hashlib
    import hmac
    key = os.environ.get("SUPABASE_SERVICE_KEY") or os.environ.get("SUPABASE_SERVICE_ROLE_KEY") or ""
    if not key:
        return ""
    k = hashlib.sha256(b"fac-alert-link-v1:" + key.encode()).digest()
    return hmac.new(k, f"{sub_id}|{kind}|{url}".encode(), hashlib.sha256).hexdigest()[:32]


def track_links(html, sub, kind):
    """Rewrite each href in an alert email to the signed click redirect.
    Test sends carry no subscriber id and come back unchanged."""
    import html as htmllib
    import re
    import urllib.parse
    sub_id = str(sub.get("id") or "")
    if not sub_id or kind not in LINK_KINDS:
        return html

    def swap(m):
        url = htmllib.unescape(m.group(1))
        if not url.startswith(("https://", "http://")) or any(t in url for t in _UNTRACKED):
            return m.group(0)
        sig = alert_link_sig(sub_id, kind, url)
        if not sig:
            return m.group(0)
        go = f"{SITE}/api/alerts/go?" + urllib.parse.urlencode(
            {"s": sub_id, "k": kind, "u": url, "g": sig})
        return f'href="{htmllib.escape(go, quote=True)}"'
    return re.sub(r'href="([^"]+)"', swap, html)


def boro_phrase(codes):
    names = [BORO_NAME[c] for c in ("M", "Bk", "Q", "Bx", "SI") if c in codes]
    if len(names) == 5:
        return "all five boroughs"
    if len(names) == 1:
        return names[0]
    return ", ".join(names[:-1]) + " and " + names[-1]


def filter_words(sub):
    bits = []
    if sub.get("max_rent"):
        bits.append(f"rent up to {money(sub['max_rent'])}/mo")
    if sub.get("income"):
        bits.append(f"household income {money(sub['income'])}/yr")
    if bed_sizes.wanted(sub.get("beds")):
        bits.append(bed_sizes.words(sub["beds"]))
    return (", " + ", ".join(bits)) if bits else ""


def app_link(i, sub=None, kind="alert"):
    """A re-rental's link in an email (owner, 2026-12-01: "Open listing should
    take users to our app if they have it downloaded or the listing via our
    web app"): https://findacrib.com/?rr=<agent link>, which the iPhone app
    claims (apple-app-site-association) and the site opens as that listing.
    It cannot go through /api/alerts/go (a redirect never opens the app), so
    it carries the same signed s/k/g and whoever opens it reports the click
    (/api/alerts/go?ping=1). `a` is the address, for a listing the list files
    under a different link. Lotteries and voucher listings keep their link."""
    url = i.get("url")
    if i.get("kind") != "rerental" or not url or not url.startswith(("https://", "http://")):
        return url
    import urllib.parse
    q = {"rr": url, "a": (i.get("text") or "")[:120], "src": "alert"}
    sub_id = str((sub or {}).get("id") or "")
    sig = alert_link_sig(sub_id, kind, url) if sub_id and kind in LINK_KINDS else None
    if sig:
        q.update({"s": sub_id, "k": kind, "g": sig})
    return f"{SITE}/?" + urllib.parse.urlencode(q)


def email_row(i, sub=None, kind="alert"):
    """One row of the email's grouped list: name, the place under it, price
    and beds on the right (owner, 2026-10-27, design #2). Items from before
    `meta` existed fall back to their one-line `sub`."""
    # "445 Grand Avenue, Brooklyn, NY 11238": the borough is on the line below.
    name = re.sub(r",\s*(Manhattan|Brooklyn|Queens|Bronx|The Bronx|Staten Island|New York)?,?\s*NY\s*\d{5}\s*$", "", i["text"] or "", flags=re.I)
    return {"text": name or i["text"], "sub": i.get("meta") or i.get("sub"), "url": app_link(i, sub, kind),
            "right": i.get("price"), "right_sub": i.get("beds")}


def counts_block(items, total_label):
    """The tiles across the top: how many, then the two boroughs with the
    most. None for a single item, where a tile saying 1 says nothing."""
    if len(items) < 2:
        return None
    per = {}
    for i in items:
        b = BORO_NAME.get(i.get("boro"), "").replace("the ", "")
        if b:
            per[b] = per.get(b, 0) + 1
    tiles = [(len(items), total_label)] + sorted(((n, b) for b, n in per.items()), key=lambda t: -t[0])[:2]
    return {"type": "counts", "items": tiles}


def render_listing_alert(it, subject, sub, emailkit, upsell=False, still_open=False, photo=None):
    """One listing: the editorial email (owner, 2026-11-18: "use this one",
    design 2 of 5). The address in a serif, the building's photo when we
    have one, the facts as a table, a dark button to the listing."""
    boro = BORO_NAME.get(it.get("boro"), "").replace("the ", "")
    what = {"lottery": "housing lottery" if it.get("label", "").endswith("lottery") else (it.get("label") or "lottery"),
            "voucher": "voucher listing"}.get(it["kind"], "re-rental")
    eyebrow = " · ".join(x for x in (("Still open: " if still_open else "New ") + what, boro) if x)
    name = email_row(it)["text"]
    closes = None
    if it.get("closes"):
        try:
            closes = datetime.date.fromisoformat(it["closes"]).strftime("%b %-d, %Y")
        except ValueError:
            closes = None
    income = None
    if it.get("income_min") and it.get("income_max"):
        income = f"{money(it['income_min'])}–{money(it['income_max'])} a year"
    elif it.get("income_max"):
        income = f"up to {money(it['income_max'])} a year"
    first_come = it["kind"] in ("rerental", "voucher")
    facts = [
        ("Neighbourhood" if it["kind"] != "lottery" or it.get("hood") else "Borough",
         it.get("hood") or (boro if it["kind"] == "lottery" else None)),
        ("Listed by", it.get("agent")),
        ("Rent" if it["kind"] != "lottery" or "–" in (it.get("price") or "") else "Rent from",
         f"{it['price']} / mo" if it.get("price") else None),
        ("Bedrooms", it.get("beds")),
        ("Household income", income),
        ("Posted", (posted_words(it.get("posted")) or "").replace("posted ", "") or None),
        ("Apply by", closes, "bad"),
        ("Lottery", "Not needed" if first_come else
         ("Housing Connect" if "housingconnect" in (it.get("url") or "") else "NY State HCR")),
        ("Vouchers", "Welcome" if it["kind"] == "voucher" else None, "voucher"),
        ("How it's rented", "First come, first served" if first_come else "By lottery number",
         "warn" if first_come else None),
    ]
    url = it.get("url")
    cta = ((("Apply on Housing Connect" if it["kind"] == "lottery" and "housingconnect" in (url or "")
             else "Open the listing"), app_link(it, sub, "alert")) if url else ("See it on the map", f"{SITE}/?src=alert"))
    note = ("A re-rental is a vacated affordable apartment the agent rents directly, often to the "
            "first eligible applicant. Details come from the agent's own page; always check there "
            "before acting." if first_come else
            "A lottery is applied for by the deadline and picked by log number. Details come from "
            "the source's own page; always check there before acting.")
    blocks = []
    if upsell:
        blocks.append({"type": "upsell",
                       "heading": "Re-rentals go first come, first served",
                       "text": "Get alerts the minute one opens — not the next morning at 8. First month on us.",
                       "button": ("Get real-time alerts", UPSELL_URL)})
    where = boro_phrase(sub["boroughs"])
    page_unsub, post_unsub = unsub_urls(sub["token"])
    html, text = emailkit.render_listing(
        title=subject, heading=name, eyebrow=eyebrow,
        photo=photo(it) if photo else None, facts=facts, cta=cta, note=note, blocks=blocks,
        footer_note=f"You're subscribed at {sub['email']} for {where}{filter_words(sub)}. "
                    f"Change boroughs or filters at {SITE}/alerts/. "
                    + ("One email a day, at 8 AM." if upsell else "Real-time with Find A Crib Plus."),
        unsub_url=page_unsub)
    return subject, track_links(html, sub, "alert"), text, post_unsub


def render_alert(items, sub, emailkit, upsell=False, now=None, photo=None):
    """`photo` is an alert_photos.Resolver (item -> URL or None); without
    one a single listing's email has no picture."""
    fresh, older = split_new(items, sub, now)
    items = fresh + older                     # new first, still-open after
    lot = [i for i in items if i["kind"] == "lottery"]
    rr = [i for i in fresh if i["kind"] == "rerental"]
    vo = [i for i in items if i["kind"] == "voucher"]
    shown = items[:MAX_ITEMS_PER_EMAIL]
    more = len(items) - len(shown)
    where = boro_phrase(sub["boroughs"])

    if len(items) == 1:
        it = items[0]
        subject = (f"New {it['label']} in {BORO_NAME.get(it['boro'], 'NYC')}: {it['text']}"
                   if it["kind"] == "lottery" else
                   f"New voucher listing in {BORO_NAME.get(it['boro'], 'NYC')}: {it['text']}"
                   if it["kind"] == "voucher" else
                   f"New re-rental in {BORO_NAME.get(it['boro'], 'NYC')}: {it['text']}"
                   if not older else
                   f"Re-rental still open in {BORO_NAME.get(it['boro'], 'NYC')}: {it['text']}")
    else:
        parts = []
        if lot:
            parts.append(f"{len(lot)} new lotter{'y' if len(lot) == 1 else 'ies'}")
        if rr:
            parts.append(f"{len(rr)} new re-rental{'' if len(rr) == 1 else 's'}")
        if vo:
            parts.append(f"{len(vo)} new voucher listing{'' if len(vo) == 1 else 's'}")
        if parts:
            subject = ", ".join(parts[:-1]) + (" and " if len(parts) > 1 else "") + parts[-1]
            if older:
                subject += f" + {len(older)} more still open"
        else:
            subject = f"{len(older)} re-rental{'' if len(older) == 1 else 's'} still open"
        subject += f" in {where}"

    if len(items) == 1:
        return render_listing_alert(items[0], subject, sub, emailkit, upsell=upsell,
                                    still_open=bool(older), photo=photo)

    blocks = []
    if upsell:
        # The 8 AM digest (owner, 2026-10-06): say what Plus changes, first.
        blocks.append({"type": "upsell",
                       "heading": "Re-rentals go first come, first served",
                       "text": "Get alerts the minute one opens — not the next morning at 8. First month on us.",
                       "button": ("Get real-time alerts", UPSELL_URL)})

    def rows(group):
        return [email_row(i, sub, "alert") for i in group]
    kinds = {i["kind"] for i in items}
    # The label top right (owner, 2026-11-05, the alert-card design).
    tag = (("Housing lottery", "lottery") if kinds == {"lottery"} else
           ("Re-rental", "info") if kinds == {"rerental"} else
           ("Vouchers", "voucher") if kinds == {"voucher"} else ("Borough alert", "info"))
    counts = counts_block(items, "new" if not older else "open")
    if counts:
        blocks.append(counts)
    lot_shown = [i for i in shown if i["kind"] == "lottery"]
    rr_shown = [i for i in shown if i["kind"] == "rerental" and i in fresh]
    old_shown = [i for i in shown if i in older]
    vo_shown = [i for i in shown if i["kind"] == "voucher"]
    if lot_shown:
        blocks.append({"type": "callout", "tone": "lottery",
                       "heading": f"{len(lot)} new lotter{'y' if len(lot) == 1 else 'ies'} — apply by the deadline",
                       "items": rows(lot_shown)})
    if rr_shown:
        blocks.append({"type": "callout", "tone": "info",
                       "heading": f"{len(rr)} new re-rental{'' if len(rr) == 1 else 's'} — usually first-come, first-served",
                       "items": rows(rr_shown)})
    if old_shown:
        blocks.append({"type": "callout", "tone": "mute",
                       "heading": f"{len(older)}{' more' if fresh else ''} re-rental{'' if len(older) == 1 else 's'} still open"
                                  " — first spotted today, posted earlier",
                       "items": rows(old_shown)})
    if vo_shown:
        blocks.append({"type": "callout", "tone": "voucher",
                       "heading": f"{len(vo)} landlord{'' if len(vo) == 1 else 's'} now accepting vouchers — first come, first served",
                       "items": rows(vo_shown)})
    if more > 0:
        blocks.append({"type": "note", "text": f"…and {more} more. Everything open is on the map."})
    blocks.append({"type": "note",
                   "text": "A lottery is applied for on Housing Connect (or HCR) by a "
                           "deadline and picked by log number. A re-rental is a vacated "
                           "affordable apartment the agent rents directly, often to the "
                           "first eligible applicant — open it now, not later. Details "
                           "come from each source's own page; always check there before "
                           "acting."})
    page_unsub, post_unsub = unsub_urls(sub["token"])
    cta = ("See every open lottery and re-rental", f"{SITE}/?src=alert")
    html, text = emailkit.render_alert(
        title=subject, eyebrow="Borough alert", tag=tag,
        intro=(f"Your daily 8 AM round-up of what opened in {where}." if upsell
               else f"You asked to hear the minute something opens in {where}."),
        blocks=blocks, cta=cta,
        link=("Change boroughs or filters", f"{SITE}/alerts/"),
        footer_note=f"You are subscribed at {sub['email']} for {where}{filter_words(sub)}. "
                    f"Change boroughs or filters at {SITE}/alerts/. "
                    + ("One email a day, at 8 AM." if upsell else "Real-time with Find A Crib Plus."),
        unsub_url=page_unsub)
    return subject, track_links(html, sub, "alert"), text, post_unsub


def push_items(items, limit=8):
    """The alert's items in the compact shape the app reads on tap:
    k kind, t headline, s detail line, u link, b borough."""
    return [{"k": i["kind"], "t": (i.get("text") or "")[:90], "s": (i.get("sub") or "")[:120],
             "u": i.get("url") or "", "b": i.get("boro") or ""} for i in items[:limit]]


def push_text(items, sub=None, now=None):
    """Title and body for the phone. One item: what and where in the title,
    the item on the line below. Several: the count, then the first few.
    Re-rentals posted before the subscriber's last alert say "still open"."""
    fresh, older = split_new(items, sub, now)
    items = fresh + older
    first = items[0]
    where = BORO_NAME.get(first["boro"], "NYC")
    if len(items) == 1:
        what = {"lottery": "lottery", "voucher": "voucher listing"}.get(first["kind"], "re-rental")
        title = f"New {what} in {where}" if fresh else f"Re-rental still open in {where}"
        body = first["text"] + (f" — {first['sub']}" if first.get("sub") else "")
    else:
        lot = sum(1 for i in fresh if i["kind"] == "lottery")
        rr = sum(1 for i in fresh if i["kind"] == "rerental")
        vo = len(fresh) - lot - rr
        parts = [p for p in (
            f"{lot} lotter{'y' if lot == 1 else 'ies'}" if lot else None,
            f"{rr} re-rental{'' if rr == 1 else 's'}" if rr else None,
            f"{vo} voucher listing{'' if vo == 1 else 's'}" if vo else None) if p]
        title = ("New: " + ", ".join(parts) + (f" + {len(older)} still open" if older else "")
                 if parts else f"{len(older)} re-rentals still open")
        body = " · ".join(i["text"] for i in items[:3]) + (f" +{len(items) - 3} more" if len(items) > 3 else "")
    return title[:60], body[:170]


def render_welcome(sub, emailkit):
    """The welcome email, in the alert-card look (owner, 2026-11-29: "this
    should be more modern with less wording"): what they signed up for in
    one line, three tiles for when it comes (Plus: the minute it opens), the map."""
    where = boro_phrase(sub["boroughs"])
    kinds = sub["kinds"]
    names = [n for k, n in (("lottery", "lotteries"), ("rerental", "re-rentals"),
                            ("voucher", "voucher listings")) if k in kinds] or ["lotteries", "re-rentals"]
    what = ", ".join(names[:-1]) + (" and " if len(names) > 1 else "") + names[-1]
    fits = " that fit your filters" if (sub.get("max_rent") or sub.get("income")) else ""
    blocks = [
        {"type": "stats", "items": [("8 AM", "daily email"), ("Instant", "with Plus"), ("Tue", "round-up")]},
    ]
    page_unsub, post_unsub = unsub_urls(sub["token"])
    html, text = emailkit.render_alert(
        title="You're on the list",
        tag=("Alerts on", "good"),
        intro=f"New {what} in {where}{fits}.",
        blocks=blocks,
        cta=("Open the map", f"{SITE}/?src=alert"),
        link=("Change boroughs or filters", f"{SITE}/alerts/"),
        footer_note=f"Subscribed at {sub['email']} for {where}{filter_words(sub)}. "
                    f"The Tuesday round-up can be switched off on its own.",
        unsub_url=page_unsub)
    return f"Find A Crib alerts: {where}", track_links(html, sub, "welcome"), text, post_unsub


def render_unlock(sub, emailkit):
    """The one email a new, non-Plus sign-up gets (2026-09-30, db/0037):
    the alert is saved, and Plus switches it on. Also how an iPhone on an
    older build — which only knows "alerts are on" — finds out."""
    where = boro_phrase(sub["boroughs"])
    blocks = [
        {"type": "card", "heading": "Your alert is saved",
         "body": f"New housing lotteries, waitlists and re-rentals in {where}{filter_words(sub)}. "
                 "The moment you join Find A Crib Plus it switches on: an email and an "
                 "iPhone notification the minute one opens, checked every 10 minutes."},
        {"type": "card", "heading": "Why it's worth it",
         "body": "Re-rentals are often first-come, first-served and gone in days. Plus also "
                 "unlocks managing-agent phone numbers, landlord research and no ads. "
                 "$4.99 a month, cancel anytime."},
    ]
    page_unsub, post_unsub = unsub_urls(sub["token"])
    html, text = emailkit.render(
        title=f"Turn on your alerts for {where}",
        intro="Alerts are part of Find A Crib Plus.",
        blocks=blocks,
        cta=("Turn on alerts with Plus", f"{SITE}/?plus=alerts&src=alert_unlock"),
        footer_note=f"Saved for {sub['email']}. Change or remove it any time at {SITE}/alerts/.",
        unsub_url=page_unsub)
    # Untracked on purpose: alert_clicks feeds the "Alert opens" tile, and an
    # upsell click is not an alert being read. ?src=alert_unlock carries it.
    return f"Turn on your Find A Crib alerts for {where}", html, text, post_unsub


def unlock(key, args_dry=False):
    """One "unlock" email per locked sign-up, under the day's one-email cap."""
    from growth import emailkit, mailcap
    subs = rpc("lottery_alerts_locked", {}, key) or []
    done = []
    for sub in subs[:50]:
        sub["boroughs"] = list(sub.get("boroughs") or [])
        sub["kinds"] = list(sub.get("kinds") or ["lottery", "rerental"])
        subject, html, text, post_unsub = render_unlock(sub, emailkit)
        print(f"unlock -> {mask_email(sub['email'])}")
        if args_dry:
            continue
        try:
            if not mailcap.claim(sub["email"], "unlock"):
                print("   already emailed today — unlock waits for tomorrow")
                continue
        except Exception as e:
            print(f"   ledger unreachable ({type(e).__name__}) — retry next run")
            continue
        try:
            emailkit.send(sub["email"], subject, html, text, unsub_url=post_unsub)
            done.append(sub["id"])
        except Exception as e:
            print(f"   FAILED {type(e).__name__}: {str(e)[:80]}")
            mailcap.release(sub["email"])
    if done:
        rpc("lottery_alerts_mark_locked", {"p_ids": done}, key)
    if subs:
        print(f"unlock emailed {len(done)} of {len(subs)} locked")


def digest_off_urls(token):
    return (f"{SITE}/alerts/#digestoff={token}",
            f"{SITE}/api/alerts/digest-off?t={token}")


def sort_for_reading(items):
    """Lotteries first, soonest deadline first; then re-rentals and voucher
    listings in feed order. Undated lotteries sink below dated ones. Within
    re-rentals, first-come-first-served ones lead (2026-10-03): those are the
    ones where hours matter."""
    def key(i):
        rank = {"lottery": 0, "rerental": 1, "voucher": 2}.get(i["kind"], 3)
        return (rank, 0 if i.get("fcfs") else 1, i.get("closes") or "9999-99-99")
    return sorted(items, key=key)


def render_roundup(sub, emailkit, *, eyebrow, title, intro, sections, cta_label,
                   footer_extra="", digest=False):
    """One email built from named groups of items. `sections` is a list of
    (heading, tone, items); empty groups are skipped."""
    blocks = []
    shown = 0
    # The round-up counts what opened, not what is closing (listed again).
    every = (sections[0][2] if digest and sections else [i for _, _, items in sections for i in items])
    counts = counts_block(every, "new this week" if digest else "open now")
    if counts:
        blocks.append(counts)
    for heading, tone, items in sections:
        if not items:
            continue
        room = max(0, MAX_ITEMS_PER_EMAIL - shown)
        part = items[:room]
        shown += len(part)
        if not part:
            continue
        blocks.append({"type": "callout", "tone": tone, "heading": heading,
                       "items": [email_row(i, sub, "weekly" if digest else "nudge") for i in part]})
        if len(items) > len(part):
            blocks.append({"type": "note", "text": f"…and {len(items) - len(part)} more on the map."})
    blocks.append({"type": "note",
                   "text": "A lottery is applied for on Housing Connect (or HCR) by a deadline "
                           "and picked by log number. A re-rental is a vacated affordable "
                           "apartment the agent rents directly, often to the first eligible "
                           "applicant. Details come from each source's own page; always check "
                           "there before acting."})
    where = boro_phrase(sub["boroughs"])
    page_unsub, post_unsub = unsub_urls(sub["token"])
    if digest:
        page_off, _ = digest_off_urls(sub["token"])
        blocks.append({"type": "note",
                       "text": f"Don't want the Tuesday round-up? Stop just the round-up here: {page_off} "
                               "— your the-minute-it-opens alerts keep working."})
    html, text = emailkit.render(
        title=title, eyebrow=eyebrow, intro=intro, blocks=blocks,
        cta=(cta_label, f"{SITE}/?src={'digest' if digest else 'nudge'}"),
        footer_note=f"You are subscribed at {sub['email']} for {where}{filter_words(sub)}. "
                    f"{footer_extra}Change boroughs or filters at {SITE}/alerts/. "
                    "Never more than five emails a day.",
        unsub_url=page_unsub)
    return track_links(html, sub, "weekly" if digest else "nudge"), text, post_unsub


def subscriber_rows(key, items=()):
    subs = with_households(rpc("lottery_alerts_recipients", {}, key) or [], key)
    for sub in subs:
        sub["boroughs"] = list(sub.get("boroughs") or [])
        sub["kinds"] = list(sub.get("kinds") or ["lottery", "rerental"])
    hc_qualified(subs, list(items))
    return subs


def parse_ts(v):
    if not v:
        return None
    t = str(v).strip().replace(" ", "T").replace("Z", "+00:00")
    if len(t) >= 3 and t[-3] in "+-":
        t += ":00"
    try:
        d = datetime.datetime.fromisoformat(t.split(".")[0] + t[-6:] if "." in t else t)
    except ValueError:
        return None
    return d if d.tzinfo else d.replace(tzinfo=datetime.timezone.utc)


def nudge(args_dry=False):
    """First-week round-up: one email to a subscriber who has had only the
    welcome, 2–8 days in, listing what is open in their boroughs right now.
    The point is that the first week is never silent. Sent once, ever."""
    from growth import emailkit, mailcap
    key = os.environ.get("SUPABASE_SERVICE_KEY") or os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not key:
        sys.exit("SUPABASE_SERVICE_KEY not set (growth.env)")
    now = datetime.datetime.now(datetime.timezone.utc)
    feeds = gather()
    everything = [i for src in ("hc", "hcr", "rr", "s8") for i in (feeds[src] or [])]
    sent_ids, nudged_ids = [], []
    for sub in subscriber_rows(key, everything):
        if sub.get("nudged_at") or not sub.get("welcomed_at") or (sub.get("sent_count") or 0) > 0:
            continue
        created = parse_ts(sub.get("created_at"))
        if not created:
            continue
        age = (now - created).days
        if age < NUDGE_MIN_DAYS or age > NUDGE_MAX_DAYS:
            continue
        mine = sort_for_reading([i for i in everything if wants(sub, i)])
        if not mine:
            nudged_ids.append(sub["id"])       # nothing to say; don't keep looking
            print(f"nudge -> {mask_email(sub['email'])}: nothing open that fits — marked, no email")
            continue
        lot = [i for i in mine if i["kind"] == "lottery"]
        rr = [i for i in mine if i["kind"] == "rerental"]
        vo = [i for i in mine if i["kind"] == "voucher"]
        where = boro_phrase(sub["boroughs"])
        parts = [f"{len(g)} {n}{'' if len(g) == 1 else 's'}" for g, n in
                 ((lot, "lottery"), (rr, "re-rental"), (vo, "voucher listing")) if g]
        parts = [p.replace("lotterys", "lotteries") for p in parts]
        subject = f"Open right now in {where}: " + ", ".join(parts)
        html, text, post_unsub = render_roundup(
            sub, emailkit, eyebrow="Since you signed up", title=subject,
            intro="You joined a few days ago and nothing new has opened yet — but this is "
                  "what is open today. Deadlines first.",
            sections=[("Lotteries open now — soonest deadline first", "good", lot),
                      ("Re-rentals listed now — usually first-come, first-served", "info", rr),
                      ("Landlords accepting vouchers now", "info", vo)],
            cta_label="See all of it on the map")
        print(f"nudge -> {mask_email(sub['email'])}: {subject}")
        if args_dry:
            continue
        try:
            if not mailcap.claim(sub["email"], "nudge"):
                print("   already emailed today — try tomorrow")
                continue
            emailkit.send(sub["email"], subject, html, text, unsub_url=post_unsub)
        except Exception as e:
            print(f"   FAILED {type(e).__name__}: {str(e)[:80]}")
            mailcap.release(sub["email"])
            continue
        sent_ids.append(sub["id"]); nudged_ids.append(sub["id"])
    if not args_dry and (sent_ids or nudged_ids):
        rpc("lottery_alerts_mark", {"p_sent": sent_ids, "p_welcomed": [], "p_nudged": nudged_ids}, key)
    print(f"nudged {len(sent_ids)}")


def weekly(args_dry=False, test_email=None):
    """The Tuesday digest: what opened in the last seven days in the
    subscriber's boroughs (first-seen stamps in the state file) and what closes
    in the next seven. Skipped for anyone with nothing in either list, and for
    anyone who already had today's one email."""
    from growth import emailkit, mailcap
    key = os.environ.get("SUPABASE_SERVICE_KEY") or os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not key and not test_email:
        sys.exit("SUPABASE_SERVICE_KEY not set (growth.env)")
    now = datetime.datetime.now(datetime.timezone.utc)
    feeds = gather()
    st = load_state() or {"seen": {}}
    week_ago = (now - datetime.timedelta(days=WEEK_DAYS)).isoformat()
    horizon = (now + datetime.timedelta(days=WEEK_DAYS)).date().isoformat()
    today = now.date().isoformat()
    everything = [i for src in ("hc", "hcr", "rr", "s8") for i in (feeds[src] or [])]
    new_week = [i for i in everything if (st["seen"].get(i["id"]) or "") >= week_ago]
    closing = [i for i in everything
               if i["kind"] == "lottery" and i.get("closes") and today <= i["closes"] <= horizon]

    def build(sub):
        mine_new = sort_for_reading([i for i in new_week if wants(sub, i)])
        mine_close = sort_for_reading([i for i in closing if wants(sub, i)
                                       and i["id"] not in {n["id"] for n in mine_new}])
        if not mine_new and not mine_close:
            return None
        where = boro_phrase(sub["boroughs"])
        bits = []
        if mine_new:
            bits.append(f"{len(mine_new)} new this week")
        if mine_close:
            bits.append(f"{len(mine_close)} closing soon")
        subject = f"This week in {where}: " + " · ".join(bits)
        html, text, post_unsub = render_roundup(
            sub, emailkit, eyebrow="Tuesday round-up", title=subject,
            intro=f"Everything that opened in {where} in the last seven days, and the "
                  "deadlines coming up. Your daily alerts continue as usual.",
            sections=[("Opened this week", "good", mine_new),
                      ("Closing in the next seven days", "warn", mine_close)],
            cta_label="See everything open on the map", digest=True)
        return subject, html, text, post_unsub

    if test_email:
        sub = {"email": test_email, "boroughs": ["M", "Bk", "Q", "Bx", "SI"],
               "kinds": ["lottery", "rerental", "voucher"],
               "token": "00000000-0000-0000-0000-000000000000"}
        built = build(sub)
        if not built:
            sys.exit("nothing new or closing this week to build a sample from")
        subject, html, text, post_unsub = built
        emailkit.send(test_email, "[TEST] " + subject, html, text, unsub_url=post_unsub)
        print(f"sent weekly sample to {mask_email(test_email)}")
        return

    sent_ids, sent = [], 0
    for sub in subscriber_rows(key, everything):
        if sub.get("digest_off") or not sub.get("welcomed_at"):
            continue
        built = build(sub)
        if not built:
            continue
        subject, html, text, post_unsub = built
        print(f"weekly -> {mask_email(sub['email'])}: {subject}")
        if args_dry:
            continue
        if sent >= MAX_SENDS_PER_RUN:
            print("   send budget exhausted for this run")
            break
        try:
            if not mailcap.claim(sub["email"], "weekly"):
                print("   already emailed today — skipped (they heard from us)")
                continue
            emailkit.send(sub["email"], subject, html, text, unsub_url=post_unsub)
        except Exception as e:
            print(f"   FAILED {type(e).__name__}: {str(e)[:80]}")
            mailcap.release(sub["email"])
            continue
        sent += 1
        sent_ids.append(sub["id"])
    if not args_dry and sent_ids:
        rpc("lottery_alerts_mark", {"p_sent": sent_ids, "p_welcomed": [], "p_nudged": []}, key)
    print(f"weekly sent {sent}")


def with_households(subs, key):
    """Household sizes ride on a separate RPC (db/0047) so the recipients
    function's shape — read by every sender — stays as it is."""
    try:
        hh = {r["email"]: r["household_size"] for r in rpc("lottery_alerts_households", {}, key) or []}
    except Exception:
        hh = {}
    for s_ in subs:
        if s_.get("email") in hh:
            s_["household_size"] = hh[s_["email"]]
    # 62+ households (db/0053). On failure nobody is treated as a senior:
    # missing a senior lottery beats alerting everyone about one.
    try:
        seniors = set(rpc("lottery_alerts_seniors", {}, key) or [])
    except Exception:
        seniors = set()
    for s_ in subs:
        s_["seniors"] = s_.get("email") in seniors
    # Bedroom sizes they asked for (db/0079). On failure nobody has a size
    # filter: an alert for the wrong size beats a missed home.
    try:
        beds = {r["email"]: r["beds"] for r in rpc("lottery_alerts_beds_all", {}, key) or []}
    except Exception:
        beds = {}
    for s_ in subs:
        s_["beds"] = sorted(bed_sizes.wanted(beds.get(s_.get("email"))))
    return subs


def hc_qualified(subs, items, search=None):
    """Housing Connect does the real eligibility check itself: its search takes
    a household size and income and returns only the lotteries that household
    can apply to, by the lottery's own per-size income table. The band on the
    item (lowest minimum to highest maximum across ALL sizes) is far looser —
    one person on $150k passes 1 Gouverneur Lane's $40,526–$152,700 band but
    is over its one-person limit (owner, 2026-10-16: no alerts for buildings
    people don't qualify for).

    Sets sub["hc_ok"] = {lottery ids} for every subscriber with BOTH an income
    and a household size, one city call per distinct pair. The API sometimes
    leaves a lottery out of an answer, so each pair is asked twice and the
    answers are unioned; a pair whose calls fail keeps the band check."""
    if not any(i["id"].startswith("hc:") for i in items):
        return
    search = search or _hc_search
    cache = {}
    for sub in subs:
        inc, hh = sub.get("income"), sub.get("household_size")
        if not inc or not hh:
            continue
        pair = (int(hh), int(inc))
        if pair not in cache:
            got = None
            for _ in range(2):
                try:
                    got = (got or set()) | set(search(*pair))
                except Exception as e:
                    print(f"housing connect eligibility lookup failed ({type(e).__name__})")
            cache[pair] = got
        if cache[pair] is not None:
            sub["hc_ok"] = {f"hc:{i}" for i in cache[pair]}


def _hc_search(household, income):
    import housing_connect
    body = dict(housing_connect.SEARCH_BODY, HouseholdSize=household, Income=str(income))
    req = urllib.request.Request(
        housing_connect.API, data=json.dumps(body).encode(),
        headers={"Content-Type": "application/json", "User-Agent": housing_connect.UA,
                 "Origin": "https://housingconnect.nyc.gov",
                 "Referer": "https://housingconnect.nyc.gov/"})
    with urllib.request.urlopen(req, timeout=45) as r:
        return [x.get("lotteryId") for x in json.loads(r.read()).get("rentals") or []]


def wants(sub, item):
    if item["kind"] not in sub["kinds"]:
        return False
    # Senior-only housing (62+) only for people who said so (db/0053).
    if item.get("senior_only") and not sub.get("seniors"):
        return False
    if item["boro"] is None:
        # Unplaced listing: only someone watching the whole city should hear
        # about it — a guess at a borough is worse than a skipped email.
        if not set(sub["boroughs"]) >= ALL_BOROS:
            return False
    elif item["boro"] not in sub["boroughs"]:
        return False
    # Optional filters. A filter only bites on a figure the source actually
    # printed: Housing Connect states rents and an income band for every
    # lottery, HCR states incomes, the re-rental boards mostly state nothing.
    # A listing with no figure still goes out — the alternative is silently
    # dropping the first-come units for exactly the people who set a cap.
    cap = sub.get("max_rent")
    if cap and item.get("rent_low") and item["rent_low"] > cap:
        return False
    # Bedroom sizes (2026-11-24, db/0079): someone who asked for 1-bedrooms is
    # not sent a studio. Same rule as the rest: only a size the source stated
    # can rule a listing out.
    if not bed_sizes.fits(sub.get("beds"), item.get("bed_sizes")):
        return False
    hh = sub.get("household_size")
    if hh and ((item.get("household_min") and hh < item["household_min"])
               or (item.get("household_max") and hh > item["household_max"])):
        return False
    if item["id"].startswith("hc:") and sub.get("hc_ok") is not None:
        return item["id"] in sub["hc_ok"]
    inc = sub.get("income")
    if inc:
        q = qualifies(sub, item)
        if q is not None:            # the listing's own table, by household size
            return q
        lo, hi = item.get("income_min"), item.get("income_max")
        if lo and inc < lo:
            return False
        if hi and inc > hi:
            return False
    return True


# ------------------------------------------------------------------ main

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--seed", action="store_true", help="rebuild state, send nothing")
    ap.add_argument("--test-email", help="send one sample built from today's feeds")
    ap.add_argument("--test-match", help="with --test-email: just the listing whose name contains this")
    ap.add_argument("--welcome", action="store_true",
                    help="only send welcome emails to new sign-ups")
    ap.add_argument("--nudge", action="store_true",
                    help="first-week round-up for sign-ups that have heard nothing yet")
    ap.add_argument("--weekly", action="store_true",
                    help="the fixed-day digest: new this week + closing this week")
    ap.add_argument("--digest", action="store_true",
                    help="the 8 AM send for subscribers without Plus (everything held since yesterday)")
    args = ap.parse_args()
    if args.welcome:
        return welcome(args.dry_run)
    if args.nudge:
        return nudge(args.dry_run)
    if args.weekly:
        return weekly(args.dry_run, args.test_email)

    now = datetime.datetime.now(datetime.timezone.utc)
    feeds = gather()
    for src, items in feeds.items():
        print(f"{src}: {'unreadable' if items is None else str(len(items)) + ' items'}")

    from growth import emailkit, mailcap

    if args.test_email:
        items = [i for src in ("hc", "hcr", "rr", "s8") for i in (feeds[src] or [])]
        if args.test_match:          # one listing: the editorial email (2026-11-18)
            items = [i for i in items if args.test_match.lower() in (i.get("text") or "").lower()][:1]
        items = items[:6]
        if not items:
            sys.exit("no items in any feed to build a sample from")
        sub = {"email": args.test_email, "boroughs": ["M", "Bk", "Q", "Bx", "SI"],
               "kinds": ["lottery", "rerental", "voucher"], "token": "00000000-0000-0000-0000-000000000000"}
        photos = alert_photos.Resolver(DATA_DIR, {}, featured=load_json("featured.json"))
        subject, html, text, post_unsub = render_alert(items, sub, emailkit, photo=photos)
        emailkit.send(args.test_email, "[TEST] " + subject, html, text, unsub_url=post_unsub)
        print(f"sent sample ({len(items)} items) to {mask_email(args.test_email)}")
        return

    st = load_state()
    first = st is None
    if first:
        st = {"seen": {}, "sends": [], "held": {}, "gone": {}}
    st.setdefault("seen", {}); st.setdefault("sends", []); st.setdefault("held", {})
    st.setdefault("gone", {})
    # One listing's email shows the building's photo (2026-11-18). The
    # answers are kept in the state, so a listing page is read once.
    photos = alert_photos.Resolver(DATA_DIR, st.setdefault("photos", {}),
                                   featured=load_json("featured.json"), fetch=not args.dry_run)
    prune(st, now)
    prune_held(st, feeds)

    new = []
    stamp = now.isoformat()
    gone_cutoff = (now - datetime.timedelta(days=GONE_GRACE_DAYS)).isoformat()
    for src, items in feeds.items():
        if items is None:
            continue
        ids = {i["id"] for i in items}
        # Items that left a feed (a lottery closed, an HCR waitlist closed) are
        # forgotten once they have stayed gone GONE_GRACE_DAYS, so a real
        # re-opening alerts again but a feed blip does not.
        for k in [k for k in st["seen"] if k.startswith(src + ":") and k not in ids]:
            went = st["gone"].setdefault(k, stamp)
            if went < gone_cutoff:
                st["seen"].pop(k)
                st["gone"].pop(k)
        for k in [k for k in st["gone"] if k.startswith(src + ":") and k in ids]:
            st["gone"].pop(k)
        for i in items:
            if i["id"] not in st["seen"]:
                st["seen"][i["id"]] = stamp
                new.append(i)

    if first or args.seed:
        print(f"seeded {len(st['seen'])} items — nothing sent")
        if not args.dry_run:
            save_state(st)
        return
    owed = any(h.get("pushed") for v in st["held"].values() for h in v)
    if not new and not (args.digest and st["held"]) and not owed:
        print("nothing new")
        if not args.dry_run:
            save_state(st)
        return
    print(f"{len(new)} new, {sum(len(v) for v in st['held'].values())} held:")
    for i in new:
        print(f"  {i['kind']:8s} {i['boro'] or '??':3s} {i['text'][:60]}")

    key = os.environ.get("SUPABASE_SERVICE_KEY") or os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not key:
        sys.exit("SUPABASE_SERVICE_KEY not set (growth.env)")
    try:
        subs = with_households(rpc("lottery_alerts_recipients", {}, key) or [], key)
    except urllib.error.URLError as e:
        # Do NOT save state: the items stay "new" for the next run, which is
        # what "the minute it opens" has to mean when the subscriber list is
        # briefly unreachable.
        sys.exit(f"could not load subscribers: {e}")
    print(f"{len(subs)} active subscribers")
    hc_qualified(subs, new + [h for v in st["held"].values() for h in v])
    # Who has Plus: real-time for them, the 8 AM digest for everyone else.
    try:
        plus = {e.lower() for e in (rpc("plus_emails", {"p_emails": [s["email"] for s in subs]}, key) or [])}
    except Exception as e:
        plus = set()
        print(f"plus lookup failed ({type(e).__name__}) — everyone waits for the digest this run")

    # Devices behind these addresses — the iPhone app registered against the
    # same account the alert subscription came from. One lookup per run.
    devices = {}
    if apns.config() and subs:
        try:
            for d in rpc("device_tokens_for_emails", {"p_emails": [s["email"] for s in subs]}, key) or []:
                devices.setdefault((d.get("email") or "").lower(), []).append(d)
        except Exception as e:
            print(f"device lookup failed: {e}")
    if devices:
        print(f"{sum(len(v) for v in devices.values())} phone(s) across {len(devices)} subscriber(s)")
    # Browsers with notifications on (webpush.py): the same alert, at the same moment.
    browsers = {}
    if webpush.config() and subs:
        try:
            for b in rpc("web_push_for_emails", {"p_emails": [s["email"] for s in subs]}, key) or []:
                browsers.setdefault((b.get("email") or "").lower(), []).append(b)
        except Exception as e:
            print(f"browser lookup failed ({type(e).__name__})")
    if browsers:
        print(f"{sum(len(v) for v in browsers.values())} browser(s) across {len(browsers)} subscriber(s)")

    sent_ids, welcomed_ids = [], []
    sent = pushed = 0
    for sub in subs:
        sub["boroughs"] = list(sub.get("boroughs") or [])
        sub["kinds"] = list(sub.get("kinds") or ["lottery", "rerental"])
        sid = str(sub["id"])
        # Held items are re-checked against the subscriber's CURRENT boroughs,
        # kinds and filters: they were matched when first held, and a
        # subscriber who has since narrowed their alerts must not get the
        # old matches. 2026-09-26: the owner (Manhattan + Brooklyn, lotteries
        # + re-rentals) was emailed a held Bronx voucher listing.
        held = [h for h in st["held"].get(sid, []) if wants(sub, h)]
        fresh = [i for i in new if wants(sub, i) and i["id"] not in {h["id"] for h in held}]
        mine = held + fresh
        if not mine:
            continue

        def hold(reason):
            st["held"][sid] = mine[-HELD_MAX:]
            print(f"  hold {mask_email(sub['email'])} ({len(mine)}): {reason}")

        is_plus = sub["email"].lower() in plus
        if not is_plus and not args.digest:
            hold("daily digest at 8 AM (no Plus)")
            continue
        phones = devices.get(sub["email"].lower(), [])
        screens = browsers.get(sub["email"].lower(), [])

        if sent >= MAX_SENDS_PER_RUN or len(st["sends"]) >= HOURLY_CAP:
            hold("send budget exhausted — next run")
            continue
        # One of the day's five emails. A claim that fails means the address
        # already had five today (alerts, the saved-building mail, the weekly
        # digest, a welcome); the items wait for the next send.
        try:
            ok = mailcap.claim(sub["email"], "alert", dry=args.dry_run)
        except Exception as e:
            hold(f"ledger unreachable ({type(e).__name__})")
            continue
        email_it = True
        # Held items a push-only run already put on the phone. They still ride
        # tomorrow's email but never buzz the phone again: the 2026-10-07 bug
        # re-pushed one held re-rental on every later run that found anything
        # new for anyone (owner got 570 Nostrand Ave. three times).
        to_push = [i for i in mine if not i.get("pushed")]
        # Anything held is unemailed by definition, so an item pushed earlier
        # while the day's emails were used up is emailed as soon as a claim
        # succeeds, without a second push (to_push leaves it out).
        if not ok:
            if is_plus and (phones or screens) and to_push:
                email_it = False
                # tomorrow's first email carries them; copies, because `new`
                # items are shared by every subscriber in this run
                st["held"][sid] = [dict(i, pushed=True) for i in mine][-HELD_MAX:]
            else:
                hold("already emailed today")
                continue
        digest = args.digest and not is_plus
        subject, html, text, post_unsub = render_alert(mine, sub, emailkit, upsell=digest, photo=photos)
        print(f"  -> {mask_email(sub['email'])}{' [plus]' if is_plus else ' [digest]'}: {subject}{'' if email_it else ' (push only)'}")
        if args.dry_run:
            continue
        if email_it:
            try:
                emailkit.send(sub["email"], subject, html, text, unsub_url=post_unsub)
            except Exception as e:
                print(f"     FAILED {type(e).__name__}: {str(e)[:80]}")
                mailcap.release(sub["email"])
                hold("send failed")
                continue
            sent += 1
            st["sends"].append(now.isoformat())
            st["held"].pop(sid, None)
        sent_ids.append(sub["id"])
        # The same alert on the phone, to every device on the account. Rides
        # with the email deliberately: one moment, both channels, and the
        # email ledger already decided this was the moment.
        if not to_push:
            continue
        title, text_body = push_text(to_push, sub)
        if digest:
            text_body = (text_body + " · Re-rentals go first come, first served: get them the minute they open with Plus")[:178]
        for dev in phones:
            # Every item rides in the payload so a tap opens the app on the
            # whole alert — not one agent's website for the first item, which
            # left the rest unreachable and was a blank page when the site did
            # not load (owner, 2026-09-19). `url` stays for build 51.
            r = apns.send(dev["token"], dev.get("env") or "production", title, text_body,
                          url=to_push[0].get("url"), collapse=f"alert-{sid}",
                          extra={"items": push_items(to_push), "digest": digest})
            print(f"     push {dev['token'][:8]}… {r['status']} {r['reason'] or 'ok'}" + (f" (refiled as {r['refile']})" if r["refile"] else ""))
            if r["ok"]:
                pushed += 1
            try:
                if r["refile"]:
                    rpc("device_token_refile", {"p_token": dev["token"], "p_env": r["refile"]}, key)
                if r["remove"]:
                    rpc("device_token_remove", {"p_token": dev["token"]}, key)
            except Exception as e:
                print(f"     token upkeep failed: {e}")
        for b in screens:
            r = webpush.send(b, webpush.note(title, text_body, to_push[0].get("url"), f"alert-{sid}"))
            print(f"     browser push {r['status'] or 'failed'}")
            pushed += r["ok"]
            if r["remove"]:
                try:
                    rpc("web_push_remove", {"p_endpoint": b["endpoint"]}, key)
                except Exception as e:
                    print(f"     browser upkeep failed ({type(e).__name__})")

    if not args.dry_run:
        save_state(st)
        if sent_ids or welcomed_ids:
            try:
                rpc("lottery_alerts_mark", {"p_sent": sent_ids, "p_welcomed": welcomed_ids, "p_nudged": []}, key)
            except Exception as e:
                print(f"mark failed: {e}")
    print(f"sent {sent}, pushed {pushed}")


def welcome(args_dry=False):
    """Welcome anyone who signed up since the last run. Separate entry point
    so the wrapper can call it even when the feeds have nothing new. Counts
    against the day's one email: someone who already heard from us today is
    welcomed tomorrow, not twice today."""
    from growth import emailkit, mailcap
    key = os.environ.get("SUPABASE_SERVICE_KEY") or os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not key:
        sys.exit("SUPABASE_SERVICE_KEY not set (growth.env)")
    subs = with_households(rpc("lottery_alerts_recipients", {}, key) or [], key)
    todo = [s for s in subs if not s.get("welcomed_at")][:50]
    done = []
    for sub in todo:
        sub["boroughs"] = list(sub.get("boroughs") or [])
        sub["kinds"] = list(sub.get("kinds") or ["lottery", "rerental"])
        subject, html, text, post_unsub = render_welcome(sub, emailkit)
        print(f"welcome -> {mask_email(sub['email'])}")
        if args_dry:
            continue
        try:
            if not mailcap.claim(sub["email"], "welcome"):
                print("   already emailed today — welcome waits for tomorrow")
                continue
        except Exception as e:
            print(f"   ledger unreachable ({type(e).__name__}) — retry next run")
            continue
        try:
            emailkit.send(sub["email"], subject, html, text, unsub_url=post_unsub)
            done.append(sub["id"])
        except Exception as e:
            print(f"   FAILED {type(e).__name__}: {str(e)[:80]}")
            mailcap.release(sub["email"])
    if done:
        rpc("lottery_alerts_mark", {"p_sent": [], "p_welcomed": done, "p_nudged": []}, key)
    print(f"welcomed {len(done)}")
    unlock(key, args_dry)


if __name__ == "__main__":
    main()
