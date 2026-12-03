#!/usr/bin/env python3
"""
Build the "featured" tiles: real income-restricted apartments the HPD marketing
agents are advertising right now.

rerental_daily.py already renders these 14 pages every morning and answers "what
moved overnight" — but it only keeps a normalized key per listing ("881
lexington"), which is all a diff needs and nowhere near enough for a tile. This
walks the same pages and pulls a whole record per apartment: building name,
address, the money, how many units, the photo, and the link to apply.

Why this inventory is worth a tile: these are income-restricted re-rentals from
HPD-approved marketing agents. They are not on StreetEasy, they are not on
Zumper, and they vanish in days. It is the one kind of listing this site can
show that the big portals structurally do not have.

  python3 pipeline/featured_rerentals.py                  # scan, print what it found
  python3 pipeline/featured_rerentals.py --apply          # write featured.json + photos
  python3 pipeline/featured_rerentals.py --apply --deploy # ...and push both to the droplet

Pages with a "feed" key (NYC HDC's re-rental board) come from rerental_feeds.py
as ready-made records and skip the browser; their money still goes through
classify_money().

THE MONEY IS NOT ALWAYS RENT. MGNY prints "$98,366 - $176,410" against a
listing; that is the household income you must earn to qualify, not what you
pay. Printing it as a rent would be the single most misleading thing this
feature could do, so every amount is classified before it is stored and the
tile says which one it is. See classify_money().
"""
import argparse
import collections
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.parse
import urllib.request

import rerental_address
import rerental_deals

HERE = os.path.dirname(os.path.abspath(__file__))
if os.path.basename(HERE) == "pipeline":  # in the repo, data and growth/ live one level up; flat copies keep them beside the script
    HERE = os.path.dirname(HERE)
# Tracked data files live in data/ in the repo (flat copies keep them beside the script).
DATA = os.path.join(HERE, "data") if os.path.basename(os.path.dirname(os.path.abspath(__file__))) == "pipeline" else HERE
from rerental_feeds import WP_BOARDS  # noqa: E402  (boards read over REST)
RERENTALS = os.path.join(DATA, "rerental_pages.json")
OUT = os.path.join(HERE, "featured.json")
IMGDIR = os.path.join(HERE, "featured", "img")
DROPLET = "root@142.93.183.172:/var/www/rent-map/"

# Identifies the crawler and points at the page that explains it. These sites
# are small offices, not portals — someone reading their logs should be able to
# tell what this is and who to mail about it in one search.
UA = ("Mozilla/5.0 (compatible; FindACribBot/1.0; +https://findacrib.com/marketing-agents/) "
      "Chrome/126.0 Safari/537.36")

# A NYC monthly rent is not five figures and an income limit is not four. The
# split is wide enough that no real listing lands near it: the priciest thing
# these agents post is a few thousand a month, and the lowest income band is
# tens of thousands a year.
INCOME_FLOOR = 20000
# A monthly rent this side of either bound is not a rent. Tax Solute's page put
# "$154" next to a Crown Street listing — an application fee, a square footage,
# a footnote, something — and it published as "$154/mo", which is a more
# damaging thing to print than no price at all. Income-restricted units do go
# genuinely low, so the floor is set under the cheapest plausible one.
RENT_MIN, RENT_MAX = 400, 15000

MONEY = re.compile(r'\$\s?(\d[\d.,]*)')
# "1 PERSON $135,360.00 - $154.440.00" — the income band for a single-person
# household, which is the number someone looking at a studio actually needs.
ONE_PERSON = re.compile(r'\b1\s*(?:person|adult|occupant)\b', re.I)
# At most three digits: Sterling23's card ends "Bronx, NY 10452" on one line
# and opens the photo strip with "Unit Photos" on the next, and the ZIP became
# a count of 10,452 units. No re-rental board posts a thousand of anything.
UNITS = re.compile(r'\b(\d{1,3})\s+units?\b', re.I)
BEDS = re.compile(r'\b(studio|\d+)\s*(?:bed|bd|br|bedroom)s?\b', re.I)
# "2481 Crotona Avenue: Studio" (St. Nicks), a bare "STUDIO" line (CAMBA): a
# studio printed with no "bed" after it. Only at a line start or after a
# separator, so a building's "yoga studio" amenity is not an apartment size.
STUDIO_ALONE = re.compile(r'(?:^|[:|•–-]\s*)studio\b', re.I | re.M)
# "UNIT(S) AVAILABLE" under a building with no rent printed (Spring Leasing,
# 2026-10-28): the agent saying there is an opening is what makes it a tile.
AVAILABLE = re.compile(r'\bunits?\s*\(?s?\)?\s+available\b|\bnow\s+leasing\b|'
                       r'\bcurrently\s+(?:vacant|available)\b|\bvacant\s+available\b', re.I)
# Tax Solute writes the size as "Unit Size: 2", "Unit Size: studio" or
# "Unit Size: 0" (a studio); a range ("0 - 2") is a building with several.
UNIT_SIZE = re.compile(r'\bunit size:\s*(studio|\d)\s*$', re.I)
# "Unit on Hold": applications are in and under review (Tax Solute, 2026-10-23,
# eight of its ten tiles). The badge sits above the address it belongs to.
# ACJ's version (2026-10-28): "Applications temporarily paused".
ON_HOLD = re.compile(r'\b(unit|application)s?\s+on\s+hold\b|\bapplications?\s+(?:temporarily\s+)?paused\b', re.I)
ZIP = re.compile(r'\b(\d{5})\b')
# "188-11 Hillside Avenue, Queens, NY 11423" / "410 W 126th St, New York, NY"
ADDRISH = re.compile(r'^\s*\d+[\w-]*\s+[A-Za-z0-9.\'-]', re.I)
# "5 Results", "10 results", "0 Active Listings", "1 PERSON $135,360", "1 hour",
# "1 year 1 month 4 days" — every one of these opens with a number followed by a
# word, which is also what an address looks like. Result counts and income-table
# rows sit right next to the listings and duration strings litter TF
# Cornerstone, so without this the grid fills with tiles for "5 Results".
NOT_A_STREET = re.compile(
    r'^\s*\d+(?:\s*[-–]\s*\d+)?[\w-]*\s+(results?|active|listings?|available|units?|bed|beds|bedrooms?|'
    r'studios?|person|people|household|applicants?|min(?:ute)?s?|hours?|days?|weeks?|'
    r'months?|years?|bath|baths|sq\.?\s*ft)\b', re.I)
# "1-Bedroom - 2-Bedroom" is a unit-type list, but the hyphen glues the stopword
# to the number so NOT_A_STREET's `\d+[\w-]*\s+` swallows it and the line reads
# as a street. It published as the headline of every Affordable for NY tile.
UNIT_TYPE = re.compile(r'^\s*(?:studio|\d+)\s*[-–]?\s*(?:bed|bd|br|bath|ba)\w*\b', re.I)
# MHANY leaves leased buildings on the page with the application closed. A tile
# for an apartment nobody can apply to is worse than no tile.
CLOSED = re.compile(r'application process is closed|no longer available|recently leased|'
                    r'waitlist closed|closed to new applic|applications? (?:are|is) closed|'
                    # Sterling23 keeps a leased unit up as "RENTED"; MHANY lists
                    # buildings not yet open under "COMING SOON" (2026-10-28).
                    r'^\s*rented\s*$|\bcoming soon\b', re.I | re.M)
# Housing Partnership's one "active listing" on 2026-10-28 was Belle Gardens
# (Homeownership); NMIC posts co-op apartments for sale. Not re-rentals.
# MHANY's ANCP buildings are the Affordable Neighborhood Cooperative Program:
# co-ops to buy, listed beside its rentals.
FOR_SALE = re.compile(r'\(homeownership\)|\bfor sale\b|\bfirst-time homebuyers?\b|\bANCP\b', re.I)
# The line above the address is usually the building's name ("Forten at
# Columbia", "OHM", "Rialto West") — but on some sites it is a section heading,
# and "600 Crown St · Units Available · Brooklyn" reads like the building is
# called Units Available.
GENERIC_TITLE = re.compile(
    r'^(units?\s*available|available\s*units?|available|now\s*leasing|leasing|'
    r'listings?|current\s*vacanc\w*|vacanc\w*|apartments?(\s*for\s*rent)?|'
    r'for\s*rent|new|featured|results?|re-?rentals?|outside\s*market|'
    r'unit\s*available\s*for\s*initial\s*occupancy|initial\s*occupancy|'
    r'affordable(\s*housing)?(\s*for\s*rent)?|our\s*\w+|properties|address|'
    r'applications?\b.*|'
    # Several boards print the borough as a label above the address, which then
    # renders as "BROOKLYN · Brooklyn" — the borough twice, once pretending to
    # be the building's name.
    r'manhattan|brooklyn|queens|bronx|the\s*bronx|staten\s*island|new\s*york|nyc)$', re.I)
# The other thing that sits directly above an address is a table's header row —
# C+C's "Building Unit Beds Baths Rent Date Available Apply" published as the
# building's name. Any title made only of column words is a header, not a name.
COLUMN_WORDS = {"building", "buildings", "unit", "units", "apt", "apartment",
                "apartments", "bed", "beds", "bedroom", "bedrooms", "bath",
                "baths", "bathroom", "bathrooms", "rent", "price", "date",
                "available", "availability", "apply", "size", "type", "floor",
                "status", "income", "household", "name", "address", "no", "sq",
                "ft", "sqft", "move", "in", "term", "lease", "details", "view"}


