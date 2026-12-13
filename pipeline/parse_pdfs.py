#!/usr/bin/env python3
"""Parse the DHCR Manhattan, Bronx, Brooklyn, Queens + Staten Island building PDFs into a single JSON of records.

Each record carries: borough, zip, address, block, lot, bbl, status fields.
"""
import json
import re
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
if HERE.name == "pipeline":  # in the repo, data and growth/ live one level up; flat copies keep them beside the script
    HERE = HERE.parent
DHCR = HERE / "data" / "dhcr" if Path(__file__).resolve().parent.name == "pipeline" else HERE  # the DHCR PDFs
# The files are named <year>-DHCR-Bldg-File-<Borough>.pdf, the year being the
# registration year. main() reads the newest year in the folder, so taking next
# year's list is: drop the five new files in, delete the old five, run this.
BOROUGH_FILES = [("manhattan", "Manhattan"), ("bronx", "Bronx"), ("brooklyn", "Brooklyn"),
                 ("queens", "Queens"), ("staten_island", "Staten-Island")]
# borough numeric prefix used in NYC BBL
BOROUGH_CODE = {"manhattan": 1, "bronx": 2, "brooklyn": 3, "queens": 4, "staten_island": 5}

HEADER_FIELDS = [
    "ZIP", "BLDGNO1", "STREET1", "STSUFX1",
    "BLDGNO2", "STREET2", "STSUFX2",
    "CITY", "COUNTY", "STATUS1", "STATUS2", "STATUS3",
    "BLOCK", "LOT",
]


def header_x_positions(page):
    """Return dict {field: x0} from the header row of a page. None if not found."""
    words = page.get_text("words")
    rows = defaultdict(list)
    for x0, y0, x1, y1, text, *_ in words:
        rows[round(y0)].append((x0, text))
    for y in sorted(rows):
        tokens = sorted(rows[y])
        token_text = [t for _, t in tokens]
        if token_text[:3] == ["ZIP", "BLDGNO1", "STREET1"]:
            return {t: x for x, t in tokens if t in HEADER_FIELDS}, y
    return None, None


def snap_words_to_columns(words_xy, col_positions):
    """words_xy: list of (x0, text). col_positions: dict field -> x. Returns dict field -> joined text."""
    cols = sorted(col_positions.items(), key=lambda kv: kv[1])
    field_names = [c[0] for c in cols]
    field_xs = [c[1] for c in cols]
    bucket = defaultdict(list)
    for x, t in sorted(words_xy):
        # find nearest column whose x is <= word x (last column wins for words past last header x)
        idx = 0
        for i, fx in enumerate(field_xs):
            if x + 1 >= fx:
                idx = i
            else:
                break
        bucket[field_names[idx]].append(t)
    return {f: " ".join(bucket[f]).strip() for f in field_names}


# The 2025 files were put through a spreadsheet before they were printed, and
# it "helped" with the house numbers. A Queens number is two parts with a
# hyphen, and when the first part is 1 to 12 the sheet read it as a date:
#
#     10-31 NEILSON ST   ->  10/31/2026 NEILSON ST    (October 31 of the year it was saved)
#     11-38 31ST DR      ->  11/1/2038 31ST DR        (38 is no day, so "November 2038")
#     168 1/2 DELANCEY   ->  168.5 DELANCEY ST
#
# 166 first addresses, 5 second addresses and 27 half numbers in the 2025 list;
# none in 2024. Published as they came, those buildings could not be found by
# their address, and every building page built from one would carry a date for
# a house number. The repair is exact for what was seen: checked against the
# same lots in the 2024 list (see tests/test_dhcr_parse.py).
DATE_NUMBER = re.compile(r"^(\d{1,2})/(\d{1,2})/(\d{4})(?=\s|$)")
HALF_NUMBER = re.compile(r"^(\d+)\.5(?=\s|$)")
ODD_NUMBER = re.compile(r"^\d+[./]\d")       # anything still shaped like a date or a decimal


def saved_year(addresses):
    """The year the spreadsheet was saved: the one its day-dates carry.

    "10-31" became 10/31/<that year>; a month-and-year reading ("11-38") is
    always the 1st, so the dates that are NOT the 1st all carry the saved year.
    """
    years = defaultdict(int)
    for a in addresses:
        m = DATE_NUMBER.match(a or "")
        if m and m.group(2) != "1":
            years[int(m.group(3))] += 1
    return max(years, key=years.get) if years else None


