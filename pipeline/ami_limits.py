"""NYC income limits by household size, and splitting a "1–3 people" row.

A re-rental flyer often prints one income row for several household sizes:
"1–3 people, $115,691 – $198,510". The top of that range is the limit for
the LARGEST household (3 people at 130% AMI); one person at 130% AMI may
earn at most $154,440. Shown as printed, the row tells a single renter they
qualify up to $198,510 (owner, 2026-11-29: "1 person can only make up to
154k most likely"). split_rows() turns such a row into one row per
household size, each with its own limit from HPD's table, and only when the
row's maximum IS that table's limit for its largest household at its AMI
percent: then the flyer and HPD agree, and nothing is guessed.

Source: NYC HPD, "2026 New York City Area AMI",
https://www.nyc.gov/site/hpd/services-and-information/area-median-income.page
(read 2026-11-29). Every column HPD publishes (20%–175%) is exactly
percent x the 100% row, so the 100% row is stored and each limit computed;
tests/test_ami_limits.py checks that against HPD's own printed columns.
"""

YEAR = 2026
SOURCE = "hpd_ami_2026"

# 100% AMI by household size, 1 through 12 people (HPD, 2026).
AMI_100 = {1: 118800, 2: 135700, 3: 152700, 4: 169600, 5: 183200, 6: 196800,
           7: 210400, 8: 223900, 9: 237500, 10: 251100, 11: 264600, 12: 278200}


def limit(percent, size):
    """The maximum income for `size` people at `percent` AMI, or None."""
    base = AMI_100.get(int(size)) if size else None
    if not base or not percent:
        return None
    return int(round(base * float(percent) / 100))


# The AMI columns HPD prints. A row whose flyer gives no AMI percent is split
# only when its maximum is exactly one of these for its largest household.
PUBLISHED = (20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120, 130, 165, 175)


def infer_percent(income_max, size, tolerance=50):
    """The one published AMI percent whose limit for `size` is income_max."""
    hits = [p for p in PUBLISHED if limit(p, size) and abs(int(income_max) - limit(p, size)) <= tolerance]
    return hits[0] if len(hits) == 1 else None


def split_rows(rows, tolerance=50):
    """One row per household size where a row spans several sizes and its
    maximum is HPD's limit for the largest. Other rows pass through as they
    are. Split rows keep the flyer's minimum, bedrooms, rent and units, and
    say where the new maxima came from (max_source)."""
    out = []
    for r in rows or []:
        lo, hi = r.get("household_size_min"), r.get("household_size_max")
        pct, top = r.get("ami_percent"), r.get("income_max")
        if not pct and lo and hi and top:
            pct = infer_percent(top, hi)
        cap = limit(pct, hi) if (lo and hi and pct and top) else None
        if not (lo and hi and lo < hi and cap and abs(int(top) - cap) <= tolerance
                and all(limit(pct, n) for n in range(int(lo), int(hi) + 1))):
            out.append(r)
            continue
        for n in range(int(lo), int(hi) + 1):
            row = dict(r)
            row["household_size_min"] = row["household_size_max"] = n
            row["income_max"] = int(top) if n == int(hi) else limit(pct, n)
            row["max_source"] = SOURCE
            if not row.get("ami_percent"):
                row["ami_percent"] = pct
            # A minimum above this size's cap means no household of this
            # size can qualify for the unit: leave that size out.
            if row.get("income_min") and row["income_min"] > row["income_max"]:
                continue
            out.append(row)
    return out


def split_table(listings):
    """split_rows() over every listing of featured_units.json, in place.
    Returns how many listings changed."""
    changed = 0
    for entry in (listings or {}).values():
        rows = entry.get("units") or []
        new = split_rows(rows)
        if new != rows:
            entry["units"] = new
            changed += 1
    return changed