def is_generic_title(t):
    """Is this a heading or a table header rather than a building's name?"""
    if not t or GENERIC_TITLE.match(t):
        return True
    words = [w for w in re.split(r'[^a-z0-9]+', t.lower()) if w]
    return bool(words) and all(w in COLUMN_WORDS for w in words)
INCOME_WORDS = re.compile(r'income|ami\b|household|earn|eligib', re.I)
RENT_WORDS = re.compile(r'/\s*mo|per month|monthly|rent\b', re.I)

BOROS = {"manhattan": "Manhattan", "new york": "Manhattan", "brooklyn": "Brooklyn",
         "queens": "Queens", "bronx": "Bronx", "the bronx": "Bronx",
         "staten island": "Staten Island", "long island city": "Queens",
         "astoria": "Queens", "jamaica": "Queens"}

# Pulls one record per listing card out of a rendered page. Written as one DOM
# pass rather than 14 bespoke parsers: these are 14 small-office websites on
# every CMS there is, and a per-site selector list would be broken by next
# month's redesign. The shape they DO share is a repeated block that holds an
# address, a photo and a link — so that is what this looks for, taking the
# smallest block that qualifies so a wrapper doesn't swallow the whole grid.
EXTRACT_JS = r"""(opts) => {
  // Per-page limits from rerental_pages.json (card_max / card_lines). The
  // defaults are what every board was tuned on; a board whose one listing is a
  // long write-up with the rent table at the bottom (Sterling23) raises them
  // for itself only. resolve_by_click re-runs this with no argument.
  const CARD_MAX = (opts && opts.cardMax) || 600;
  const CARD_LINES = (opts && opts.cardLines) || 14;
  // Where the board's own "no current vacancies" section starts (Clinton,
  // Housing Partnership: fully-occupied buildings listed below the open
  // ones, card for card the same shape). Nothing from there on is a listing.
  let STOP = null;
  if (opts && opts.stopAt) {
    const want = opts.stopAt.toLowerCase();
    for (const el of document.querySelectorAll('h1, h2, h3, h4, h5, h6, p, div, span, strong')) {
      if ((el.innerText || '').trim().toLowerCase().startsWith(want) && !el.querySelector('h1, h2, h3, h4, h5, h6, p, div')) { STOP = el; break; }
    }
  }
  const NAMES = Object.entries((opts && opts.names) || {}).map(([n, a]) => [n.toLowerCase(), a]);
  const pastStop = el => STOP && (el.contains(STOP) || (STOP.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_FOLLOWING));
  // "Apply on their site" has to land on THE apartment. Taking the first <a> in
  // the block sent six agents' tiles to the board they were scraped from and
  // C+C's to the company logo in the header, so every candidate link is scored
  // and the board itself is explicitly worth nothing.
  // Not "home": Tax Solute's whole board lives at a Google Sites path ending
  // /hpd/home, and denying it sent every one of their tiles to a Drive PDF.
  const NAVISH = /\/(about|contact|careers?|privacy|terms|login|sign-?in|team|news|blog|faq|accessibility|residents?|capabilities|vendors?)\b/i;
  const ACTION = /\b(apply|view|details?|more|learn|floor\s*plans?|availab|listings?|inquire|see)\b/i;
  // Tested against host + path: the google.com/maps entry below never matched
  // when only the hostname was tested, and a Tax Solute tile shipped pointing
  // at Google Maps (2026-09-18).
  const JUNK_HOST = /(facebook|twitter|x|instagram|linkedin|youtube|tiktok|pinterest|accessibe)\.|google\.[a-z.]+\/maps|maps\.google\.|goo\.gl\/maps|maps\.app\.goo\.gl/i;
  // An application form is not the apartment. Taxace NY publishes no page per
  // unit — each tile on their board has an "Apply" button straight into a
  // ClickUp form — and the card sent people into a form for an apartment they
  // had not seen yet (owner, 2026-09-18). A form link never counts as the
  // listing; the board, scrolled to the unit, does (see board_link).
  const FORMISH = /forms\.clickup\.com|docs\.google\.com\/forms|forms\.gle|jotform\.|typeform\.com|airtable\.com\/(shr|app)|forms\.office\.com|formstack\.|cognitoforms\.|wufoo\.|123formbuilder\.|surveymonkey\./i;
  // A flyer is a document, not a page you can apply on. Tax Solute links both
  // the PDF and the building's own section of their board from the same card,
  // and the PDF names the building so it outscores everything — but "Apply on
  // their site" opening a Drive download is not what the button says.
  const DOCISH = /\.(pdf|docx?|xlsx?|pptx?)($|\?)|drive\.google\.com\/file|dropbox\.com\/s\//i;
  const words = s => s.toLowerCase().replace(/[^a-z0-9]+/g, ' ').trim().split(/\s+/).filter(Boolean);

  // Which link on this card points at this apartment?
  function pickHref(el, addr) {
    const here = new URL(location.href);
    const herePath = here.pathname.replace(/\/+$/, '');
    const cands = [];
    if (el.matches('a')) cands.push(el);
    el.querySelectorAll('a').forEach(a => cands.push(a));
    // Card grids often wrap the whole tile in the link rather than putting one
    // inside it, so an <a> a level or two up counts as this card's link.
    let hop = el.parentElement;
    for (let i = 0; i < 3 && hop; i++, hop = hop.parentElement) {
      if (hop.matches && hop.matches('a')) cands.push(hop);
    }
    // Words a listing's own URL or link text would repeat from the address.
    const aw = words(addr).filter(w => w.length > 2 && !/^\d+$/.test(w));
    const num = ((addr.match(/^\s*(\d+[\w-]*)/) || [])[1] || '').toLowerCase();

    let best = null, bestScore = 0;
    for (const a of cands) {
      let u;
      try { u = new URL(a.getAttribute('href') || '', location.href); } catch (e) { continue; }
      if (!/^https?:$/.test(u.protocol) || JUNK_HOST.test(u.hostname + u.pathname)) continue;
      if (FORMISH.test(u.hostname + u.pathname)) continue;
      const path = u.pathname.replace(/\/+$/, '');
      const isRoot = path === '';
      const samePage = path === herePath && !u.search;
      // The board a listing was scraped from is not that listing.
      if (isRoot || (samePage && u.hash.length < 3)) continue;
      if (NAVISH.test(path)) continue;
      const text = (a.innerText || '').trim();
      const hay = (path + ' ' + u.search + ' ' + text).toLowerCase();
      const hits = aw.filter(w => hay.includes(w)).length;

      let score;
      if (DOCISH.test(u.href)) score = 1;              // last resort: a flyer beats a grid
      else if (hits >= 2 || (hits === 1 && num && hay.includes(num))) score = 5;  // names the building
      else if (samePage) score = 2;                    // one-page board, deep-linked by fragment
      else score = ACTION.test(text) ? 4 : 3;
      if (score > bestScore) { bestScore = score; best = u.href; }
    }
    return best;
  }

  const ADDR = /^\s*\d+[\w-]*\s+[A-Za-z0-9.'-]/;
  // Same stopwords the Python side uses, and they have to be HERE too: "1
  // Unit", "10 results" and "3 Beds" all open with a number and a word, so
  // without this they count as addresses. On MGNY that put a phantom building
  // key next to the real one inside every card, every card looked like a
  // two-listing wrapper, and the whole site produced nothing.
  const NOPE = /^\s*\d+(?:\s*[-–]\s*\d+)?[\w-]*\s+(results?|active|listings?|available|units?|bed|beds|bedrooms?|studios?|person|people|household|applicants?|min(ute)?s?|hours?|days?|weeks?|months?|years?|bath|baths|sq\.?\s*ft)\b/i;
  // Also not streets: a unit-type list ("1-Bedroom - 2-Bedroom", AFNY), a
  // phone number ("718-518-8000 ext. 274", Langsam) and a copyright line
  // ("2026 ACJ International Realty LLC. All rights reserved.").
  const NOT_ADDR = /^\s*(?:studio|\d+)\s*[-–]?\s*(?:bed|bd|br|bath|ba)\w*\b|^\s*\(?\d{3}\)?[-.\s]\d{3}[-.\s]\d{4}\b|rights reserved|copyright/i;
  const isAddr = l => ADDR.test(l) && !NOPE.test(l) && !NOT_ADDR.test(l) && l.length < 90 && /[a-z]{3}/i.test(l);
  // A street inside a longer line: "Address: 1488 New York Avenue, Brooklyn"
  // (Spring), "Affordable housing for rent: 603 Pontiac Place" (Langsam),
  // "Greenpoint Central Apartments - 65 Dupont Street" (AFNY). It has to end
  // in a street word, so "Rent: $970" or "Hours: 9 am" never qualify.
  const STREETY = /\b(street|st|avenue|ave|av|road|rd|boulevard|blvd|place|pl|drive|dr|parkway|pkwy|lane|ln|court|ct|terrace|ter|way|concourse|plaza|broadway|highway|hwy|turnpike|walk|loop|crescent|oval|circle|expressway)\b/i;
  const inner = l => {
    const m = l.match(/(?:[:–—|(]|\s-|\baka|\bat|\bfor rent)\s*(\d+[\w-]*\s+[A-Za-z0-9].*)$/i);
    return m && isAddr(m[1]) && STREETY.test(m[1]) ? m[1].trim() : null;
  };
  // "⌖ 263–267 West 126th Street" (LARRIS): a leading symbol and an en dash
  // in the house number, both of which hid the address.
  const tidyLine = l => l.replace(/^[^\w$(]+/, '').replace(/(\d)\s*[–—]\s*(\d)/g, '$1-$2');
  // LARGEST block that still holds exactly ONE address. Taking the smallest
  // instead collapses every card down to the bare address element and throws
  // away the rent, the unit count and the photo — which is the whole record.
  // One address is what makes a block a card: two or more and it is the grid.
  // Count BUILDINGS, not address-shaped lines. MGNY and Housing Partnership
  // both print the address twice per card — the building name on top ("188-11
  // Hillside Avenue") and the postal address under it ("188-11 Hillside
  // Avenue, Queens, NY 11423"). Counting lines makes every one of their cards
  // look like a two-listing wrapper and drops the whole site.
  const bldg = l => l.toLowerCase().replace(/[^a-z0-9 ]/g, ' ')
                     .split(/\s+/).filter(Boolean).slice(0, 2).join(' ');
  const best = new Map();
  // tr: MNS's board is a table, one row per apartment (2026-10-28).
  // td, p, span: Reclaim HDFC lists its ten buildings as bare spans.
  document.querySelectorAll('a, article, li, div, section, tr, td, p, span').forEach(el => {
    if (pastStop(el)) return;
    const txt = (el.innerText || '').trim();
    if (!txt || txt.length > CARD_MAX) return;
    const lines = [];
    txt.split('\n').map(s => tidyLine(s.trim())).filter(Boolean).forEach(l => {
      lines.push(l);
      if (!isAddr(l)) { const a = inner(l); if (a) lines.push(a); }
      // "names": buildings the agent posts by name only ("Sunset Ridge
      // Apartments", "CAMBA GARDENS I"), each address looked up once from the
      // agent's own detail page or flyer and kept in rerental_pages.json.
      if (!isAddr(l)) for (const [n, a] of NAMES) if (l.toLowerCase().includes(n)) { lines.push(a); break; }
    });
    const addrs = lines.filter(isAddr);
    if (!addrs.length) return;
    // "1215 Fulton Street aka 12 Halsey Street" over "12 Halsey Street,
    // Brooklyn" (MGNY) is one building under two addresses, not two cards.
    const alias = new Map();
    addrs.forEach(a => { const m = a.match(/\baka\s+(\d+[\w-]*\s+\S+)/i); if (m) alias.set(bldg(m[1]), bldg(a)); });
    if (new Set(addrs.map(a => alias.get(bldg(a)) || bldg(a))).size !== 1) return;
    // Prefer the fullest spelling — the one carrying borough and ZIP.
    addrs.sort((a, b) => b.length - a.length);
    const key = bldg(addrs[0]);
    const prev = best.get(key);
    if (prev && prev.len >= txt.length) return;
    // The photo often sits on a sibling wrapper rather than inside the text
    // block, so walk up a couple of levels before giving up on it.
    let img = el.querySelector('img'), hop = el;
    for (let i = 0; i < 3 && !img && hop.parentElement; i++) {
      hop = hop.parentElement;
      if ((hop.innerText || '').length < 1500) img = hop.querySelector('img');
    }
    // The card's own headline, for the boards whose only street address is
    // buried inside it ("Greenpoint Central Apartments - 65 Dupont Street").
    const h = el.querySelector('h1, h2, h3, h4, [class*="title"], [class*="Title"]');
    best.set(key, {
      el,
      len: txt.length,
      addr: addrs[0],
      heading: h ? (h.innerText || '').trim().replace(/\s+/g, ' ').slice(0, 120) : '',
      lines: lines.slice(0, CARD_LINES),
      href: pickHref(el, addrs[0]),
      img: img ? (img.currentSrc || img.src) : null,
      imgW: img ? img.naturalWidth : 0,
      imgH: img ? img.naturalHeight : 0,
    });
  });
  // Hand each card a handle so the Python side can click the ones that turned
  // out to have no link at all (see resolve_by_click). Tag the tightest element
  // that still holds the address, not the block the record came from: with one
  // listing on the page the block is the whole page shell, and pressing that
  // does nothing (iAfford NY has exactly one). A click on something inside the
  // card bubbles up to the card's own handler, so going too deep is harmless.
  const tightest = (el, addr) => {
    let cur = el;
    for (let d = 0; d < 8; d++) {
      const kids = [...cur.children].filter(k => (k.innerText || '').includes(addr));
      if (kids.length !== 1) break;
      cur = kids[0];
    }
    return cur;
  };
  const out = [];
  [...best.entries()].forEach(([key, rec], i) => {
    const probe = 'fac' + i;
    try { tightest(rec.el, rec.addr).setAttribute('data-fac-probe', probe); } catch (e) {}
    delete rec.el;
    out.push({...rec, probe});
  });
  return out;
}"""


