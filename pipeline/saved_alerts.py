#!/usr/bin/env python3
"""Email people when a building they saved changes.

Saving a building is subscribing to it (owner decision, 2026-09-05). Every
signed-in saver — free or Plus — hears when a saved building:

  s8           gets a listing for voucher holders (AffordableHousing.com, s8.json)
  price        has its voucher-listing rent drop (vs. the last figure we saw)
  lottery      hosts a housing lottery (Housing Connect / HCR, matched by
               house number + distance to the lot)
  rerental     has a unit on an HPD marketing agent's re-rental board
               (rerental_new.json, matched by house number + street)
  violations   gains open HPD violations (daily from NYC Open Data since
               2026-11-29; the weekly HPD refresh when that read fails)
  cleared      goes from open violations to none
  pests        gets a new HPD pest violation (roaches, mice, rats, bedbugs)
  rats         fails a Health Department rat inspection
  status       has its DHCR registration change (codes or unit count; annual)

The "zumper" kind (advertised for rent, from the Zumper/StreetEasy listing
feed) was REMOVED 2026-10-06 with that feed; leftover pending items of that
kind are dropped on load (purge_listing_items).

Runs every morning on the web droplet from the checkout (saved_alerts.sh,
deploy/cron-rentmap-saved), where every feed already lives, replacing the
nightly notify_saved_listings.py that ran on the other droplet and only
watched the two listing feeds for Plus members.

Semantics kept from the old job: only a CHANGE alerts — saving a building
that already has a voucher listing says nothing; the first run seeds a snapshot and
sends nothing; one announcement per (user, building, kind) per cooldown.

At most five emails a day per person, across every job (growth/mailcap.py,
five since 2026-11-17). A change found once the day's five are used is held in `pending` and
leads tomorrow's email. Tuesdays the morning email is the weekly digest
instead — the same pending changes, plus the state of everything they saved
and what opened or is closing in the boroughs they save and browse in.

    python3 pipeline/saved_alerts.py                 # morning run (digest on Tuesdays)
    python3 pipeline/saved_alerts.py --dry-run       # print, write nothing
    python3 pipeline/saved_alerts.py --weekly        # force the digest today
    python3 pipeline/saved_alerts.py --test-email you@x.com [--force-bbl <bbl>]
"""
import argparse
import datetime
import json
import math
import os
import re
import sys
from zoneinfo import ZoneInfo

HERE = os.path.dirname(os.path.abspath(__file__))
if os.path.basename(HERE) == "pipeline":  # in the repo, data and growth/ live one level up; flat copies keep them beside the script
    HERE = os.path.dirname(HERE)
sys.path.insert(0, HERE)
import lottery_alerts as la                       # feeds, rpc, boro helpers
import apns                                       # the Lock Screen card for a re-rental at a saved building

SITE = la.SITE
DATA_DIR = la.DATA_DIR
STATE = os.path.join(HERE, "saved_alerts_state.json")
DIGEST_WEEKDAY = int(os.environ.get("FAC_DIGEST_WEEKDAY", "1"))   # Monday=0 → Tuesday
COOLDOWN = {"s8": 60, "lottery": 90, "rerental": 60,
            "price": 14, "violations": 14, "cleared": 30, "status": 120,
            "pests": 14, "rats": 30}
PENDING_MAX = 20
MAX_CARDS = 8
MAX_SENDS_PER_RUN = 300
NUDGE_MIN_DAYS, NUDGE_MAX_DAYS = 2, 8
LOT_MATCH_M = 120.0
BORO_NAME = la.BORO_NAME
BORO_SLUG = {"M": "manhattan", "Bk": "brooklyn", "Q": "queens",
             "Bx": "bronx", "SI": "staten-island"}
STREET_STOP = {"e", "east", "w", "west", "n", "north", "s", "south", "st", "street",
               "ave", "avenue", "pl", "place", "rd", "road", "blvd", "boulevard",
               "dr", "drive", "ln", "lane", "ct", "court", "pkwy", "parkway", "ter",
               "terrace", "apt", "unit", "the", "at"}


# ------------------------------------------------------------------ helpers

def slugify(s):
    s = re.sub(r"[^a-z0-9]+", "-", (s or "").lower())
    return re.sub(r"-+", "-", s).strip("-") or "x"


def titlecase_addr(a):
    out = []
    for tok in (a or "").split():
        if re.match(r"^\d+(ST|ND|RD|TH)$", tok):
            out.append(tok.lower())
        elif tok.isalpha():
            out.append(tok.capitalize())
        else:
            out.append(tok)
    return " ".join(out)


def building_url(rec):
    return f"{SITE}/building/{BORO_SLUG.get(rec.get('b'), 'nyc')}/{slugify(rec.get('a'))}-{rec['bbl']}/"


def money(v):
    return la.money(v)


def dist_m(lat1, lng1, lat2, lng2):
    """Equirectangular — fine at city scale."""
    x = math.radians(lng2 - lng1) * math.cos(math.radians((lat1 + lat2) / 2))
    y = math.radians(lat2 - lat1)
    return math.hypot(x, y) * 6371000.0


def addr_parts(text):
    """('262', 'sullivan') from '262-264 Sullivan Pl.' / '262 SULLIVAN PL' /
    '94 east 111'. The street word is the first token that is not a number,
    a direction or a suffix; an all-numeric street ("111" for 111th St) is
    kept as digits so '94 east 111' meets '94 E 111 ST'."""
    toks = re.split(r"[\s\-,./]+", (text or "").lower().strip())
    toks = [t for t in toks if t]
    if not toks:
        return None, None
    num = re.match(r"^(\d+)[a-z]?$", toks[0])
    if not num:
        return None, None
    street = None
    for t in toks[1:]:
        t2 = re.sub(r"(st|nd|rd|th)$", "", t) if re.match(r"^\d+(st|nd|rd|th)$", t) else t
        if t2 in STREET_STOP:
            continue
        street = t2
        break
    return num.group(1), street


def load_state():
    try:
        return json.load(open(STATE))
    except (FileNotFoundError, ValueError):
        return None