def fix_house_number(address, borough, year):
    """Undo the spreadsheet's date and decimal readings of a house number."""
    if not address:
        return address
    m = HALF_NUMBER.match(address)
    if m:
        return f"{m.group(1)} 1/2{address[m.end():]}"
    m = DATE_NUMBER.match(address)
    if not m:
        return address
    first, day, yr = int(m.group(1)), int(m.group(2)), int(m.group(3))
    if yr == year:
        second = day                      # 10/31/2026 was "10-31"
    elif day == 1:
        second = yr % 100                 # 11/1/2038 was "11-38"
    else:
        return address                    # not a shape the sheet makes: leave it to the check below
    # Queens writes the second part with two digits ("10-04"); a range in
    # another borough ("2-6 COLUMBIA PL") is written as it is said.
    second = f"{second:02d}" if borough == "queens" else str(second)
    return f"{first}-{second}{address[m.end():]}"


def parse_pdf(path: Path, borough: str):
    import fitz  # PyMuPDF, only needed to read the PDFs: the tests of the repair run without it
    doc = fitz.open(path)
    out = []
    bcode = BOROUGH_CODE[borough]
    for page_idx in range(len(doc)):
        page = doc[page_idx]
        col_positions, header_y = header_x_positions(page)
        if not col_positions:
            continue
        words = page.get_text("words")
        rows = defaultdict(list)
        for x0, y0, x1, y1, text, *_ in words:
            if y0 <= header_y + 4:  # skip title + header
                continue
            rows[round(y0)].append((x0, text))
        for y in sorted(rows):
            row = snap_words_to_columns(rows[y], col_positions)
            zip_code = row.get("ZIP", "").strip()
            block = row.get("BLOCK", "").strip()
            lot = row.get("LOT", "").strip()
            if not (zip_code.isdigit() and block.isdigit() and lot.isdigit()):
                continue
            address1 = " ".join(p for p in [row.get("BLDGNO1"), row.get("STREET1"), row.get("STSUFX1")] if p).strip()
            address2 = " ".join(p for p in [row.get("BLDGNO2"), row.get("STREET2"), row.get("STSUFX2")] if p).strip()
            statuses = [row.get(k, "").strip() for k in ("STATUS1", "STATUS2", "STATUS3")]
            statuses = [s for s in statuses if s]
            bbl = bcode * 10**9 + int(block) * 10**4 + int(lot)
            out.append({
                "borough": borough,
                "zip": zip_code,
                "address": address1,
                "address_alt": address2 or None,
                "block": int(block),
                "lot": int(lot),
                "bbl": str(bbl),
                "statuses": statuses,
            })
    doc.close()
    year = saved_year([r["address"] for r in out] + [r["address_alt"] for r in out])
    for r in out:
        r["address"] = fix_house_number(r["address"], borough, year)
        r["address_alt"] = fix_house_number(r["address_alt"], borough, year)
    return out


def list_year(folder=None):
    """The newest registration year with a building file in the folder, or None."""
    years = [int(m.group(1)) for p in (folder or DHCR).glob("*-DHCR-Bldg-File-*.pdf")
             if (m := re.match(r"(\d{4})-DHCR-Bldg-File-", p.name))]
    return max(years) if years else None


def main():
    year = list_year()
    if year is None:
        raise SystemExit(f"no *-DHCR-Bldg-File-*.pdf in {DHCR}")
    missing = [b for _, b in BOROUGH_FILES if not (DHCR / f"{year}-DHCR-Bldg-File-{b}.pdf").exists()]
    if missing:
        # Four boroughs published as a whole city would quietly drop a fifth of the map.
        raise SystemExit(f"the {year} list is incomplete in {DHCR}: no file for {', '.join(missing)}")
    all_records = []
    for borough, name in BOROUGH_FILES:
        fname = f"{year}-DHCR-Bldg-File-{name}.pdf"
        path = DHCR / fname
        print(f"Parsing {fname}...")
        recs = parse_pdf(path, borough)
        print(f"  {len(recs)} records")
        if not recs:
            raise SystemExit(f"{fname} gave no rows: the layout has probably changed")
        odd = [a for r in recs for a in (r["address"], r["address_alt"]) if a and ODD_NUMBER.match(a)]
        if odd:
            # A new way of spoiling a house number: stop here, not on the live map.
            raise SystemExit(f"{fname}: {len(odd)} house numbers still read as dates or decimals, e.g. {odd[:5]}")
        all_records.extend(recs)

    # de-dup by bbl (some buildings repeat across pages)
    seen = {}
    for r in all_records:
        seen.setdefault(r["bbl"], r)
    unique = list(seen.values())
    print(f"Total unique BBLs: {len(unique)}")

    out_path = HERE / "buildings.json"
    out_path.write_text(json.dumps(unique))
    print(f"Wrote {out_path}")


if __name__ == "__main__":
    main()