def money_val(raw):
    """"135,360.00" -> 135360. Returns None if it isn't a number.

    Separators cannot be trusted to be commas. Tax Solute prints its upper
    income limit as "$154.440.00" — periods where the commas belong — and
    reading that as a plain decimal gives $154, which is how a $154/mo rent
    reached the tile. Strip a two-digit cents tail, then strip every remaining
    separator, and both spellings land on the same integer.
    """
    s = raw.strip().rstrip(".,")
    # Cents round to the dollar (2026-12-01: Reside's "$2,188.83" read as
    # $2,188 on the tile and $2,189 in its own table).
    up = 0
    m = re.search(r'[.,](\d{2})$', s)
    if m:
        up = 1 if int(m.group(1)) >= 50 else 0
        s = s[:m.start()]
    s = re.sub(r'[.,]', '', s)            # thousands, whichever mark was used
    return int(s) + up if s.isdigit() else None


def amounts_in(text):
    return [v for v in (money_val(m.group(1)) for m in MONEY.finditer(text))
            if v is not None]


def one_person_income(lines):
    """Highest income a single-person household may earn, when stated.

    Only from a row that actually says one person. The overall range on a card
    spans every household size, so its top is the limit for the largest family
    — quoting that to someone looking at a studio would be wrong by tens of
    thousands.
    """
    best = None
    for line in lines:
        if not ONE_PERSON.search(line):
            continue
        vals = [v for v in amounts_in(line) if v >= INCOME_FLOOR]
        if vals:
            best = max(vals) if best is None else max(best, max(vals))
    return best


# NYC ZIP prefixes, for the listings whose card never names a borough.
ZIP_BORO = {"100": "Manhattan", "101": "Manhattan", "102": "Manhattan",
            "103": "Staten Island", "104": "Bronx", "112": "Brooklyn",
            "111": "Queens", "113": "Queens", "114": "Queens", "116": "Queens"}


def borough_of(address, blob, zipcode):
    """Which borough, from anything on the card that says so.

    The address line usually doesn't: Taxace writes "2187 Ryer Avenue. Unit 6D"
    and puts "Bronx, NY" on the line below. Reading only the address left two
    thirds of the listings with no borough at all, which makes a borough filter
    useless. Named boroughs beat the ZIP, and both beat a bare "New York" —
    that string is on every card in the city.
    """
    for text in (address, blob):
        low = text.lower()
        for k, v in BOROS.items():
            if k in ("new york", "manhattan") or v == "Manhattan":
                continue                       # too generic; handled last
            if re.search(r'\b' + re.escape(k) + r'\b', low):
                return v
    if zipcode and zipcode[:3] in ZIP_BORO:
        return ZIP_BORO[zipcode[:3]]
    for text in (address, blob):
        if re.search(r'\b(manhattan|new york)\b', text, re.I):
            return "Manhattan"
    return None


def classify_money(amounts, context):
    """Decide what the dollar figures on a listing actually mean.

    Returns (kind, low, high) where kind is 'rent', 'income' or None. Magnitude
    decides it — an amount over INCOME_FLOOR cannot be a monthly rent and an
    amount under it cannot be an annual income limit — and the surrounding words
    only break ties, because half these sites label nothing at all.
    """
    if not amounts:
        return None, None, None
    lo, hi = min(amounts), max(amounts)
    if lo >= INCOME_FLOOR:
        return "income", lo, hi
    # Whatever is left is either rent or noise. Keep only the figures that could
    # be a monthly rent; if none survive, say nothing rather than guess.
    rents = [a for a in amounts if RENT_MIN <= a <= RENT_MAX]
    if not rents:
        return None, None, None
    # Words still get a say: "30% AMI" pages print income figures small enough
    # to pass for rent, and nothing on the card calls them rent.
    if INCOME_WORDS.search(context) and not RENT_WORDS.search(context):
        return None, None, None
    return "rent", min(rents), max(rents)


def clean_address(line):
    """Trim a table row back down to an address.

    C+C renders its availability as a table, so the "address" line arrives as
    "55 South Essex Avenue 507 3 2 $2,100.00 Immediate" — the unit, the beds,
    the baths and the rent all ran together with the street. Cut at the first
    money or bare-number column and the street survives intact.
    """
    s = re.sub(r'\s+', ' ', line).strip()
    s = re.split(r'\s\$', s)[0]                     # everything from the rent on
    s = re.split(r'\s*:\s+(?=[A-Za-z])', s)[0]      # "2481 Crotona Avenue: Studio" 
    s = re.sub(r'\s+(?:\d{1,4}\s+){2,}.*$', '', s)  # trailing numeric columns
    return s.strip(" ,-·|")[:80]


def board_link(page_url, address):
    """The agent's board, scrolled to this apartment.

    When an agent publishes no page per unit (Taxace NY, Clinton Management,
    K&G Upright) the board is the only honest link — but a board of 32 units
    with nothing pointing at the right one is a hunt. A text fragment
    (`#:~:text=`, Safari 16.1+, every Chromium) scrolls to and highlights the
    first match on the page; the number plus the first street word ("1952
    Anthony") is distinctive on a board and survives the punctuation the agent
    prints around it. A browser that ignores fragments simply opens the board.
    """
    m = re.match(r'\s*(\d+[\w-]*\s+[A-Za-z0-9]+)', address or "")
    base = page_url.split("#", 1)[0]
    if not m:
        return base
    return base + "#:~:text=" + urllib.parse.quote(m.group(1), safe="")