def save_state(st):
    tmp = STATE + ".tmp"
    json.dump(st, open(tmp, "w"), separators=(",", ":"))
    os.replace(tmp, STATE)


def parse_ts(v):
    return la.parse_ts(v)


# ------------------------------------------------------------------ data

def load_buildings():
    """bbl -> record, from the same blob the site serves."""
    d = la.load_json("buildings.min.json") or []
    return {r["bbl"]: r for r in d if r.get("bbl")}


LISTING_HOSTS = ("zumper.com", "streeteasy.com")


def purge_listing_items(st):
    """Drop anything left from the retired Zumper/StreetEasy listing feed
    (2026-10-06): pending "zumper" changes, price drops that pointed at a
    portal listing, and the zc/zp/zt fields in each building snapshot."""
    for uid, items in list((st.get("pending") or {}).items()):
        st["pending"][uid] = [
            i for i in items
            if i.get("kind") != "zumper"
            and not any(h in str(i.get("url") or "") for h in LISTING_HOSTS)]
    for snap in (st.get("snap") or {}).values():
        if isinstance(snap, dict):
            for k in ("zc", "zp", "zt"):
                snap.pop(k, None)


def snapshot_of(rec, s8):
    bbl = rec["bbl"]
    h = rec.get("h") or {}
    v = h.get("violations") or {}
    c = h.get("complaints") or {}
    av = (s8.get("avail") or {}).get(bbl) or {}
    if isinstance(av, str):
        try:
            av = json.loads(av)
        except ValueError:
            av = {}
    return {
        "vo": v.get("open"), "co": c.get("open"),
        "s": "|".join(sorted(rec.get("s") or [])), "u": rec.get("u"),
        "s8n": av.get("n") or 0, "s8p": av.get("p"),
    }


# ------------------------------------------------------------------ live records
# "Get alerts for this building" on the website's record sheets (owner,
# 2026-11-29) promises new violations, pests and a failed rat inspection.
# The nightly buildings file carries violation counts from the weekly HPD
# refresh only, so watched buildings are read from NYC Open Data each
# morning: a few batched queries, only for buildings someone follows.
OD = "https://data.cityofnewyork.us/resource/"
OD_BATCH = 50
PEST_WHERE = ("(upper(novdescription) like '%INFESTATION CONSISTING OF%'"
              " OR upper(novdescription) like '%NUISANCE CONSISTING OF%')"
              " AND (upper(novdescription) like '%ROACH%' OR upper(novdescription) like '%MICE%'"
              " OR upper(novdescription) like '%RATS%' OR upper(novdescription) like '%BEDBUG%'"
              " OR upper(novdescription) like '%BED BUG%' OR upper(novdescription) like '%VERMIN%')")
PEST_WORDS = (("ROACH", "roaches"), ("MICE", "mice"), ("RATS", "rats"), ("BEDBUG", "bedbugs"),
              ("BED BUG", "bedbugs"), ("VERMIN", "vermin"))


def od_get(dataset, params, timeout=40):
    import urllib.parse
    import urllib.request
    url = OD + dataset + ".json?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"Accept": "application/json",
                                               "User-Agent": "FindACrib saved-building alerts"})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.loads(r.read())


def pest_words(desc):
    up = (desc or "").upper()
    out = []
    for key, word in PEST_WORDS:
        if key in up and word not in out:
            out.append(word)
    return out or ["pests"]


def live_records(bbls, get=od_get, today=None):
    """bbl -> {"vl": open violations, "pests": [[id, date, words, apt]],
    "rat": [date, type, result]} for the buildings asked about. A batch that
    fails leaves its buildings out, and diff_building then says nothing new
    for them rather than guessing."""
    today = today or datetime.date.today()
    since_pest = (today - datetime.timedelta(days=400)).isoformat()
    since_rat = (today - datetime.timedelta(days=800)).isoformat()
    out = {}
    bbls = [b for b in bbls if re.fullmatch(r"\d{10}", str(b))]
    for i in range(0, len(bbls), OD_BATCH):
        chunk = bbls[i:i + OD_BATCH]
        quoted = ",".join(f"'{b}'" for b in chunk)
        try:
            vio = get("wvxf-dwi5", {"$select": "bbl,count(*) as n", "$group": "bbl",
                                    "$where": f"bbl in ({quoted}) AND violationstatus='Open'", "$limit": 5000})
            pests = get("wvxf-dwi5", {"$select": "violationid,bbl,novissueddate,novdescription,apartment",
                                      "$where": f"bbl in ({quoted}) AND {PEST_WHERE} AND novissueddate >= '{since_pest}'",
                                      "$order": "novissueddate DESC", "$limit": 5000})
            rats = get("p937-wjvj", {"$select": "bbl,inspection_date,inspection_type,result",
                                     "$where": f"bbl in ({','.join(str(int(b)) for b in chunk)}) AND inspection_date >= '{since_rat}'",
                                     "$order": "inspection_date DESC", "$limit": 5000})
        except Exception as e:
            print(f"saved_alerts: live records for {len(chunk)} buildings failed: {type(e).__name__}")
            continue
        for b in chunk:
            out[b] = {"vl": 0, "pests": [], "rat": None}
        for r in vio or []:
            b = str(r.get("bbl") or "")
            if b in out:
                out[b]["vl"] = int(r.get("n") or 0)
        for r in pests or []:
            b = str(r.get("bbl") or "")
            if b in out and len(out[b]["pests"]) < 40:
                out[b]["pests"].append([str(r.get("violationid") or ""), str(r.get("novissueddate") or "")[:10],
                                        pest_words(r.get("novdescription")), r.get("apartment") or ""])
        for r in rats or []:
            b = str(r.get("bbl") or "").split(".")[0].zfill(10)
            if b in out and out[b]["rat"] is None:
                out[b]["rat"] = [str(r.get("inspection_date") or "")[:10], r.get("inspection_type") or "",
                                 r.get("result") or ""]
    return out


def rat_failed(result):
    return bool(re.search(r"fail|rat activity|problem", result or "", re.I))


def human_date(iso):
    try:
        return datetime.date.fromisoformat(iso[:10]).strftime("%b %-d, %Y")
    except (TypeError, ValueError):
        return iso or ""


