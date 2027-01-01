#!/usr/bin/env python3
"""Open NYC Housing Connect lotteries, for the tiles in the results grid.

This is the city's own pipeline: HPD runs the affordable-housing lottery and
publishes every open one through a public API. No key, no scraping, no browser
— unlike the re-rental boards in featured_rerentals.py, which are 14 small
agency websites held together with a DOM heuristic.

    POST https://a806-housingconnectapi.nyc.gov/HPDPublicAPI/api/Lottery/SearchLotteries

WHY THIS IS NOT THE SAME AS THE "FEATURED" TILES, and must not be merged with
them: a Housing Connect listing is a LOTTERY — you apply by a deadline and are
picked by log number. A re-rental is a vacated affordable unit that does NOT go
back into a lottery, usually first-come first-served. Telling someone to "apply
now" on a lottery that closes Tuesday, or implying a first-come unit is a
lottery, is a materially different instruction. The two feeds stay separate and
carry different badges.

Deadlines are short — the closest in the current set expires in 2 days — so
this runs daily and every tile prints its own countdown. A stale lottery tile
is worse than no tile: it sends someone to an application they cannot file.

    python3 pipeline/housing_connect.py                  # fetch, print what's open
    python3 pipeline/housing_connect.py --apply          # write housing_connect.json
    python3 pipeline/housing_connect.py --apply --deploy # ...and scp it to the droplet
"""
import ami_limits
import argparse
import laundry
import json
import os
import subprocess
import sys
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
if os.path.basename(HERE) == "pipeline":  # in the repo, data and growth/ live one level up; flat copies keep them beside the script
    HERE = os.path.dirname(HERE)
OUT = os.path.join(HERE, "housing_connect.json")
DROPLET = "root@142.93.183.172:/var/www/rent-map/"
API = ("https://a806-housingconnectapi.nyc.gov/HPDPublicAPI/api/Lottery/SearchLotteries")
DETAILS = "https://housingconnect.nyc.gov/PublicWeb/details/"

# The empty arrays are load-bearing. Omit UnitTypes / NearbyPlaces /
# NearbySubways / Amenities and the endpoint answers 500, not 400 — it took a
# packet capture of the real site to find that, so do not "tidy" them away.
SEARCH_BODY = {
    "UnitTypes": [], "NearbyPlaces": [], "NearbySubways": [], "Amenities": [],
    "Applied": None, "HPDUserId": None, "Boroughs": [], "Neighborhoods": [],
    "HouseholdSize": None, "Income": "", "HouseholdType": 1, "OwnerTypes": [],
    "PreferanceTypes": [], "LotteryTypes": [], "Min": None, "Max": None,
    "RentalSubsidy": None,
}
UA = ("Mozilla/5.0 (compatible; FindACribBot/1.0; +https://findacrib.com/) "
      "Chrome/126.0 Safari/537.36")


def fetch():
    req = urllib.request.Request(
        API, data=json.dumps(SEARCH_BODY).encode(),
        headers={"Content-Type": "application/json", "User-Agent": UA,
                 "Origin": "https://housingconnect.nyc.gov",
                 "Referer": "https://housingconnect.nyc.gov/"})
    with urllib.request.urlopen(req, timeout=45) as r:
        return json.loads(r.read())


def money(v):
    try:
        return int(round(float(v)))
    except (TypeError, ValueError):
        return None


def parse_rents(raw):
    """"1328,1660" -> (1328, 1660). One value means one rent, not a range."""
    vals = sorted(v for v in (money(x) for x in str(raw or "").split(",")) if v)
    if not vals:
        return None, None
    return vals[0], vals[-1]


def beds(rec):
    """Which unit sizes this lottery actually has. The API returns a count per
    size and 0/None for the ones it doesn't offer."""
    out = []
    for key, label in (("studios", "Studio"), ("oneBR", "1-bed"), ("twoBR", "2-bed"),
                       ("threeBR", "3-bed"), ("fourBR", "4-bed"), ("fiveBR", "5-bed"),
                       ("sixBR", "6-bed")):
        if rec.get(key):
            out.append(label)
    return out


_XY_CACHE = None


def coords_for(address, borough):
    """(lat, lng) for an exact address hit, via rerental_address's cached
    GeoSearch lookup; None when it can't be placed."""
    global _XY_CACHE
    import rerental_address as ra
    if _XY_CACHE is None:
        _XY_CACHE = ra._cache()
    street = ra.split(address)[1] or address
    xy = ra.lookup_coords(street, borough or None, _XY_CACHE)
    try:
        json.dump(_XY_CACHE, open(ra.ZIP_CACHE, "w"))
    except Exception:
        pass
    return xy