def parse_card(c, agent, page_url):
    """A raw DOM candidate -> a listing record, or None if it isn't one."""
    lines = c["lines"]
    blob_all = " \n".join(lines)
    if CLOSED.search(blob_all) or FOR_SALE.search(blob_all):
        return None
    addr_i = next((i for i, l in enumerate(lines)
                   if ADDRISH.match(l) and not NOT_A_STREET.match(l) and len(l) < 90), None)
    if addr_i is None:
        return None
    address = clean_address(c.get("addr") or lines[addr_i])
    # Angular boards (afny.org, iaffordny.com) print no street on its own line —
    # the address is inside the headline and the only address-shaped line left
    # is the unit-type list. Take the headline rather than dropping the card.
    if UNIT_TYPE.match(address):
        heading = re.sub(r'\s+', ' ', c.get("heading") or "").strip()
        if len(heading) < 8 or is_generic_title(heading):
            return None
        address = clean_address(heading)
    # The building's name, when the site prints one above the address.
    title = ""
    if addr_i > 0:
        cand = re.sub(r'\s+', ' ', lines[addr_i - 1]).strip(" .·|-:")
        # "Greenpoint Central Apartments - 65 Dupont Street": the name is the
        # part before the street the extractor pulled out onto its own line.
        cand = re.split(r'\s*(?:[-–—:|(]|\baka\b|\bat\b|\bfor rent:?)\s*(?=\d)', cand, maxsplit=1, flags=re.I)[0].strip(" .·|-:(")
        if (3 < len(cand) < 70 and not ADDRISH.match(cand) and not MONEY.search(cand)
                and not is_generic_title(cand)):
            title = cand
    blob = " \n".join(lines)
    kind, low, high = classify_money(amounts_in(blob), blob)
    um = UNITS.search(blob)
    bm = BEDS.search(blob)
    sm = next((m for m in map(UNIT_SIZE.search, lines) if m), None)
    beds = (bm.group(1).lower() if bm else
            ("studio" if sm.group(1).lower() in ("0", "studio") else sm.group(1)) if sm else
            "studio" if STUDIO_ALONE.search(blob) else None)
    zm = ZIP.search(address) or ZIP.search(blob)
    zipcode = zm.group(1) if zm else None
    # The listing's own link often names the borough when the card only says
    # "New York" (MNS: /details/240428/rental/morris+heights/bronx was filed
    # under Manhattan, 2026-10-04) — read it before the Manhattan fallback.
    from urllib.parse import unquote
    url_words = re.sub(r"[+\-/_]", " ", unquote(c.get("href") or ""))
    boro = borough_of(address, blob + " \n" + url_words, zipcode)
    return {
        "agent": agent,
        "agent_page": page_url,
        "title": title,
        "address": address,
        "borough": boro,
        "zip": zm.group(1) if zm else None,
        "money_kind": kind,
        "money_low": low,
        "money_high": high,
        # What one person may earn, when the agent breaks it out by household
        # size. The tile falls back to this when there is no rent to show.
        "income_1p_max": one_person_income(lines),
        "units": int(um.group(1)) if um else None,
        "beds": beds,
        "_available": bool(AVAILABLE.search(blob)),
        "on_hold": any(ON_HOLD.search(l) for l in lines[:addr_i + 1]) or None,
        "href": c["href"] or board_link(page_url, address),
        # Whether that link is the apartment or just the board it sits on. The
        # tile says which, because "Apply on their site" pointing at a grid of
        # 35 other apartments is a promise the link doesn't keep.
        "href_kind": "listing" if c["href"] else "agent_page",
        "probe": c.get("probe"),
        "image_src": c["img"] if (c.get("imgW") or 0) >= 240 else None,
        # The card's own text, for jev_review(). Never published.
        "_card": [re.sub(r'\s+', ' ', l).strip() for l in lines if l.strip()][:30],
        "_amounts": amounts_in(blob),
    }


def addr_words(address):
    """The tokens of an address distinctive enough to recognise it elsewhere."""
    toks = [w for w in re.split(r'[^a-z0-9]+', address.lower()) if len(w) > 2]
    return [w for w in toks if not w.isdigit()], (re.match(r'\s*(\d+[\w-]*)', address) or [""])[0].strip().lower()


def looks_like(address, text):
    """Does this page look like it is about this address?

    The check that makes clicking safe. A click resolves to whatever the site
    navigates to, and if the grid re-rendered between tagging and pressing, that
    is a different apartment — a confidently wrong link, which is worse than the
    board it replaced. So the destination has to name the building.
    """
    words, num = addr_words(address)
    low = text.lower()
    hits = sum(1 for w in words[:6] if w in low)
    return hits >= 2 or (hits >= 1 and num and num in low)


def resolve_by_click(page, records, page_url, limit=30):
    """Cards with no link anywhere: press one and see where the site goes.

    afny.org and iaffordny.com render their boards as an Angular grid — the card
    is a bare <div id="project-3399348"> with no anchor in it, above it, or
    anywhere near it, and the router turns a click into /re-rentals/3399348.
    There is no href in the DOM to find, so pressing the card is the only way to
    learn the apartment's URL. Six of the site's tiles pointed at the board they
    came from because of this.

    Each click is verified against the address and rolled back, and the whole
    thing is best-effort: anything unexpected leaves the record on its board.
    The cap was 10 until 2026-10-22, when iAfford's board had 15 tiles and the
    last ones (465 West 163, 654 Madison) stayed on the board with no income;
    each click is ~4 s, so 30 costs about two minutes on a full board.
    """
    todo = [r for r in records if r["href_kind"] == "agent_page" and r.get("probe")][:limit]
    fixed = 0
    for rec in todo:
        sel = f'[data-fac-probe="{rec["probe"]}"]'
        try:
            if not page.query_selector(sel):
                page.evaluate(EXTRACT_JS)          # a back-navigation re-rendered the grid
                if not page.query_selector(sel):
                    continue
            page.click(sel, timeout=5000)
            page.wait_for_timeout(2500)
            dest, body = page.url, page.evaluate("() => document.body.innerText")[:4000]
            if dest.rstrip("/") != page_url.rstrip("/") and looks_like(rec["address"], body):
                rec["href"] = dest
                rec["href_kind"] = "listing"
                fixed += 1
            if page.url != page_url:
                page.go_back(wait_until="domcontentloaded", timeout=20000)
                page.wait_for_timeout(1500)
        except Exception:
            # A click that misfires must not cost the rest of the board. Get
            # back to the grid if we can and move on.
            try:
                if page.url != page_url:
                    page.goto(page_url, wait_until="domcontentloaded", timeout=30000)
                    page.wait_for_timeout(2500)
            except Exception:
                return fixed
    return fixed


# ---------------------------------------------------------- text-block boards
# Tax Solute's Google Site (affordablelivingnyc.com) lays a card out as a photo
# and two or three separate text boxes, and the DOM pass ties only the first
# (name + "Brooklyn, NY") to the card. Six of its buildings, both new
# lease-ups among them, then had no rent or size and were dropped as "a link,
# not an apartment" (owner, 2026-12-03: "Why don't we see all the apartments
# available or lease up ones in our app?"); 3128 Bailey Ave was never a card
# at all. The page's own text is in order, one building after another:
#   <name>  /  <place>, NY  /  Unit Size: …  /  Household size: …
#   Rent: $… — or, on a lease-up, "INCOME GUIDELINES - 2 BED, $4,244", where
#   the amount is that size's rent  /  income per household  /  Download application
# Pages marked "text_blocks" in rerental_pages.json have their cards filled in
# from those blocks, and a block no card matched becomes a card of its own.
TB_PLACE = re.compile(r"^[A-Za-z][A-Za-z .']*\s*,\s*NY\b")
TB_SIZE = re.compile(r"^Unit Size\s*:", re.I)
TB_END = re.compile(r"^Download application\b", re.I)
TB_LEASEUP = re.compile(r"INCOME GUIDELINES\s*[-\u2013\u2014]\s*([^,$]+?)\s*,\s*(\$[\d,]+(?:\.\d\d)?)", re.I)
TB_KEY = re.compile(r"(\d[\d-]*)\s+([A-Za-z0-9]+)")


def text_blocks(text):
    """The page's text -> one list of lines per building, its name first."""
    lines = [l for l in (re.sub(r"\s+", " ", x).strip() for x in (text or "").split("\n")) if l]
    starts = [i for i in range(len(lines) - 2)
              if TB_PLACE.match(lines[i + 1]) and TB_SIZE.match(lines[i + 2]) and not TB_PLACE.match(lines[i])]
    out = []
    for n, i in enumerate(starts):
        body = lines[i:starts[n + 1] if n + 1 < len(starts) else len(lines)]
        ends = [k for k, l in enumerate(body) if TB_END.match(l)]
        if ends:
            body = body[:ends[0]]          # the next card's status badge sits after this
        body = [TB_LEASEUP.sub(lambda m: f"{m.group(1).strip()} rent: {m.group(2)}", l) for l in body]
        out.append(body)
    return out


def _tb_key(s):
    m = TB_KEY.search(s or "")
    return f"{m.group(1)} {m.group(2).lower()}" if m else None