def diff_building(rec, prev, cur, s8):
    """Change items for one building: [{kind, text, url, price}]. `prev` None
    = never seen (seed, no items)."""
    if prev is None:
        return []
    out = []
    bbl = rec["bbl"]
    av = (s8.get("avail") or {}).get(bbl) or {}
    if isinstance(av, str):
        try:
            av = json.loads(av)
        except ValueError:
            av = {}
    if cur["s8n"] and not prev.get("s8n"):
        p = f" — {money(cur['s8p'])}/mo" if cur.get("s8p") else ""
        out.append({"kind": "s8", "price": cur.get("s8p"),
                    "text": f"An apartment here is listed for voucher holders on AffordableHousing.com{p}.",
                    "url": av.get("url")})
    elif cur.get("s8p") and prev.get("s8p") and cur["s8p"] < prev["s8p"]:
        out.append({"kind": "price", "price": cur["s8p"], "was": prev["s8p"],
                    "text": f"Voucher listing rent dropped: {money(prev['s8p'])} → {money(cur['s8p'])}/mo.",
                    "url": av.get("url")})
    # Compare like with like: the live count (HPD's own Open flag) when both
    # runs have it, else the weekly count; a run that switches source says
    # nothing, since the two counts differ by definition.
    if isinstance(prev.get("vl"), int) and isinstance(cur.get("vl"), int):
        pv, cv = prev["vl"], cur["vl"]
    elif "vl" not in prev and "vl" not in cur:
        pv, cv = prev.get("vo"), cur.get("vo")
    else:
        pv = cv = None
    if isinstance(pv, int) and isinstance(cv, int):
        if cv > pv:
            out.append({"kind": "violations", "price": None, "n": cv - pv, "open": cv,
                        "text": f"{cv - pv} new open HPD violation{'' if cv - pv == 1 else 's'} "
                                f"({cv} open now). Worth asking the landlord about before you sign.",
                        "url": None})
        elif pv > 0 and cv == 0:
            out.append({"kind": "cleared", "price": None, "n": pv,
                        "text": f"All {pv} open HPD violation{'' if pv == 1 else 's'} cleared.",
                        "url": None})
    # New pest violations: ids not seen last run. A building seen before
    # without pest data (the first run with it) only seeds.
    if isinstance(prev.get("pest_ids"), list) and isinstance(cur.get("pests"), list):
        seen = set(prev["pest_ids"])
        new = [p for p in cur["pests"] if p[0] and p[0] not in seen]
        if new:
            words = []
            for p in new:
                words += [w for w in p[2] if w not in words]
            apts = sorted({p[3] for p in new if p[3]})
            where = f" in apt {apts[0]}" if len(apts) == 1 else (f" in {len(apts)} apartments" if apts else "")
            n = len(new)
            out.append({"kind": "pests", "price": None, "n": n, "words": words,
                        "text": f"HPD cited {'a new pest violation' if n == 1 else f'{n} new pest violations'} "
                                f"({', '.join(words)}){where}, {human_date(new[0][1])}. "
                                "An inspector found them inside an apartment.",
                        "url": None})
    pr, cr = prev.get("rat"), cur.get("rat")
    if "rat" in prev and isinstance(cr, list) and cr[0] and (not pr or cr[0] > pr[0]) and rat_failed(cr[2]):
        follow = "compliance" in (cr[1] or "").lower()
        if re.search(r"rat activity", cr[2] or "", re.I):
            said = (f"The Health Department still found signs of rats on its follow-up, {human_date(cr[0])}."
                    if follow else f"The Health Department found signs of rats here on {human_date(cr[0])}.")
        else:
            said = f"The building failed a Health Department rat {'follow-up' if follow else 'inspection'} on {human_date(cr[0])}."
        out.append({"kind": "rats", "price": None, "result": cr[2], "text": said, "url": None})
    if prev.get("s") is not None and (prev.get("s") != cur.get("s") or
                                      (prev.get("u") and cur.get("u") and prev["u"] != cur["u"])):
        bits = []
        if prev.get("s") != cur.get("s"):
            bits.append("registration codes changed to " + (cur["s"].replace("|", ", ") or "none"))
        if prev.get("u") and cur.get("u") and prev["u"] != cur["u"]:
            bits.append(f"registered units {prev['u']} → {cur['u']}")
        out.append({"kind": "status", "price": None,
                    "units": (prev.get("u"), cur.get("u")) if prev.get("u") and cur.get("u") else None,
                    "text": "DHCR registration changed: " + "; ".join(bits) + ".", "url": None})
    return out


def lottery_hits(watched, feeds):
    """bbl -> [lottery item] for lotteries sitting on a watched lot: same house
    number where both sides state one, and within LOT_MATCH_M of the lot."""
    hits = {}
    points = []
    for it in (feeds.get("hc") or []):
        raw = it.get("_raw") or {}
        points.append((it, raw.get("lat"), raw.get("lng"), raw.get("address")))
    for it in (feeds.get("hcr") or []):
        for b in (it.get("_raw") or {}).get("buildings") or []:
            points.append((it, b.get("lat"), b.get("lng"), b.get("street")))
    if not points:
        return hits
    for bbl, rec in watched.items():
        if not rec.get("lat") or not rec.get("lng"):
            continue
        num, _ = addr_parts(rec.get("a"))
        for it, lat, lng, addr in points:
            if not lat or not lng:
                continue
            if dist_m(rec["lat"], rec["lng"], lat, lng) > LOT_MATCH_M:
                continue
            anum, _ = addr_parts(addr)
            if num and anum and num != anum:
                continue
            hits.setdefault(bbl, []).append(it)
    return hits


def rerental_hits(watched, feeds):
    """bbl -> [re-rental item] by house number + street word (+ borough when
    the board stated one)."""
    index = {}
    for bbl, rec in watched.items():
        num, street = addr_parts(rec.get("a"))
        if num and street:
            index.setdefault((num, street), []).append(bbl)
    hits = {}
    for it in (feeds.get("rr") or []):
        raw = it.get("_raw") or {}
        for text in (raw.get("label"), raw.get("key")):
            num, street = addr_parts(text)
            if not (num and street):
                continue
            for bbl in index.get((num, street), []):
                if it.get("boro") and watched[bbl].get("b") != it["boro"]:
                    continue
                hits.setdefault(bbl, []).append(it)
            break
    return hits