def hc_photo(url):
    """The lottery photo URL, only if it is an https URL on the city's API
    host: the value lands in an <img src> on the site and in the app."""
    u = (url or "").strip()
    return u if u.startswith("https://a806-housingconnectapi.nyc.gov/") and len(u) < 300 else None


ADVERT = "https://a806-housingconnectapi.nyc.gov/HPDPublicAPI/api/Lottery/GetLotteryAdvertisement?lotteryId="
MAX_PHOTOS = 12


def photo_set(advert, lead=None):
    """Every photo the lottery's advertisement lists, in the city's order,
    lead first. `advert` is GetLotteryAdvertisement's JSON: photos come as
    {"item1": url, "item2": caption, "item3": order}. Foreign URLs are
    dropped (they land in an <img src>), repeats too."""
    rows = [p for p in (advert or {}).get("photos") or [] if isinstance(p, dict)]
    rows.sort(key=lambda p: p.get("item3") if isinstance(p.get("item3"), int) else 999)
    out = [lead] if lead else []
    for p in rows:
        u = hc_photo(p.get("item1"))
        if u and u not in out:
            out.append(u)
    return out[:MAX_PHOTOS]


def laundry_of(advert):
    """What the lottery's advertisement says about a washer and dryer:
    `amenities` is the city's own list, [{"name": "Shared laundry room"}, ...]
    (17 of the 29 open lotteries named one on 2026-12-31). None when it names
    neither, or when the call failed."""
    rows = (advert or {}).get("amenities") if isinstance(advert, dict) else None
    if not isinstance(rows, list):
        return None
    return laundry.from_amenities([r.get("name") for r in rows if isinstance(r, dict)])


def fetch_photos(lottery_id):
    """The lottery's photo set from the advertisement the city's own details
    page shows (owner, 2026-11-18: "doesn't housing connect have multiple
    photos for these?"; it does, 30 of 34 open lotteries had 2-13). The
    search feed carries only the first. [] when the call fails: the card
    keeps its one photo, never loses it."""
    try:
        req = urllib.request.Request(ADVERT + str(int(lottery_id)), headers={
            "User-Agent": UA, "Origin": "https://housingconnect.nyc.gov",
            "Referer": "https://housingconnect.nyc.gov/"})
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.loads(r.read())
    except Exception as e:
        print(f"housing_connect: photos for {lottery_id} failed: {type(e).__name__}")
        return None


PHOTO_CACHE = os.path.join(HERE, "housing_connect_photos.json")
PHOTO_TTL = 24 * 3600      # a lottery's photos rarely change once it opens
PHOTO_RETRY = 2 * 3600     # a failed read is tried again after this


def add_photos(out, fetcher=fetch_photos, pause=0.3, cache=None, now=None):
    """`images` (lead first) on each lottery with more than one photo, as
    featured.json does. The refresh runs every 10 minutes (lottery_alerts.sh),
    so each lottery's set is cached for a day (`cache`, {id: {at, images}}):
    about one call per open lottery per day, not 35 every 10 minutes."""
    import time
    now = time.time() if now is None else now
    cache = {} if cache is None else cache
    for o in out:
        if o.get("id") is None:
            continue
        key = str(o["id"])
        hit = cache.get(key) or {}
        # An entry written before 2026-12-31 has no "laundry" key: read once more.
        fresh = ("at" in hit and "laundry" in hit
                 and now - hit["at"] < (PHOTO_TTL if hit.get("images") is not None else PHOTO_RETRY))
        if not fresh:
            advert = fetcher(o["id"])
            hit = {"at": now, "images": photo_set(advert) if advert is not None else None,
                   "laundry": laundry_of(advert)}
            cache[key] = hit
            if pause:
                time.sleep(pause)
        # Washer and dryer, from the same advertisement (owner, 2026-12-31).
        # Left off when the city lists neither: the card then says "unknown".
        if laundry.clean(hit.get("laundry")):
            o["laundry"] = hit["laundry"]
        imgs = [u for u in ([o.get("image")] if o.get("image") else []) + (hit.get("images") or [])]
        imgs = list(dict.fromkeys(imgs))[:MAX_PHOTOS]
        if len(imgs) > 1:
            o["images"] = imgs
            o["image"] = o.get("image") or imgs[0]
    # Forget lotteries that have closed.
    open_ids = {str(o.get("id")) for o in out}
    for k in [k for k in cache if k not in open_ids]:
        del cache[k]
    return cache