def merge_text_blocks(cands, blocks, page_url):
    """Cards with no money get the rest of their building's block; blocks no
    card matched are added as cards (no photo: a guessed one is worse)."""
    by = {}
    for b in blocks:
        k = _tb_key(b[0])
        if k:
            by[k] = by[k] + b[1:] if k in by else list(b)   # one building, two unit cards
    used = set()
    for c in cands:
        c["lines"] = [TB_LEASEUP.sub(lambda m: f"{m.group(1).strip()} rent: {m.group(2)}", l) for l in c["lines"]]
        k = _tb_key(c.get("addr")) or _tb_key(c.get("heading"))
        if k not in by:
            continue
        used.add(k)
        # A card with no rent line gets the rest of its block (532 Neptune's
        # card had its lease-up rent heading but nothing that said "rent").
        if not any(re.search(r"\brent\b", l, re.I) for l in c["lines"]):
            have = set(c["lines"])
            c["lines"] = list(c["lines"]) + [l for l in by[k][1:] if l not in have]
    for k, b in by.items():
        if k in used:
            continue
        head = b[0]
        m = re.search(r"(\d[\d-]*\s+.+)$", head)
        cands.append({"len": len(" ".join(b)), "addr": (m.group(1) if m else head).strip(),
                      "heading": head, "lines": b, "href": page_url,
                      "img": None, "imgW": 0, "imgH": 0, "probe": None})
    return cands


def sweep(pages, only=None):
    from playwright.sync_api import sync_playwright
    out, errors = [], {}
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        ctx = browser.new_context(viewport={"width": 1280, "height": 1600}, user_agent=UA)
        for name, meta in pages.items():
            if only and only.lower() not in name.lower():
                continue
            if meta.get("waitlist") or meta.get("sale_only"):
                continue          # a wait list (or a co-op sale) has no apartment to rent
            if meta.get("feed") or meta.get("tiles_feed") or name in WP_BOARDS:
                continue          # JSON sources: rerental_feeds, see feed_sweep()
            page = ctx.new_page()
            try:
                opts = {"cardMax": meta.get("card_max"), "cardLines": meta.get("card_lines"),
                        "stopAt": meta.get("stop_at"), "names": meta.get("names")}
                cands = []
                # "also": the agent's other availability pages (MHANY posts
                # re-rentals on one page and leasing buildings on another).
                # Only the main page's tiles get resolve_by_click below; the
                # others link their own page, scrolled to the building.
                for url in [meta["url"]] + list(meta.get("also") or []):
                    page.goto(url, wait_until="domcontentloaded", timeout=45000)
                    page.wait_for_timeout(3500)
                    for _ in range(5):            # several lazy-load the grid on scroll
                        page.mouse.wheel(0, 1600)
                        page.wait_for_timeout(700)
                    page.wait_for_timeout(1200)
                    got = page.evaluate(EXTRACT_JS, opts)
                    if meta.get("text_blocks"):
                        got = merge_text_blocks(got, text_blocks(page.evaluate(
                            "document.body ? document.body.innerText : ''")), url)
                    # "frames": listings drawn inside embedded frames (LARRIS's
                    # GoDaddy board puts each one in an about:srcdoc iframe).
                    if meta.get("frames"):
                        for fr in page.frames[1:]:
                            try:
                                more = fr.evaluate(EXTRACT_JS, opts)
                            except Exception:
                                continue
                            for c in more:
                                c["probe"] = None
                            got += more
                    # "pager": a board paged by script, not by URL (MGNY: 22
                    # listings, 9 a page, page 1 was all we read until
                    # 2026-10-28). Click each page button in turn.
                    if meta.get("pager"):
                        n = page.locator(meta["pager"]).count()
                        for i in range(1, min(n, 10)):
                            page.locator(meta["pager"]).nth(i).click()
                            page.wait_for_timeout(2500)
                            got += page.evaluate(EXTRACT_JS, opts)
                    for c in got:
                        c["_from"] = url
                        if url != meta["url"] or meta.get("pager"):
                            c["probe"] = None     # resolve_by_click needs the card on screen
                    cands += got
                if meta.get("also") or meta.get("pager"):
                    # Last page loaded is not the board resolve_by_click expects.
                    page.goto(meta["url"], wait_until="domcontentloaded", timeout=45000)
                    page.wait_for_timeout(3000)
                seen, found = set(), []
                for c in cands:
                    rec = parse_card(c, name, c.get("_from") or meta["url"])
                    if not rec:
                        continue
                    # "available": the page itself says it is taking
                    # applications for the buildings it lists, which carry no
                    # rent of their own (Reclaim HDFC, East Village Homes).
                    if meta.get("available") or (meta.get("also_available") and c.get("_from") != meta["url"]):
                        rec["_available"] = rec["_vouched"] = True
                    if meta.get("link") == "board":
                        # The card's own links are known to be wrong for this
                        # board (Sterling23's "StreetEasy" button opens a
                        # different building in Astoria): send people to the
                        # board, scrolled to the apartment, instead.
                        rec["href"] = board_link(meta["url"], rec["address"])
                        rec["href_kind"] = "agent_page"
                        rec["probe"] = None
                    k = re.sub(r'[^a-z0-9]', '', rec["address"].lower())[:24]
                    if not k or k in seen:
                        continue
                    seen.add(k)
                    found.append(rec)
                # One photo on two buildings is the wrong photo on at least one
                # of them: Tax Solute's Google Sites grid lays photos out apart
                # from the text, and 597 Grand showed 260 Knickerbocker's
                # (2026-10-23). No photo beats someone else's building.
                srcs = collections.Counter(r["image_src"] for r in found if r["image_src"])
                for rec in found:
                    if srcs[rec["image_src"]] > 1:
                        rec["image_src"] = None
                resolve_by_click(page, found, meta["url"])
                for rec in found:
                    rec.pop("probe", None)
                out.extend(found)
            except Exception as e:
                errors[name] = f"{type(e).__name__}: {str(e)[:70]}"
            finally:
                try:
                    page.close()
                except Exception:
                    pass
        browser.close()
    return out, errors


def feed_sweep(pages, only=None):
    """The sources that publish JSON (rerental_feeds): no browser, same records.

    Kept out of sweep() so a feed never waits on Playwright and a browser that
    will not launch never costs the feeds. Errors are per source, like sweep().
    """
    import rerental_feeds
    out, errors = [], {}
    for name, meta in pages.items():
        if only and only.lower() not in name.lower():
            continue
        if name in WP_BOARDS and not meta.get("waitlist"):
            # WordPress boards (Reside) over REST, as the alerts read them.
            try:
                out.extend(rerental_feeds.wp_records(name, WP_BOARDS[name], meta.get("url") or WP_BOARDS[name]["site"]))
            except rerental_feeds.FeedError as e:
                errors[name] = str(e)
            except Exception as e:  # noqa: BLE001 — one source must not cost the others
                errors[name] = f"{type(e).__name__}: {str(e)[:70]}"
            continue
        if not (meta.get("feed") or meta.get("tiles_feed")) or meta.get("waitlist"):
            continue
        recs, err = rerental_feeds.feed_records(name, meta)
        if err:
            errors[name] = err
        out.extend(recs)
    return out, errors


def office_addresses():
    """The agents' own office addresses, which every one of these sites prints
    in the footer where it reads exactly like a listing."""
    try:
        agents = json.load(open(os.path.join(DATA, "marketing_agents.json")))["agents"]
    except (FileNotFoundError, ValueError, KeyError):
        return set()
    out = set()
    for a in agents:
        addr = (a.get("address") or "").lower()
        m = re.match(r'\s*(\d+[\w-]*)\s+([a-z0-9.\'-]+)', addr)
        if m:
            out.add(f"{m.group(1)} {m.group(2)}")
    return out


# Market-rate units that an agent posts on its affordable board. MNS listed
# Loden, 54 Crown St unit 1221, at $5,292 for a 2-bed (2026-11-08), and
# owner-subscribed alerts sent it out as a re-rental. The unit's own page reads
# "Brand New Luxury ... 2 months free on a 14 month lease. Net rent
# advertised". A regulated rent is a legal rent, never a net-effective one, and
# the building's 2025 lottery topped out at 130% AMI ($4,738 for a 2-bed).
NET_RENT = re.compile(r"\bnet\s+(?:effective\s+)?rent\b|\bnet[- ]effective\b", re.I)
# HPD's 2025 chart at 165% AMI, the highest band any HPD/HDC program
# rents at (nyc.gov/site/hpd/services-and-information/area-median-income.page).
# A rent above it for the size is not an income-restricted apartment. With no
# size given, the 3-bed figure is the ceiling.
MAX_AFFORDABLE_RENT = {"studio": 4678, "1": 5011, "2": 6014, "3": 6950}


def market_rate(rec):
    """Why `rec` is a market-rate apartment, or None. Reads the listing page's
    own text (deal_src) and the card."""
    page = " \n".join([rec.get("deal_src") or ""] + (rec.get("_card") or []))
    if NET_RENT.search(page):
        return "net rent"
    if rec.get("money_kind") == "rent" and rec.get("money_low"):
        cap = MAX_AFFORDABLE_RENT.get(str(rec.get("beds") or "").lower(), MAX_AFFORDABLE_RENT["3"])
        if rec["money_low"] > cap:
            return f"rent ${rec['money_low']:,} over the 165% AMI ceiling"
    return None


def is_real_listing(rec, offices):
    """Filter the noise the DOM pass inevitably picks up."""
    a = rec["address"].lower()
    m = re.match(r'\s*(\d+[\w-]*)\s+([a-z0-9.\'-]+)', a)
    if m and f"{m.group(1)} {m.group(2)}" in offices:
        return False                                   # the agent's own office
    if NOT_A_STREET.match(a):
        return False
    if len(rec["address"]) < 8:
        return False
    if not re.search(r'[a-z]{3}', a):
        return False
    # A tile with no money and no unit count is a link, not an apartment.
    if (rec["money_kind"] is None and rec["units"] is None and rec["beds"] is None
            and not rec.get("_available")):
        return False
    return True