# ---- the Lock Screen card for a re-rental at a saved building ----
#
# The iPhone app's Live Activity (ios/Shared/CribLive.swift), started by push
# for the same event this job emails about. The owner's rule (2026-12-26:
# "Only show show homes they saved or on thier own home") holds by
# construction: the only thing sent is a re-rental at a building in that
# account's own saved list, to that account's own phones.
LIVE_TEXT = {
    "en": ("A re-rental opened at a building you saved", "first come, first served"),
    "es": ("Se abrió un re-alquiler en un edificio que guardaste", "por orden de llegada"),
    "ko": ("저장한 건물에 재임대가 나왔습니다", "선착순"),
    "zh-Hans": ("你保存的楼有再出租房源", "先到先得"),
    "zh-Hant": ("你保存的樓有再出租房源", "先到先得"),
}
BORO_FULL = {"M": "Manhattan", "Bk": "Brooklyn", "Q": "Queens", "Bx": "Bronx", "SI": "Staten Island"}


def live_card(bbl, rec, item, lang, now_ts):
    """(attributes, alert title, alert body) for apns.send_live_start."""
    import urllib.parse
    title, served = LIVE_TEXT.get(lang) or LIVE_TEXT["en"]
    addr = titlecase_addr(rec.get("a"))
    place = rec.get("nb") or BORO_FULL.get(rec.get("b") or "", "")
    url = item.get("url") or ""
    link = ("findacrib://rerental?href=" + urllib.parse.quote(url, safe="")) if url.startswith("https://") else f"findacrib://building/{bbl}"
    attributes = {"kind": "rerental", "style": 0, "key": str(bbl), "title": addr,
                  "subtitle": f"{place} · {served}" if place else served, "link": link,
                  "startEpoch": float(now_ts), "endEpoch": float(now_ts + apns.LIVE_LIFE),
                  "lines": [], "temps": []}
    if lang in LIVE_TEXT and lang != "en":
        attributes["lang"] = lang
    return attributes, title, addr


def start_live_cards(uid, pending, buildings, tokens, now_ts, key, dry_run=False):
    """A card on each of this account's phones for each re-rental in what was
    just sent. Never raises: a push that fails must not cost anyone an email.
    Returns how many started."""
    started = 0
    for p in pending:
        if p.get("kind") != "rerental" or p.get("bbl") not in buildings:
            continue
        for t in tokens.get(uid, []):
            try:
                attributes, title, body = live_card(p["bbl"], buildings[p["bbl"]], p, t.get("lang") or "en", now_ts)
                if dry_run:
                    print(f"     live card (dry run): {attributes['title']}")
                    continue
                r = apns.send_live_start(t["token"], t.get("env") or "production", attributes, title, body)
                if r["ok"]:
                    started += 1
                    if r.get("refile"):
                        la.rpc("live_start_token_refile", {"p_token": t["token"], "p_env": r["refile"]}, key)
                elif r.get("remove"):
                    la.rpc("live_start_token_remove", {"p_token": t["token"]}, key)
                else:
                    print(f"     live card not started: {r.get('status')} {r.get('reason')}")
            except Exception as e:
                print(f"     live card failed: {type(e).__name__}")
    return started


def gather_feeds():
    """lottery_alerts.gather() plus the raw records the matchers need."""
    feeds = la.gather()
    hc = la.load_json("housing_connect.json") or {}
    raw_hc = {f"hc:{l['id']}": l for l in hc.get("lotteries") or [] if l.get("id")}
    hcr = la.load_json("hcr.json") or {}
    raw_hcr = {f"hcr:{l['id']}": l for l in hcr.get("listings") or [] if l.get("id")}
    rr = la.load_json("rerental_new.json") or {}
    raw_rr = {f"rr:{e.get('agent')}|{e.get('key')}": e for e in rr.get("items") or []}
    for src, raw in (("hc", raw_hc), ("hcr", raw_hcr), ("rr", raw_rr)):
        for it in (feeds.get(src) or []):
            it["_raw"] = raw.get(it["id"], {})
    return feeds


# ------------------------------------------------------------------ email

def card_for(rec, change, home=False):
    where = ", ".join(x for x in (rec.get("nb"), BORO_NAME.get(rec.get("b"))) if x)
    link = ("View the listing", change["url"]) if change.get("url") else (
        ("Open my apartment", f"{SITE}/#home") if home else ("View building", building_url(rec)))
    meta = f"{where} · rent-stabilized building" if where else "rent-stabilized building"
    if home:
        meta = "🏠 your apartment · " + meta
    return {"type": "card", "heading": titlecase_addr(rec.get("a")),
            "meta": meta, "body": change["text"], "link": link}


def subject_for(items, buildings, home_bbl=None):
    kinds = {i["kind"] for i in items}
    bbls = {i["bbl"] for i in items}
    first = buildings.get(next(iter(bbls)), {})
    addr = titlecase_addr(first.get("a"))
    if len(bbls) == 1 and home_bbl and home_bbl in bbls:
        k = items[0]["kind"]
        return {"s8": "Your building has a listing for voucher holders",
                "price": "Rent dropped in your building",
                "lottery": "A housing lottery opened in your building",
                "rerental": "A re-rental opened in your building",
                "violations": "New HPD violations in your building",
                "cleared": "Violations cleared in your building",
                "pests": "New pest violation in your building",
                "rats": "Your building failed a rat inspection",
                "status": "Your building's DHCR registration changed"}.get(k, "Your building changed")
    if len(bbls) == 1:
        k = items[0]["kind"]
        return {"s8": f"{addr} has a listing for voucher holders",
                "price": f"Rent dropped at {addr}",
                "lottery": f"A housing lottery opened at {addr}",
                "rerental": f"A re-rental opened at {addr}",
                "violations": f"New HPD violations at {addr}",
                "cleared": f"Violations cleared at {addr}",
                "pests": f"New pest violation at {addr}",
                "rats": f"{addr} failed a rat inspection",
                "status": f"DHCR registration changed at {addr}"}.get(k, f"{addr} changed")
    if kinds <= {"s8", "price"}:
        return f"{len(bbls)} buildings you saved have voucher listings"
    return f"{len(bbls)} buildings you saved changed"


