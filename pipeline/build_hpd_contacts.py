#!/usr/bin/env python3
"""
Upload sanitized HPD operator contacts to the hpd_contacts table.

buildings.min.json no longer embeds owner/manager/officer (they were 79% of
the file); the frontend lazy-loads them from this table when a building's
popup or detail page opens. Sanitization matches slim.py: phone numbers are
never published — they become a has_phone flag (real numbers live in the
private agent_phones table, served only by the Plus-gated get_agent_phone()).

Run after each HPD refresh (fetch_hpd.py), alongside slim.py + build_research.py:
  python3 pipeline/build_hpd_contacts.py
"""
import json, subprocess, sys, urllib.request

PROJECT_URL = "https://dbaifotzwlxjvsxjohjt.supabase.co"
BATCH = 4000


def keychain(service):
    return subprocess.check_output(
        ["security", "find-generic-password", "-s", service, "-w"],
        stderr=subprocess.DEVNULL).decode().strip()


def sanitize(contact):
    if not isinstance(contact, dict):
        return None
    c = dict(contact)
    c.pop("phone_confidence", None)
    if c.pop("phone", None):
        c["has_phone"] = True
    return c


def rest(token, method, path, body=None):
    req = urllib.request.Request(
        f"{PROJECT_URL}/rest/v1/{path}",
        data=json.dumps(body).encode() if body is not None else None,
        headers={"apikey": token, "Authorization": f"Bearer {token}",
                 "Content-Type": "application/json",
                 "Prefer": "resolution=merge-duplicates"},
        method=method)
    try:
        with urllib.request.urlopen(req) as r:
            return r.read().decode()
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path} failed ({e.code}): {e.read().decode()[:300]}")


def contact_rows(hpd):
    """One row per building that has an owner, manager or officer, phones removed."""
    items = hpd.items() if isinstance(hpd, dict) else ((r["bbl"], r) for r in hpd)
    rows = []
    for bbl, h in items:
        row = {"bbl": bbl,
               "owner": sanitize(h.get("owner")),
               "manager": sanitize(h.get("manager")),
               "officer": sanitize(h.get("officer"))}
        if row["owner"] or row["manager"] or row["officer"]:
            rows.append(row)
    return rows


def write_json(rows, path="hpd_contacts.json"):
    """hpd_contacts.json: {bbl: {owner, manager, officer}}, the same rows as the table.

    The building pages (build_seo.py), the council pages, the building report
    and the API read this file. Nothing wrote it until 2026-12-13: the copy in
    use was a one-off export from July, so a new building list would have had
    owner blocks for last year's buildings only.
    """
    out = {r["bbl"]: {k: r[k] for k in ("owner", "manager", "officer")} for r in rows}
    with open(path, "w") as f:
        json.dump(out, f, separators=(",", ":"))
    return len(out)


PRUNE_MAX = 0.10


def stale_bbls(in_table, keep, cap=PRUNE_MAX):
    """Rows of the table that this pull no longer backs, or None when too many.

    The upload only ever added and replaced, so a building that left DHCR's
    list, or whose HPD registration lapsed, kept last year's owner in the
    table for good. Past the cap it is more likely a short pull than a real
    change, and nothing is removed.
    """
    stale = sorted(set(in_table) - set(keep))
    if len(stale) > cap * max(len(in_table), 1):
        return None
    return stale


def prune(token, keep):
    in_table, page = [], 0
    while True:
        got = json.loads(rest(token, "GET", f"hpd_contacts?select=bbl&order=bbl&limit=1000&offset={page * 1000}") or "[]")
        in_table += [r["bbl"] for r in got]
        if len(got) < 1000:
            break
        page += 1
    stale = stale_bbls(in_table, keep)
    if stale is None:
        print(f"prune: more than {PRUNE_MAX:.0%} of the table's {len(in_table)} rows have no contacts in this pull. "
              "Nothing removed: check buildings_hpd.json")
        return
    for i in range(0, len(stale), 150):
        chunk = [b for b in stale[i:i + 150] if b.isdigit()]
        if chunk:
            rest(token, "DELETE", "hpd_contacts?bbl=in.(" + ",".join(chunk) + ")")
    print(f"prune: {len(stale)} rows removed (the building left the list or no longer has contacts on file)")


def main():
    import argparse
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--json-only", action="store_true", help="write hpd_contacts.json and upload nothing")
    args = ap.parse_args()
    rows = contact_rows(json.load(open("buildings_hpd.json")))
    print(f"{len(rows)} buildings with contacts")
    print(f"wrote hpd_contacts.json ({write_json(rows)} buildings)")
    if args.json_only:
        return
    token = keychain("rent-map-supabase-service-role")
    for i in range(0, len(rows), BATCH):
        rest(token, "POST", "hpd_contacts", rows[i:i+BATCH])
        print(f"{min(i+BATCH, len(rows))}/{len(rows)}")
    prune(token, {r["bbl"] for r in rows})
    print("done")


if __name__ == "__main__":
    main()