# WordPress (Rockrose, MGNY, most agents) serves resized copies named
# "photo-768x503.jpg" next to the original "photo.jpg". The tile copy is made
# from the original when it exists, so it is downscaled instead of an upscaled
# thumbnail (2026-10-03: the first TikTok videos came out pixelated from
# exactly these 682-768 px thumbnails).
WP_SIZE = re.compile(r"-\d{2,4}x\d{2,4}(?=\.(?:jpe?g|png|webp)(?:\?|$))", re.I)
IMG_LARGE_W = 1600          # kept beside the tile copy for share cards and videos
IMG_LOWRES_W = 400          # narrower originals are flagged and never lead a banner


def fetch_best_image(url):
    """(tile bytes, ext, original width, large bytes or None), trying the
    full-size original before the URL as given."""
    for u in dict.fromkeys([WP_SIZE.sub("", url), url]):
        raw, ext = fetch_image(u, shrink=False)
        if raw:
            w = image_width(raw)
            small, sext = shrink_image(raw, ext)
            large = None
            if w and w > IMG_MAX_W:
                large, _ = shrink_image(raw, ext, max_w=IMG_LARGE_W)
            return small, sext, w, large
    return None, None, None, None


def image_width(data):
    try:
        from PIL import Image
        import io
        return Image.open(io.BytesIO(data)).width
    except Exception:
        return None


def fetch_image(url, timeout=20, shrink=True):
    """Download the agent's photo. Bytes, not a hotlink.

    Hotlinking would spend their bandwidth on every visitor and break the tile
    the day they move a file. Re-hosting costs a few KB and stays fixed.
    """
    try:
        req = urllib.request.Request(url, headers={"User-Agent": UA, "Referer": "https://findacrib.com/"})
        with urllib.request.urlopen(req, timeout=timeout) as r:
            ctype = (r.headers.get("Content-Type") or "").split(";")[0].strip().lower()
            if not ctype.startswith("image/"):
                return None, None
            data = r.read(3_000_000 + 1)
    except Exception:
        return None, None
    if len(data) > 3_000_000 or len(data) < 900:
        return None, None
    ext = {"image/jpeg": ".jpg", "image/png": ".png", "image/webp": ".webp",
           "image/gif": ".gif"}.get(ctype)
    if not ext:
        return None, None
    return shrink_image(data, ext) if shrink else (data, ext)


# The tile shows the photo at ~360 px wide, and the agents publish it at
# whatever their CMS holds — 1600 px PNGs of 0.5-1.3 MB were the norm, and
# a phone decodes each one into 5+ MB of bitmap for every tile in the list.
# That is the same memory budget the map crash of 2026-09-06 came out of.
IMG_MAX_W = 800
IMG_QUALITY = 80


def shrink_image(data, ext, max_w=None):
    """Re-encode a listing photo as a JPEG no wider than IMG_MAX_W.

    GIFs and anything Pillow cannot read pass through unchanged (a broken
    image is the source's problem, and Pillow is optional on the droplet).
    """
    if ext == ".gif":
        return data, ext
    try:
        from PIL import Image, ImageOps
        import io
        im = Image.open(io.BytesIO(data))
        im = ImageOps.exif_transpose(im)
        cap = max_w or IMG_MAX_W
        if im.width > cap:
            im = im.resize((cap, max(1, round(im.height * cap / im.width))), Image.LANCZOS)
        if im.mode not in ("RGB", "L"):
            im = im.convert("RGB")
        out = io.BytesIO()
        im.save(out, "JPEG", quality=IMG_QUALITY, optimize=True, progressive=True)
        small = out.getvalue()
        if len(small) < len(data):
            return small, ".jpg"
        return data, ext
    except Exception:
        return data, ext


def save_images(records, apply_changes):
    """Re-host each listing photo under featured/img/. Returns how many stuck.

    Each photo that lands is also measured for sky (photo_kind), because the
    app's Search banner may only lead with the outside of a building. Since
    2026-10-03 the original's width is kept (img/meta.json): a photo under
    IMG_LOWRES_W is flagged image_lowres and never leads a banner, and a
    1600 px copy (<name>_l.jpg, image_large) is kept for share cards/videos.
    """
    if apply_changes:
        os.makedirs(IMGDIR, exist_ok=True)
    on_disk = {}
    for f in (os.listdir(IMGDIR) if os.path.isdir(IMGDIR) else []):
        if f.endswith("_l.jpg") or f == "meta.json":
            continue
        on_disk.setdefault(f.split(".")[0], f)
    meta_path = os.path.join(IMGDIR, "meta.json")
    try:
        meta = json.load(open(meta_path))
    except Exception:
        meta = {}
    kept = 0
    kinds = {}          # file name -> is_exterior, measured once per run
    for rec in records:
        src = rec.pop("image_src", None)
        rec["_lead_src"] = WP_SIZE.sub("", src.split("?")[0]) if src else None
        rec["image"] = None
        rec["image_exterior"] = False
        if not src:
            continue
        name = hashlib.sha1(src.encode()).hexdigest()[:16]
        # Photos saved before 2026-10-03 have no meta entry: fetch them once
        # more so the tile copy comes from the original and gets a large copy.
        if name in on_disk and (meta.get(name) or {}).get("v") != 2 and apply_changes:
            data, ext, w, large = fetch_best_image(src)
            if data:            # only replace the old photo once the new one is in hand
                old = on_disk.pop(name)
                try:
                    os.remove(os.path.join(IMGDIR, old))
                except OSError:
                    pass
                with open(os.path.join(IMGDIR, name + ext), "wb") as f:
                    f.write(data)
                if large:
                    with open(os.path.join(IMGDIR, name + "_l.jpg"), "wb") as f:
                        f.write(large)
                on_disk[name] = name + ext
                meta[name] = {"w": w, "large": bool(large), "v": 2}
            else:
                meta.setdefault(name, {})["v"] = 2      # keep the old copy; don't retry daily
        if name not in on_disk:
            if not apply_changes:
                rec["image"] = "(would fetch)"
                kept += 1
                continue
            data, ext, w, large = fetch_best_image(src)
            if not data:
                continue
            with open(os.path.join(IMGDIR, name + ext), "wb") as f:
                f.write(data)
            if large:
                with open(os.path.join(IMGDIR, name + "_l.jpg"), "wb") as f:
                    f.write(large)
            on_disk[name] = name + ext
            meta[name] = {"w": w, "large": bool(large), "v": 2}   # v2: fetched original-first
        m = meta.get(name)
        if m is None:      # a photo from before 2026-10-03: measure the tile copy
            m = meta[name] = {"w": image_width(open(os.path.join(IMGDIR, on_disk[name]), "rb").read()) if apply_changes else None,
                              "large": False}
        rec["image"] = "/featured/img/" + on_disk[name]
        rec["image_w"] = m.get("w")
        rec["image_lowres"] = bool(m.get("w") and m["w"] < IMG_LOWRES_W)
        if m.get("large"):
            rec["image_large"] = "/featured/img/" + name + "_l.jpg"
        rec["image_exterior"] = exterior(on_disk[name], kinds) and not rec["image_lowres"]
        kept += 1
    for rec in records:
        save_gallery(rec, on_disk, meta, apply_changes)
    if apply_changes:
        live = {os.path.basename(r["image"]).split(".")[0] for r in records if r.get("image")}
        live |= {os.path.basename(u).split(".")[0] for r in records for u in (r.get("images") or [])}
        with open(meta_path, "w") as f:
            json.dump({k: v for k, v in meta.items() if k in live}, f)
    return kept


# ---------------------------------------------------------------- gallery
# Swipeable photos on a re-rental (owner, 2026-10-04: "are we able to have
# users swipe left and right through the pictures of the building?"). Each
# listing that has its own page is opened once a run and its large photos
# collected; save_images re-hosts up to GALLERY_MAX of them beside the lead
# photo as rec["images"].
GALLERY_MAX = 8
GALLERY_MIN_W = 600          # narrower than this is a thumbnail, icon or badge
GALLERY_SKIP = ("logo", "icon", "sprite", "avatar", "favicon", ".svg", "badge", "equal-housing",
                "ehol", "wheelchair", "og-default", "rent", "income", "chart", "table", "map")
GALLERY_JS = r"""() => {
  const out = [], seen = new Set();
  const add = (u, w) => { if (!u || u.startsWith('data:')) return;
    try { u = new URL(u, location.href).href } catch (e) { return }
    if (seen.has(u)) return; seen.add(u); out.push({u, w: w || 0}); };
  for (const i of document.images) {
    let best = i.currentSrc || i.src;
    const ss = i.getAttribute('srcset') || i.getAttribute('data-srcset') || '';
    if (ss) { const c = ss.split(',').map(s => s.trim().split(/\s+/)).filter(p => p[0])
                .map(p => [p[0], parseInt(p[1]) || 0]).sort((a, b) => b[1] - a[1]);
              if (c.length) best = c[0][0]; }
    add(i.getAttribute('data-src') || i.getAttribute('data-lazy-src') || best, i.naturalWidth);
  }
  for (const el of document.querySelectorAll('[style*="background-image"]')) {
    const m = /url\(["']?([^"')]+)/.exec(el.getAttribute('style') || ''); if (m) add(m[1], el.clientWidth);
  }
  return out;
}"""