# The label top right, the headline and the button, per kind of change
# (owner, 2026-11-05, the alert-card design).
CARD = {"s8": (("Vouchers", "voucher"), "A building you saved has a listing for voucher holders."),
        "price": (("Saved building", "good"), "Rent dropped at a building you saved."),
        "lottery": (("Housing lottery", "lottery"), "A housing lottery opened at a building you saved."),
        "rerental": (("Re-rental", "info"), "A re-rental opened at a building you saved."),
        "violations": (("Heads up", "bad"), "New HPD violations at a building you saved."),
        "cleared": (("Good news", "good"), "Violations cleared at a building you saved."),
        "pests": (("Heads up", "bad"), "A new pest violation at a building you follow."),
        "rats": (("Heads up", "bad"), "A building you follow failed a rat inspection."),
        "status": (("Saved building", "info"), "The DHCR registration changed at a building you saved.")}
HOME_CARD = {"s8": "Your building has a listing for voucher holders.",
             "price": "Rent dropped in your building.",
             "lottery": "A housing lottery opened in your building.",
             "rerental": "A re-rental opened in your building.",
             "violations": "New HPD violations in your building.",
             "cleared": "Violations cleared in your building.",
             "pests": "A new pest violation in your building.",
             "rats": "Your building failed a rat inspection.",
             "status": "Your building's DHCR registration changed."}


def change_blocks(rec, c, home=False):
    """One building with one change: the building row, the change's number
    large and its facts as pills. Only numbers the change carries are shown."""
    where = ", ".join(x for x in (rec.get("nb"), BORO_NAME.get(rec.get("b"))) if x)
    meta = ("Your apartment · " if home else "") + (where or "Rent-stabilized building")
    k = c["kind"]
    blocks = [{"type": "building", "heading": titlecase_addr(rec.get("a")), "meta": meta,
               "tone": CARD.get(k, (("", "mute"),))[0][1]}]
    pills = []
    if k == "price" and c.get("price") and c.get("was"):
        drop = c["was"] - c["price"]
        blocks.append({"type": "big", "value": money(c["price"]), "was": money(c["was"])})
        pills = [(f"↓ {money(drop)} / mo · {round(100 * drop / c['was'])}%", "good"), ("Voucher listing", "voucher")]
    elif k == "s8":
        if c.get("price"):
            blocks.append({"type": "big", "value": money(c["price"]), "sub": "/ mo"})
        pills = [("Voucher holders welcome", "voucher"), ("On AffordableHousing.com", None)]
    elif k == "violations" and c.get("n"):
        blocks.append({"type": "big", "value": str(c["n"]), "tone": "bad",
                       "sub": f"new open violation{'' if c['n'] == 1 else 's'}"})
        pills = [(f"{c['open']} open now", "bad")]
    elif k == "cleared" and c.get("n"):
        blocks.append({"type": "big", "value": str(c["n"]), "tone": "good",
                       "sub": f"violation{'' if c['n'] == 1 else 's'} cleared"})
        pills = [("0 open now", "good")]
    elif k == "pests" and c.get("n"):
        blocks.append({"type": "big", "value": str(c["n"]), "tone": "bad",
                       "sub": f"new pest violation{'' if c['n'] == 1 else 's'}"})
        pills = [(w.capitalize(), "bad") for w in (c.get("words") or [])[:3]]
    elif k == "rats":
        pills = [("Health Department", None), ((c.get("result") or "Failed")[:40], "bad")]
    elif k == "status" and c.get("units"):
        was, now = c["units"]
        blocks.append({"type": "big", "value": str(now), "was": str(was), "sub": "registered units"})
    elif k in ("lottery", "rerental") and c.get("price"):
        blocks.append({"type": "big", "value": money(c["price"]),
                       "sub": "/ mo rent from" if k == "lottery" else "/ mo"})
    if k == "lottery":
        try:
            pills.append(("Closes " + datetime.date.fromisoformat(c["closes"]).strftime("%b %-d"), "bad"))
        except (KeyError, TypeError, ValueError):
            pass
        pills.append(("Apply before the deadline", "lottery"))
    elif k == "rerental":
        pills += [("No lottery needed", "info"), ("First come, first served", "warn")]
    if pills:
        blocks.append({"type": "pills", "items": pills})
    # The sentence stays where it adds something the number does not ("worth
    # asking the landlord", who listed it); where the big number already says
    # all of it (a rent drop, a voucher price, a count cleared), it would only
    # repeat it.
    if not (len(blocks) > 1 and k in ("price", "s8", "cleared", "status")):
        blocks.append({"type": "paragraph", "text": c["text"]})
    return blocks


def render_changes(user, items, buildings, emailkit):
    """items: [{bbl, kind, text, url, price}] pending for this user."""
    blocks = []
    by_bbl = {}
    for it in items:
        by_bbl.setdefault(it["bbl"], []).append(it)
    home = user.get("home_bbl")
    # Your own building leads.
    ordered = [(b, g) for b, g in sorted(by_bbl.items(), key=lambda kv: 0 if kv[0] == home else 1)
               if buildings.get(b)]
    one = ordered[0] if len(ordered) == 1 and len(ordered[0][1]) == 1 else None
    if one:
        bbl, (c,) = one
        rec = buildings[bbl]
        tag, title = CARD.get(c["kind"], (("Saved building", "info"), "A building you saved changed."))
        if bbl == home:
            title = HOME_CARD.get(c["kind"], "Your building changed.")
        blocks = change_blocks(rec, c, home=(bbl == home))
        cta = (("See the listing", c["url"]) if c.get("url") else
               ("Open my apartment", f"{SITE}/#home") if bbl == home else
               ("See the building", building_url(rec)))
    else:
        for bbl, group in ordered[:MAX_CARDS]:
            rec = buildings[bbl]
            merged = {"text": " ".join(g["text"] for g in group),
                      "url": next((g["url"] for g in group if g.get("url")), None)}
            blocks.append(card_for(rec, merged, home=(bbl == home)))
        if len(by_bbl) > MAX_CARDS:
            blocks.append({"type": "note", "text": f"…and {len(by_bbl) - MAX_CARDS} more — "
                                                   f"everything you saved is on the map."})
        bad = {g["kind"] for _, grp in ordered for g in grp} <= {"violations"}
        tag = ("Heads up", "bad") if bad else ("Saved buildings", "info")
        title = f"{len(ordered)} buildings you saved changed." if len(ordered) > 1 else "A building you saved changed."
        cta = ("Open your saved buildings", f"{SITE}/?src=saved#list")
    subject = subject_for(items, buildings, home)
    unsub = emailkit.account_unsub_url(user["token"])
    html, text = emailkit.render_alert(
        title=title, eyebrow="A building you saved", tag=tag,
        blocks=blocks, cta=cta,
        link=("Open your saved buildings", f"{SITE}/?src=saved#list") if one else None,
        footer_note="You get these because you saved buildings on Find A Crib. "
                    "Never more than five emails a day.",
        unsub_url=unsub)
    return subject, html, text, unsub


