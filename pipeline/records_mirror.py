#!/usr/bin/env python3
"""Our own copy of three NYC Open Data sets, for the building page's Pests,
Bedbugs and Rats (owner, 2026-12-02: "This data takes too long to load").

The page asked data.cityofnewyork.us for each building as it opened, and
that service answers the same query in 0.3 s one time and 6-14 s the next.
This keeps the rows for the buildings on our map in SQLite on the droplet;
api_server.py /records/<bbl> serves them in milliseconds, and the page falls
back to the city if our copy is missing.

  pests     HPD violations naming roaches, mice, rats, bedbugs or vermin
            (wvxf-dwi5 + PEST_WHERE; copied a year at a time, as the city
            times out searching all of them at once)
  bedbugs   landlords' annual bedbug filings (wz6d-d3jb)
  rodents   Health Department rat inspections (p937-wjvj)

First run: a resumable full copy, within --minutes; later runs fetch only
rows the city changed since (:updated_at), every few hours from cron.

    python3 pipeline/records_mirror.py --db /var/lib/findacrib-records/records.sqlite \\
        --buildings /var/www/rent-map/buildings.min.json.gz [--minutes 50]
"""
import argparse
import datetime
import gzip
import json
import os
import re
import sqlite3
import sys
import time
import urllib.parse
import urllib.request

OD = "https://data.cityofnewyork.us/resource/"
UA = "FindACrib/1.0 (+https://findacrib.com) records mirror"
PAGE = 50000
PEST_WHERE = ("(upper(novdescription) like '%INFESTATION CONSISTING OF%' OR upper(novdescription) like '%NUISANCE CONSISTING OF%')"
              " AND (upper(novdescription) like '%ROACH%' OR upper(novdescription) like '%MICE%' OR upper(novdescription) like '%RATS%'"
              " OR upper(novdescription) like '%BEDBUG%' OR upper(novdescription) like '%BED BUG%' OR upper(novdescription) like '%VERMIN%')")
# What the page reads from each row (index.html pestsHtml / bedbugsHtml /
# ratsHtml and the score tiles), and the row's own date for newest-first.
KINDS = {
    "pests": {"id": "wvxf-dwi5", "where": PEST_WHERE, "date": "novissueddate", "key": "violationid",
              "cols": ["violationid", "bbl", "class", "novdescription", "novissueddate", "currentstatus",
                       "currentstatusdate", "violationstatus", "apartment", "story"], "by_year": True},
    "bedbugs": {"id": "wz6d-d3jb", "where": None, "date": "filing_date", "key": ":id",
                "cols": [":id", "bbl", "filing_date", "filing_period_start_date", "filling_period_end_date",
                         "infested_dwelling_unit_count", "eradicated_unit_count", "re_infested_dwelling_unit", "of_dwelling_units"]},
    "rodents": {"id": "p937-wjvj", "where": "bbl IS NOT NULL", "date": "inspection_date", "key": ":id",
                "cols": [":id", "bbl", "inspection_date", "inspection_type", "result"]},
}
MAX_PER_BBL = 60          # what the page lists


def get(dataset, params, timeout=120, tries=4):
    url = OD + dataset + ".json?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"User-Agent": UA, "Accept": "application/json"})
    # The city answers 503 / times out now and then (2026-12-02: the first
    # rat copy stopped on one 503): wait and ask again before giving up.
    for i in range(tries):
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                data = json.loads(r.read())
            break
        except Exception as e:
            code = getattr(e, "code", None)
            if i == tries - 1 or (code is not None and code not in (429, 500, 502, 503, 504)):
                raise
            time.sleep(10 * (i + 1))
    if isinstance(data, dict) and data.get("error"):
        raise RuntimeError(str(data.get("message"))[:80])
    return data


def bbl_of(v):
    s = str(v or "").split(".")[0].strip()
    return s.zfill(10) if s.isdigit() and len(s) <= 10 else None


def load_bbls(path):
    op = gzip.open if path.endswith(".gz") else open
    with op(path, "rt") as f:
        d = json.load(f)
    rows = d if isinstance(d, list) else (d.get("buildings") or d.get("rows") or [])
    return {str(r.get("bbl")) for r in rows if isinstance(r, dict) and re.fullmatch(r"\d{10}", str(r.get("bbl", "")))}


def open_db(path):
    os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
    db = sqlite3.connect(path)
    db.execute("CREATE TABLE IF NOT EXISTS rows (kind TEXT, rid TEXT, bbl TEXT, d TEXT, json TEXT, PRIMARY KEY (kind, rid))")
    db.execute("CREATE INDEX IF NOT EXISTS rows_bbl ON rows (bbl, kind, d DESC)")
    db.execute("CREATE TABLE IF NOT EXISTS state (kind TEXT PRIMARY KEY, cursor TEXT, full_done INTEGER, updated_at TEXT, synced TEXT)")
    return db


def _state(db, kind):
    r = db.execute("SELECT cursor, full_done, updated_at FROM state WHERE kind=?", (kind,)).fetchone()
    return {"cursor": r[0], "full_done": bool(r[1]), "updated_at": r[2]} if r else {"cursor": None, "full_done": False, "updated_at": None}


def _save_state(db, kind, **kw):
    s = _state(db, kind); s.update(kw)
    db.execute("INSERT OR REPLACE INTO state VALUES (?,?,?,?,?)",
               (kind, s["cursor"], int(s["full_done"]), s["updated_at"], datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None).isoformat(timespec="seconds")))
    db.commit()