def gallery_pick(cands, address):
    """The listing's own photos from everything on its page.

    Pages also carry the agent's logo, badges, rent-table images and photos
    of *other* listings (MGNY's 111 Willoughby page shows 1025 Willoughby).
    When two or more filenames carry the building's house number, only those
    are kept; opaque names (CDN ids) are kept as found, in page order.
    """
    num = (re.match(r"\s*(\d+(?:-\d+)?)", address or "") or [None, None])[1]
    keep = []
    for c in cands:
        u = c["u"]; name = urllib.parse.unquote(u.split("?")[0].rsplit("/", 1)[-1]).lower()
        if not re.search(r"\.(jpe?g|png|webp)$", name) and "googleusercontent" not in u and "/image" not in u.lower():
            continue
        if any(k in name for k in GALLERY_SKIP):
            continue
        if c.get("w") and c["w"] < GALLERY_MIN_W:
            continue
        keep.append(u)
    if num:
        mine = [u for u in keep if re.search(r"(?<!\d)" + re.escape(num.split("-")[0]) + r"(?!\d)",
                                              urllib.parse.unquote(u.rsplit("/", 1)[-1]))]
        if len(mine) >= 2:      # one match is a thumbnail/hero, not a naming scheme (iAfford)
            keep = mine
    seen, out = set(), []
    for u in keep:
        k = WP_SIZE.sub("", u.split("?")[0])
        if k not in seen:
            seen.add(k); out.append(u)
    return out[:GALLERY_MAX + 1]


def gallery_sweep(records):
    """Open each listing's own page once and note its photos (gallery_src)."""
    # A page shared by several listings (Tax Solute's one Google Sites page
    # for all nine) holds every building's photos: no gallery from it.
    pages = {}
    for r in records:
        if r.get("href"):
            pages.setdefault(r["href"].split("#")[0], []).append(r)
    # A record that brought its own gallery (WordPress boards, rerental_feeds
    # .wp_records) is not opened again.
    todo = [r for r in records if r.get("href_kind") == "listing" and r.get("href")
            and len(pages[r["href"].split("#")[0]]) == 1 and not r.get("gallery_src")]
    if not todo:
        return 0
    try:
        from playwright.sync_api import sync_playwright
    except ImportError:
        return 0
    found = 0
    with sync_playwright() as pw:
        browser = pw.chromium.launch()
        page = browser.new_context(viewport={"width": 1280, "height": 1600}, user_agent=UA).new_page()
        for rec in todo:
            try:
                page.goto(rec["href"], wait_until="domcontentloaded", timeout=40000)
                # JavaScript galleries (iAfford, C+C) fill in seconds after
                # the page: wait for two big photos, up to 15 s.
                try:
                    page.wait_for_function("[...document.images].filter(i => i.naturalWidth >= 600).length >= 2", timeout=15000)
                except Exception:
                    pass
                page.wait_for_timeout(1500)
                for _ in range(3):                 # lazy galleries load on scroll
                    page.mouse.wheel(0, 1500); page.wait_for_timeout(400)
                rec["gallery_src"] = gallery_pick(page.evaluate(GALLERY_JS), rec.get("address"))
                # The page's words, for its move-in deal (rerental_deals.attach).
                # Not a "#:~:text=" link: that is a board of other buildings.
                if "#" not in rec["href"]:
                    rec["deal_src"] = page.evaluate("document.body ? document.body.innerText.slice(0, 40000) : ''")
                found += bool(rec["gallery_src"])
            except Exception:
                continue
        browser.close()
    return found


def ahash(path):
    """8x8 average hash, to catch one photo served at two addresses."""
    try:
        from PIL import Image
        im = Image.open(path).convert("L").resize((8, 8))
        px = list(im.getdata()); avg = sum(px) / 64
        return sum(1 << i for i, v in enumerate(px) if v > avg)
    except Exception:
        return None


def same_photo(h, hashes):
    return h is not None and any(o is not None and bin(h ^ o).count("1") <= 6 for o in hashes)


def save_gallery(rec, on_disk, meta, apply_changes):
    """Re-host the extra photos; rec["images"] = lead photo first, then these.

    Since 2026-11-21 each gallery photo also keeps its 1600 px copy, as the
    lead photo does, and rec["images_large"] lists them beside rec["images"]
    (None where the original was no wider than the tile copy): the app's
    full-screen gallery zooms in, and an 800 px photo is soft before it is
    even enlarged. A photo saved before that is fetched once more for its
    large copy (meta "lv"), never daily.
    """
    srcs = rec.pop("gallery_src", None) or []
    lead_src = rec.pop("_lead_src", None)
    images = [rec["image"]] if rec.get("image") else []
    larges = [rec.get("image_large")] if rec.get("image") else []
    hashes = [ahash(os.path.join(IMGDIR, os.path.basename(rec["image"])))] if rec.get("image") and apply_changes else []
    for src in srcs:
        if len(images) >= GALLERY_MAX:
            break
        key = WP_SIZE.sub("", src.split("?")[0])
        if key == lead_src:
            continue                               # the lead photo, already first
        name = "g" + hashlib.sha1(key.encode()).hexdigest()[:15]
        if name not in on_disk:
            if not apply_changes:
                continue
            data, ext, w, large = fetch_best_image(src)
            if not data or (w and w < GALLERY_MIN_W):
                continue
            with open(os.path.join(IMGDIR, name + ext), "wb") as f:
                f.write(data)
            if large:
                with open(os.path.join(IMGDIR, name + "_l.jpg"), "wb") as f:
                    f.write(large)
            on_disk[name] = name + ext
            meta[name] = {"w": w, "large": bool(large), "v": 2, "lv": 1}
        elif apply_changes and not (meta.get(name) or {}).get("lv"):
            _data, _ext, _w, large = fetch_best_image(src)
            if large:
                with open(os.path.join(IMGDIR, name + "_l.jpg"), "wb") as f:
                    f.write(large)
            m = meta.setdefault(name, {})
            m["large"] = bool(large) or bool(m.get("large"))
            m["lv"] = 1                             # asked once, whatever came back
        url = "/featured/img/" + on_disk[name]
        h = ahash(os.path.join(IMGDIR, on_disk[name])) if apply_changes else None
        if url not in images and not same_photo(h, hashes):
            images.append(url); hashes.append(h)
            larges.append("/featured/img/" + name + "_l.jpg" if (meta.get(name) or {}).get("large") else None)
    if len(images) > 1:
        rec["images"] = images
        if any(larges):
            rec["images_large"] = larges


def exterior(filename, cache):
    """Is this re-hosted photo the outside of a building? Memoised per run."""
    if filename not in cache:
        try:
            import photo_kind
            cache[filename] = photo_kind.is_exterior(os.path.join(IMGDIR, filename))
        except Exception:      # a photo that cannot be measured is not banner material
            cache[filename] = False
    return cache[filename]


def prune_images(records, apply_changes):
    """Delete re-hosted photos no listing points at any more.

    Listings turn over constantly, so without this the directory only ever
    grows — a year of daily runs holding on to every apartment that was ever
    posted, none of which is ours to keep once the tile is gone.
    """
    if not apply_changes or not os.path.isdir(IMGDIR):
        return 0
    live = {os.path.basename(r["image"]) for r in records if r.get("image")}
    live |= {os.path.basename(r["image_large"]) for r in records if r.get("image_large")}
    live |= {os.path.basename(u) for r in records for u in (r.get("images") or [])}
    live |= {os.path.basename(u) for r in records for u in (r.get("images_large") or []) if u}
    live.add("meta.json")
    gone = 0
    for f in os.listdir(IMGDIR):
        if f not in live:
            try:
                os.remove(os.path.join(IMGDIR, f))
                gone += 1
            except OSError:
                pass
    return gone


# TypeSafe's Jev model reads each card the way a person would and answers three
# typed questions. The regexes above stay in charge; Jev only vetoes a card
# (closed, or not an apartment at all) or settles the money label when it is
# confident. ~60 cards a day at ~600 input tokens is well under a cent. With no
# TYPESAFE_API_KEY or no SDK the tiles build exactly as before.
JEV_DROP_BELOW = 0.15      # noul: "still open" / "is an apartment" under this -> drop
# Asked about ONE figure, never "the amounts": a card that prints a rent and
# six income-band lines reads as mostly income, and a whole-card question hid
# eight real rents on its first run (2026-09-22).
JEV_RENT_YES, JEV_RENT_NO = 0.85, 0.1


def rent_question(amount):
    from typesafe_sdk import Noul
    return Noul(instructions=f"${amount:,} is the monthly rent for this apartment "
                             f"(not an income limit, fee or deposit)")


# Pinned Jev (owner, 2026-11-12); keep equal to ai_gateway.JEV_MODEL. This
# script runs from the docroot cron without the API's modules, so it carries
# its own copy; tests/test_featured_parse.py checks the two agree.
JEV_MODEL = "jev-1.14.0"


def jev_questions():
    from typesafe_sdk import Noul
    return {
        "open": Noul(instructions="Someone could still apply for this apartment today: it is not "
                                  "marked leased, rented, closed, filled, or a closed waitlist"),
        "listing": Noul(instructions="This text describes a specific apartment or building for rent, "
                                     "not an office, a navigation menu, a news post or a table header"),
    }