def boros_for(user, buildings):
    """Adaptive: boroughs of what they saved, then of what they browsed."""
    out = []
    for bbl in user.get("bbls") or []:
        b = (buildings.get(bbl) or {}).get("b")
        if b and b not in out:
            out.append(b)
    for b in user.get("viewed_boros") or []:
        if b not in out:
            out.append(b)
    return out[:3]


def status_blocks(user, buildings, s8):
    """'Your saved buildings' summary for the digest and the day-3 status."""
    bbls = [b for b in (user.get("bbls") or []) if b in buildings]
    if not bbls:
        return []
    avail = s8.get("avail") or {}
    voucher, viol_total = [], 0
    for bbl in bbls:
        rec = buildings[bbl]
        if bbl in avail:
            voucher.append(rec)
        viol_total += ((rec.get("h") or {}).get("violations") or {}).get("open") or 0
    items = []
    for rec in voucher[:3]:
        items.append({"text": titlecase_addr(rec.get("a")), "sub": "listed for voucher holders now",
                      "url": building_url(rec)})
    blocks = [{"type": "stats", "items": [
        (f"{len(bbls)}", "saved"),
        (f"{len(voucher)}", "voucher listings now"),
        (f"{viol_total:,}", "open HPD violations")]}]
    if items:
        blocks.append({"type": "callout", "tone": "good", "heading": "Available right now",
                       "items": items})
    else:
        blocks.append({"type": "note",
                       "text": "Nothing you saved is listed for voucher holders at the moment. "
                               "The morning anything you saved changes, you'll hear about it."})
    return blocks


def borough_sections(user, buildings, feeds, seen, now):
    """(heading, tone, items) for the boroughs this person saves/browses in."""
    boros = boros_for(user, buildings)
    if not boros:
        return [], []
    sub = {"boroughs": boros, "kinds": ["lottery", "rerental", "voucher"]}
    everything = [i for src in ("hc", "hcr", "rr", "s8") for i in (feeds.get(src) or [])]
    week_ago = (now - datetime.timedelta(days=7)).isoformat()
    horizon = (now + datetime.timedelta(days=7)).date().isoformat()
    today = now.date().isoformat()
    new_week = la.sort_for_reading([i for i in everything if la.wants(sub, i)
                                    and (seen.get(i["id"]) or "") >= week_ago])
    ids = {i["id"] for i in new_week}
    closing = la.sort_for_reading([i for i in everything if la.wants(sub, i)
                                   and i["kind"] == "lottery" and i.get("closes")
                                   and today <= i["closes"] <= horizon and i["id"] not in ids])
    where = la.boro_phrase(boros)
    return boros, [(f"Opened this week in {where}", "good", new_week),
                   (f"Closing in the next seven days in {where}", "warn", closing)]


def render_digest(user, pending, buildings, s8, feeds, seen, emailkit, now,
                  *, eyebrow="Tuesday round-up", day3=False):
    blocks = []
    if pending:
        blocks.append({"type": "section", "label": "Changes on buildings you saved"})
        by_bbl = {}
        for it in pending:
            by_bbl.setdefault(it["bbl"], []).append(it)
        home = user.get("home_bbl")
        for bbl, group in sorted(by_bbl.items(), key=lambda kv: 0 if kv[0] == home else 1)[:MAX_CARDS]:
            rec = buildings.get(bbl)
            if rec:
                merged = {"text": " ".join(g["text"] for g in group),
                          "url": next((g["url"] for g in group if g.get("url")), None)}
                blocks.append(card_for(rec, merged, home=(bbl == home)))
    st_blocks = status_blocks(user, buildings, s8)
    if st_blocks:
        blocks.append({"type": "section", "label": "Your saved buildings"})
        blocks.extend(st_blocks)
    boros, sections = borough_sections(user, buildings, feeds, seen, now)
    shown = 0
    n_new = n_close = 0
    for heading, tone, items in sections:
        if not items:
            continue
        part = items[:max(0, 10 - shown)]
        shown += len(part)
        if not part:
            continue
        if tone == "good":
            n_new = len(items)
        else:
            n_close = len(items)
        blocks.append({"type": "callout", "tone": tone, "heading": heading,
                       "items": [{"text": i["text"], "sub": i["sub"], "url": i["url"]} for i in part]})
        if len(items) > len(part):
            blocks.append({"type": "note", "text": f"…and {len(items) - len(part)} more on the map."})
    if not pending and not st_blocks and not (n_new or n_close):
        return None
    where = la.boro_phrase(boros) if boros else "NYC"
    if day3:
        subject = "Your saved buildings, a few days in"
        intro = ("You saved a few buildings this week. Here is where they stand, and what "
                 f"is open around them in {where}.")
    else:
        bits = []
        if pending:
            bits.append(f"{len({p['bbl'] for p in pending})} saved building"
                        f"{'' if len({p['bbl'] for p in pending}) == 1 else 's'} changed")
        if n_new:
            bits.append(f"{n_new} new in {where}")
        if n_close:
            bits.append(f"{n_close} closing soon")
        subject = "This week: " + " · ".join(bits) if bits else f"This week on Find A Crib"
        intro = ("The week on the buildings you saved and in the boroughs you look at. "
                 "Alerts the morning something changes continue as usual.")
    tok = user["token"]
    unsub = emailkit.account_unsub_url(tok, "digest")
    blocks.append({"type": "note",
                   "text": "Stop just this round-up (alerts on your saved buildings keep working): "
                           f"{unsub}"})
    html, text = emailkit.render_alert(
        title=subject, eyebrow=eyebrow, intro=intro, blocks=blocks,
        tag=("Weekly" if not day3 else "Saved buildings", "info"),
        cta=("Open the map", f"{SITE}/?src=digest"),
        footer_note="You get this because you have a Find A Crib account and saved buildings. "
                    "Never more than five emails a day.",
        unsub_url=unsub, unsub_label="Stop the round-up")
    return subject, html, text, unsub