def store(db, kind, rows, bbls):
    """Rows for buildings on our map; returns how many were kept."""
    spec = KINDS[kind]
    kept = 0
    for r in rows:
        b = bbl_of(r.get("bbl"))
        rid = str(r.get(spec["key"]) or "")
        if not b or not rid or (bbls and b not in bbls):
            continue
        r = {k: v for k, v in r.items() if k != ":id"}
        r["bbl"] = b
        db.execute("INSERT OR REPLACE INTO rows VALUES (?,?,?,?,?)",
                   (kind, rid, b, str(r.get(spec["date"]) or "")[:10], json.dumps(r, separators=(",", ":"))))
        kept += 1
    # Saved page by page: an open write would lock the API's readers out
    # for as long as the next download takes (2026-12-02).
    db.commit()
    return kept


def full_copy(db, kind, bbls, deadline, fetch=get):
    """Resumable: pests a year at a time (newest first), the others by row id."""
    spec = KINDS[kind]
    st = _state(db, kind)
    if st["full_done"]:
        return 0
    started = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None).isoformat(timespec="seconds")
    kept = 0
    sel = ",".join(spec["cols"])
    if spec.get("by_year"):
        year = int(st["cursor"] or datetime.date.today().year)
        def span(lo, hi):
            nonlocal kept
            where = f"{spec['where']} AND {spec['date']} >= '{lo}' AND {spec['date']} < '{hi}'"
            off = 0
            while True:
                rows = fetch(spec["id"], {"$select": sel, "$where": where, "$order": spec["key"], "$limit": PAGE, "$offset": off})
                kept += store(db, kind, rows, bbls)
                if len(rows) < PAGE:
                    return
                off += PAGE
        while year >= 1990 and time.time() < deadline:
            try:
                span(f"{year}-01-01", f"{year + 1}-01-01")
            except Exception:
                # The city times out searching a busy year: a month at a time.
                for m in range(1, 13):
                    nxt = f"{year + 1}-01-01" if m == 12 else f"{year}-{m + 1:02d}-01"
                    span(f"{year}-{m:02d}-01", nxt)
            db.commit()
            year -= 1
            _save_state(db, kind, cursor=str(year), updated_at=st["updated_at"] or started)
        if year < 1990:
            _save_state(db, kind, full_done=True)
        return kept
    last = st["cursor"] or ""
    while time.time() < deadline:
        where = " AND ".join(x for x in (spec["where"], f":id > '{last}'" if last else None) if x)
        rows = fetch(spec["id"], {"$select": sel, "$where": where, "$order": ":id", "$limit": PAGE})
        kept += store(db, kind, rows, bbls)
        if rows:
            last = rows[-1][":id"]
        _save_state(db, kind, cursor=last, updated_at=st["updated_at"] or started)
        if len(rows) < PAGE:
            _save_state(db, kind, full_done=True)
            break
    return kept


def changes(db, kind, bbls, fetch=get):
    """Rows the city changed since the last run (:updated_at, a day's overlap)."""
    spec = KINDS[kind]
    st = _state(db, kind)
    since = st["updated_at"]
    if not since:
        return 0
    t = (datetime.datetime.fromisoformat(since) - datetime.timedelta(days=1)).isoformat(timespec="seconds")
    started = datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None).isoformat(timespec="seconds")
    where = " AND ".join(x for x in (spec["where"], f":updated_at > '{t}'") if x)
    kept, off = 0, 0
    while True:
        rows = fetch(spec["id"], {"$select": ",".join(spec["cols"]), "$where": where, "$order": ":id", "$limit": PAGE, "$offset": off})
        kept += store(db, kind, rows, bbls)
        if len(rows) < PAGE:
            break
        off += PAGE
    db.commit()
    _save_state(db, kind, updated_at=started)
    return kept


def records_for(db, bbl):
    """{kind: [rows newest first]} for one building, and whether each kind's
    copy is complete (a building with no rows in a finished copy has none)."""
    out, ready = {}, {}
    for kind in KINDS:
        rows = db.execute("SELECT json FROM rows WHERE bbl=? AND kind=? ORDER BY d DESC LIMIT ?", (bbl, kind, MAX_PER_BBL)).fetchall()
        out[kind] = [json.loads(r[0]) for r in rows]
        ready[kind] = _state(db, kind)["full_done"]
    return out, ready


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--db", required=True)
    ap.add_argument("--buildings", required=True)
    ap.add_argument("--minutes", type=float, default=50)
    ap.add_argument("--kinds", default=",".join(KINDS))
    a = ap.parse_args()
    bbls = load_bbls(a.buildings)
    db = open_db(a.db)
    deadline = time.time() + a.minutes * 60
    for kind in a.kinds.split(","):
        try:
            if _state(db, kind)["full_done"]:
                n = changes(db, kind, bbls)
                print(f"records_mirror: {kind}: {n} changed rows")
            else:
                n = full_copy(db, kind, bbls, deadline)
                st = _state(db, kind)
                print(f"records_mirror: {kind}: copied {n} rows" + ("" if st["full_done"] else f", resumes at {st['cursor']}"))
        except Exception as e:
            print(f"records_mirror: {kind} failed: {type(e).__name__}: {str(e)[:100]}")
    total = db.execute("SELECT kind, count(*) FROM rows GROUP BY kind").fetchall()
    print("records_mirror: rows held", dict(total), f"for {len(bbls)} buildings")
    return 0


if __name__ == "__main__":
    sys.exit(main())