# Phone-sized copies (owner, 2026-11-29: "these images take a while to
# load"). The city serves each photo as a ~3800x2700 PNG of about 0.5 MB;
# a lottery page loads up to 12. On the droplet each one is fetched once,
# shrunk to 1280 px on the long side as a JPEG (~100 KB) under
# <docroot>/photos/hc/, and the feed points there. Any photo that cannot be
# fetched or read keeps the city's URL, so a card never loses its picture.
SMALL_DIR = "photos/hc"
SMALL_MAX = 1280
SMALL_URL = "https://findacrib.com/" + SMALL_DIR + "/"
SMALL_MAX_BYTES = 20 * 1024 * 1024


def small_name(url):
    import hashlib
    return hashlib.sha1(url.encode()).hexdigest()[:20] + ".jpg"


def _download(url):
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Referer": "https://housingconnect.nyc.gov/"})
    with urllib.request.urlopen(req, timeout=30) as r:
        data = r.read(SMALL_MAX_BYTES + 1)
    if len(data) > SMALL_MAX_BYTES:
        raise ValueError("photo too large")
    return data


def shrink(url, docroot, fetch=_download):
    """The small copy's URL for one city photo, making it if needed; the
    city's URL itself when anything goes wrong or the URL isn't the city's."""
    if not hc_photo(url):
        return url
    name = small_name(url)
    path = os.path.join(docroot, SMALL_DIR, name)
    if not os.path.exists(path):
        try:
            import io
            from PIL import Image
            img = Image.open(io.BytesIO(fetch(url)))
            img.thumbnail((SMALL_MAX, SMALL_MAX))
            if img.mode != "RGB":
                img = img.convert("RGB")
            os.makedirs(os.path.dirname(path), exist_ok=True)
            tmp = path + ".tmp"
            img.save(tmp, "JPEG", quality=80, optimize=True, progressive=True)
            os.replace(tmp, path)
        except Exception as e:
            print(f"housing_connect: small copy of {url[-40:]} failed: {type(e).__name__}")
            return url
    return SMALL_URL + name


def shrink_photos(out, docroot, fetch=_download):
    """Point every lottery's `image` and `images` at the small copies, and
    delete copies no open lottery uses. Returns (made_or_kept, fell_back)."""
    used, ok, back = set(), 0, 0
    for o in out:
        for key in ("image", "images"):
            v = o.get(key)
            if not v:
                continue
            urls = v if isinstance(v, list) else [v]
            small = [shrink(u, docroot, fetch) for u in urls]
            for u, sm in zip(urls, small):
                if sm.startswith(SMALL_URL):
                    used.add(sm[len(SMALL_URL):]); ok += 1
                elif hc_photo(u):
                    back += 1
            o[key] = small if isinstance(v, list) else small[0]
    folder = os.path.join(docroot, SMALL_DIR)
    if os.path.isdir(folder):
        for f in os.listdir(folder):
            if f.endswith(".jpg") and f not in used:
                os.remove(os.path.join(folder, f))
    return ok, back


def load_photo_cache(path=None):
    try:
        with open(path or PHOTO_CACHE) as f:
            d = json.load(f)
        return d if isinstance(d, dict) else {}
    except (OSError, ValueError):
        return {}


def save_photo_cache(cache, path=None):
    path = path or PHOTO_CACHE
    try:
        with open(path + ".tmp", "w") as f:
            json.dump(cache, f)
        os.replace(path + ".tmp", path)
    except OSError as e:
        print(f"housing_connect: photo cache not saved: {type(e).__name__}")