# ------------------------------------------------------------------ main

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--weekly", action="store_true", help="send the digest today")
    ap.add_argument("--no-weekly", action="store_true", help="never the digest, even on Tuesday")
    ap.add_argument("--test-email", default="")
    ap.add_argument("--force-bbl", default="")
    args = ap.parse_args()
    from growth import emailkit, mailcap

    now = datetime.datetime.now(datetime.timezone.utc)
    ny_now = now.astimezone(ZoneInfo("America/New_York"))
    digest_day = args.weekly or (ny_now.weekday() == DIGEST_WEEKDAY and not args.no_weekly)

    buildings = load_buildings()
    s8 = la.load_json("s8.json") or {}
    feeds = gather_feeds()
    lot_state = la.load_state() or {"seen": {}}
    seen = lot_state.get("seen") or {}
    if not buildings:
        sys.exit("buildings.min.json missing — nothing to diff")

    # ---- test: one sample, no state ----
    if args.test_email:
        bbl = args.force_bbl or next((b for b in (s8.get("avail") or {}) if b in buildings), None)
        rec = buildings.get(bbl)
        if not rec:
            sys.exit(f"bbl {bbl} not in buildings")
        user = {"email": args.test_email, "token": "00000000-0000-0000-0000-000000000000",
                "bbls": [bbl], "viewed_boros": []}
        items = [{"bbl": bbl, "kind": "violations", "price": None, "url": None,
                  "text": "2 new open HPD violations (5 open now). Worth asking the landlord "
                          "about before you sign."}]
        if digest_day:
            built = render_digest(user, items, buildings, s8, feeds, seen, emailkit, now)
        else:
            built = render_changes(user, items, buildings, emailkit)
        subject, html, text, unsub = built
        emailkit.send(args.test_email, "[TEST] " + subject, html, text, unsub_url=unsub)
        print(f"sent sample to {la.mask_email(args.test_email)}: {subject}")
        return

    key = os.environ.get("SUPABASE_SERVICE_KEY") or os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not key:
        sys.exit("SUPABASE_SERVICE_KEY not set (growth.env)")
    try:
        la.rpc("lifecycle_ensure_prefs", {}, key)
        users = la.rpc("saved_watchers", {}, key) or []
    except Exception as e:
        sys.exit(f"could not load watchers: {e}")
    for u in users:
        u["bbls"] = [b for b in (u.get("bbls") or []) if b in buildings]
    watchers = {}
    for u in users:
        if u.get("alerts_off"):
            continue
        for b in u["bbls"]:
            watchers.setdefault(b, []).append(u)
    watched = {b: buildings[b] for b in watchers}
    print(f"{len(users)} accounts, {len(watched)} watched buildings")

    st = load_state()
    first = st is None
    if first:
        st = {"snap": {}, "lot_seen": {}, "rr_seen": {}, "pending": {}}
    for k in ("snap", "lot_seen", "rr_seen", "pending"):
        st.setdefault(k, {})
    purge_listing_items(st)

    # ---- diff every watched building ----
    live = live_records(list(watched)) if watched else {}
    print(f"live records for {len(live)} of {len(watched)} watched buildings")
    changes = {}          # bbl -> [change]
    for bbl, rec in watched.items():
        cur = snapshot_of(rec, s8)
        if bbl in live:
            cur["vl"] = live[bbl]["vl"]
            cur["pests"] = live[bbl]["pests"]
            cur["pest_ids"] = sorted({p[0] for p in live[bbl]["pests"] if p[0]} | set((st["snap"].get(bbl) or {}).get("pest_ids") or []))[-200:]
            cur["rat"] = live[bbl]["rat"]
        prev = st["snap"].get(bbl)
        for c in diff_building(rec, prev, cur, s8):
            changes.setdefault(bbl, []).append(c)
        cur.pop("pests", None)   # the ids are enough to remember
        if bbl not in live:
            # No live read today: keep yesterday's so tomorrow compares to it.
            for k in ("vl", "pest_ids", "rat"):
                if k in (prev or {}):
                    cur[k] = prev[k]
        st["snap"][bbl] = cur
    for bbl, its in lottery_hits(watched, feeds).items():
        seen_ids = set(st["lot_seen"].get(bbl) or [])
        fresh = [i for i in its if i["id"] not in seen_ids]
        st["lot_seen"][bbl] = sorted(seen_ids | {i["id"] for i in its})[-20:]
        if fresh and bbl in st["snap"] and not first:
            i = fresh[0]
            changes.setdefault(bbl, []).append(
                {"kind": "lottery", "price": i.get("rent_low"), "url": i.get("url"), "closes": i.get("closes"),
                 "text": f"A housing lottery opened here: {i['text']}"
                         + (f" ({i['sub']})" if i.get("sub") else "") + ". Apply before the deadline."})
    for bbl, its in rerental_hits(watched, feeds).items():
        seen_ids = set(st["rr_seen"].get(bbl) or [])
        fresh = [i for i in its if i["id"] not in seen_ids]
        st["rr_seen"][bbl] = sorted(seen_ids | {i["id"] for i in its})[-20:]
        if fresh and not first:
            i = fresh[0]
            changes.setdefault(bbl, []).append(
                {"kind": "rerental", "price": i.get("rent_low"), "url": i.get("url"),
                 "text": f"A re-rental is listed here by {i['_raw'].get('agent') or 'the marketing agent'}"
                         + (f" ({i['sub']})" if i.get("sub") else "") + ". Usually first-come, first-served."})
    # Forget buildings nobody watches any more, so a re-save later re-seeds.
    for bbl in [b for b in st["snap"] if b not in watched]:
        st["snap"].pop(bbl, None); st["lot_seen"].pop(bbl, None); st["rr_seen"].pop(bbl, None)

    if first:
        print(f"no state — seeded {len(st['snap'])} buildings, nothing sent")
        if not args.dry_run:
            save_state(st)
        return
    n_changes = sum(len(v) for v in changes.values())
    print(f"{n_changes} change(s) on {len(changes)} building(s)")
    for bbl, cs in changes.items():
        for c in cs:
            print(f"  {c['kind']:10s} {titlecase_addr(buildings[bbl].get('a'))[:40]:40s} {c['text'][:60]}")

    # ---- cooldown, then queue per user ----
    uids = sorted({str(u["user_id"]) for b in changes for u in watchers.get(b, [])})
    cooled = set()
    if uids:
        try:
            for r in la.rpc("saved_alert_state", {"p_user_ids": uids, "p_days": max(COOLDOWN.values())}, key) or []:
                cooled.add((str(r["user_id"]), r["bbl"], r["source"], parse_ts(r["notified_at"])))
        except Exception as e:
            sys.exit(f"could not read cooldown state: {e}")   # state unsaved: retried next run

    def cool(uid, bbl, kind):
        for u, b, s, t in cooled:
            if u == uid and b == bbl and s == kind and t and (now - t).days < COOLDOWN[kind]:
                return True
        return False

    for bbl, cs in changes.items():
        for u in watchers.get(bbl, []):
            uid = str(u["user_id"])
            q = st["pending"].setdefault(uid, [])
            have = {(p["bbl"], p["kind"]) for p in q}
            for c in cs:
                if (bbl, c["kind"]) in have or cool(uid, bbl, c["kind"]):
                    continue
                q.append({"bbl": bbl, **c})
            st["pending"][uid] = q[-PENDING_MAX:]
    # pending for buildings no longer saved is stale
    by_uid = {str(u["user_id"]): u for u in users}
    for uid in list(st["pending"]):
        u = by_uid.get(uid)
        keep = [p for p in st["pending"][uid] if u and p["bbl"] in set(u["bbls"]) and not u.get("alerts_off")]
        if keep:
            st["pending"][uid] = keep
        else:
            st["pending"].pop(uid, None)

    # The phones (iOS 17.2+, Live Activities on) of the accounts about to
    # hear of a re-rental at a building they saved. One lookup; none is fine.
    live_tokens, live_started = {}, 0
    rr_uids = sorted(uid for uid, q in st["pending"].items() if any(p.get("kind") == "rerental" for p in q))
    if rr_uids:
        try:
            for r in la.rpc("live_start_tokens_for_users", {"p_user_ids": rr_uids}, key) or []:
                live_tokens.setdefault(str(r["user_id"]), []).append(r)
        except Exception as e:
            print(f"live activity tokens unreadable ({type(e).__name__}) — emails only today")

    # ---- send: one email per person, digest on digest day ----
    sent, marks = 0, []
    for u in users:
        uid = str(u["user_id"])
        pending = st["pending"].get(uid, [])
        created = parse_ts(u.get("created_at"))
        age = (now - created).days if created else 999
        steps = set(u.get("sent_steps") or [])
        day3 = (NUDGE_MIN_DAYS <= age <= NUDGE_MAX_DAYS and "status" not in steps
                and u["bbls"] and not u.get("lifecycle_off") and not pending)
        built, kind, step = None, None, None
        if digest_day and not u.get("digest_off") and (u["bbls"] or u.get("viewed_boros")):
            built = render_digest(u, pending, buildings, s8, feeds, seen, emailkit, now)
            kind = "weekly"
        elif pending:
            built = render_changes(u, pending, buildings, emailkit)
            kind = "saved"
        elif day3:
            built = render_digest(u, [], buildings, s8, feeds, seen, emailkit, now,
                                  eyebrow="A few days in", day3=True)
            kind, step = "nudge", "status"
        if not built:
            continue
        subject, html, text, unsub = built
        print(f"  {kind:6s} -> {la.mask_email(u['email'])}: {subject}")
        if args.dry_run:
            start_live_cards(uid, pending, buildings, live_tokens, now.timestamp(), key, dry_run=True)
            continue
        if sent >= MAX_SENDS_PER_RUN:
            print("  send budget exhausted — the rest wait for tomorrow")
            break
        try:
            if not mailcap.claim(u["email"], kind):
                print("     already emailed today — held")
                continue
        except Exception as e:
            print(f"     ledger unreachable ({type(e).__name__}) — held")
            continue
        try:
            emailkit.send(u["email"], subject, html, text, unsub_url=unsub)
        except Exception as e:
            print(f"     FAILED {type(e).__name__}: {str(e)[:80]}")
            mailcap.release(u["email"])
            continue
        sent += 1
        # The same news on the Lock Screen, for a re-rental (the cooldown
        # marks below cover it too: one card per building per 60 days).
        live_started += start_live_cards(uid, pending, buildings, live_tokens, now.timestamp(), key)
        for p in pending:
            marks.append({"user_id": uid, "bbl": p["bbl"], "source": p["kind"], "price": p.get("price")})
        st["pending"].pop(uid, None)
        if step:
            try:
                la.rpc("lifecycle_mark_sent", {"p_user_id": uid, "p_step": step}, key)
            except Exception as e:
                print(f"     step not recorded: {e}")

    if not args.dry_run:
        if marks:
            try:
                la.rpc("saved_alert_mark", {"p_rows": marks}, key)
            except Exception as e:
                print(f"cooldown write failed: {e}")
        save_state(st)
    print(f"done: {sent} email(s) sent, {live_started} live card(s) started, {sum(len(v) for v in st['pending'].values())} change(s) held")


if __name__ == "__main__":
    main()