def jev_review(records):
    """Drop the cards Jev is sure are dead or not apartments; fix the money label.

    Returns (records, changes) where changes is a list of human-readable lines.
    """
    if not os.environ.get("TYPESAFE_API_KEY"):
        return records, ["jev: skipped (no TYPESAFE_API_KEY)"]
    try:
        from typesafe_sdk import TypeSafeClient
    except ImportError:
        return records, ["jev: skipped (typesafe-sdk not installed)"]
    qs, kept, changes, tokens = jev_questions(), [], [], 0
    with TypeSafeClient() as client:
        for r in records:
            rents = [x for x in r["_amounts"] if RENT_MIN <= x <= RENT_MAX]
            # The one figure the tile would show, or would start showing.
            figure = r["money_low"] if r["money_kind"] == "rent" else (min(rents) if rents and r["money_kind"] is None else None)
            ask = dict(qs, **({"rent": rent_question(figure)} if figure else {}))
            try:
                resp = client.system_one(model=JEV_MODEL, state="\n".join(r["_card"]), questions=ask)
            except Exception as e:  # noqa: BLE001 — Jev down must never cost a tile
                changes.append(f"jev: error on {r['address'][:40]}: {type(e).__name__}")
                kept.append(r)
                continue
            tokens += resp.usage.input_tokens
            a = resp.answers
            label = f"{r['address'][:40]} ({r['agent'][:24]})"
            if a["open"].noul < JEV_DROP_BELOW:
                changes.append(f"drop closed   {label}  open={a['open'].noul:.2f}")
                continue
            # A page we checked by hand and marked "available" is a building's
            # own site, not a unit card, and Jev reads it as "not a listing"
            # (East Village Homes: kept 2026-10-28, dropped at 0.14 on 10-29).
            # Its "closed" veto above still applies.
            if a["listing"].noul < JEV_DROP_BELOW and not r.get("_vouched"):
                changes.append(f"drop not-apt  {label}  listing={a['listing'].noul:.2f}")
                continue
            if figure:
                yes = a["rent"].noul
                # Magnitude already proves an income band (>= INCOME_FLOOR); Jev
                # only settles the small figures the regexes had to guess at.
                if r["money_kind"] is None and yes >= JEV_RENT_YES:
                    r["money_kind"], r["money_low"], r["money_high"] = "rent", min(rents), max(rents)
                    changes.append(f"money none->rent ${min(rents):,}  {label}  p={yes:.2f}")
                elif r["money_kind"] == "rent" and yes < JEV_RENT_NO:
                    r["money_kind"] = r["money_low"] = r["money_high"] = None
                    changes.append(f"money rent->hidden (${figure:,} is not rent)  {label}  p={yes:.2f}")
            kept.append(r)
    changes.append(f"jev: {len(records)} cards read, {len(records) - len(kept)} dropped, "
                   f"{tokens:,} input tokens (~${tokens * 0.042 / 1e6:.4f})")
    return kept, changes


def rank(records):
    """Order the tiles: a listing a visitor can act on beats one they can't.

    A specific rent outranks an income band, a photo outranks no photo, and
    among equals the agents rotate so one big board can't take every slot.
    """
    def score(r):
        s = 0
        if r["money_kind"] == "rent":
            s += 4
        elif r["money_kind"] == "income":
            s += 2
        if r.get("image"):
            s += 3
        # A tile whose button opens the apartment beats one that opens the board
        # and leaves the reader to find it again.
        if r.get("href_kind") == "listing":
            s += 2
        if r.get("borough"):
            s += 1
        if r.get("units"):
            s += 1
        # Someone else's application is already under review: show the
        # apartments a visitor can still apply for first.
        if r.get("on_hold"):
            s -= 8
        return -s
    by_agent = {}
    for r in sorted(records, key=score):
        by_agent.setdefault(r["agent"], []).append(r)
    # round-robin across agents
    out, agents = [], list(by_agent)
    i = 0
    while any(by_agent.values()):
        a = agents[i % len(agents)]
        if by_agent[a]:
            out.append(by_agent[a].pop(0))
        i += 1
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true", help="write featured.json + photos")
    ap.add_argument("--deploy", action="store_true",
                    help="scp the result to the droplet (run this from the laptop)")
    # The daily cron runs ON the droplet, where --deploy would be an scp to
    # itself over an ssh key it has no reason to hold. Same shape as
    # rerental_daily.py --out: write straight into the docroot instead.
    ap.add_argument("--out", help="write into this docroot directly (droplet-side)")
    ap.add_argument("--only", help="scan one agent (substring match)")
    # With --only: refresh that agent's tiles and keep everyone else's from
    # the published featured.json (the intraday runs, 2026-11-30). An agent
    # whose sweep fails keeps its old tiles rather than losing them.
    ap.add_argument("--merge", action="store_true", help="with --only: keep the other agents' tiles")
    # No cap by default: every listing the agents post goes out (owner,
    # 2026-10-28). The 60 cap had been cutting ~30 a day, HDC's 25 down to 10.
    ap.add_argument("--limit", type=int, default=None, help="max tiles to publish")
    args = ap.parse_args()

    global IMGDIR
    if args.out:
        IMGDIR = os.path.join(args.out, "featured", "img")

    pages = json.load(open(RERENTALS))["pages"]
    fed, feed_errors = feed_sweep(pages, args.only)
    if any(not m.get("feed") and not m.get("tiles_feed") and n not in WP_BOARDS and not m.get("waitlist") and
           (not args.only or args.only.lower() in n.lower()) for n, m in pages.items()):
        records, errors = sweep(pages, args.only)
    else:
        records, errors = [], {}           # --only picked a feed: no browser needed
    records += fed
    errors.update(feed_errors)
    offices = office_addresses()
    records = [r for r in records if is_real_listing(r, offices)]
    records, jev_changes = jev_review(records)
    gallery_sweep(records)
    kept = []
    for r in records:
        why = market_rate(r)
        if why:
            print(f"  market-rate, dropped: {r['agent']} {r['address']} ({why})")
        else:
            kept.append(r)
    records = kept
    # Move-in deals, only where the agent prints one (owner, 2026-10-27).
    n_deals = rerental_deals.attach(records)
    for r in records:
        for k in [k for k in r if k.startswith("_")]:
            r.pop(k)                       # _card, _amounts, _key: never published
    kept_img = save_images(records, args.apply)
    if args.merge:
        if not args.only:
            print("--merge needs --only"); return 2
        rerental_address.tidy(records)          # the new ones; the kept ones were tidied when written
        swept = {n for n in pages if args.only.lower() in n.lower()}
        failed = {n for n in swept if n in errors and not any(r["agent"] == n for r in records)}
        try:
            old = json.load(open(os.path.join(args.out, "featured.json") if args.out else OUT)).get("listings") or []
        except (OSError, ValueError):
            old = []
        records = records + [r for r in old if r.get("agent") not in swept or r.get("agent") in failed]
    records = rank(records)[:args.limit]
    dropped_img = prune_images(records, args.apply)
    # One card format: "Arris Grand · Brooklyn" / "445 Grand Avenue, Brooklyn,
    # NY 11238" (owner, 2026-10-22). After every step above that matches on
    # the agent's own address text, which stays in address_src.
    if not args.merge:
        rerental_address.tidy(records)

    today = datetime.date.today().isoformat()
    data = {"generated": today,
            "source": "HPD-approved marketing agents' own re-rental pages and NYC HDC's re-rental board",
            "count": len(records), "listings": records}

    agents = {}
    for r in records:
        agents.setdefault(r["agent"], 0)
        agents[r["agent"]] += 1
    deep = sum(1 for r in records if r.get("href_kind") == "listing")
    print(f"{len(records)} listings from {len(agents)} agents · {kept_img} with a photo"
          + f" · {deep} link to the apartment, {len(records) - deep} to the agent's board"
          + (f" · {dropped_img} stale photo(s) removed" if dropped_img else "")
          + f" · {sum(1 for r in records if r.get('deal'))} with a move-in deal ({n_deals} before ranking)")
    for r in records:
        if r.get("deal"):
            print(f"  deal  {r['address'][:40]:40} {' | '.join(p['title'] for p in r['deal']['perks'])}")
    for a, n in sorted(agents.items(), key=lambda kv: -kv[1]):
        print(f"  {n:3}  {a}")
    for a, e in errors.items():
        print(f"  ERR  {a}: {e}")
    for line in jev_changes:
        print(f"  {line}")
    money = {}
    for r in records:
        money[r["money_kind"]] = money.get(r["money_kind"], 0) + 1
    print("  money:", money)
    for r in records[:6]:
        amt = (f"{r['money_kind']} ${r['money_low']:,}" if r["money_kind"] else "no price")
        print(f"   · {r['address'][:44]:44} {amt:22} {r['agent'][:26]}")

    if not args.apply:
        print("\n(dry run — pass --apply to write featured.json and fetch photos)")
        return 0
    json.dump(data, open(OUT, "w"), indent=1, ensure_ascii=False)
    print(f"wrote {OUT}")
    if args.out:
        # Photos already went straight into the docroot via IMGDIR; only the
        # feed still has to be copied across from the checkout.
        with open(os.path.join(args.out, "featured.json"), "w") as f:
            json.dump(data, f, indent=1, ensure_ascii=False)
        print(f"wrote {os.path.join(args.out, 'featured.json')}")
    if args.deploy:
        subprocess.run(["scp", "-q", OUT, DROPLET + "featured.json"], check=True)
        if os.path.isdir(IMGDIR):
            host, root = DROPLET.split(":", 1)
            # rsync creates only the last path component, so featured/ has to
            # exist already or the whole image sync fails on a fresh droplet.
            subprocess.run(["ssh", host, "mkdir", "-p", root + "featured/img"], check=True)
            # --delete so a photo pruned locally goes from the docroot too.
            subprocess.run(["rsync", "-az", "--delete", IMGDIR + "/",
                            DROPLET + "featured/img/"], check=True)
        print("deployed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