def one(rec):
    lo, hi = parse_rents(rec.get("rents"))
    marks = rec.get("markers") or []
    m = marks[0] if marks else {}
    lat = lng = None
    try:
        lat, lng = float(m.get("lat")), float(m.get("lng"))
    except (TypeError, ValueError):
        pass
    # A lottery Housing Connect gives no pin for (6-05 129th St, 3743 White
    # Plains Rd on 2026-11-07) gets one from its address, so its card shows
    # the street instead of no photo at all.
    if lat is None and m.get("address"):
        xy = coords_for(m.get("address"), (rec.get("borough") or "").strip())
        if xy:
            lat, lng = xy
    return {
        "id": rec.get("lotteryId"),
        "name": (rec.get("lotteryName") or "").strip(),
        "borough": (rec.get("borough") or "").strip(),
        "neighborhood": (rec.get("neighborhood") or "").strip(),
        "address": (m.get("address") or "").strip().title() or None,
        "zip": (m.get("zip") or "").strip() or None,
        "lat": lat, "lng": lng,
        "rent_low": lo, "rent_high": hi,
        "income_min": money(rec.get("minIncome")),
        "income_max": money(rec.get("maxIncome")),
        "household_min": rec.get("minHouseholdSize"),
        "household_max": rec.get("maxHouseholdSize"),
        "beds": beds(rec),
        # Days left to apply. The tile prints this, because a lottery closing
        # on Tuesday and one closing in a month are not the same offer.
        "days_left": rec.get("endIn"),
        "closes": (rec.get("lotteryEndDate") or "")[:10] or None,
        "href": DETAILS + str(rec.get("lotteryId")),
        # The lottery's lead photo (usually the developer's rendering); the
        # rest of the set is added by add_photos as `images`.
        # Cards used the Look Around street view before, which for a building
        # under construction was a wall of scaffolding (owner, 2026-11-17).
        "image": hc_photo(rec.get("defaultPhotoStream")),
        "bands": bands(rec),
    }


def bands(rec):
    """One income range per household size (owner, 2026-11-29): Housing
    Connect gives one range for the whole lottery, and its top is the limit
    for the LARGEST household ($198,510 = 130% AMI for 3). Split with HPD's
    own table when that top matches exactly one published AMI column for the
    largest size (ami_limits.py); otherwise None and the app shows the range
    as Housing Connect states it."""
    lo, hi = rec.get("minHouseholdSize"), rec.get("maxHouseholdSize")
    row = {"income_min": money(rec.get("minIncome")), "income_max": money(rec.get("maxIncome")),
           "household_size_min": lo, "household_size_max": hi}
    rows = ami_limits.split_rows([row])
    if len(rows) < 2 or rows[0] is row:
        return None
    return [{"household": r["household_size_min"], "income_min": r["income_min"],
             "income_max": r["income_max"]} for r in rows]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true", help="write housing_connect.json")
    ap.add_argument("--deploy", action="store_true", help="scp the result to the droplet")
    ap.add_argument("--out", help="write into this docroot directly (droplet-side)")
    args = ap.parse_args()

    try:
        data = fetch()
    except Exception as e:
        print(f"housing_connect: fetch failed — {type(e).__name__}: {str(e)[:120]}")
        return 1

    rentals = data.get("rentals") or []
    # Sales are ownership lotteries (HDFC co-ops etc). This site is about
    # renting, and mixing "buy this apartment" into a rental grid is noise.
    out = [one(r) for r in rentals]
    # Only what someone can still apply to, soonest deadline first — the tile
    # is a call to action and the urgent one should lead.
    out = [o for o in out if (o["days_left"] or 0) > 0]
    out.sort(key=lambda o: (o["days_left"], -(o["rent_low"] or 0)))
    cache = add_photos(out, cache=load_photo_cache())
    if args.apply:
        save_photo_cache(cache)
    if args.apply and args.out:
        ok, back = shrink_photos(out, args.out)
        print(f"photos: {ok} small copies, {back} left at the city's size")

    payload = {"generated": __import__("datetime").date.today().isoformat(),
               "source": "NYC Housing Connect (HPD public API)",
               "count": len(out), "lotteries": out}

    print(f"{len(out)} open rental lotteries ({len(rentals)} returned, "
          f"{len(rentals) - len(out)} already closed)")
    for o in out[:8]:
        rent = (f"${o['rent_low']:,}" + (f"–${o['rent_high']:,}"
                if o["rent_high"] and o["rent_high"] != o["rent_low"] else "")
                if o["rent_low"] else "see listing")
        print(f"  {o['days_left']:>3}d  {o['borough'][:9]:9}  "
              f"{o['name'][:40]:40}  {rent}")

    if not args.apply:
        print("\n(dry run — pass --apply to write housing_connect.json)")
        return 0

    # An empty feed is written on purpose: it is how the grid learns that
    # nothing is open, rather than serving yesterday's expired lotteries.
    with open(OUT, "w") as f:
        json.dump(payload, f, indent=1, ensure_ascii=False)
    print(f"wrote {OUT}")
    if args.out:
        with open(os.path.join(args.out, "housing_connect.json"), "w") as f:
            json.dump(payload, f, indent=1, ensure_ascii=False)
        print(f"wrote {os.path.join(args.out, 'housing_connect.json')}")
    if args.deploy:
        subprocess.run(["scp", "-q", OUT, DROPLET + "housing_connect.json"], check=True)
        print("deployed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
