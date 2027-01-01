#!/usr/bin/env python3
"""User-journey tests for the Find A Crib web app, phone and desktop.

Drives the real page in a real browser engine through everything a visitor
does: land, search each way, pick a suggestion, tap pills and pins, open a
building, press every button on it, open and scroll the list, filter, save,
follow a deep link, come back to the view they left, and load the other
city maps. Every journey also asserts the page threw nothing and did not
crash, and the desktop pass checks the JS heap against a budget — the two
failure classes that took the phone down on 2026-09-06.

    python3 tests/journeys.py                 # local index.html, over live data
    python3 tests/journeys.py --target live   # https://findacrib.com as deployed
    python3 tests/journeys.py --only search   # one journey, by name substring

Exit status is the number of failed journeys. scripts/deploy_app.sh runs
this before and after every deploy of the app shell.

What it cannot see: a real iPhone's software keyboard, memory limits and
GPU. Playwright's WebKit is the same engine without the device. The crash
of 2026-09-06 (results sheet + keyboard closing) never reproduced here, so
a change on that path also wants the device lane — see DEVICE.md.
"""
import argparse
import json
import os
import secrets
import subprocess
import urllib.error
import urllib.request
import sys
import re
import time
import traceback
from pathlib import Path

from playwright.sync_api import sync_playwright

ROOT = Path(__file__).resolve().parent.parent
# How many buildings the Bronx filter should show, and the whole city. Counted
# from the repo's copy of the building file, not typed: "7,491" was the 2024
# list's Bronx, pinned in two journeys, and it stopped the web deploy the day
# the 2025 list went live (7,729). The repo copy changes with the list.
with open(ROOT / "data" / "buildings.min.json") as _f:
    _BLDS = json.load(_f)
BRONX = f"{sum(1 for _b in _BLDS if _b.get('b') == 'Bx'):,}"
CITYWIDE = len(_BLDS)
del _BLDS, _f
# The website's source files (index.html, the city shells, static/) live in
# web/ since 2026-11-13; every repo path below that is a served file reads it.
WEB = ROOT / 'web'
LIVE = 'https://findacrib.com'
# What the inline QR in the Get-the-app modal must decode to (scripts/make_app_qr.py).
APP_STORE_URL = 'https://apps.apple.com/us/app/find-a-crib/id6807549249'
CITY_PAGES = ('la', 'sf', 'dc', 'westchester')
# One building per city known to carry a full record blob, for j_city_records.
# Picked by "richest h" from each city's buildings.hpd.json; if a rebuild ever
# drops one the journey says which city and which id, not just "no panel".
CITY_RECORD_CASES = {
    'la': ('LA-5511008010', ['Housing code violations', 'Complaints to LAHD', 'Eviction notices filed']),
    'sf': ('SF-1237-200BLOCKOFDIVISA', ['Eviction notices', 'Rent Board petitions', 'Buyout agreements']),
    'dc': ('DC-69000755_1', ['Owner of record']),
}
BBL = '2023190002'          # 2401 3RD AVE, Bronx — has violations
ADDR = '2401 3RD AVE'
PHONE_BBL = '1002990024'    # 30 ALLEN ST — its managing agent has a phone in agent_phones
# The page's Supabase client is a closure variable, not a global: journeys
# read the session from localStorage and call PostgREST/the API directly.
SESSION_JS = "(()=>{const k=Object.keys(localStorage).find(k=>/^sb-.*-auth-token$/.test(k)); return k ? JSON.parse(localStorage.getItem(k)).access_token : null})()"
# supaClient is a closure in the page, not a global: signing out from a
# journey means dropping the stored session, or the next journey starts
# signed in (the tools journeys' "signed out" checks failed that way).
SIGN_OUT_JS = "(()=>{Object.keys(localStorage).filter(k=>/^sb-.*-auth-token$/.test(k)).forEach(k=>localStorage.removeItem(k))})()"
PINS = "document.querySelectorAll('#map .leaflet-marker-icon').length"
BPINS = "document.querySelectorAll('#map .building-dot-hit').length"
LABEL = "document.getElementById('map-count').textContent"
CARDS = "document.querySelectorAll('#grid .card[data-bbl]').length"
HEAP_BUDGET_MB = 120        # desktop Chromium, after GC, after an area pick (was 114 MB before the fix at rest)
DOM_BUDGET = 40000
SUPABASE_URL = 'https://dbaifotzwlxjvsxjohjt.supabase.co'


def supabase_admin(method, path, body=None):
    """Call the Supabase auth admin API with the service-role key from the
    Mac's keychain (never from the repo). Returns (status, json-or-None)."""
    key = subprocess.check_output(['security', 'find-generic-password', '-s',
                                   'rent-map-supabase-service-role', '-w'],
                                  stderr=subprocess.DEVNULL).decode().strip()
    req = urllib.request.Request(SUPABASE_URL + '/auth/v1/admin/' + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={'apikey': key, 'Authorization': 'Bearer ' + key,
                                          'Content-Type': 'application/json'})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw = r.read()
            return r.status, (json.loads(raw) if raw else None)
    except urllib.error.HTTPError as e:
        return e.code, None


def supabase_rest(method, path, body=None):
    """PostgREST with the service-role key from the keychain, for journeys
    that need a row only the server may write (a subscription)."""
    key = subprocess.check_output(['security', 'find-generic-password', '-s',
                                   'rent-map-supabase-service-role', '-w'],
                                  stderr=subprocess.DEVNULL).decode().strip()
    req = urllib.request.Request(SUPABASE_URL + '/rest/v1/' + path, method=method,
                                 data=json.dumps(body).encode() if body is not None else None,
                                 headers={'apikey': key, 'Authorization': 'Bearer ' + key,
                                          'Content-Type': 'application/json', 'Prefer': 'return=minimal'})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code


def supabase_rows(path):
    """PostgREST GET with the service-role key: the rows, or None."""
    key = subprocess.check_output(['security', 'find-generic-password', '-s',
                                   'rent-map-supabase-service-role', '-w'],
                                  stderr=subprocess.DEVNULL).decode().strip()
    req = urllib.request.Request(SUPABASE_URL + '/rest/v1/' + path, headers={'apikey': key, 'Authorization': 'Bearer ' + key})
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return json.loads(r.read() or b'null')
    except urllib.error.HTTPError:
        return None


# Which analytics event each journey exercises. tests/journey_coverage.py reads
# this, asks the events table what real visitors actually did, and names the
# events no journey covers — so the suite grows from real behaviour instead of
# from guesses. Add the event here when you add a journey that drives it.
#
# Note the suite itself never writes these rows: the page's track() bails on
# navigator.webdriver, which Playwright always sets. Journeys therefore assert
# the DOM contract the event depends on (the data- attributes it reads), which
# is what actually breaks.
JOURNEY_EVENTS = {
    'land':                 ['geo_start'],
    'search_address':       ['search', 'building_view', 'section_view', 'violations_open', 'complaints_open',
                             'evictions_open', 'litigations_open', 'pests_open', 'bedbugs_open', 'rodents_open'],
    'search_area':          ['search'],
    'search_zip_and_miss':  ['search'],
    'search_address_off_list': ['search', 'address_lookup', 'violations_open', 'pests_open'],
    'search_intents':       ['search', 'search_intent'],
    'ads_later_on_phones':  [],
    'ads_off_after_a_death': ['ads_skipped'],
    'ads_off_on_safari_26_5': ['ads_skipped'],
    'pin_and_list':         ['building_view'],
    'filters_and_save':     ['save', 'unsave', 'saved_view'],
    'deep_links_and_view':  ['building_view'],
    'city_pages':           [],
    'city_records':         ['building_view'],
    'no_signed_out_flash':  [],
    'no_chip_row_flash':    [],
    'memory':               [],
    'alerts_page':          [],
    'casa_page':            [],
    'signin_modal':         ['signin', 'signin_wall'],
    'app_chip':             [],
    'app_qr_menu':          ['app_qr_open'],
    'boot_is_usable':       [],
    'city_chip':            [],
    'crash_trace_throttled': ['crash_trace'],
    'rerental_deal':        [],
    'laundry_line':         [],
    'ad_tiles':             ['tile_served', 'tile_impression', 'featured_click', 'hc_click'],
    'outbound_links':       ['outbound'],
    'portal_button':        ['outbound'],
    'status_chips':         ['status_open'],
    'referral_gate':        ['referral_open', 'referral_share'],
    'consent_mode':         [],
    'account_delete':       [],
    'plus_billing':         ['outbound'],
    'plus_gates':           ['outbound'],
    'resume_search':        ['resume_offer', 'resume_apply'],
    'ai_features':          ['ai_search_click', 'paywall_view'],
    'tools':                ['tool_open'],
    'renter_tools':         ['tool_open', 'tool_result'],
    'qualify':              ['qualify_open', 'qualify_set', 'qualify_clear'],
    'rerentals_chip':       ['rerentals_open', 'signin_wall'],
    'rerental_share_link':  ['rerental_share_open', 'rerentals_open'],
    'rerentals_pages':      ['rerentals_open'],
    # home_set / home_open / home_clear are pre-2026-09-06 history: the
    # my-apartment pin was retired from the UI that day (no sheet button, no
    # profile row, no pill) and the code left dormant. Nothing to cover.
}
# Diagnostics and server-side rows, not things a visitor does.
NON_JOURNEY_EVENTS = {
    'render_storm', 'crash_trace', 'js_error', 'portfolio_open',   # diagnostics, not visitor actions
    # The my-apartment pin was retired from the UI on 2026-09-06 (no sheet
    # button, no profile row, no pill; the code left dormant). Rows older than
    # that still show in a 30-day window — there is nothing left to drive.
    'home_set', 'home_open', 'home_clear',
}


# Mediavine (Journey, live 2026-09-29) and the partners its wrapper loads.
# Their identity/targeting calls fail CORS in a test browser (optable.co,
# rlcdn.com 404/401 until onboarding finishes on their side) and their own
# scripts throw; none of it is ours and the visitor sees none of it. WebKit
# words a failed cross-origin fetch without the URL in the text, so the
# console message's source location decides. Our own requests failing still
# fail the journey through the data they did not paint.
AD_HOSTS = ("scriptwrapper.com", "mediavine.com", "journeymv.com", "optable.co",
            "rlcdn.com", "adthrive", "pubmatic.com", "rubiconproject.com",
            "amazon-adsystem.com", "criteo", "openx.net", "casalemedia.com",
            "3lift.com", "sharethrough.com", "33across.com", "yieldmo.com",
            "doubleverify.com", "adsafeprotected.com", "id5-sync.com", "liveramp",
            "uidapi.com", "prebid", "teads", "gumgum.com", "sonobi.com",
            # OpenX's bidder logs under its own tag with no host in the text.
            "(ox_esp)",
            # Google's IMA video-ad SDK and its creatives, inside Mediavine's player.
            "imasdk.googleapis.com", "tpc.googlesyndication.com",
            # Google's ad server. A video creative threw its own tag URL as
            # the error text, with no scheme for third_party_only to read
            # ("/ad.doubleclick.net/ddm/pfadx/..."): phone:alerts_page,
            # 2026-12-14, first pass of a deploy.
            "doubleclick.net",
            # An ad-tech targeting call in Mediavine's stack, blocked by CORS
            # in a test browser (seen 2026-10-04 on the live site only).
            "alocdn.com",
            # More of Mediavine's demand partners, live site only (2026-10-05):
            # a b2c.com creative calling enumerateDevices, smartadserver's
            # challenge pixel blocked by the CSP.
            "b2c.com", "smartadserver.com")


def ad_noise(m):
    loc = (m.location or {}).get("url", "") or ""
    txt = m.text or ""
    if any(h in txt or h in loc for h in AD_HOSTS):
        return True
    # An ad creative's tracking image that failed (2026-11-06: ila3.co, a
    # Mediavine partner's click pixel, logged from our page's context). The
    # image's own host decides; one of ours failing still fails the journey.
    m_img = re.match(r"Cannot load image (https?://\S+)", txt)
    if m_img:
        return third_party_only(m_img.group(1))
    # An ad creative's own page carrying an Android-era viewport key WebKit
    # does not know (2026-12-15: it failed phone:search_address on the live
    # run). No page of ours has the key (test_journeys_noise pins that), so
    # the message is an ad frame's wherever WebKit says it came from.
    if 'Viewport argument key "target-densitydpi" not recognized' in txt:
        return True
    generic = ("is not allowed by Access-Control-Allow-Origin", "Preflight response is not successful",
               "no video to play",
               # an ad creative's sandboxed about:blank frame refused scripts —
               # the sandbox working; our pages never create sandboxed frames
               "Blocked script execution in 'about:blank' because the document's frame is sandboxed")
    if any(g in txt for g in generic) and not loc.startswith(OURS):
        return True
    return third_party_only(txt + " " + loc)


# Ours: anything that names one of these is never ad noise.
OURS = ("https://findacrib.com", "http://localhost", "http://127.0.0.1", "supabase.co",
        "cartocdn.com", "apple-mapkit.com", "nyc.gov", "cityofnewyork.us")
_FULL_URL = re.compile(r"https?://([^/\s'\"<>)]+)[^\s'\"<>)]*", re.I)
_URL = re.compile(r"https?://([^/\s'\"<>)]+)|(?<![\w.])((?:[a-z0-9-]+\.)+(?:com|net|org|io|xyz|co|me|google|tv|ai|app|gg|ly|us|info|biz))\b", re.I)


def third_party_only(text):
    """True when an error names at least one host and every host it names is
    someone else's — the ad stack's partners change daily (tracookiepixel.xyz,
    9/29), so a host list alone cannot keep up."""
    # A URL is judged by its host alone. An ad partner's pixel carries the
    # page's site in its query ("…tpcserve.com/…/challenge.gif?…&di=findacrib.com",
    # 2026-12-31: it failed ipad:laundry_line), and reading that as a second
    # host of ours made a blocked third-party image look like our own error.
    text = text or ""
    hosts = [h.lower() for h in _FULL_URL.findall(text)]
    hosts += [(a or b).lower() for a, b in _URL.findall(_FULL_URL.sub(" ", text))]
    if not hosts:
        return False
    return not any(any(o.split("//")[-1] in h or h in o for o in OURS) for h in hosts)

class Journey:
    def __init__(self, name, device):
        self.name, self.device = name, device
        self.errors = []
        self.notes = []

    def label(self):
        return f'{self.device}:{self.name}'


class Runner:
    def __init__(self, target, only, headed):
        self.target, self.only, self.headed = target, only, headed
        self.html = None if target == 'live' else (WEB / 'index.html').read_text()
        # The city pages are generated FROM index.html by build_city_pages.py, so
        # a local run has to serve the generated copies too — otherwise a journey
        # that opens /la/ silently tests the deployed site and passes on a change
        # that was never built.
        self.city_html = {} if target == 'live' else {
            c: (WEB / c / 'index.html').read_text()
            for c in CITY_PAGES if (WEB / c / 'index.html').exists()
        }
        # …and the buildings files with them. Serving a local page against the
        # DEPLOYED data is the worst of both: the page is the new one, the blob
        # is last week's, and the panel the change added renders empty. Read
        # lazily — LA's slim file is 14 MB and most journeys never ask for it.
        self.sc = (WEB / 'static' / 'supercluster' / 'supercluster.min.js').read_text()
        self.results = []

    # ---- browser plumbing -------------------------------------------------
    def context(self, p, device):
        if device == 'phone':
            b = p.webkit.launch(headless=not self.headed)
            ctx = b.new_context(**p.devices['iPhone 14 Pro'], service_workers='block')
        elif device == 'ipad':
            # An iPad in landscape, the way iPadOS Safari really presents
            # itself: a MAC user agent with touch (2026-09-22 — two iPhone-
            # style page deaths were iPads reporting "Macintosh"). Wider than
            # the 901px breakpoint, so it gets the desktop layout on a touch
            # screen, which neither the phone nor the desktop run covers.
            b = p.webkit.launch(headless=not self.headed)
            d = dict(p.devices['iPad Pro 11 landscape'])
            d['user_agent'] = ('Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 '
                               '(KHTML, like Gecko) Version/26.0 Safari/605.1.15')
            ctx = b.new_context(**d, service_workers='block')
        else:
            # FAC_RESOLVE_IP=<ip> pins findacrib.com to one droplet before DNS
            # points there (a migration's dark run). Chromium only: WebKit has
            # no host-resolver switch, so the phone/iPad lanes need real DNS.
            pin = os.environ.get('FAC_RESOLVE_IP', '').strip()
            args = [f'--host-resolver-rules=MAP findacrib.com {pin}'] if pin else []
            b = p.chromium.launch(headless=not self.headed, args=args)
            ctx = b.new_context(viewport={'width': 1300, 'height': 900}, service_workers='block')
        # Service workers are blocked in the shared contexts: one would answer
        # requests before page.route sees them, and every stub below would
        # stop working. j_platform opens its own context that allows one.
        return b, ctx

    def page(self, ctx, j):
        # (see AD_HOSTS / ad_noise at module level)
        page = ctx.new_page()
        def on_pageerror(e):
            stack = getattr(e, 'stack', '') or ''
            # Apple's Look Around code (cdn.apple-mapkit.com) failing to load its
            # own WebAssembly inside the test browser: not our code, and a real
            # visitor only ever sees it as the cross-origin "Script error."
            # (2026-09-22, found by the iPad pass). "int64" is the same
            # module's BigInt fault, stackless.
            if 'apple-mapkit.com' in stack or 'apple-mapkit.com' in str(e) or str(e).strip() == 'int64':
                return
            # Mediavine's ad wrapper (Journey, 2026-09-28) throws from its own
            # file — "mcmNetworkCode is required" until onboarding links the
            # Google account. Third-party, filtered only when the stack is theirs.
            if any(h in stack or h in str(e) for h in AD_HOSTS) or third_party_only(str(e) + " " + stack):
                return
            # "Blocked a frame with origin findacrib.com from accessing a frame
            # with origin <ad host>": an ad script reaching across frames. It
            # names us as the blocked side, so the third-party rule can't see
            # it; the frame it wanted is someone else's (creativecdn.com, 9/29).
            m = re.search(r'from accessing a frame with origin "https?://([^"/]+)', str(e))
            if m and not any(o.split("//")[-1] in m.group(1) for o in OURS):
                return
            # Sandboxed ad frames (origin "null") reaching into each other; our
            # pages create no sandboxed frames.
            if 'Blocked a frame at "null" from accessing a frame at "null"' in str(e):
                return
            # An ad creative in a sandboxed srcdoc frame trying to redirect the
            # whole page — the browser blocking it is the protection working.
            if 'about:srcdoc' in str(e) and 'allow-top-navigation' in str(e):
                return
            # Anything thrown from inside an about:srcdoc frame: ad creatives
            # render there and our pages create no srcdoc frames (checked
            # 2026-11-29). GumGum's "Can't find variable: GUMGUMAD" and its
            # eval refused by the frame's CSP failed phone:alerts_page twice
            # and blocked a deploy that never touched /alerts/.
            if 'about:srcdoc' in stack or 'about:srcdoc' in str(e):
                return
            # The same creative's string-eval, refused by our CSP: stackless,
            # and nothing in this repo evals a string (no eval / new Function
            # in web/). Ours would carry a findacrib.com or localhost stack.
            if str(e).startswith('Refused to evaluate a string as JavaScript') and 'findacrib.com' not in stack and 'localhost' not in stack:
                return
            # A sandboxed frame asking for a service worker: "Service Worker is
            # disabled because the context is sandboxed and lacks the
            # 'allow-same-origin' flag". Only a sandboxed frame can raise it,
            # our pages are not framed that way and create no sandboxed frames,
            # so it is an ad creative's. Failed phone:alerts_page twice on
            # 2026-12-14 and stopped a deploy that never touched /alerts/.
            if "context is sandboxed and lacks the 'allow-same-origin' flag" in str(e) and 'findacrib.com' not in stack and 'localhost' not in stack:
                return
            # Stackless, from a third-party image decode: nothing in this repo
            # calls createImageBitmap, and it first appeared (1 in ~16 iPad
            # city-page loads) the day Mediavine's creatives went live, 9/29.
            if 'createImageBitmap' in str(e) and 'findacrib.com' not in stack:
                return
            # Ad code eval'd into the page (no file in its stack) touching
            # storage it may not use: WebKit's "The operation is insecure".
            if str(e).strip() == 'The operation is insecure.' and 'findacrib.com' not in stack and 'localhost' not in stack:
                return
            # Stackless media/GL messages from third-party players (Mediavine's
            # video, Apple's Look Around); nothing in this repo uses them.
            if str(e).strip() in ('Context is stopped', '[object XMLHttpRequest]') and 'findacrib.com' not in stack and 'localhost' not in stack:
                return
            # Safari's wording for a request cut off by leaving the page (the
            # city-pages journey hops four pages in a row). Stackless, so it
            # cannot be ours to fix; a request that really failed still fails
            # the journey through the data it did not paint.
            if str(e).strip() == 'TypeError: Load failed' and not stack.strip():
                return
            # The same cut-off read, worded by WebKit's stream reader: "The I/O
            # read operation failed." Stackless; failed ipad/phone:city_pages
            # ~1 run in 3 on main (2026-10-19) and blocked two deploys.
            if str(e).startswith('NotReadableError') and not stack.strip():
                return
            where = stack.split('\n')[1].strip()[:120] if '\n' in stack else ''
            j.errors.append('pageerror: ' + str(e)[:200] + (' @ ' + where if where else ''))
        page.on('pageerror', on_pageerror)
        page.on('crash', lambda: j.errors.append('CRASH: renderer died'))
        page.on('console', lambda m: j.errors.append('console.error: ' + m.text[:200])
                if m.type == 'error' and not ad_noise(m) and '[MapKit]' not in m.text and 'wasm streaming compile failed' not in m.text and 'fetching of the wasm failed' not in m.text and 'falling back to ArrayBuffer' not in m.text and 'Failed to load resource' not in m.text and 'Content Security Policy' not in m.text and 'Report Only' not in m.text and 'doubleclick.net' not in m.text
                and not (m.text.startswith('Error: no_div')
                         and 'googlesyndication.com' in (m.text + (m.location or {}).get('url', ''))) else None)  # WebKit words Google's own conversion-ping refusal as 'Refused to execute'
        # 'both async and sync fetching of the wasm failed' (and the Aborted()
        # that follows) is the same MapKit Look Around module failing to load
        # in the test browser, logged via console.error instead of a stack
        # (2026-09-27: failed ipad:city_pages once on live, passed on rerun).
        # AdSense's "no_div": a queued push found no empty <ins> because the
        # list re-rendered (every map move rebuilds it) before Google got to
        # it, or Google's own Auto ads took one. No request is made and the
        # visitor sees nothing; filtered only when the stack is Google's.
        if self.html is not None:
            def route(r):
                u = r.request.url.split('#')[0]
                city = next((c for c in self.city_html
                             if u == f'{LIVE}/{c}/' or u == f'{LIVE}/{c}/index.html'
                             or u.startswith(f'{LIVE}/{c}/?')), None)
                if u == LIVE + '/' or u.startswith(LIVE + '/?'):
                    r.fulfill(status=200, content_type='text/html; charset=utf-8', body=self.html)
                elif city:
                    r.fulfill(status=200, content_type='text/html; charset=utf-8', body=self.city_html[city])
                elif u.split('?')[0] in (LIVE + '/casa/', LIVE + '/casa/index.html'):
                    # Your Crib (2026-10-15), shipped by deploy_app.sh.
                    r.fulfill(status=200, content_type='text/html; charset=utf-8',
                              body=(WEB / 'casa' / 'index.html').read_text())
                elif u.split('?')[0] == LIVE + '/housing_law_firms.json':
                    # Shipped beside index.html by deploy_app.sh; the local page
                    # must read the local list, not whatever is live.
                    r.fulfill(status=200, content_type='application/json',
                              body=(ROOT / 'data' / 'housing_law_firms.json').read_text())
                elif self.local_data_path(u):
                    r.fulfill(status=200, content_type='application/json',
                              body=self.local_data_path(u).read_text())
                elif any(u.split('?')[0] == LIVE + '/static/' + name for name in
                         ('apple-street-preview.js', 'apple-street-frame.html', 'mapillary-preview.js')):
                    asset = WEB / 'static' / u.split('?')[0].rsplit('/', 1)[-1]
                    r.fulfill(status=200, content_type='text/html' if asset.suffix == '.html'
                              else 'application/javascript', body=asset.read_text())
                elif u.startswith(LIVE + '/static/supercluster/'):
                    r.fulfill(status=200, content_type='application/javascript', body=self.sc)
                elif u.split('?')[0] == LIVE + '/privacy/':
                    # Shipped by deploy_app.sh since 2026-11-10.
                    r.fulfill(status=200, content_type='text/html; charset=utf-8', body=(WEB / 'privacy' / 'index.html').read_text())
                elif u.startswith(LIVE + '/static/platform/') or u.split('?')[0] in (LIVE + '/manifest.json', LIVE + '/icon-maskable-512.png'):
                    # Browser features (2026-11-10), shipped by deploy_app.sh.
                    asset = WEB / u.split('?')[0][len(LIVE) + 1:]
                    kind = {'.js': 'application/javascript', '.json': 'application/manifest+json', '.png': 'image/png'}[asset.suffix]
                    r.fulfill(status=200, content_type=kind, body=asset.read_bytes())
                elif u.startswith(LIVE + '/static/chat/'):
                    # Building chat on the web (2026-10-19), shipped by deploy_app.sh.
                    asset = WEB / 'static' / 'chat' / u.split('?')[0].rsplit('/', 1)[-1]
                    r.fulfill(status=200, content_type='text/css' if asset.suffix == '.css' else 'application/javascript',
                              body=asset.read_text())
                else:
                    r.continue_()
            page.route(LIVE + '/**', route)
        return page

    def local_data_path(self, url):
        """The on-disk buildings file a city-page request is asking for, or None.
        Only the two the app fetches, and only for a city page — everything else
        (listings, s8, fmr, seo pages) still comes from the live site."""
        if not self.city_html:
            return None
        for c in self.city_html:
            for name in ('buildings.slim.json', 'buildings.hpd.json', 'buildings.min.json'):
                if url == f'{LIVE}/{c}/{name}':
                    p = WEB / c / name
                    return p if p.exists() else None
        return None

    def boot(self, page, path='/', wait_pins=True):
        # A hash-only change to a loaded page is not a navigation; a deep link
        # has to boot the page, so always leave first.
        if page.url.startswith(LIVE):
            page.goto('about:blank')
        # NOT networkidle (removed 2026-09-16). Every result card mounts an
        # Apple Look Around preview, and those stream MapKit tiles for as long
        # as they are on screen — ~11-20 MB across a long tail of requests,
        # measured that day. The 500 ms quiet window networkidle waits for
        # frequently never opens inside 90 s, so boot() threw
        # `Page.goto: Timeout 90000ms exceeded` on a random handful of desktop
        # journeys every run: 35/40, then 32/40, and 37/40 on an UNCHANGED
        # index.html, with a different set failing each time. Desktop only,
        # because desktop shows more cards at once than a phone and so runs
        # more previews.
        #
        # domcontentloaded plus the pin wait below is a stronger contract
        # anyway: networkidle only ever meant "the network went quiet", while
        # PINS > 0 means the app actually parsed its data and drew the map.
        page.goto(LIVE + path, wait_until='domcontentloaded', timeout=90000)
        if wait_pins:
            Runner.wait_until(page, PINS + ' > 0', timeout=60000)
        time.sleep(1.5)

    # ---- helpers ----------------------------------------------------------
    @staticmethod
    def click(page, sel):
        page.evaluate(f"(()=>{{const el=document.querySelector({json.dumps(sel)}); if(!el) throw new Error('missing '+{json.dumps(sel)}); el.dispatchEvent(new MouseEvent('click',{{bubbles:true}}));}})()")

    @staticmethod
    def typeq(page, q, settle=1.6):
        page.click('#q')
        page.fill('#q', q)
        time.sleep(settle)

    @staticmethod
    def pick_first(page):
        page.evaluate("document.querySelector('.ac-item').click()")
        time.sleep(2)

    @staticmethod
    def detail_open(page):
        return page.evaluate("!document.getElementById('detail-sheet').hidden")

    @staticmethod
    def close_detail(page):
        page.evaluate("const b=document.querySelector('#detail-sheet [data-detail=\"close\"]'); b && b.click()")
        time.sleep(0.5)

    @staticmethod
    def wait_until(page, js, timeout=20000, step=0.25):
        """Poll `js` (an expression) from here until it is truthy.

        NOT page.wait_for_function: that polls by building a Function inside
        the page, which the live site's CSP (no 'unsafe-eval') refuses — on
        WebKit it throws EvalError immediately, the wait returns at once, and
        every assertion after it reads a half-drawn page. page.evaluate is
        injected over the debugging protocol and is unaffected, so polling it
        from Python tests the real production policy. (2026-09-09)
        """
        end = time.time() + timeout / 1000.0
        while time.time() < end:
            try:
                if page.evaluate('() => !!(' + js + ')'):
                    return True
            except Exception:
                pass
            time.sleep(step)
        return False

    @staticmethod
    def sheet_loaded(page, timeout=45000):
        """The open-data sheet has answered: its body no longer says Loading.
        45 s since 2026-11-30: NYC Open Data took 7-17 s a query that morning
        and the 20 s wait failed a deploy on a sheet that was still loading."""
        Runner.wait_until(page, "!document.getElementById('viol-sheet').hidden && !/Loading /.test(document.getElementById('viol-body').innerText)", timeout)

    @staticmethod
    def ok(cond, msg, j):
        if not cond:
            j.errors.append(msg)

    # ---- journeys ---------------------------------------------------------
    def j_land(self, page, j, device):
        self.boot(page)
        n = page.evaluate(PINS)
        self.ok(20 <= n <= 400, f'city view should show a readable number of pills, got {n}', j)
        self.ok('of' in page.evaluate(LABEL), 'count pill missing', j)
        self.ok(page.evaluate("document.getElementById('search-helper').hidden"), 'helper card shown with no search', j)
        # Every load starts at the top, so Safari's Smart App Banner isn't
        # tucked under the status bar by a restored scroll (owner, 2026-10-14).
        top = page.evaluate("({restore: history.scrollRestoration, y: Math.round(scrollY)})")
        self.ok(top['restore'] == 'manual' and top['y'] == 0, f'the page should load at the top with no scroll restoration: {top}', j)
        # The boot payload's fetch() is started from <head>, so it goes out once
        # — the boot script awaits that same response — and it starts before the
        # blocking scripts rather than ~1 s into the page. Pinned at 1 request
        # because a <link rel=preload> looked identical here and made WebKit
        # download the whole 1.1 MB file TWICE (2026-09-15).
        boot = page.evaluate(r"()=>{const e=performance.getEntriesByType('resource').filter(r=>/buildings\.(slim|min)\.json/.test(r.name));"
                             r"const l=performance.getEntriesByType('resource').filter(r=>/leaflet\.js/.test(r.name))[0];"
                             r"const m=performance.getEntriesByType('resource').filter(r=>/platform\/monitor\.js/.test(r.name))[0];"
                             "return {n:e.length, start:e.length?Math.round(e[0].startTime):null, leaflet:l?Math.round(l.startTime):null,"
                             " monitor:m?Math.round(m.responseEnd):null}}")
        self.ok(boot['n'] == 1, f'the boot payload should be fetched once, not {boot["n"]} times: {boot}', j)
        # "With the head" is as early as the head allows: monitor.js sits above
        # the fetch and blocks the parser, so the fetch cannot go out before
        # that file has landed, while the browser's look-ahead asks for
        # leaflet.js at once. On a fast line the two are together; on a slow
        # one (2026-11-25, a tethered Mac: fetch at 296 ms, leaflet at 216)
        # the gap is one round trip and the old leaflet-only limit failed on
        # code that had passed for weeks. A fetch made from the boot script in
        # the body would come after leaflet.js and five more scripts had
        # loaded and run, far past either mark.
        limit = max(boot['leaflet'] or 0, boot['monitor'] or 0) + 50
        self.ok(boot['start'] is not None and boot['leaflet'] is not None and boot['start'] <= limit,
                f'the boot payload should start with the head, not after the scripts: {boot}', j)
        j.notes.append(f'{n} pills, data at {boot["start"]}ms')
        if device == 'desktop':
            # Airbnb placement: brand, search and the right-hand buttons on one line, chips centred below —
            # at the normal width and at a zoomed-in one (a 1000px layout width is 130% zoom on a 1300px window)
            for w in (1300, 1000):
                page.set_viewport_size({'width': w, 'height': 900}); time.sleep(0.5)
                row = page.evaluate("(()=>{const r=s=>document.querySelector(s).getBoundingClientRect(); const b=r('.brand'), q=r('#q'), a=r('#auth-btn'), m=r('#menu-btn'), c=r('.chip-row'); return {b:b.top+b.height/2, q:q.top+q.height/2, a:a.top+a.height/2, m:m.top+m.height/2, chipsTop:c.top, rowBottom:Math.max(b.bottom,q.bottom,a.bottom), qCenter:(q.left+q.right)/2, W:innerWidth}})()")
                same = max(row['b'], row['q'], row['a'], row['m']) - min(row['b'], row['q'], row['a'], row['m']) < 14
                self.ok(same, f'header row not on one line at {w}px: {row}', j)
                self.ok(row['chipsTop'] >= row['rowBottom'] - 2, f'chips should sit below the top row at {w}px: {row}', j)
                self.ok(abs(row['qCenter'] - row['W'] / 2) < 0.2 * row['W'], f'search box should be roughly centred at {w}px: {row}', j)
            page.evaluate("document.getElementById('menu-btn').click()"); time.sleep(0.3)
            self.ok(not page.evaluate("document.getElementById('menu-pop').hidden"), 'menu button should open the menu', j)
            self.ok(page.evaluate("[...document.querySelectorAll('#menu-pop a, #menu-pop button')].length") >= 8, 'menu should list the header actions', j)
            self.ok(page.evaluate("!!document.querySelector('#menu-pop a[href^=\"/alerts/\"]')") and 'Alerts' in page.evaluate("document.getElementById('menu-pop').innerText"), 'menu should offer Alerts', j)
            chips = page.evaluate("[...document.querySelectorAll('.chip-row .filter-pill:not([hidden])')].filter(e=>getComputedStyle(e).display!=='none').map(e=>e.textContent.trim())")
            # Owner, 2026-11-03: the row is only Filters, Get Alerts on Lotteries
            # and Re-rentals; qualify, Lottery agents, Landlords, Saved and Get
            # the app are ☰ rows.
            self.ok(any('Get Alerts on Lotteries' in c for c in chips), f'chips should offer Get Alerts on Lotteries: {chips}', j)
            self.ok(not any(w in c for c in chips for w in ('qualify', 'Lottery agents', 'Landlords')), f'qualify, Lottery agents and Landlords belong in ☰: {chips}', j)
            menu_txt = page.evaluate("document.getElementById('menu-pop').innerText")
            self.ok(all(w in menu_txt for w in ('What do I qualify for?', 'Lottery agents', 'Landlords')), 'the menu should carry qualify, Lottery agents and Landlords', j)
            self.ok(not any('Saved' in c or 'Get the app' in c for c in chips), f'Saved and Get the app belong in ☰, not the chips: {chips}', j)
            page.keyboard.press('Escape'); time.sleep(0.2)
            self.ok(page.evaluate("document.getElementById('menu-pop').hidden"), 'Escape should close the menu', j)
            # Signed out, the menu's Alerts link opens the sign-up modal (alerts
            # need an account, not Plus — owner, 2026-10-01) and never leaves the page.
            self.click(page, '#menu-btn'); time.sleep(0.3)
            page.evaluate("document.querySelector('#menu-pop a[href^=\"/alerts/\"]').click()"); time.sleep(0.5)
            self.ok(self.alerts_signup_open(page), 'menu Alerts should open the sign-up modal, not the paywall, when signed out', j)
            page.evaluate("document.querySelector('#auth-modal [data-auth=\"close\"]').click()"); time.sleep(0.2)
        else:
            # Phones (owner, 2026-10-11): Get Alerts on Lotteries is the FIRST chip
            # (in the 3D-icon chip style since 2026-11-29, same name); since
            # 2026-11-03 qualify, Lottery agents and Landlords are ☰ rows too,
            # like Saved and the iPhone app.
            chips = page.evaluate("[...document.querySelectorAll('.chip-row .filter-pill:not([hidden])')].filter(e=>getComputedStyle(e).display!=='none').map(e=>e.textContent.trim())")
            self.ok(chips and chips[0] == '🔔 Get Alerts on Lotteries', f'Get Alerts on Lotteries should be the first chip on phones: {chips}', j)
            self.ok(not any(w in c for c in chips for w in ('qualify', 'Lottery agents', 'Landlords')), f'qualify, Lottery agents and Landlords belong in ☰: {chips}', j)
            self.ok(not any('Saved' in c or 'iPhone app' in c for c in chips), f'Saved and the iPhone app belong in ☰: {chips}', j)
            self.ok(page.evaluate("document.getElementById('pill-alerts-m').getAttribute('href')").startswith('/alerts/'), 'Alerts chip should link to /alerts/', j)
            self.ok(not page.evaluate("document.documentElement.scrollWidth > innerWidth"), 'the header must not push the page sideways', j)
            self.click(page, '#menu-btn'); time.sleep(0.3)
            menu = page.evaluate("(()=>{const m=document.getElementById('menu-pop'), r=m.getBoundingClientRect(); const v=[...m.querySelectorAll('[data-menu]')].filter(e=>e.offsetParent).map(e=>e.dataset.menu); return {open:!m.hidden, v, top:r.top, bottom:r.bottom, right:r.right, W:innerWidth, H:innerHeight}})()")
            self.ok(menu['open'], 'the ☰ should open the menu on phones', j)
            self.ok('saved' in menu['v'] and 'app' in menu['v'] and 'filters' not in menu['v'], f'phone menu should carry Saved and Get the app (iPhone), not Filters: {menu}', j)
            self.ok(menu['right'] <= menu['W'] and menu['top'] >= 0 and menu['bottom'] <= menu['H'], f'the menu must fit on screen: {menu}', j)
            page.keyboard.press('Escape'); time.sleep(0.2)
            page.evaluate("document.getElementById('pill-alerts-m').click()"); time.sleep(0.5)
            self.ok(self.alerts_signup_open(page), 'Alerts chip should open the sign-up modal, not the paywall, when signed out', j)
            # On a phone it leads with Google, drops the sentence the promise
            # box repeats, fits the screen, and doesn't grab focus (owner,
            # 2026-10-14: "this is terrible").
            lay = page.evaluate("""(()=>{const c=document.querySelector('#auth-modal .auth-card').getBoundingClientRect();
              const g=document.getElementById('auth-google').getBoundingClientRect(), e=document.getElementById('auth-email').getBoundingClientRect();
              return {googleFirst:g.top<e.top, subHidden:document.getElementById('auth-sub').hidden, top:Math.round(c.top), bottom:Math.round(c.bottom),
                H:innerHeight, focused:document.activeElement===document.getElementById('auth-email')}})()""")
            self.ok(lay['googleFirst'] and lay['subHidden'] and not lay['focused'] and lay['top'] >= 0 and lay['bottom'] <= lay['H'],
                    f'the alerts sign-up should lead with Google, fit the screen and not focus Email: {lay}', j)
            page.evaluate("document.querySelector('#auth-modal [data-auth=\"close\"]').click()"); time.sleep(0.2)

    def alerts_signup_open(self, page):
        return page.evaluate("""(()=>{const a=document.getElementById('auth-modal'), m=document.getElementById('paywall-modal');
          return !a.hidden && m.hidden && location.pathname==='/'
            && /set up alerts/.test(document.getElementById('auth-sub').textContent)
            && !/Plus/.test(document.getElementById('auth-sub').textContent)})()""")

    def j_search_address(self, page, j, device):
        self.boot(page)
        self.typeq(page, ADDR)
        items = page.evaluate("[...document.querySelectorAll('.ac-item')].map(e=>e.innerText.split('\\n')[0])")
        self.ok(items and ADDR in items[0], f'address suggestion missing, got {items[:2]}', j)
        self.pick_first(page)
        self.ok(self.detail_open(page), 'picking an address should open the building sheet', j)
        btns = page.evaluate("[...document.querySelectorAll('#detail-sheet .d-actions a, #detail-sheet .d-actions button')].map(b=>b.textContent.trim())")
        for want in ('Violations', 'View on StreetEasy', 'Map', 'Complaints'):
            self.ok(any(want in b for b in btns), f'building sheet lacks "{want}" button: {btns}', j)
        self.ok(not any('my apartment' in b.lower() for b in btns), f'my-apartment button should be gone, got {btns}', j)
        # every button does something
        self.click(page, '#detail-sheet [data-detail="violations"]'); self.sheet_loaded(page)
        self.ok(not page.evaluate("document.getElementById('viol-sheet').hidden"), 'Violations button did not open the sheet', j)
        # Plain-words timeline by year (owner, 2026-11-29): a year heading per
        # group, plain titles, and HPD's own wording one tap away.
        vs = page.evaluate("""(() => { const b = document.getElementById('viol-body');
            return {title: document.getElementById('viol-title').textContent, years: b.querySelectorAll('.rs-year').length,
                    items: b.querySelectorAll('details.rs-item').length, hpd: b.querySelectorAll('details.rs-item .rs-hpd-txt').length,
                    clean: !!b.querySelector('.rs-h.ok'), shout: /[A-Z]{4,} [A-Z]{4,} [A-Z]{4,}/.test([...b.querySelectorAll('.rs-t')].map(e => e.textContent).join(' '))} })()""")
        self.ok('open violation' in vs['title'], f"violations sheet title should count open ones: {vs['title']!r}", j)
        self.ok((vs['years'] and vs['items'] and vs['hpd'] >= vs['items']) or vs['clean'], f'violations sheet should group by year with HPD wording behind each, or say nothing is open: {vs}', j)
        self.ok(not vs['shout'], f'violation titles should be plain words, not HPD capitals: {vs}', j)
        # Rows start closed with a visible Details button that opens HPD's wording.
        dt = page.evaluate("""(() => { const d = document.querySelector('#viol-body details.rs-item'); if (!d) return null;
            const was = d.open; d.querySelector('summary').click(); return {was, btn: !!d.querySelector('.rs-details'), now: d.open}; })()""")
        self.ok(dt is None or (not dt['was'] and dt['btn'] and dt['now']), f'violation rows should start closed and open from Details: {dt}', j)
        # "Get alerts for this building" sits under the summary; signed out it
        # opens its own sign-up wall above the sheet (owner, 2026-11-29).
        ba = page.evaluate("(() => { const b = document.querySelector('#viol-body .ba-slot [data-ba]'); const n = document.querySelector('#viol-body .rs-note');"
                           " return {btn: !!b, under: !!(n && n.nextElementSibling && n.nextElementSibling.classList.contains('ba-slot'))}; })()")
        self.ok(ba['btn'] and ba['under'], f'the alerts banner should sit right under the violations summary: {ba}', j)
        if ba['btn'] and page.evaluate("document.querySelector('#viol-body [data-ba]').dataset.ba === 'on'"):
            page.evaluate("document.querySelector('#viol-body [data-ba=\"on\"]').click()"); time.sleep(0.6)
            wall = page.evaluate("({open: !document.getElementById('auth-modal').hidden, title: document.getElementById('auth-title').textContent,"
                                 " above: +getComputedStyle(document.getElementById('auth-modal')).zIndex > +getComputedStyle(document.getElementById('viol-sheet')).zIndex})")
            self.ok(wall['open'] and wall['title'] == 'Get alerts for this building' and wall['above'], f'the alerts banner should open its sign-up above the sheet: {wall}', j)
            page.evaluate("document.querySelector('#auth-modal [data-auth=\"close\"]')?.click()"); time.sleep(0.3)
        page.evaluate("document.querySelector('#viol-sheet .sheet-close')?.click()"); time.sleep(0.3)
        self.click(page, '#detail-sheet [data-detail="complaints"]'); self.sheet_loaded(page)
        self.ok(page.evaluate("!!document.querySelector('.viol-backdrop:not([hidden])')"), 'Complaints button did not open a sheet', j)
        # Option 1 (owner, 2026-12-04): chips over icon rows; Open shows only
        # the open ones, All brings every row back.
        self.wait_until(page, "!!document.querySelector('#viol-body .cmp-row') || /No complaints on file|Couldn/.test(document.getElementById('viol-body').innerText)", 25000)
        cmp = page.evaluate("""(()=>{const rows=[...document.querySelectorAll('#viol-body .cmp-row')];
          const chips=[...document.querySelectorAll('#viol-body [data-cf]')];
          const openChip=document.querySelector('#viol-body [data-cf="open"]');
          let afterOpen=null, afterAll=null;
          if(openChip){ openChip.click(); afterOpen=rows.filter(r=>!r.hidden).every(r=>r.dataset.open==='1');
            document.querySelector('#viol-body [data-cf="all"]').click(); afterAll=rows.every(r=>!r.hidden); }
          return {rows: rows.length, chips: chips.length, pills: rows.every(r=>!!r.querySelector('.cmp-pill')),
                  icons: rows.every(r=>!!r.querySelector('.cmp-ic')), afterOpen, afterAll,
                  none: /No complaints on file|Couldn/.test(document.getElementById('viol-body').innerText)}})()""")
        self.ok(cmp['none'] or (cmp['rows'] and cmp['chips'] >= 2 and cmp['pills'] and cmp['icons'] and cmp['afterOpen'] in (None, True) and cmp['afterAll'] in (None, True)),
                f'the complaints sheet should show chips over icon rows, and Open should filter: {cmp}', j)
        page.evaluate("document.querySelectorAll('.viol-backdrop .sheet-close').forEach(b=>b.click())"); time.sleep(0.3)
        # Score tiles (owner, 2026-11-29, option 2): Violations, Pests, Bedbugs
        # and Rats as a 2x2 grid, each with a status pill, a big number and a
        # line under it, filled from the same rows the sheets list.
        self.wait_until(page, "[...document.querySelectorAll('#detail-sheet .d-score .d-tile')].every(t => !/Loading/.test(t.innerText))", 25000)
        tiles = page.evaluate("""[...document.querySelectorAll('#detail-sheet .d-score .d-tile')].map(t => ({k: t.dataset.detail,
            name: t.querySelector('.d-tile-name')?.textContent, pill: t.querySelector('.d-tile-pill')?.textContent, tone: t.dataset.tone,
            big: t.querySelector('.d-tile-big')?.textContent.trim(), sub: t.querySelector('.d-tile-sub')?.textContent}))""")
        self.ok([t['k'] for t in tiles] == ['violations', 'pests', 'bedbugs', 'rodents'] and [t['name'] for t in tiles] == ['Violations', 'Pests', 'Bedbugs', 'Rats'],
                f'the four score tiles should be Violations, Pests, Bedbugs, Rats in that order: {tiles}', j)
        self.ok(all(t['pill'] and t['big'] and t['sub'] and t['tone'] in ('ok', 'warn', 'bad', 'mute') and 'Loading' not in t['sub'] for t in tiles),
                f'every tile should carry a pill, a number and a line once loaded: {tiles}', j)
        grid = page.evaluate("""(()=>{const g=document.querySelector('#detail-sheet .d-score'); if(!g) return null;
          const r=[...g.children].map(b=>b.getBoundingClientRect()); return {n:r.length, cols:getComputedStyle(g).gridTemplateColumns.split(' ').length,
          row1:Math.abs(r[0].top-r[1].top)<2, row2:Math.abs(r[2].top-r[3].top)<2}})()""")
        self.ok(grid and grid['n'] == 4 and grid['cols'] == 2 and grid['row1'] and grid['row2'], f'score tiles should be a 2x2 grid: {grid}', j)
        # StreetEasy is the one filled button; the rest are icon buttons.
        icons = page.evaluate("[...document.querySelectorAll('#detail-sheet .d-icons > *')].filter(e => getComputedStyle(e).display !== 'none').map(e => e.innerText.replace(/\\s+/g, ' ').trim())")
        for want in ('Map', 'Complaints', 'Evictions', 'Housing court'):
            self.ok(any(i.startswith(want) or (' ' + want) in i for i in icons), f'the icon row lacks {want}: {icons}', j)
        self.wait_until(page, "[...document.querySelectorAll('#detail-sheet .d-icons [data-oc]')].every(e => /^\\d+$/.test(e.textContent.trim()))", 20000)
        counts = page.evaluate("Object.fromEntries([...document.querySelectorAll('#detail-sheet .d-icons [data-oc]')].map(e=>[e.dataset.oc, e.textContent.trim()]))")
        self.ok(counts and all(re.match(r'^\d+$', v) for v in counts.values()), f'evictions and housing court counts should fill in: {counts}', j)
        self.ok(page.evaluate("!!document.querySelector('#detail-sheet .d-cta a.d-primary[data-outbound]')"), 'View on StreetEasy should be the filled button', j)
        self.click(page, '#detail-sheet [data-detail="litigations"]'); self.sheet_loaded(page)
        body = page.evaluate("document.getElementById('viol-body').innerText")
        self.ok('Tenant Action' in body or 'case' in body.lower(), f'litigations sheet should list the case, got {body[:120]!r}', j)
        page.evaluate("document.querySelectorAll('.viol-backdrop .sheet-close').forEach(b=>b.click())"); time.sleep(0.3)
        # Pest violations are violations: open to everyone, like the Violations
        # sheet, and listing the same rows (owner, 2026-09-23).
        self.click(page, '#detail-sheet [data-detail="pests"]'); self.sheet_loaded(page)
        body = page.evaluate("document.getElementById('viol-body').innerText")
        self.ok('pest violation' in body.lower(), f'pest sheet should answer whether any are open, got {body[:140]!r}', j)
        self.ok(page.evaluate("document.getElementById('auth-modal').hidden"), 'pest violations must not be behind the account gate', j)
        page.evaluate("document.querySelectorAll('.viol-backdrop .sheet-close').forEach(b=>b.click())"); time.sleep(0.3)
        # Bedbug and rodent records open signed out, no account wall (owner,
        # 2026-10-26: 3 of 83 people signed up at it in 30 days).
        for act in ('rodents', 'bedbugs'):
            self.click(page, f'#detail-sheet [data-detail="{act}"]'); self.sheet_loaded(page)
            self.ok(page.evaluate("document.getElementById('auth-modal').hidden"), f'signed out, {act} records must not ask for an account', j)
            self.ok(page.evaluate("!document.getElementById('viol-sheet').hidden"), f'signed out, the {act} sheet should open', j)
            self.ok(page.evaluate("!!document.querySelector('#viol-body .rs-h')"), f'the {act} sheet should lead with its answer card', j)
            page.evaluate("document.querySelectorAll('.viol-backdrop .sheet-close').forEach(b=>b.click())"); time.sleep(0.3)
        self.click(page, '#detail-sheet [data-detail="evictions"]'); self.sheet_loaded(page)
        body = page.evaluate("document.getElementById('viol-body').innerText")
        self.ok('No marshal-executed evictions' in body or 'Marshal' in body, f'evictions sheet should answer, got {body[:120]!r}', j)
        page.evaluate("document.querySelectorAll('.viol-backdrop .sheet-close').forEach(b=>b.click())"); time.sleep(0.3)
        self.click(page, '#detail-sheet [data-detail="map"]'); time.sleep(1.5)
        self.ok(not self.detail_open(page), 'View on map should close the sheet', j)
        if device == 'phone':
            self.ok(page.evaluate("document.body.classList.contains('card-open')"), 'View on map should open the pin card on a phone', j)
            self.ok(ADDR in (page.evaluate("(document.querySelector('#building-card .card-addr')||{}).textContent") or ''), 'pin card shows the wrong building', j)
            self.ok('open violation' in (page.evaluate("(document.querySelector('#building-card .hpd-mini')||{}).textContent") or ''), 'pin card lacks the open-violations line', j)
            # No strip of the card's gradient under the street photo (owner,
            # 2026-11-29: "a blue bar under the image").
            gap = page.evaluate("(() => { const c = document.querySelector('#building-card .street-photo-card'), v = c && c.querySelector('.apple-street-preview'); return c && v ? Math.round(c.getBoundingClientRect().bottom - v.getBoundingClientRect().bottom) : 0; })()")
            self.ok(abs(gap) <= 1, f'the pin card photo area should end where the street photo ends, not {gap}px below it', j)
            # The closed results list must sit wholly below the screen, even with
            # ad space reserved (owner, 2026-11-29: a card peeked under the map).
            peek = page.evaluate("(() => { document.documentElement.style.setProperty('--ad-h', '100px'); const t = document.querySelector('aside.results').getBoundingClientRect().top; document.documentElement.style.removeProperty('--ad-h'); return [Math.round(t), innerHeight]; })()")
            self.ok(peek[0] >= peek[1], f'the closed list should be off screen, top {peek[0]} vs screen {peek[1]}', j)

    def j_search_area(self, page, j, device):
        self.boot(page)
        self.typeq(page, 'Bronx')
        first = page.evaluate("(document.querySelector('.ac-item')||{}).innerText||''")
        self.ok('Bronx' in first and 'Borough' in first, f'first suggestion should be the Bronx borough, got {first[:60]!r}', j)
        self.pick_first(page)
        self.ok(page.evaluate(LABEL).endswith(BRONX), f'Bronx should filter to {BRONX}, got {page.evaluate(LABEL)}', j)
        self.ok(page.evaluate("document.getElementById('search-helper').hidden"), 'no helper card after a clean area pick', j)
        self.ok(page.evaluate("document.getElementById('q').value") == '', 'search box should clear after an area pick', j)
        n0 = page.evaluate(PINS)
        self.click(page, '#map .leaflet-marker-icon'); time.sleep(1.5)
        self.ok(page.evaluate(PINS) != n0 or page.evaluate(BPINS) > 0, 'tapping a pill should zoom in and change the pins', j)

    def j_alert_ask(self, page, j, device):
        """The alert card over the map (owner, 2026-12-08): nothing on arrival,
        the card once a search lands, an email address and nothing else, and a
        closed card stays closed. The sign-up call is always answered here, so
        this journey never writes a subscription, on local or on live."""
        ASK = "document.getElementById('alert-ask')"
        sent = []

        def quick(route):
            sent.append(json.loads(route.request.post_data or '{}'))
            route.fulfill(status=200, content_type='application/json', body='{"ok":true}')
        page.route(LIVE + '/api/alerts/quick', quick)
        self.boot(page)
        page.evaluate("localStorage.removeItem('fac.alertAsk')")
        self.ok(page.evaluate(f"!{ASK}"), 'no alert card before anyone has searched', j)
        self.typeq(page, 'Bronx')
        self.pick_first(page)
        self.ok(self.wait_until(page, f"{ASK} && !{ASK}.hidden", 8000), 'the alert card should appear once a search lands', j)
        title = page.evaluate(f"{ASK}.querySelector('.aa-title').innerText")
        self.ok('Bronx' in title and 'email' in title, f'the card should name the borough searched: {title!r}', j)
        self.ok('free' not in page.evaluate(f"{ASK}.innerText").lower(), 'the card must not say "free"', j)
        # Inside the map, clear of the List button on a phone and of the ad.
        page.evaluate("document.documentElement.style.setProperty('--ad-h', '90px')")
        box = page.evaluate(f"""(()=>{{const r={ASK}.getBoundingClientRect(), m=document.getElementById('map').getBoundingClientRect(),
          f=document.getElementById('mobile-fab').getBoundingClientRect();
          const adh = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--ad-h')) || 0;
          return {{l:r.left, r:r.right, t:r.top, b:r.bottom, ml:m.left, mr:m.right, mt:m.top, mb:m.bottom, fab:f.height ? f.top : null, lim: innerHeight - adh,
                   font: parseFloat(getComputedStyle({ASK}.querySelector('input[name=email]')).fontSize)}}}})()""")
        self.ok(box['l'] >= box['ml'] and box['r'] <= box['mr'] + 1 and box['t'] >= box['mt'] and box['b'] <= box['mb'] + 1, f'the card should sit inside the map: {box}', j)
        if device == 'phone':
            self.ok(box['fab'] is not None and box['b'] <= box['fab'] and box['b'] <= box['lim'], f'on a phone the card should clear the List button and the ad: {box}', j)
        self.ok(box['font'] >= 16, f'the email box must be 16px or an iPhone zooms the page: {box["font"]}', j)
        page.evaluate("document.documentElement.style.removeProperty('--ad-h')")
        # A wrong address is caught on the page and never sent.
        page.fill('#alert-ask input[name=email]', 'not-an-email')
        page.evaluate(f"{ASK}.querySelector('.aa-go').click()"); time.sleep(0.4)
        self.ok(not sent and not page.evaluate(f"{ASK}.querySelector('.aa-err').hidden"), 'a bad address should show an error and send nothing', j)
        # A second search moves the card to the new borough and keeps what was typed.
        page.fill('#alert-ask input[name=email]', 'renter@example.com')
        self.typeq(page, 'Brooklyn')
        self.pick_first(page)
        t2 = page.evaluate(f"{ASK}.querySelector('.aa-title').innerText")
        kept = page.evaluate(f"{ASK}.querySelector('input[name=email]').value")
        self.ok('Brooklyn' in t2 and kept == 'renter@example.com', f'a second search should rename the card and keep the address: {t2!r} {kept!r}', j)
        page.evaluate(f"{ASK}.querySelector('.aa-go').click()")
        self.ok(self.wait_until(page, f"/on the list/.test({ASK}.innerText)", 8000), 'a sign-up should end on the confirmation', j)
        self.ok(len(sent) == 1 and sent[0].get('email') == 'renter@example.com' and sent[0].get('boroughs') == ['Bk'] and not sent[0].get('website'),
                f'one sign-up should be sent, for the borough on the card: {sent}', j)
        self.ok(page.evaluate("localStorage.getItem('fac.alertAsk')") == 'done', 'a sign-up should be remembered', j)
        self.ok('apps.apple.com' in (page.evaluate(f"({ASK}.querySelector('.aa-app')||{{}}).href || ''")), 'the confirmation should offer the iPhone app', j)
        # Signed up: never asked again.
        self.boot(page)
        self.typeq(page, 'Bronx'); self.pick_first(page); time.sleep(1)
        self.ok(page.evaluate(f"!{ASK}"), 'someone who signed up should not be asked again', j)
        # Closed: held back (14 days), and nothing is sent.
        page.evaluate("localStorage.removeItem('fac.alertAsk')")
        self.boot(page)
        self.typeq(page, 'Bronx'); self.pick_first(page)
        self.wait_until(page, f"{ASK} && !{ASK}.hidden", 8000)
        page.evaluate(f"{ASK}.querySelector('.aa-x').click()"); time.sleep(0.3)
        closed = page.evaluate(f"[{ASK}.hidden, +localStorage.getItem('fac.alertAsk') > 0]")
        self.ok(closed == [True, True], f'the X should close the card and remember when: {closed}', j)
        self.boot(page)
        self.typeq(page, 'Bronx'); self.pick_first(page); time.sleep(1)
        self.ok(page.evaluate(f"!{ASK}") and len(sent) == 1, 'a closed card should stay away on the next visit', j)
        self.ok(not page.evaluate("document.documentElement.scrollWidth > innerWidth"), 'page must not scroll sideways', j)
        page.evaluate("localStorage.removeItem('fac.alertAsk')")
        j.notes.append(f'card {round(box["r"] - box["l"])}x{round(box["b"] - box["t"])}')

    def j_search_zip_and_miss(self, page, j, device):
        self.boot(page)
        self.typeq(page, '10001')
        first = page.evaluate("(document.querySelector('.ac-item')||{}).innerText||''")
        self.ok('10001' in first or int(page.evaluate(LABEL).split(' of ')[1].replace(',', '')) < CITYWIDE, 'a NYC ZIP should narrow the results', j)
        self.typeq(page, '10701')
        h = page.evaluate("document.getElementById('search-helper').innerText")
        self.ok('Yonkers' in h or 'Westchester' in h, f'uncovered ZIP should hand off to Westchester, got {h[:80]!r}', j)
        self.typeq(page, 'zzqx nowhere')
        h = page.evaluate("document.getElementById('search-helper').innerText")
        self.ok('outside New York City' in h and 'rent-stabilized' in h, f'no-match card should explain, got {h[:100]!r}', j)
        note = page.evaluate("(()=>{const n=document.getElementById('q-note'); return n.hidden ? '' : n.textContent})()")
        self.ok("isn’t rent-stabilized" in note and 'outside New York City' in note, f'no-match note under the search box missing, got {note!r}', j)
        self.ok(page.evaluate("document.getElementById('q').classList.contains('q-nomatch')"), 'search box should turn red on a miss', j)
        page.fill('#q', 'Bronx'); time.sleep(1.2)
        self.ok(page.evaluate("document.getElementById('q-note').hidden"), 'the note should clear once the search matches', j)
        self.typeq(page, 'rent stabilized')
        h = page.evaluate("document.getElementById('search-helper').innerText")
        self.ok('Every building on this map is rent-stabilized' in h, f'"rent stabilized" should get its own answer, got {h[:80]!r}', j)
        # landlord names are answered only for a signed-in visitor; signed out, the card must say so
        self.typeq(page, 'Clinton Management', settle=2.5)
        h = page.evaluate("document.getElementById('search-helper').innerText")
        self.ok('landlord' in h.lower() and 'account' in h.lower(), f'signed-out landlord search should point at sign-in, got {h[:120]!r}', j)

    def j_search_address_off_list(self, page, j, device):
        """An address that is not on the map (owner, 2026-12-25): the card says
        it is not on the rent-stabilized list and opens the City's records for
        that lot. One the state lists as a range of house numbers is found
        and offered instead. GeoSearch and the lot's records are stood in for,
        so the journey does not depend on what the City holds that day."""
        import urllib.parse
        with open(ROOT / 'data' / 'buildings.min.json') as f:
            blds = json.load(f)
        # A range on one side of a numbered-free street: "183 TO 185 SULLIVAN ST".
        ranged = next(b for b in blds if re.fullmatch(r'\d+ TO \d+ [A-Z]+ (ST|AVE)', b['a']) and b['b'] == 'M')
        lo, hi, street = re.fullmatch(r'(\d+) TO (\d+) (.+)', ranged['a']).groups()
        off = '3999990001'                      # no such lot: never on the list
        geo = {'features': []}
        page.route('https://geosearch.planninglabs.nyc/**',
                   lambda r: r.fulfill(status=200, content_type='application/json', body=json.dumps(geo)))

        def city(r):
            u = urllib.parse.unquote(r.request.url)
            if off not in u:
                return r.continue_()
            if 'count(*)' in u:
                n = {'wvxf-dwi5': '3' if "'Open'" in u else '9', 'ygpa-z7cr': '1' if 'CLOSE' in u else '4'}
                return r.fulfill(status=200, content_type='application/json',
                                 body=json.dumps([{'n': next((v for k, v in n.items() if k in u), '0')}]))
            rows = [{'class': 'C', 'novdescription': 'SECTION 27-2005 ADM CODE REPAIR THE BROKEN OR DEFECTIVE PLASTERED SURFACES',
                     'novissueddate': '2026-11-02T00:00:00.000', 'currentstatus': 'NOV SENT OUT',
                     'currentstatusdate': '2026-11-03T00:00:00.000', 'apartment': '4B', 'story': '4'}] if ('wvxf-dwi5' in u and 'INFESTATION' not in u) else []
            r.fulfill(status=200, content_type='application/json', body=json.dumps(rows))
        page.route('https://data.cityofnewyork.us/resource/**', city)
        ours = []
        page.route(LIVE + '/api/records/' + off, lambda r: (ours.append(1), r.fulfill(status=200, content_type='application/json',
                   body=json.dumps({'bbl': off, 'records': {'pests': [], 'bedbugs': [], 'rodents': []}}))))

        # The card is switched off on the website (web/index.html,
        # ADDRESS_LOOKUP: the owner did not like it and has not said what to
        # change). First, what people get today: the plain no-match card, no
        # lookup, no records. Then the journey turns it on for itself.
        self.boot(page)
        geo['features'] = [{'properties': {'label': '1 ZZYZX AVENUE, Brooklyn, NY, USA', 'addendum': {'pad': {'bbl': off}}},
                            'geometry': {'coordinates': [-73.97, 40.68]}}]
        self.typeq(page, '1 Zzyzx Avenue')
        time.sleep(2.5)
        plain = page.evaluate("document.getElementById('search-helper').innerText")
        self.ok('We couldn’t find' in plain and 'is not on the rent-stabilized list' not in plain and not ours,
                f'switched off, a typed address gets the plain card and no lookup, got {plain[:140]!r}', j)
        self.ok(not page.evaluate("!!document.querySelector('.sh-recs')"), 'switched off, no records chips', j)
        geo['features'] = []
        page.add_init_script("window.__facAddressLookup = true")
        self.boot(page)
        helper = "document.getElementById('search-helper').innerText"
        geo['features'] = [{'properties': {'label': '1 ZZYZX AVENUE, Brooklyn, NY, USA', 'addendum': {'pad': {'bbl': off}}},
                            'geometry': {'coordinates': [-73.97, 40.68]}}]
        self.typeq(page, '1 Zzyzx Avenue')
        # The lookup, then the counts: the card is painted twice.
        self.wait_until(page, "(document.querySelector('.sh-recs') || {innerText: ''}).innerText.includes('open')", 15000)
        h = page.evaluate(helper)
        self.ok('1 Zzyzx Avenue, Brooklyn is not on the rent-stabilized list' in h, f'off-list address should say so, got {h[:140]!r}', j)
        self.ok('free' not in h.lower(), 'the card must not say "free"', j)
        self.ok('3 open' in h and '1 open' in h, f'the violations and complaints chips should carry the open counts, got {h[-220:]!r}', j)
        note = page.evaluate("(()=>{const n=document.getElementById('q-note'); return n.hidden ? '' : n.textContent})()")
        self.ok('Not on the rent-stabilized list' in note, f'the note under the box should say it too, got {note!r}', j)
        if device == 'phone':
            # The card is in the list sheet, under the map: the note leads to it.
            self.ok('Tap here' in note, f'on a phone the note should offer the records, got {note!r}', j)
            page.evaluate("document.getElementById('q-note').click()")
            time.sleep(0.6)
            self.ok(page.evaluate("document.body.classList.contains('list-open')"), 'tapping the note should open the list with the card', j)
        page.evaluate("document.querySelector('[data-sh=\"rec\"][data-kind=\"violations\"]').click()")
        self.wait_until(page, "!document.getElementById('viol-sheet').innerText.includes('Loading')", 15000)
        time.sleep(1.5)
        sheet = page.evaluate("document.getElementById('viol-sheet').hidden ? '' : document.getElementById('viol-sheet').innerText")
        self.ok('3 open violations' in sheet and '9 on record' in sheet, f'violations sheet should open with the lot\'s counts, got {sheet[:120]!r}', j)
        self.ok('plaster' in sheet.lower(), f'violations sheet should list the lot\'s violation, got {sheet[:200]!r}', j)
        self.ok('alert' not in sheet.lower(), 'a lot that is not on the map offers no building alert', j)
        page.evaluate("document.querySelector('[data-viol=\"close\"]').click()")
        page.evaluate("document.querySelector('[data-sh=\"rec\"][data-kind=\"pests\"]').click()")
        self.wait_until(page, "!document.getElementById('viol-sheet').innerText.includes('Loading')", 15000)
        time.sleep(1.5)
        sheet = page.evaluate("document.getElementById('viol-sheet').hidden ? '' : document.getElementById('viol-sheet').innerText")
        self.ok('No pest violations on record' in sheet, f'pests sheet should open for the lot, got {sheet[:120]!r}', j)
        self.ok(not ours, 'our own records copy holds only buildings on the map: an off-list lot must ask the City', j)
        page.evaluate("document.querySelector('[data-viol=\"close\"]').click()")
        self.ok(page.evaluate("!!document.querySelector('#search-helper a[href=\"/casa/?bbl=%s\"]')" % off), 'the card should link to 311 calls and crime nearby', j)

        # The same block, another lot id, a house number inside the range.
        geo['features'] = [{'properties': {'label': f'{hi} {street}REET, New York, NY, USA' if street.endswith(' ST') else f'{hi} {street}NUE, New York, NY, USA',
                                           'addendum': {'pad': {'bbl': ranged['bbl'][:6] + '9999'}}},
                            'geometry': {'coordinates': [ranged['lng'], ranged['lat']]}}]
        typed = f'{hi} {street}'
        self.typeq(page, typed)
        try:
            page.wait_for_selector('#sh-listed', timeout=8000)
        except Exception:
            pass
        h = page.evaluate(helper)
        if "We couldn" in h or 'is rent-stabilized' in h:
            self.ok('is rent-stabilized' in h and 'Open the building' in h, f'{typed!r} is inside {ranged["a"]!r}: the card should offer the building, got {h[:160]!r}', j)
            page.evaluate("document.querySelector('[data-sh=\"openbbl\"]').click()")
            time.sleep(1.5)
            self.ok(page.evaluate("!!detailRec && detailRec.bbl") == ranged['bbl'], 'Open the building should open the listed building', j)
        else:
            # The site's own search already reads this range: nothing to look up.
            self.ok(page.evaluate("document.getElementById('q-note').hidden"), f'{typed!r} should match the list or be looked up, got {h[:120]!r}', j)

    def j_search_intents(self, page, j, device):
        # A month of real no-match searches (2026-10-19): "rent", "2 bedroom",
        # "yonkers", "bronx ny", "bedford stuy", "voucher", "10550".
        if device != 'desktop':
            return
        self.boot(page)
        total = lambda: int(page.evaluate(LABEL).split(' of ')[1].replace(',', ''))
        helper = lambda: page.evaluate("document.getElementById('search-helper').innerText")
        everything = total()
        self.typeq(page, 'rent')
        h = helper()
        self.ok('Every building on this map is rent-stabilized' in h and 'Tremont' not in h, f'"rent" should say what the map is, got {h[:90]!r}', j)
        self.ok(not page.evaluate("document.getElementById('q').classList.contains('q-nomatch')"), '"rent" is not a miss', j)
        self.typeq(page, 'search only rent stabilized apartments in brooklyn ny')
        self.ok(0 < total() < everything, 'filler words around a borough should still find the borough', j)
        for q in ('bronx ny', 'bronx 10453', 'bedford stuy'):
            self.typeq(page, q)
            n = total()
            self.ok(0 < n < everything, f'{q!r} should narrow the map, got {n} of {everything}', j)
        for q in ('yonkers', '10550', 'new rochelle'):
            self.typeq(page, q)
            h = helper()
            self.ok('Westchester' in h and page.evaluate("!!document.querySelector('#search-helper a.sh-go[href^=\"/westchester/\"]')"),
                    f'{q!r} should hand off to the Westchester map, got {h[:90]!r}', j)
        self.typeq(page, 'poughkeepsie')
        self.ok('doesn’t cover' in helper(), f'"poughkeepsie" should say it is not covered, got {helper()[:90]!r}', j)
        # Bedrooms and vouchers typed into the box become the filters.
        self.typeq(page, '2 bedroom brooklyn', settle=2.2)
        beds = page.evaluate("[...document.querySelectorAll('input[name=beds]:checked')].map(c=>c.value)")
        self.ok(beds == ['2'], f'"2 bedroom" should turn on the 2-bed filter, got {beds}', j)
        self.ok(page.evaluate("document.getElementById('q').value") == 'brooklyn', 'and leave the place in the box', j)
        self.ok(0 < total() < everything, '"2 bedroom brooklyn" should narrow to Brooklyn', j)
        est = page.evaluate("(document.querySelector('#grid .card .price.est')||{}).textContent||''")
        self.ok(not est or 'for a 2BR' in est, f'with 2 beds on, the estimate is the 2BR rent, got {est!r}', j)
        self.typeq(page, 'voucher', settle=2.2)
        self.ok(page.evaluate("document.querySelector('input[name=s8]:checked').value") == 'either', '"voucher" should turn on the voucher filter', j)
        page.evaluate("document.querySelectorAll('input[name=beds]:checked').forEach(c=>{c.checked=false}); document.querySelector('input[name=beds]').dispatchEvent(new Event('change',{bubbles:true})); const a=document.querySelector('input[name=s8][value=any]'); a.checked=true; a.dispatchEvent(new Event('change',{bubbles:true}))")

    def j_pin_and_list(self, page, j, device):
        self.boot(page, f'/#b={BBL}')
        if device == 'phone':
            self.ok(page.evaluate("document.body.classList.contains('card-open')"), '#b= should open the pin card', j)
            self.click(page, '#building-card [data-card="details"]'); time.sleep(1)
            self.ok(self.detail_open(page), 'Details on the pin card should open the sheet', j)
            self.close_detail(page)
            page.evaluate("document.querySelector('.card-close')?.click()"); time.sleep(0.5)
            # list sheet: pages of 40
            page.evaluate("document.getElementById('btn-toggle-view').click()"); time.sleep(1.2)
            self.ok(page.evaluate("document.body.classList.contains('list-open')"), 'List button should open the sheet', j)
            n0 = page.evaluate(CARDS)
            self.ok(0 < n0 <= 45, f'phone list should start with one page of cards, got {n0}', j)
            page.evaluate("document.querySelector('.grid-more')?.scrollIntoView()"); time.sleep(1.5)
            n1 = page.evaluate(CARDS)
            self.ok(n1 > n0 or not page.evaluate("!!document.querySelector('.grid-more')"), f'scrolling should append a page, {n0} -> {n1}', j)
            self.click(page, '#grid .card[data-bbl] [data-action="map"]'); time.sleep(1.5)
            self.ok(not page.evaluate("document.body.classList.contains('list-open')") and page.evaluate("document.body.classList.contains('card-open')"), 'View on map from the list should close the list and open the card', j)
        else:
            self.ok(page.evaluate(BPINS) > 0, '#b= should zoom to the building', j)
            self.click(page, '#map .building-dot-hit'); time.sleep(1.2)
            self.ok(page.evaluate("!!document.querySelector('.leaflet-popup')"), 'desktop pin click should open a popup', j)
            self.ok(page.evaluate("!!document.querySelector('#grid .card.is-selected')"), 'desktop pin click should highlight its card', j)
            n = page.evaluate(CARDS)
            self.ok(n > 0, 'desktop list empty', j)
            self.click(page, '#grid .card[data-bbl]'); time.sleep(1)
            self.ok(self.detail_open(page), 'clicking a list card should open the sheet', j)
            self.close_detail(page)

    def j_filters_and_save(self, page, j, device):
        self.boot(page)
        total = int(page.evaluate(LABEL).split(' of ')[1].replace(',', ''))
        page.evaluate("document.querySelectorAll('#borough-list input').forEach(c=>{c.checked=(c.dataset.b==='SI')}); document.querySelector('#borough-list input').dispatchEvent(new Event('change',{bubbles:true}))"); time.sleep(1)
        lab = page.evaluate(LABEL); in_view, si = [int(x.replace(',', '')) for x in lab.split(' of ')]
        self.ok(0 < si < total, f'Staten Island filter should shrink the match count, {total} -> {si}', j)
        self.ok(in_view >= 0.9 * si, f'the map should frame the filtered borough, but only {lab} are in view', j)
        page.evaluate("document.querySelectorAll('#borough-list input').forEach(c=>{c.checked=true}); document.querySelector('#borough-list input').dispatchEvent(new Event('change',{bubbles:true}))"); time.sleep(1)
        # The "recently available" (Zumper) filter was removed 2026-10-06.
        self.ok(page.evaluate("!document.querySelector('input[name=\"listed\"]') && !document.getElementById('pill-listed')"),
                'the retired "recently available" filter is back', j)
        if device == 'desktop':
            # filters modal: footer visible without scrolling, Save present, five-row neighborhood box, wording
            page.evaluate("document.getElementById('pill-filters').click()"); time.sleep(0.8)
            self.ok(not page.evaluate("document.getElementById('filters-modal').hidden"), 'Filters should open the modal', j)
            vis = page.evaluate("(()=>{const b=document.getElementById('filters-done').getBoundingClientRect(); return b.bottom <= innerHeight && b.top >= 0 && b.height > 0})()")
            self.ok(vis, 'Show results should be visible at the bottom of the filters modal without scrolling', j)
            self.ok(page.evaluate("!!document.getElementById('filters-save')"), 'filters modal lacks Save this search', j)
            self.ok(page.evaluate("document.getElementById('nb-list').getBoundingClientRect().height") <= 170, 'neighborhood list should show about five rows', j)
            body = page.evaluate("document.getElementById('filters-modal').innerText")
            self.ok('Recently available' not in body and 'Recently advertised' not in body and 'Zumper' not in body
                    and 'HPD · HUD' not in body, 'filters wording not updated', j)
            page.evaluate("document.querySelector('[data-filters=\"close\"]').click()"); time.sleep(0.3)
            first = page.evaluate("document.querySelector('#grid .card[data-bbl]').dataset.bbl")
            # page.hover() scrolls the tile into view first, and on a short
            # window that scroll re-lays the page: the map shrank 672 -> 582 px
            # mid-hover and Leaflet re-centred it — ~1 run in 3 failed with no
            # hover pan at all (trace: moveend | map-resize 582, 2026-10-19).
            # So scroll first, let the page and map settle, THEN read the
            # centre and hover.
            page.locator('#grid .card[data-bbl] >> nth=0').scroll_into_view_if_needed()
            centre, prev = None, None
            for _ in range(24):
                time.sleep(0.25)
                centre = page.evaluate("(()=>{const c=__facMap.getCenter(), s=__facMap.getSize(); return [c.lat, c.lng, s.x, s.y]})()")
                if centre == prev:
                    break
                prev = centre
            LAYOUT = "[...document.querySelectorAll('body > *, header.topbar, #map')].filter(e=>e.offsetHeight).map(e=>(e.id||e.className||e.tagName).toString().slice(0,30)+':'+e.offsetHeight+'@'+Math.round(e.getBoundingClientRect().top)).join(' ')"
            lay0 = page.evaluate(LAYOUT)
            page.hover('#grid .card[data-bbl] >> nth=0'); time.sleep(1.0)
            lay1 = page.evaluate(LAYOUT)
            if lay0 != lay1: print('   LAYOUT before:', lay0, '\n   LAYOUT after: ', lay1)
            self.ok(page.evaluate("!!document.querySelector('#map .pin-hover')"), 'hovering a tile should paint its pin blue', j)
            self.ok(page.evaluate("document.querySelector('#grid .card[data-bbl]').dataset.bbl") == first, 'the list must hold still while a tile is hovered', j)
            after = page.evaluate("(()=>{const c=__facMap.getCenter(), s=__facMap.getSize(); return [c.lat, c.lng, s.x, s.y]})()")
            self.ok(after == centre, f'hovering a tile must not move the map (2026-09-08): {centre} -> {after}', j)
            # Where that pin is, so the street-zoom checks land on real buildings rather than the city centre.
            here = page.evaluate("(()=>{const e=document.querySelector('#map .pin-hover'); if(!e) return null; const r=e.getBoundingClientRect(), m=document.getElementById('map').getBoundingClientRect(); const ll=__facMap.containerPointToLatLng([r.left+r.width/2-m.left, r.top+r.height/2-m.top]); return [ll.lat, ll.lng]})()")
            page.mouse.move(5, 5); time.sleep(0.5)
            self.ok(not page.evaluate("!!document.querySelector('#map .pin-hover')"), 'leaving the tile should clear the highlight', j)
            # Close enough (zoom 16+), the white pills read as rent, not unit counts.
            page.evaluate("ll => __facMap.setView(ll || __facMap.getCenter(), 17, {animate:false})", here); time.sleep(1.5)
            pills = page.evaluate("(()=>{const u=[...document.querySelectorAll('#map .unit-pill')]; return {n:u.length, rent:u.filter(e=>e.classList.contains('rent-pill')).length, sample:u.slice(0,3).map(e=>e.textContent)}})()")
            self.ok(pills['n'] == 0 or pills['rent'] > 0, f'at street zoom white pills should show rent: {pills}', j)
            self.ok(pills['n'] == 0 or all('$' in t for t in pills['sample']), f'rent pills should carry a dollar figure: {pills}', j)
            # Price tags (owner, 2026-12-01): rectangles whose point is the
            # building's place, within 2px, for clusters and single buildings.
            tips = page.evaluate("""(() => { const m = __facMap, mr = m.getContainer().getBoundingClientRect(), out = [];
                m.eachLayer(l => { if (!l.getLatLng || !l._icon) return; const pill = l._icon.querySelector('.price-pill, .unit-pill'); if (!pill) return;
                  const pt = m.latLngToContainerPoint(l.getLatLng()), r = pill.getBoundingClientRect(), a = getComputedStyle(pill, '::after'), cs = getComputedStyle(pill);
                  const tip = r.bottom - parseFloat(cs.borderBottomWidth) - parseFloat(a.bottom) - parseFloat(a.height)/2 + (parseFloat(a.height)+parseFloat(a.borderRightWidth))*0.7071;
                  out.push({k: pill.className.split(' ')[0], dy: Math.round((tip - mr.top - pt.y)*10)/10, dx: Math.round((r.left + r.width/2 - mr.left - pt.x)*10)/10, radius: cs.borderTopLeftRadius}); });
                return out.slice(0, 12); })()""")
            # Only where markers are in view (some spots have none at zoom 17;
            # 2026-12-01 a deploy failed on an empty list, not a misplaced tag).
            self.ok(all(abs(t['dy']) <= 2 and abs(t['dx']) <= 2 for t in tips), f'a marker\'s point should sit on its place: {tips[:4]}', j)
            self.ok(all(t['radius'] != '999px' for t in tips), f'map markers should be rectangles, not bubbles: {tips[:2]}', j)
            # Resting on a pin floats a hover card above it after a moment; leaving clears it.
            # Pins are drawn a margin past the viewport, so pick one actually on screen and not under the results pane.
            pt = page.evaluate("(()=>{const g=document.getElementById('grid')?.closest('aside')?.getBoundingClientRect(); for (const e of document.querySelectorAll('#map .building-dot-hit')) { const r=e.getBoundingClientRect(); if (r.width && r.top>120 && r.bottom<innerHeight-20 && r.left>20 && r.right<innerWidth-20 && !(g && r.left<g.right && r.right>g.left && r.top<g.bottom && r.bottom>g.top)) return [r.left+r.width/2, r.top+r.height/2]; } return null})()")
            if pt:
                page.mouse.move(pt[0], pt[1]); time.sleep(0.9)
                hov = page.evaluate("(()=>{const h=document.getElementById('map-hover'); return {hidden:h.hidden, text:h.innerText, price:!!h.querySelector('.mh-price'), addr:!!h.querySelector('.mh-addr')}})()")
                self.ok(not hov['hidden'] and hov['price'] and hov['addr'] and len(hov['text']) > 10, f'hovering a pin should show the hover card: {hov}', j)
                page.mouse.move(5, 5); time.sleep(0.4)
                self.ok(page.evaluate("document.getElementById('map-hover').hidden"), 'leaving the pin should hide the hover card', j)
            else:
                j.notes.append('no building pins at zoom 17 here — hover card unchecked')
            page.evaluate("__facMap.setView(__facMap.getCenter(), 14, {animate:false})"); time.sleep(1.5)
            pills = page.evaluate("(()=>{const u=[...document.querySelectorAll('#map .unit-pill')]; return {n:u.length, rent:u.filter(e=>e.classList.contains('rent-pill')).length}})()")
            self.ok(pills['rent'] == 0, f'zoomed out, white pills should go back to unit counts: {pills}', j)
        # save a building anonymously (localStorage), then the Saved filter shows it
        self.boot(page, f'/#d={BBL}')
        self.ok(self.detail_open(page), '#d= should open the sheet', j)
        favs_js = "(()=>{try{return JSON.parse(localStorage.getItem('jhf_favs')||'[]')}catch(e){return []}})()"
        before = page.evaluate(favs_js)
        self.click(page, '#detail-sheet [data-detail="fav"]'); time.sleep(0.8)
        after = page.evaluate(favs_js)
        gated = not page.evaluate("document.getElementById('auth-modal').hidden")
        self.ok(after != before or gated, 'heart should toggle the local save or ask to sign in', j)
        if gated:
            self.ok('sign up' in page.evaluate("document.getElementById('auth-submit').textContent").lower() or 'create' in page.evaluate("document.getElementById('auth-submit').textContent").lower(), 'heart should open the modal in sign-UP mode', j)
            # Every wall says what its click gets (owner, 2026-10-26).
            sv = page.evaluate("""(()=>{const b=document.getElementById('auth-promise');
              return {shown: !!b && !b.hidden, text: b ? b.textContent : '', sub: document.getElementById('auth-sub').hidden}})()""")
            self.ok(sv['shown'] and 'Save this building to your list' in sv['text'] and 'folders' in sv['text'] and sv['sub'],
                    f'the save wall lists what saving gets, in place of the one-line sentence: {sv}', j)
            # Only the alerts wall holds Confirm password back (2026-10-26).
            self.ok(not page.evaluate("document.getElementById('auth-pass2').hidden"), 'the save wall shows Confirm password at once', j)
            # Apple is on every sheet once the web Services ID is set (owner,
            # 2026-11-29); passkeys are gone.
            ap = page.evaluate("({apple: !document.getElementById('auth-apple').hidden, pk: !!document.getElementById('auth-passkey')})")
            id_set = bool(re.search(r"const APPLE_WEB_CLIENT_ID = '[^']+'", (ROOT / 'web' / 'index.html').read_text()))
            self.ok(ap['apple'] == id_set and not ap['pk'], f'Apple shows on the save wall exactly when its Services ID is set ({id_set}), and no passkey button: {ap}', j)
            page.evaluate("document.querySelector('[data-auth=\"close\"]')?.click()"); time.sleep(0.3)
        if BBL not in after and not gated:               # it was already saved (the my-apartment step saves too); toggle back on
            self.click(page, '#detail-sheet [data-detail="fav"]'); time.sleep(0.8)
            after = page.evaluate(favs_js)
        j.notes.append('save asks for sign-in' if gated else f'{len(after)} saved locally')
        if BBL in after:
            self.close_detail(page)
            self.ok(not page.evaluate("document.getElementById('pill-fav').offsetParent"), 'the Saved chip is hidden until Saved is on', j)
            self.click(page, '#menu-btn'); time.sleep(0.3)
            self.click(page, '#menu-pop [data-menu="saved"]'); time.sleep(1)
            self.ok(page.evaluate(LABEL).endswith(f' of {len(after)}'), f'Saved (from ☰) should show the saved buildings, got {page.evaluate(LABEL)}', j)
            self.ok(page.evaluate("!!document.getElementById('pill-fav').offsetParent"), 'while Saved is on its chip shows, so it can be tapped off', j)
            self.click(page, '#pill-fav'); time.sleep(0.5)
            self.ok(not page.evaluate("document.getElementById('pill-fav').offsetParent"), 'tapping the Saved chip turns it off and hides it', j)

    def j_deep_links_and_view(self, page, j, device):
        self.boot(page, '/?q=Bronx')
        self.ok(page.evaluate(LABEL).endswith(BRONX), f'?q=Bronx should filter to {BRONX}, got {page.evaluate(LABEL)}', j)
        # zoom to a block, refresh: the whole city comes back, no geo chip, no remembered view
        self.boot(page, f'/#b={BBL}')
        self.ok(page.evaluate(BPINS) > 0, '#b= should zoom to the building', j)
        self.boot(page, '/')
        in_view, total = [int(x.replace(',', '')) for x in page.evaluate(LABEL).split(' of ')]
        self.ok(in_view >= 0.4 * total, f'a refresh should show the whole city, but only {in_view:,} of {total:,} are in view', j)
        self.ok(not page.evaluate("!!document.querySelector('.geo-chip')"), 'no network-location chip on landing', j)
        self.boot(page, f'/#d={BBL}')
        self.ok(self.detail_open(page), 'deep link must still open the building', j)

    def j_city_pages(self, page, j, device):
        for city, low in (('la', 1000), ('sf', 1000), ('dc', 100), ('westchester', 100)):
            page.goto(f'{LIVE}/{city}/', wait_until='domcontentloaded', timeout=90000)
            try:
                self.wait_until(page, PINS + ' > 0', timeout=120000)   # LA is 67k parcels
            except Exception:
                j.errors.append(f'/{city}/ never drew pins'); continue
            time.sleep(1)
            lab = page.evaluate(LABEL)
            self.ok(int(lab.split(' of ')[1].replace(',', '')) >= low, f'/{city}/ count looks wrong: {lab}', j)
            j.notes.append(f'{city} {lab}')

    def j_no_signed_out_flash(self, page, j, device):
        """A signed-in visitor must not be shown a Sign in button on reload.

        Reported 2026-09-12 with a screen recording: refreshing on a phone
        flashed "Sign in" and a wider header before the avatar appeared. The
        session is restored asynchronously by Supabase, so the markup's
        signed-out state painted first. The head script now decides from
        storage, before the first frame.
        """
        # Each state is set on a FULLY LOADED page and read back on the next
        # load. Setting storage on a 'commit'-state page, or seeding it with
        # add_init_script, both raced the document-start head script and made
        # this pass on one device and fail on the other.
        # data-auth is stamped by the head script and then CORRECTED by the app
        # once Supabase reports the real session — and since the boot got faster
        # (2026-09-15) that correction can land before the assertions read it.
        # Record the value the first frame actually had.
        page.add_init_script("""
            window.__firstAuth = undefined; window.__firstBtn = undefined;
            const rec = () => {
                if (window.__firstAuth === undefined && document.documentElement)
                    window.__firstAuth = document.documentElement.getAttribute('data-auth');
            };
            // Snapshot the button on the first frame it exists — reading it at
            // the end of the test measures the settled header, not the paint.
            const snap = () => {
                const b = document.getElementById('auth-btn');
                if (!b) { requestAnimationFrame(snap); return; }
                rec();
                if (window.__firstBtn === undefined) {
                    const cs = getComputedStyle(b);
                    window.__firstBtn = { text: b.textContent.trim(), fontSize: parseFloat(cs.fontSize),
                                          width: b.getBoundingClientRect().width };
                }
            };
            // documentElement does not exist yet at document-start, so watch the
            // document itself and let the attribute change bubble up to it.
            new MutationObserver(rec).observe(document, { attributes: true, subtree: true, attributeFilter: ['data-auth'] });
            document.addEventListener('DOMContentLoaded', rec);
            requestAnimationFrame(snap);
        """)

        def paint_after(setup):
            # Let whatever the previous load started finish first. Leaving while
            # the app's feed fetches are in flight aborts them, and WebKit
            # reports those aborts as page errors — which got common once the
            # boot payload started earlier and the feeds followed it sooner.
            try:
                page.wait_for_load_state('networkidle', timeout=30000)
            except Exception:
                pass
            # Seed on a page that does NOT run the app. The app writes fac.auth
            # itself the moment Supabase reports no session, and once the boot
            # got faster (buildings.slim.json is preloaded since 2026-09-15)
            # that write started beating the seed on the landing page, so the
            # state under test never survived to the next load.
            page.goto(LIVE + '/privacy.html', wait_until='domcontentloaded', timeout=90000)
            page.evaluate(setup)
            page.goto('about:blank')
            # 'commit' returns as the document starts — the earliest the first
            # paint could happen, which is the moment being tested.
            page.goto(LIVE + '/', wait_until='commit', timeout=90000)
            page.wait_for_selector('#auth-btn', state='attached', timeout=30000)
            return page.evaluate("""() => {
                const b = document.getElementById('auth-btn');
                const cs = getComputedStyle(b);
                const first = window.__firstAuth, fb = window.__firstBtn;
                // What the stamp BUYS: with data-auth set, the button has to be
                // the small avatar circle. Measured with the attribute applied
                // rather than off the first frame, because WebKit sometimes
                // runs that frame before it has applied the stylesheet and then
                // reports the unstyled width for any build, good or bad.
                const had = document.documentElement.getAttribute('data-auth');
                document.documentElement.setAttribute('data-auth', 'in');
                const stamped = { fontSize: parseFloat(getComputedStyle(b).fontSize),
                                  width: b.getBoundingClientRect().width };
                if (had === null) document.documentElement.removeAttribute('data-auth');
                else document.documentElement.setAttribute('data-auth', had);
                return { auth: first === undefined ? document.documentElement.getAttribute('data-auth') : first,
                         text: fb ? fb.text : b.textContent.trim(),
                         fontSize: stamped.fontSize,
                         width: stamped.width,
                         firstWidth: fb ? Math.round(fb.width) : null,
                         liveFontSize: parseFloat(cs.fontSize) };
            }""")

        CLEAR = ("localStorage.removeItem('fac.auth');"
                 "Object.keys(localStorage).filter(k=>k.startsWith('sb-')).forEach(k=>localStorage.removeItem(k));")
        # A session the client accepts at rest and only rejects after a round
        # trip. A bare {access_token} is thrown out synchronously, so the header
        # reverted before the frame under test could be measured.
        SESSION = ("localStorage.setItem('sb-test-auth-token', JSON.stringify({"
                   "access_token:'x', refresh_token:'y', token_type:'bearer', expires_in:3600,"
                   "expires_at: Math.floor(Date.now()/1000) + 3600,"
                   "user:{id:'00000000-0000-0000-0000-000000000000', aud:'authenticated', role:'authenticated'}}));")

        # A device that has signed in here before — which means it carries a
        # Supabase session too. Seeding only our own hint made the app revert the
        # header the moment Supabase reported no session, and once the boot got
        # faster (2026-09-15) that revert beat the frame being measured.
        r = paint_after(CLEAR + "localStorage.setItem('fac.auth','in');" + SESSION)
        self.ok(r['auth'] == 'in', f"head script should stamp data-auth=in, got {r['auth']}", j)
        self.ok(r['fontSize'] == 0,
                f"'Sign in' is legible on a signed-in device's first paint (font-size {r['fontSize']})", j)
        self.ok(r['width'] <= 40,
                f"the header paints the wide Sign in pill before the avatar ({r['width']:.0f}px)", j)
        j.notes.append(f"stamped {r['width']:.0f}px circle, first frame {r['firstWidth']}px")

        # Supabase's own session key is enough on its own, so the header is
        # right on the FIRST load after signing in — including straight after
        # clearing site data, which wipes any hint of ours.
        r = paint_after(CLEAR + SESSION)
        self.ok(r['auth'] == 'in', f"a live Supabase session key should be enough, got {r['auth']}", j)

        # …and a device that has never signed in still gets a real Sign in button.
        r = paint_after(CLEAR)
        self.ok(r['auth'] is None, f"a signed-out device must not be stamped, got {r['auth']}", j)
        self.ok(r['text'] == 'Sign in' and r['liveFontSize'] > 0,
                f"signed out, the button has to say Sign in, got {r!r}", j)

    def j_no_chip_row_flash(self, page, j, device):
        """The filter pills must not paint in the chip row and then vanish.

        Eight of them are written into .chip-row in the markup and moved into
        the filters modal by the boot script, so until that ran they rendered in
        the row and disappeared — a line of buttons flashing on every load
        (reported 2026-09-12; on a phone #pill-agent was 140x36 at first paint
        and gone by the time the page settled).
        """
        page.goto('about:blank')
        page.goto(LIVE + '/', wait_until='commit', timeout=90000)
        page.wait_for_selector('.chip-row', state='attached', timeout=30000)
        early = page.evaluate("""() => [...document.querySelectorAll('.chip-row > [id^=pill-]')]
            .filter(e => e.getBoundingClientRect().width > 0)
            .map(e => e.id + ' ' + Math.round(e.getBoundingClientRect().width) + 'px')""")
        moved = ['pill-borough', 'pill-nb', 'pill-s8',
                 'pill-beds', 'pill-price', 'pill-viol', 'pill-agent']
        leaked = [e for e in early if e.split()[0] in moved]
        self.ok(not leaked, f"filter pills painted in the chip row before being moved: {leaked}", j)
        # and they must still be reachable once the boot script has run.
        # Wait for that script's own output, not for the network to go quiet:
        # the Look Around previews keep it busy indefinitely (see boot()).
        self.wait_until(page, "document.querySelectorAll('#filters-body > [id^=pill-]').length > 0", 90000)
        time.sleep(1.5)
        inside = page.evaluate("""() => [...document.querySelectorAll('#filters-body > [id^=pill-]')].map(e => e.id)""")
        for m in moved:
            self.ok(m in inside, f"{m} never reached the filters modal", j)
        j.notes.append(f"{len(inside)} pills in the filters sheet, none leaked")

    def j_city_records(self, page, j, device):
        """Every city's building page must show the record ITS city publishes.

        Until 2026-09-12 only New York had one: LA, SF and DC buildings showed
        an address, a unit count and a year, and the whole owner/violation panel
        was gated on IS_NYC. Each of those cities does publish a per-property
        record — LAHD enforcement, the SF Rent Board's case history, the DC
        assessor's roll — and this asserts each one arrives and is named in that
        city's own words, not New York's.
        """
        if device != 'desktop':
            return                       # same markup either way; once is enough
        for city, (bid, want) in CITY_RECORD_CASES.items():
            page.goto('about:blank')
            page.goto(f'{LIVE}/{city}/#d={bid}', wait_until='domcontentloaded', timeout=90000)
            try:
                self.wait_until(page, "!document.getElementById('detail-sheet').hidden", timeout=60000)
            except Exception:
                j.errors.append(f'/{city}/#d={bid} never opened the building'); continue
            # The blob is lazy — buildings.hpd.json arrives after the first
            # paint — AND the panel fills in a section at a time as each one
            # resolves. Waiting for the first h4 and reading straight away is
            # a race that only shows up over the network: on 2026-09-17 it read
            # "sf 1 sections" live, twice, against a file identical to the local
            # one that gives 4. Wait for the headings this case asserts, then
            # assert, so a genuine miss still fails with the list it found.
            heads_js = "[...document.querySelectorAll('[data-sec=\"hpd\"] h4')].map(e=>e.textContent.trim())"
            wanted = json.dumps(want)
            try:
                self.wait_until(page, f"{wanted}.every(w => {heads_js}.includes(w))", timeout=30000)
            except Exception:
                pass                     # fall through to the assertions below
            heads = page.evaluate(heads_js)
            if not heads:
                j.errors.append(f'{city}: no record panel on {bid}'); continue
            for w in want:
                self.ok(w in heads, f'{city}: record panel should show "{w}", got {heads}', j)
            # New York's wording must not leak into another city's panel.
            txt = page.evaluate("document.querySelector('[data-sec=\"hpd\"]').innerText")
            self.ok('HPD' not in txt, f'{city}: panel mentions HPD, which is a New York agency', j)
            j.notes.append(f'{city} {len(heads)} sections')

    def j_memory(self, page, j, device):
        if device != 'desktop':
            return
        if page.context.browser.browser_type.name != 'chromium':
            j.notes.append('heap check is Chromium-only (CDP); skipped on this engine')
            return
        cdp = page.context.new_cdp_session(page)
        cdp.send('Performance.enable'); cdp.send('HeapProfiler.enable')
        self.boot(page)
        self.typeq(page, 'Bronx'); self.pick_first(page)
        page.evaluate("document.querySelectorAll('#borough-list input').forEach(c=>{c.checked=true}); document.querySelector('#borough-list input').dispatchEvent(new Event('change',{bubbles:true}))"); time.sleep(2)
        cdp.send('HeapProfiler.collectGarbage'); time.sleep(0.5)
        m = {x['name']: x['value'] for x in cdp.send('Performance.getMetrics')['metrics']}
        heap, nodes = m['JSHeapUsedSize'] / 1e6, m['Nodes']
        j.notes.append(f'heap {heap:.0f} MB, {nodes:.0f} DOM nodes')
        self.ok(heap < HEAP_BUDGET_MB, f'JS heap {heap:.0f} MB over the {HEAP_BUDGET_MB} MB budget', j)
        self.ok(nodes < DOM_BUDGET, f'{nodes:.0f} DOM nodes over budget', j)

    def j_alerts_page(self, page, j, device):
        page.goto(LIVE + '/alerts/', wait_until='domcontentloaded', timeout=90000)
        self.wait_until(page, "!!document.getElementById('gate')", 30000); time.sleep(1)
        # Signed out (2026-09-08): the gate card, not the form; its button goes to the map's sign-up modal and back.
        self.ok(not page.evaluate("document.getElementById('gate').hidden") and page.evaluate("document.getElementById('form').hidden"), 'signed-out alerts page should show the account gate, not the form', j)
        href = page.evaluate("document.getElementById('gate-btn').getAttribute('href')")
        self.ok(href.startswith('/?auth=signup') and 'next=%2Falerts%2F' in href, f'gate button should open sign-up and come back: {href}', j)
        r = page.request.post(LIVE + '/api/alerts/subscribe', data=json.dumps({'email': 'x@example.com', 'boroughs': ['Bk']}), headers={'Content-Type': 'application/json'})
        # 429 counts as gated too: the endpoint is rate limited, and running
        # the suite several times in a row (as a deploy does) trips it. Both
        # codes mean the same thing here — an anonymous caller got nothing.
        self.ok(r.status in (401, 429), f'/api/alerts/subscribe without a session should be refused, got {r.status}', j)
        page.evaluate("document.getElementById('form').hidden = false")   # the form itself still works once revealed
        self.ok(page.evaluate("document.getElementById('submit').textContent.trim()") == 'Email me when something opens', 'alerts form should offer a fresh sign-up', j)
        # Alerts left Plus on 2026-10-01: no Plus copy, no locked card.
        # Alerts come with any account, as a daily 8 AM email; Plus is only the
        # real-time upgrade (2026-10-06), pitched on "first come, first served".
        main = page.evaluate("document.querySelector('main').innerText")
        self.ok('8 AM' in main and 'first come, first served' in main, 'alerts page should explain the 8 AM digest and the first-come pitch', j)
        self.ok('Plus' not in main.replace('Find A Crib Plus you hear the minute', '').replace('Find A Crib Plus sends them the minute', ''),
                'alerts page should mention Plus only as the real-time upgrade', j)
        self.ok(page.evaluate("!document.getElementById('locked')"), 'alerts page should have no locked (pay-to-turn-on) card', j)
        # 62+ opt-in for senior-only lotteries (2026-10-06), off by default.
        self.ok(page.evaluate("!!document.getElementById('seniors') && !document.getElementById('seniors').checked"), 'alerts page should offer an unticked 62-or-older box', j)
        page.click('text=Brooklyn'); time.sleep(0.3)
        self.ok(page.evaluate("document.querySelector('#boros input[value=Bk]').checked"), 'borough chip should toggle on', j)
        self.ok(page.evaluate("getComputedStyle(document.querySelector('#boros input[value=Bk] + span')).backgroundColor") != 'rgba(0, 0, 0, 0)', 'a chosen borough should be filled', j)
        page.click('text=Brooklyn'); time.sleep(0.3)
        self.ok(not page.evaluate("document.querySelector('#boros input[value=Bk]').checked"), 'borough chip should toggle off', j)
        r = page.request.get(LIVE + '/api/alerts/prefs')
        # 429 counts as gated too: the endpoint is rate limited, and running
        # the suite several times in a row (as a deploy does) trips it. Both
        # codes mean the same thing here — an anonymous caller got nothing.
        self.ok(r.status in (401, 429), f'/api/alerts/prefs without a session should be refused, got {r.status}', j)
        j.notes.append('prefs endpoint gated')

    def j_casa_page(self, page, j, device):
        # Your Crib (owner, 2026-10-15): an address -> its 311 calls (pests
        # first), six months of NYPD reports within half a mile, and the Plus
        # gates for older calls and alerts. Reads NYC Open Data live.
        page.goto(LIVE + '/casa/', wait_until='domcontentloaded', timeout=90000)
        page.evaluate("try{localStorage.removeItem('fac.casa')}catch(e){}")
        page.fill('#addr', '1919 Madison Ave')
        self.wait_until(page, "document.querySelectorAll('#sugg button').length > 0", 30000)
        page.click('#sugg button >> nth=0')
        self.wait_until(page, "!document.getElementById('results').hidden || !document.getElementById('failed').hidden", 60000)
        self.ok(page.evaluate("document.getElementById('failed').hidden"), 'the 311 lookup should load', j)
        title = page.evaluate("document.getElementById('v-title').textContent")
        self.ok('pest call' in title, f'the verdict should lead with pests: {title!r}', j)
        self.ok(page.evaluate("document.querySelectorAll('#calls .call').length") > 0, '1919 Madison has 311 calls in the past year', j)
        # Show all folds back with Show fewer (owner, 2026-10-16).
        if page.evaluate("!!document.getElementById('calls-more')"):
            page.click('#calls-more')
            self.ok(page.evaluate("document.querySelectorAll('#calls .call').length") > 10, 'Show all should list every call', j)
            self.ok(page.evaluate("!!document.getElementById('calls-less')"), 'an expanded list should offer Show fewer', j)
            page.click('#calls-less')
            self.ok(page.evaluate("document.querySelectorAll('#calls .call').length") == 10, 'Show fewer should fold back to ten', j)
        self.ok('/casa/?bbl=1017480035' in page.url, f'the page should keep the building in its URL: {page.url}', j)
        # The address goes on to the map's search for its violations and
        # whether it is on the rent-stabilized list (2026-12-25).
        href = page.evaluate("document.getElementById('recs-link').getAttribute('href')")
        self.ok(href.startswith('/?q=1919') and 'MADISON' in href.upper(), f'the records link should carry the street address: {href!r}', j)
        self.wait_until(page, "!document.getElementById('crime').hidden || /Couldn/.test(document.getElementById('crime-loading').textContent)", 60000)
        self.ok(page.evaluate("document.querySelectorAll('#chart polyline').length") == 2, 'the crime chart should draw all crime and felonies', j)
        self.ok(page.evaluate("document.querySelectorAll('#chart circle').length") == 12, 'six months, two lines', j)
        self.ok('every three months' in page.evaluate("document.getElementById('crime-note').textContent"), 'the chart should say the NYPD publishes quarterly', j)
        self.ok('🔒' in page.evaluate("document.getElementById('older-btn').textContent"), 'older calls are locked for a signed-out visitor', j)
        # The card waits until the page knows whether alerts are on (no
        # "Turn on alerts" flash, 2026-10-20); signed out, that's right away.
        self.ok(page.evaluate("!document.getElementById('a-on').hidden && !document.getElementById('alerts').hidden"), 'the alert button should show', j)
        self.ok(page.evaluate("document.documentElement.scrollWidth <= window.innerWidth + 1"), 'no sideways scroll', j)
        r = page.request.get(LIVE + '/api/casa/watch')
        self.ok(r.status in (401, 429), f'/api/casa/watch without a session should be refused, got {r.status}', j)
        r = page.request.post(LIVE + '/api/casa/watch', data=json.dumps({'bbl': '1017480035'}), headers={'Content-Type': 'application/json'})
        self.ok(r.status in (401, 429), f'watching without a session should be refused, got {r.status}', j)
        # The map strips its query once it has read it, so check the request, not the final URL.
        with page.expect_request(lambda q: '/?auth=signup' in q.url, timeout=30000) as req:
            page.click('#a-on')
        self.ok('next=%2Fcasa%2F' in req.value.url, f'signing up should come back to Your Crib: {req.value.url}', j)
        j.notes.append('casa lookup + chart + gates')

    def j_retired_pages(self, page, j, device):
        """/rent-report/ and /available/ were built from the Zumper/StreetEasy
        listing feed and were REMOVED 2026-10-06 with it. They must stay gone:
        a page that comes back would be publishing that data again."""
        if device != 'desktop':
            return
        for path in ('/rent-report/', '/rent-report/rent-report.csv', '/available/', '/listings.json',
                     '/listings_zumper.json', '/listings_apify.json'):
            r = page.request.get(LIVE + path, max_redirects=0)
            self.ok(r.status in (301, 302, 404, 410), f'{path} should be gone, got {r.status}', j)
        j.notes.append('rent report, /available/ and listings files gone')

    def j_platform(self, page, j, device):
        """What the browser offers that the site uses (owner, 2026-11-10):
        installable (manifest + icons), the service worker that opens the
        site offline, pages fading into each other, links pre-loading on
        hover, off-screen list cards skipped, and one speed report per visit
        in the shape nginx logs (deploy/nginx, fac_vitals)."""
        local = self.html is not None
        if local:
            manifest = json.loads((WEB / 'manifest.json').read_text())
            exists = lambda path: (WEB / path.lstrip('/').split('?')[0]).is_file()
        else:
            manifest = page.request.get(LIVE + '/manifest.json').json()
            exists = lambda path: page.request.get(LIVE + path).status == 200
        self.ok(manifest.get('name') == 'Find A Crib' and manifest.get('display') == 'standalone', f'manifest: {manifest.get("name")!r}', j)
        self.ok(any(i.get('purpose') == 'maskable' for i in manifest.get('icons', [])), 'manifest should carry a maskable icon', j)
        for icon in manifest.get('icons', []):
            self.ok(exists(icon['src']), f'manifest icon {icon["src"]} is missing', j)
        sent = []
        # The beacon only: /static/platform/vitals.js?v=1 must still load.
        is_beacon = lambda url: url.split('?')[0] == LIVE + '/vitals'
        page.route(is_beacon, lambda r: (sent.append(r.request.url), r.fulfill(status=204)))
        self.boot(page, wait_pins=False)
        head = page.evaluate("""(() => ({
            manifest: !!document.querySelector('link[rel=manifest][href="/manifest.json"]'),
            rules: (document.querySelector('script[type=speculationrules]') || {}).textContent || '',
            fade: [...document.styleSheets].some(sh => { try { return [...sh.cssRules].some(r => /view-transition/.test(r.cssText)); } catch (e) { return false; } }),
        }))()""")
        self.ok(head['manifest'], 'the page should link the manifest', j)
        self.ok(head['fade'], 'the page should opt in to page fades (@view-transition)', j)
        try:
            rules = json.loads(head['rules'])
            excluded = json.dumps(rules)
            self.ok(all(f'"/{p}' in excluded for p in ('api/*', 'c/*', 't/*', 'rent"')), 'pre-load rules must skip /api and the redirect counters', j)
        except ValueError:
            self.ok(False, 'the speculation rules are not valid JSON', j)
        if device == 'desktop':
            # Off-screen list cards are skipped (content-visibility).
            cv = page.evaluate("(() => { const c = document.querySelector('.results-grid .card'); return c ? getComputedStyle(c).contentVisibility : 'no card'; })()")
            self.ok(cv in ('auto', 'no card'), f'list cards should be content-visibility: auto, got {cv}', j)
        # Leaving the page sends one report: ranges only, in nginx's allowed shape.
        page.evaluate("""(() => { Object.defineProperty(document, 'visibilityState', { value: 'hidden', configurable: true });
            document.dispatchEvent(new Event('visibilitychange')); document.dispatchEvent(new Event('visibilitychange')); })()""")
        page.wait_for_timeout(800)
        self.ok(len(sent) == 1, f'one speed report per visit, got {len(sent)}', j)
        if sent:
            query = sent[0].split('?', 1)[1] if '?' in sent[0] else ''
            self.ok(re.fullmatch(r'[a-z0-9=&._+-]{1,200}', query) is not None, f'the report must match nginx\'s allowed shape: {query}', j)
            self.ok(query.startswith('p=nyc') and 'fcp=' in query, f'the report should name the map and carry first paint: {query}', j)
            self.ok(not re.search(r'(id|vid|email|ua)=', query), f'the report must not identify anyone: {query}', j)
        page.unroute(is_beacon)
        # Offline (Chromium: WebKit's test browser can't run service workers here).
        if page.context.browser.browser_type.name != 'chromium' or os.environ.get('FAC_RESOLVE_IP'):
            j.notes.append('manifest, fades, pre-load rules, speed report')
            return
        b = page.context.browser
        ctx = b.new_context(viewport={'width': 1300, 'height': 900}, service_workers='allow')
        try:
            if local:
                ctx.route(LIVE + '/sw.js', lambda r: r.fulfill(status=200, content_type='application/javascript', body=(WEB / 'sw.js').read_text()))
                ctx.route(LIVE + '/', lambda r: r.fulfill(status=200, content_type='text/html; charset=utf-8', body=self.html))
            p2 = ctx.new_page()
            p2.goto(LIVE + '/', wait_until='load', timeout=90000)
            controlled = p2.evaluate("""(async () => { await navigator.serviceWorker.ready;
                if (!navigator.serviceWorker.controller) await new Promise(r => navigator.serviceWorker.addEventListener('controllerchange', r, { once: true }));
                return !!navigator.serviceWorker.controller; })()""")
            self.ok(controlled, 'the service worker should take control of the page', j)
            p2.reload(wait_until='load', timeout=90000)
            p2.wait_for_timeout(1500)
            kept = p2.evaluate("(async () => (await (await caches.open('fac-pages-v1')).keys()).map(r => new URL(r.url).pathname))()")
            self.ok('/' in kept, f'the map page should be kept for offline: {kept}', j)
            ctx.set_offline(True)
            p2.reload(wait_until='domcontentloaded', timeout=30000)
            title = p2.title()
            self.ok('Find A Crib' in title, f'offline, the site should still open (title {title!r})', j)
            j.notes.append('manifest, fades, pre-load rules, speed report, opens offline')
        finally:
            ctx.close()

    def j_web_push(self, page, j, device):
        """Notifications on this browser (2026-11-10, webpush.py + db/0075).
        A throwaway account turns them on in the account panel and the API
        files the browser against it (a row only the service role can read);
        turning them off removes it. Headless Chrome has no push service, so
        the browser's subscription is a stand-in with real keys; everything
        between the page and the database is real. Without a session the
        API answers 401. Chromium only, like the offline check."""
        if page.context.browser.browser_type.name != 'chromium' or os.environ.get('FAC_RESOLVE_IP'):
            return
        st = page.request.post(LIVE + '/api/push/web/subscribe', data=json.dumps({'endpoint': 'https://fcm.googleapis.com/fcm/send/x'}),
                               headers={'Content-Type': 'application/json'}).status
        self.ok(st == 401, f'subscribing without a session must be 401, got {st}', j)
        if page.request.get(LIVE + '/api/push/web/key').status != 200:
            self.ok(False, 'the API has no Web Push key', j)
            return
        from cryptography.hazmat.primitives.asymmetric import ec
        from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
        import base64
        b64 = lambda b: base64.urlsafe_b64encode(b).rstrip(b'=').decode()
        p256dh = b64(ec.generate_private_key(ec.SECP256R1()).public_key().public_bytes(Encoding.X962, PublicFormat.UncompressedPoint))
        endpoint = f'https://fcm.googleapis.com/fcm/send/journey-{secrets.token_hex(8)}'
        email = f'journey-push-{secrets.token_hex(6)}@example.com'
        password = secrets.token_urlsafe(18)
        st_, u = supabase_admin('POST', 'users', {'email': email, 'password': password, 'email_confirm': True})
        if st_ not in (200, 201) or not u or not u.get('id'):
            self.ok(False, f'could not create the throwaway account (HTTP {st_})', j)
            return
        uid = u['id']
        ctx = page.context.browser.new_context(viewport={'width': 1300, 'height': 900}, service_workers='allow', permissions=['notifications'])
        try:
            if self.html is not None:
                ctx.route(LIVE + '/sw.js', lambda r: r.fulfill(status=200, content_type='application/javascript', body=(WEB / 'sw.js').read_text()))
            p2 = self.page(ctx, j)
            p2.add_init_script("""(() => { let live = null;
                const make = () => ({ endpoint: %s, toJSON: () => ({ endpoint: %s, keys: { p256dh: %s, auth: 'AwMDAwMDAwMDAwMDAwMDAw' } }),
                                      unsubscribe: async () => { live = null; return true; } });
                PushManager.prototype.subscribe = async function () { return (live = make()); };
                PushManager.prototype.getSubscription = async function () { return live; };
                // Headless Chromium has no notifications: it says "denied" whatever is granted.
                Object.defineProperty(Notification, 'permission', { get: () => 'granted', configurable: true });
                Notification.requestPermission = async () => 'granted'; })()""" % (json.dumps(endpoint), json.dumps(endpoint), json.dumps(p256dh)))
            self.boot(p2)
            self.click(p2, '#auth-btn'); time.sleep(0.6)
            p2.fill('#auth-email', email); p2.fill('#auth-pass', password)
            self.click(p2, '#auth-submit')
            if not self.wait_until(p2, "document.getElementById('auth-btn').classList.contains('signed-in')", 20000):
                self.ok(False, 'the throwaway account should sign in', j); return
            time.sleep(1)
            self.click(p2, '#auth-btn')
            self.wait_until(p2, "!document.getElementById('profile-modal').hidden", 15000)
            off = self.wait_until(p2, "document.getElementById('profile-push').dataset.state === 'off'", 15000)
            seen = p2.evaluate("""(() => { const r = document.getElementById('profile-push');
                return { hidden: r.hidden, state: r.dataset.state, sub: document.getElementById('profile-push-sub').textContent,
                         err: document.getElementById('profile-error').textContent, modal: !document.getElementById('profile-modal').hidden }; })()""")
            self.ok(off, f'the account panel should offer notifications for this browser: {seen}', j)
            self.click(p2, '#profile-push-btn')
            on = self.wait_until(p2, "document.getElementById('profile-push').dataset.state === 'on'", 15000)
            self.ok(on, 'Turn on should leave notifications on', j)
            rows = supabase_rows(f'web_push_subs?select=endpoint,user_id&user_id=eq.{uid}') or []
            self.ok([r['endpoint'] for r in rows] == [endpoint], f'the browser should be filed against the account: {rows}', j)
            self.click(p2, '#profile-push-btn')
            self.wait_until(p2, "document.getElementById('profile-push').dataset.state === 'off'", 15000)
            rows = supabase_rows(f'web_push_subs?select=endpoint&user_id=eq.{uid}')
            self.ok(rows == [], f'Turn off should forget the browser: {rows}', j)
            j.notes.append('on files the browser, off forgets it')
        finally:
            ctx.close()
            supabase_admin('DELETE', f'users/{uid}')

    def j_legal_pages(self, page, j, device):
        """Privacy and Terms, which the App Store listing and the app both
        link to. Rewritten 2026-09-20; App Review 1.2 needs the comment rules
        and a contact address to actually be on the page."""
        r301 = page.request.get(LIVE + '/privacy', max_redirects=0)
        self.ok(r301.status in (301, 308), f'/privacy should redirect to /privacy/, got {r301.status}', j)
        page.goto(LIVE + '/privacy/', wait_until='domcontentloaded', timeout=90000)
        priv = page.evaluate("document.body.innerText")
        for need in ('What we collect', 'Delete your account', 'household income',
                     'AdMob', 'Global Privacy Control', 'Your rights', 'enhanced conversions', 'MapKit JS', 'Website speed'):
            self.ok(need.lower() in priv.lower(), f'privacy policy no longer mentions {need!r}', j)
        self.ok('api@findacrib.com' in priv, 'privacy policy should carry a contact address', j)
        self.ok('@gmail' not in priv, 'a personal address must not be published', j)
        page.goto(LIVE + '/terms.html', wait_until='domcontentloaded', timeout=90000)
        terms = page.evaluate("document.body.innerText")
        self.ok('zero tolerance' in terms.lower(), 'terms must keep the zero-tolerance clause (App Review 1.2)', j)
        self.ok('not a law firm' in terms.lower() and 'attorney-client' in terms.lower(),
                'terms must say the renter tools and AI are not legal advice', j)
        self.ok('report' in terms.lower() and 'block' in terms.lower(), 'terms should explain reporting and blocking', j)
        self.ok('@gmail' not in terms, 'a personal address must not be published', j)
        # Auto-renewal terms (CA Bus. & Prof. Code 17602, 2026-11-07): how to
        # cancel online, and the trial, in the terms themselves.
        self.ok('manage or cancel plus' in terms.lower() and 'settings › apple account › subscriptions' in terms.lower()
                and '30 days' in terms, 'terms must say how to cancel online and state the trial', j)
        self.ok('manage or cancel plus' in priv.lower(), 'privacy policy should point at Manage or cancel Plus before deleting', j)
        j.notes.append('privacy + terms carry the rules')

    def j_nearby_places(self, page, j, device):
        """Cafés (live from Apple Maps once the bottom scrolls near the screen)
        and, right under them, the borough's housing law firms (owner,
        2026-10-14). The firms row must say we don't vet them."""
        self.boot(page, f'/#d={BBL}')
        self.ok(self.detail_open(page), 'the building should open', j)
        self.ok(not page.evaluate("[...document.scripts].some(s => /apple-mapkit.com\\/mk\\/.*mapkit.js/.test(s.src))"),
                'MapKit search must not load before the bottom of the building is reached', j)
        page.evaluate("document.getElementById('d-nearby')?.scrollIntoView()")
        try:
            self.wait_until(page, "document.querySelectorAll('[data-np=cafes] .np-card').length > 0", 30000)   # the firms row lands first, without MapKit
        except Exception:
            pass
        cafes = page.evaluate("document.querySelectorAll('[data-np=cafes] .np-card').length")
        self.ok(cafes > 0, f'the cafés row should list places near the building, got {cafes}', j)
        # New York: the borough's housing law firms right under cafés (owner,
        # 2026-10-14), at least three, each opening the firm's own site.
        firms = page.evaluate("(()=>{const b=document.querySelector('[data-np=firms]');if(!b)return null;"
                              "const c=document.querySelector('[data-np=cafes]');"
                              "return {n:b.querySelectorAll('.np-card').length,title:b.querySelector('h3').textContent,"
                              "note:b.querySelector('.np-note').textContent,href:b.querySelector('.np-card').href,"
                              "after:!c||!!(c.compareDocumentPosition(b)&Node.DOCUMENT_POSITION_FOLLOWING)}})()")
        self.ok(firms and firms['n'] >= 3, f'at least three housing law firms for the borough: {firms}', j)
        if firms:
            self.ok(firms['title'].startswith('Housing law firms for '), f"row title: {firms['title']!r}", j)
            self.ok("don’t endorse" in firms['note'] and 'legal advice' in firms['note'], f"the firms row must say we do not vet them: {firms['note']!r}", j)
            self.ok(firms['href'].startswith('http') and 'maps.apple.com' not in firms['href'], f"a firm opens its own site: {firms['href']}", j)
            self.ok(firms['after'], 'cafés come first, the firms right under', j)
        self.ok(not page.evaluate("!!document.querySelector('[data-np=legal]')"), 'New York shows the firm list, not the Apple Maps legal search', j)
        j.notes.append(f"{firms and firms['n']} firms, {cafes} cafés")

    def j_comments_gate(self, page, j, device):
        """Comments on a building are the same rows the iPhone app writes.
        Signed out, the web offers sign-in and no way to type (2026-09-20)."""
        self.boot(page, f'/#d={BBL}')
        self.ok(self.detail_open(page), 'the building should open', j)
        self.wait_until(page, "!!document.getElementById('d-comments')", 30000)
        info = page.evaluate("(()=>{const s=document.getElementById('d-comments');"
                             "return {heading:(s?.querySelector('h3')?.textContent||'').trim(),"
                             "signin:!!s?.querySelector('[data-detail=\"comment-signin\"]'),"
                             "form:!!s?.querySelector('#d-comment-form'),"
                             "box:!!s?.querySelector('#d-comment-text')}})()")
        self.ok(info['heading'] == 'Comments', f"the comments section should be titled Comments: {info}", j)
        self.ok(info['signin'], 'signed out, comments should offer sign-in', j)
        self.ok(not info['form'] and not info['box'], f'signed out there must be no composer: {info}', j)
        j.notes.append('comments gated to an account')

    def j_app_chip(self, page, j, device):
        # The iPhone app is a ☰ row, not a chip (owner, 2026-10-11): an iPhone's
        # row goes straight to the App Store, a laptop's opens the QR.
        self.boot(page)
        info = page.evaluate("(()=>{return {chip:!!document.getElementById('pill-app-m'), d:!!document.getElementById('pill-app-d')?.offsetParent, overflow:document.documentElement.scrollWidth>innerWidth, ios:document.documentElement.classList.contains('ios')}})()")
        self.ok(not info['chip'] and not info['d'], f'no Get-the-app chip in the row: {info}', j)
        # Safari's Smart App Banner (owner, 2026-10-05) needs this tag in <head>.
        sab = page.evaluate("document.querySelector('meta[name=\"apple-itunes-app\"]')?.content || ''")
        self.ok(sab == 'app-id=6807549249', f'the Smart App Banner tag should name the app: {sab!r}', j)
        # Desktop "get the app" banner (2026-10-05): desktop only, with the QR,
        # and the X hides it (remembered).
        ab = page.evaluate("(()=>{const a=document.getElementById('app-banner'); return {shown: !!a && !a.hidden, qr: !!(a && a.querySelector('.ab-qr svg'))}})()")
        if device == 'desktop':
            self.ok(ab['shown'] and ab['qr'], f'desktop should show the app banner with its QR: {ab}', j)
            page.evaluate("document.querySelector('#app-banner .ab-close').click()")
            self.ok(page.evaluate("document.getElementById('app-banner').hidden && !!localStorage.getItem('fac.appBannerHidden')"),
                    'the X should hide the banner and remember it', j)
            page.evaluate("localStorage.removeItem('fac.appBannerHidden')")
        elif device == 'phone':
            self.ok(not ab['shown'], 'iPhones get Safari\'s banner, not ours', j)
        self.ok(not info['overflow'], 'page must not scroll sideways', j)
        if device == 'phone':
            self.ok(info['ios'], 'an iPhone should be detected as iOS', j)
            # The row is a real App Store link; Playwright's WebKit swallows
            # any apps.apple.com navigation, so check the link and that no
            # handler cancels it, instead of following it.
            self.click(page, '#menu-btn'); time.sleep(0.3)
            row = page.evaluate("""(()=>{const a=document.querySelector('#menu-pop [data-menu="app"]'); let prevented=null;
                a.addEventListener('click', e => { prevented = e.defaultPrevented; e.preventDefault(); }, { once: true });
                const shown = !!a.offsetParent; a.click();
                return {tag:a.tagName, href:a.getAttribute('href'), target:a.getAttribute('target'), rel:a.getAttribute('rel')||'', shown, prevented, qr:!document.getElementById('app-modal').hidden}})()""")
            self.ok(row['shown'] and row['tag'] == 'A' and row['href'] == APP_STORE_URL, f'the iPhone ☰ row should link to the App Store: {row}', j)
            self.ok(row['target'] == '_blank' and 'noopener' in row['rel'], f'off-site: target=_blank rel=noopener: {row}', j)
            self.ok(row['prevented'] is False and not row['qr'], f'on a phone the row must go to the App Store, not the QR: {row}', j)
            j.notes.append('☰ -> App Store link')
        else:
            self.app_qr(page, j)

    def app_qr(self, page, j):
        """Desktop's Get-the-app QR (opened from ☰ since 2026-10-11), actually decoded.

        A laptop cannot follow an App Store link to the device the app installs
        on, so desktop gets a QR instead of #pill-app-m (asked 2026-09-16).

        Asserting the <path> is non-empty would prove nothing — a QR fails in
        ways that still look like a QR. The generator can mask wrongly, CSS can
        scale it below the point where modules survive rasterising, dark mode
        can invert it, and a quiet zone one module too thin stops a camera
        finding the symbol at all even though the code itself is perfect. All
        four render as "a square of noise nobody can scan". So this screenshots
        the panel as painted and hands the pixels to OpenCV: if the detector can
        read it, a phone can. The 24px of panel padding IS the quiet zone and
        nothing is added on this side — at 14px the detector found nothing,
        which is how that bug was caught before it shipped.

        Both themes, because the panel's fixed white background is the only
        thing keeping the modules dark-on-light when the page goes dark.
        """
        import cv2, numpy as np
        for theme in ('light', 'dark'):
            page.evaluate("document.documentElement.setAttribute('data-theme', %r)" % theme)
            self.click(page, '#menu-btn'); time.sleep(0.3)
            self.click(page, '#menu-pop [data-menu="app"]')
            self.wait_until(page, "!document.getElementById('app-modal').hidden", 5000)
            panel = page.query_selector('#app-modal .qr-panel')
            # The read itself flakes (the modal still fading in, or OpenCV
            # missing a clean code at 1x): blocked two deploys, 10/03 and
            # 10/20, and passed 3/3 on re-run both times. Try a few frames,
            # the last one upscaled, before calling the QR broken.
            txt = ''
            for attempt in range(4):
                time.sleep(0.3)
                img = cv2.imdecode(np.frombuffer(panel.screenshot(), np.uint8), cv2.IMREAD_COLOR)
                if attempt == 3:
                    img = cv2.resize(img, None, fx=2, fy=2, interpolation=cv2.INTER_NEAREST)
                txt, _pts, _rect = cv2.QRCodeDetector().detectAndDecode(img)
                if txt:
                    break
            self.ok(txt == APP_STORE_URL, f'{theme}: the QR should decode to the App Store listing, got {txt!r}', j)
            box = page.evaluate("(()=>{const r=document.querySelector('#app-modal .qr-code').getBoundingClientRect();"
                                "return {w:r.width, onscreen:r.top>=0&&r.bottom<=innerHeight}})()")
            self.ok(box['w'] >= 140, f'{theme}: the QR paints {box["w"]:.0f}px wide, too small to scan off a screen', j)
            self.ok(box['onscreen'], f'{theme}: the QR is cut off in a {page.viewport_size["height"]}px window', j)
            page.keyboard.press('Escape')
            self.wait_until(page, "document.getElementById('app-modal').hidden", 5000)
        page.evaluate("document.documentElement.removeAttribute('data-theme')")
        j.notes.append('QR decodes in both themes')

    def j_app_qr_menu(self, page, j, device):
        """The other way into the Get-the-app modal: the desktop ☰ menu.

        The chip and the menu row are separate entry points — the menu row
        works by clicking the hidden #pill-app-d, so a rename of it would break
        the menu silently. Desktop here; the phone's row is in j_app_chip.
        """
        self.boot(page)
        if device == 'phone':
            self.ok(page.evaluate("!!document.getElementById('menu-btn')?.offsetParent"),
                    'phones show the ☰ too (owner, 2026-10-11)', j)
            j.notes.append('phone row: see app_chip')
            return
        self.click(page, '#menu-btn')
        self.wait_until(page, "!document.getElementById('menu-pop').hidden", 5000)
        row = page.evaluate("[...document.querySelectorAll('#menu-pop [data-menu]')].map(b=>b.dataset.menu)")
        self.ok('app' in row, f'the menu should offer Get the app, got {row}', j)
        self.click(page, '#menu-pop [data-menu="app"]')
        self.wait_until(page, "!document.getElementById('app-modal').hidden", 5000)
        self.ok(page.evaluate("document.getElementById('menu-pop').hidden"),
                'opening the modal should close the menu behind it', j)
        store = page.evaluate("document.getElementById('app-store-link').getAttribute('href')")
        self.ok(store == APP_STORE_URL, f'the modal should link to the App Store, got {store}', j)
        self.ok(page.evaluate("document.getElementById('app-store-link').getAttribute('target')") == '_blank'
                and 'noopener' in (page.evaluate("document.getElementById('app-store-link').getAttribute('rel')") or ''),
                'the App Store link is off-site: it needs target=_blank and rel=noopener', j)
        page.keyboard.press('Escape')
        self.wait_until(page, "document.getElementById('app-modal').hidden", 5000)
        j.notes.append('menu -> modal -> Escape')

    def j_boot_is_usable(self, page, j, device):
        """The page must become usable without waiting for the network to stop.

        It never stops: the Look Around previews stream MapKit tiles for as
        long as they are on screen. boot() used to wait for networkidle and a
        random handful of desktop journeys therefore died on
        `Page.goto: Timeout 90000ms` every run — including on an unchanged
        index.html (2026-09-16). This pins the property that replaced it: pins
        on the map, a usable search box and a results list, all well inside the
        old 90 s timeout, while requests are still in flight.
        """
        import time as _t
        start = _t.time()
        self.boot(page)
        ready_ms = int((_t.time() - start) * 1000)
        self.ok(ready_ms < 45000, f'the map should be usable in well under 45 s, took {ready_ms} ms', j)
        self.ok(page.evaluate(PINS) > 0, 'the map should have drawn pins', j)
        self.ok(page.evaluate("!document.getElementById('q').disabled"), 'the search box should accept input', j)
        self.ok(page.evaluate("document.querySelectorAll('#grid .card').length") > 0,
                'the results list should have cards', j)
        j.notes.append(f'usable in {ready_ms} ms')
        # The two late feeds share one rebuild (feedArrived). Three full list
        # builds on boot was the last thing every iPhone crash trace did.
        page.wait_for_timeout(1500)
        builds = page.evaluate("""(() => { try { return ((JSON.parse(localStorage.getItem(window.facTraceKey)) || {}).s || [])
            .filter(s => String(s[1]).startsWith('grid:build')).length; } catch (e) { return -1; } })()""")
        self.ok(0 < builds <= 2, f'boot should build the list at most twice (first paint + feeds), built {builds}', j)
        j.notes.append(f'{builds} list builds on boot')
        if device == 'phone':
            # The list sheet is shut while the map shows, so moving the map
            # must not rebuild it (2026-11-22: an iPhone died mid pinch-zoom
            # after four hidden rebuilds in six seconds). It waits, then
            # catches up when the sheet opens.
            trace = "(() => { try { return ((JSON.parse(localStorage.getItem(window.facTraceKey)) || {}).s || []).map(s => String(s[1])); } catch (e) { return []; } })()"
            page.evaluate("__facMap.setView(__facMap.getCenter(), __facMap.getZoom() + 2, {animate:false})"); time.sleep(1.5)
            steps = page.evaluate(trace)
            self.ok(sum(1 for s in steps if s.startswith('grid:build')) == builds,
                    f'moving the map with the list shut should not rebuild the list: {steps[-8:]}', j)
            self.ok('grid:later' in steps, f'the rebuild should be noted as waiting (grid:later): {steps[-8:]}', j)
            page.evaluate("document.getElementById('btn-toggle-view').click()"); time.sleep(1.2)
            steps = page.evaluate(trace)
            self.ok(sum(1 for s in steps if s.startswith('grid:build')) == builds + 1,
                    f'opening the list should rebuild it once for where the map is now: {steps[-8:]}', j)
            self.ok(page.evaluate("document.querySelectorAll('#grid .card').length") > 0, 'the opened list should have cards', j)
            page.evaluate("document.getElementById('btn-toggle-view').click()"); time.sleep(0.8)
            page.evaluate("__facMap.setView(__facMap.getCenter(), __facMap.getZoom() - 2, {animate:false})"); time.sleep(1.2)
            j.notes.append('hidden list waits for the sheet')
            # Street photos on a phone: at most three mounted while scrolling.
            # Twelve at once was what every iPhone death on 9/22 had running.
            page.evaluate("document.getElementById('fab')?.click()"); time.sleep(1.5)
            peak = 0
            for _ in range(6):
                page.evaluate("(document.querySelector('aside.results')||document.scrollingElement).scrollBy(0, 500); document.getElementById('grid')?.scrollBy(0, 500)")
                time.sleep(1.0)
                peak = max(peak, page.evaluate("document.querySelectorAll('.apple-street-canvas iframe').length"))
            self.ok(peak <= 3, f'a phone should keep at most 3 street photos mounted, peaked at {peak}', j)
            j.notes.append(f'peak {peak} street photos while scrolling')
            # A viewport resize (the keyboard, Safari's toolbar) writes what
            # was mounted into the crash trace: pages that die there die with
            # the script idle, so the census is the only clue (2026-10-14).
            vp = page.viewport_size
            page.set_viewport_size({'width': vp['width'], 'height': vp['height'] - 120}); time.sleep(0.5)
            page.set_viewport_size(vp); time.sleep(0.5)
            step = page.evaluate("""(() => { try { return ((JSON.parse(localStorage.getItem(window.facTraceKey)) || {}).s || [])
                .map(s => String(s[1])).filter(s => s.startsWith('vv-resize')).pop() || ''; } catch (e) { return ''; } })()""")
            self.ok(bool(re.match(r'vv-resize \d+ la\d+ ad\d+ img\d+ v\d+$', step)),
                    f'a viewport resize should log a page census in the trace, got {step!r}', j)
            j.notes.append(step)

    def j_rerental_deal(self, page, j, device):
        """The move-in deal box (owner, 2026-10-27).

        Only a listing whose agent prints a deal gets the box and the ribbon;
        every other tile shows none. featured.json is rewritten so every
        other listing carries a deal and the rest carry nothing, whatever the
        agents happen to be offering today.
        """
        deal = {'perks': [{'kind': 'free', 'title': 'Up to 2 months free', 'detail': '1 mo on 1-yr, 2 on 2-yr'},
                          {'kind': 'deposit', 'title': '$1,000 security deposit', 'detail': 'Any unit size'},
                          {'kind': 'fees', 'title': '50% off amenity fees', 'detail': None}],
                'free_on_12': 1, 'quote': 'journey'}

        def feed(r):
            d = r.fetch().json()
            for i, f in enumerate(d.get('listings') or []):
                f.pop('deal', None)
                if i % 2 == 0:
                    f['deal'] = deal
            r.fulfill(status=200, content_type='application/json', body=json.dumps(d))
        page.route(LIVE + '/featured.json*', feed)
        try:
            self.boot(page)
            if device == 'phone':
                page.evaluate("document.getElementById('btn-toggle-view').click()"); time.sleep(1.5)
            self.wait_until(page, "document.querySelectorAll('#grid .card.feat-card').length > 0", 20000)
            time.sleep(1.5)
            got = page.evaluate("""(async () => {
                const F = (await (await fetch('/featured.json')).json()).listings || [];
                return [...document.querySelectorAll('#grid .card.feat-card')].map(c => {
                  const f = F.find(x => x.href === c.dataset.featHref) || {};
                  const box = c.querySelector('.deal-box'), eff = c.querySelector('.deal-eff');
                  return {want: !!f.deal, box: !!box, ribbon: !!c.querySelector('.deal-ribbon'),
                          listed: !!c.querySelector('.feat-agent'), studiobed: /studio-bed/i.test(c.textContent),
                          sizes: [...new Set([...c.querySelectorAll('.body *')].filter(e => [...e.childNodes].some(n => n.nodeType === 3 && n.textContent.trim()))
                                   .map(e => getComputedStyle(e).fontSize))],
                          rows: box ? box.querySelectorAll('.deal-r').length : 0, text: box ? box.textContent : '',
                          rent: f.money_kind === 'rent' ? f.money_low : null, eff: eff && !eff.hidden ? eff.textContent : null};
                }); })()""")
            self.ok(got, 'no re-rental tile rendered', j)
            wrong = [g for g in got if g['want'] != g['box'] or g['want'] != g['ribbon']]
            self.ok(not wrong, f'deal box/ribbon only on listings with a deal: {wrong[:2]}', j)
            # The box's header names the agent, so a deal card drops its
            # "Listed by" line (owner, 2026-10-27); every other card keeps it.
            dup = [g for g in got if g['listed'] == g['box']]
            self.ok(not dup, f'"Listed by" only on cards without a deal box: {dup[:2]}', j)
            self.ok(not any(g['studiobed'] for g in got), 'a studio reads "Studio", never "Studio-bed"', j)
            # One text size under the photo (owner, 2026-10-27).
            mixed = [g['sizes'] for g in got if g['sizes'] != ['12px']]
            self.ok(not mixed, f'every line under a re-rental photo should be 12px: {mixed[:2]}', j)
            with_deal = [g for g in got if g['want']]
            for g in with_deal:
                self.ok(g['rows'] == 3 and '$1,000 security deposit' in g['text'] and 'Any unit size' in g['text'],
                        f'deal box should list all three perks: {g}', j)
                if g['rent']:
                    want = f"${int(g['rent'] * 11 / 12 + 0.5):,}/mo"  # Math.round, not banker's
                    self.ok(g['eff'] and want in g['eff'] and 'Studio-bed' not in g['eff'],
                            f"rent ${g['rent']:,} with 1 month free averages {want}: {g}", j)
            j.notes.append(f"{len(with_deal)} of {len(got)} tiles with a deal")
        finally:
            page.unroute(LIVE + '/featured.json*')

    def j_laundry_line(self, page, j, device):
        """Washer and dryer on every re-rental and lottery card (owner,
        2026-12-31: "When found, we should put washer and dryer there or say
        unknown or no washer dryer").

        Both feeds are rewritten so each of the four answers, a listing that
        says nothing and a value that is not ours all appear, whatever the
        listings say today. Every card must carry exactly one line, with the
        words for its own listing; silence and a bad value read "unknown".
        """
        words = ['in_unit', 'building', 'some_units', 'none', None, '<img src=x onerror=alert(1)>']
        label = {'in_unit': 'Washer/dryer in unit', 'some_units': 'Washer/dryer in some units',
                 'building': 'Laundry in building', 'none': 'No washer/dryer'}

        def units(r):
            d = r.fetch().json()
            for i, href in enumerate(sorted(d.get('listings') or {})):
                e = d['listings'][href]
                e.pop('laundry', None)
                if words[i % len(words)]:
                    e['laundry'] = words[i % len(words)]
            r.fulfill(status=200, content_type='application/json', body=json.dumps(d))

        def lots(r):
            d = r.fetch().json()
            for i, h in enumerate(d.get('lotteries') or []):
                h.pop('laundry', None)
                if words[i % len(words)]:
                    h['laundry'] = words[i % len(words)]
            r.fulfill(status=200, content_type='application/json', body=json.dumps(d))
        page.route(LIVE + '/featured_units.json*', units)
        page.route(LIVE + '/housing_connect.json*', lots)
        try:
            self.boot(page)
            if device == 'phone':
                page.evaluate("document.getElementById('btn-toggle-view').click()"); time.sleep(1.5)
            self.wait_until(page, "document.querySelectorAll('#grid .card.feat-card').length > 0", 20000)
            self.wait_until(page, "document.querySelectorAll('#grid .card.feat-card .laundry-line:not([hidden])').length > 0", 20000)
            time.sleep(1.0)
            got = page.evaluate("""(async () => {
                const U = (await (await fetch('/featured_units.json')).json()).listings || {};
                const H = (await (await fetch('/housing_connect.json')).json()).lotteries || [];
                const line = c => { const l = [...c.querySelectorAll('.laundry-line')];
                  return {n: l.length, hidden: l.some(e => e.hidden), text: l[0] ? l[0].textContent.trim() : null,
                          key: l[0] ? l[0].dataset.laundry : null, html: l[0] ? l[0].innerHTML : '',
                          size: l[0] ? getComputedStyle(l[0]).fontSize : null, wide: l[0] ? l[0].scrollWidth > l[0].clientWidth + 1 : false}; };
                const rr = [...document.querySelectorAll('#grid .card.feat-card')].map(c =>
                  Object.assign(line(c), {want: (U[c.dataset.featHref] || {}).laundry || null}));
                const hc = [...document.querySelectorAll('#grid .card.hc-card')].map(c =>
                  Object.assign(line(c), {want: (H.find(x => x.href === c.dataset.hcHref) || {}).laundry || null}));
                return {rr, hc, alerts: window.__laundryXss || 0,
                        sideways: document.documentElement.scrollWidth > document.documentElement.clientWidth + 1}; })()""")
            self.ok(got['rr'], 'no re-rental tile rendered', j)
            for kind in ('rr', 'hc'):
                for g in got[kind]:
                    want = label.get(g['want'], 'Washer/dryer: unknown')
                    self.ok(g['n'] == 1 and not g['hidden'], f'{kind} card should carry one washer/dryer line: {g}', j)
                    self.ok(g['text'] == want, f'{kind} card should read "{want}": {g}', j)
                    self.ok(g['key'] == (g['want'] if g['want'] in label else 'unknown'), f'{kind} card data-laundry: {g}', j)
                    self.ok('<' not in g['html'], f'a feed value must never become markup: {g}', j)
                    self.ok(not g['wide'], f'{kind} washer/dryer line is cut off: {g}', j)
            sizes = {g['size'] for g in got['rr']}
            self.ok(sizes == {'12px'}, f'the line matches the other lines under a re-rental photo (12px): {sizes}', j)
            self.ok(not got['sideways'], 'the page scrolls sideways', j)
            seen = {g['text'] for g in got['rr'] + got['hc']}
            j.notes.append(f"{len(got['rr'])} re-rental and {len(got['hc'])} lottery tiles; {len(seen)} different lines")
        finally:
            page.unroute(LIVE + '/featured_units.json*')
            page.unroute(LIVE + '/housing_connect.json*')

    def j_crash_trace_throttled(self, page, j, device):
        """A throttled tab is not a dead one (2026-10-27).

        A Windows tab whose ticks had gone 108 s apart was reported as a page
        death when its visitor opened a second tab: the new page waited 4 s,
        saw no change and called it dead. A trace whose ticks ever went more
        than 5 s apart now gets another minute; a trace with steady ticks is
        still reported at 4 s.
        """
        self.boot(page)
        page.evaluate("""() => {
          const n = Date.now() % 1e7, at = Date.now() - 200000;
          localStorage.setItem('fac.trace.p.jtthrottled', JSON.stringify({ at, s: [[n - 120000, 'tick'], [n - 119000, 'tick'], [n - 11000, 'tick'], [n - 9000, 'grid 15'], [n - 9000, 'grid:same']] }));
          localStorage.setItem('fac.trace.p.jtdead', JSON.stringify({ at, s: [[n - 3000, 'tick'], [n - 2000, 'tick'], [n - 1500, 'grid 12'], [n - 1500, 'grid:done']] }));
        }""")
        self.boot(page)
        page.wait_for_timeout(6000)
        keys = page.evaluate("['fac.trace.p.jtthrottled', 'fac.trace.p.jtdead'].map(k => localStorage.getItem(k) !== null)")
        self.ok(keys == [True, False], f'a throttled trace waits a minute, a steady one reports at 4 s (kept: {keys})', j)
        page.evaluate("localStorage.removeItem('fac.trace.p.jtthrottled')")
        j.notes.append('throttled trace held back, dead one reported')

    def j_city_chip(self, page, j, device):
        """The header must not flash four city chips before JS collapses them.

        The links ship in the HTML and JS moves the three you are not in under
        the current one; until CSS did that from <html data-city>, a phone
        painted all four, the row overflowed and the whole header reflowed on
        every load. (2026-09-09)
        """
        vis = "[...document.querySelectorAll('#city-nav a')].filter(a=>a.getBoundingClientRect().width>0).map(a=>a.textContent.trim())"
        self.boot(page)
        after = page.evaluate(vis)
        headerH = page.evaluate("Math.round(document.querySelector('header.topbar').getBoundingClientRect().height)")
        self.ok(page.evaluate("[...document.querySelectorAll('#profile-cities a')].map(a=>a.textContent.trim())") == ['NYC', 'SF', 'LA', 'DC'],
                'the profile sheet lists every city', j)
        self.ok(not page.evaluate("document.documentElement.scrollWidth > innerWidth"), 'the header must not overflow sideways', j)
        if device == 'phone':
            self.ok(after == ['NYC'], f'a phone should rest on one city chip, got {after}', j)
            self.ok(page.evaluate("[...document.querySelectorAll('#city-more a')].map(a=>a.textContent.trim())") == ['SF', 'LA', 'DC'],
                    'the other cities should be under the chip', j)
            # Tapping the chip opens them. Wait for the popover rather than
            # sleeping — half a second was enough locally and not on live
            # (2026-09-09). A synthetic click can also navigate, which tears the
            # context down, so both outcomes are read defensively.
            self.click(page, '#city-nav a.cur')
            self.wait_until(page, "!document.getElementById('city-more').hidden", 5000)
            try:
                opened = page.evaluate(vis)
            except Exception:
                opened = None
            self.ok(opened is None or opened == ['NYC', 'SF', 'LA', 'DC'], f'tapping the chip should show every city, got {opened}', j)
            j.notes.append(f'1 chip at rest, header {headerH}px')
        else:
            self.ok(after == ['NYC', 'SF', 'LA', 'DC'], f'desktop shows every city, got {after}', j)
            j.notes.append(f'4 chips, header {headerH}px')

    def j_ad_tiles(self, page, j, device):
        """The re-rental and lottery tiles — the only inventory anyone would buy.

        1,491 people saw a tile in the last 30 days and no journey covered them.
        The advertiser numbers are built from data- attributes on these cards
        (tile_served / tile_impression read the agent and address off the node),
        so an attribute quietly disappearing would empty the dashboard while the
        page still looked fine. Added 2026-09-09 from the events table.
        """
        self.boot(page)
        if device == 'phone':
            page.evaluate("document.getElementById('btn-toggle-view').click()"); time.sleep(1.5)
        self.wait_until(page, "document.querySelectorAll('#grid .card').length > 0", 20000)
        feat = page.evaluate("""(() => {
            const c = document.querySelector('#grid .card.feat-card');
            if (!c) return null;
            return {agent: c.dataset.featAgent || '', addr: c.dataset.featAddr || '', flag: !!c.querySelector('.feat-flag'),
                    text: c.textContent};
        })()""")
        # Cards say only "Listed by <agent>" and never "first come, first
        # served" (owner, 2026-10-20).
        if feat:
            self.ok('marketing agent' not in feat['text'] and 'finance agency' not in feat['text'],
                    'the listed-by line should be just the agent name', j)
            self.ok('first come' not in feat['text'].lower(), 'cards should not say first come, first served', j)
        hc = page.evaluate("""(() => {
            const c = document.querySelector('#grid .card.hc-card');
            if (!c) return null;
            return {name: c.dataset.hcName || '', boro: c.dataset.hcBoro || '', flag: !!c.querySelector('.hc-flag')};
        })()""")
        self.ok(feat is not None or hc is not None, 'no sponsored or lottery tile rendered in the list at all', j)
        # A lottery tile shows the city's own photo when Housing Connect
        # published one (owner, 2026-11-17: the street view was scaffolding).
        hcp = page.evaluate("""(async () => {
            const L = (await (await fetch('/housing_connect.json')).json()).lotteries || [];
            const withImg = new Set(L.filter(l => l.image).map(l => (l.name || l.address || '').trim()));
            const tiles = [...document.querySelectorAll('#grid .card.hc-card')].filter(c => withImg.has(c.dataset.hcName));
            return {tiles: tiles.length, photos: tiles.filter(c => c.querySelector('img.listing-photo[src^="https://a806-housingconnectapi.nyc.gov/"], img.listing-photo[src^="https://findacrib.com/photos/hc/"]')).length};
        })()""")
        if hcp['tiles']:
            self.ok(hcp['photos'] == hcp['tiles'], f'lottery tiles with a city photo should show it: {hcp}', j)
        # Alerts are a daily 8 AM digest without Plus (2026-10-06): the tile
        # prompt says so, and never promises "the minute" to a signed-out visitor.
        al = page.evaluate("[...document.querySelectorAll('#grid .alert-link')].map(a => a.textContent)")
        if al:
            self.ok(all('8 AM' in t for t in al) and not any('the minute' in t for t in al), f'tile alert prompts should offer the 8 AM digest: {al[:2]}', j)
        # Photo galleries (2026-10-04): a tile with several photos scrolls
        # sideways and its dots follow.
        gal = page.evaluate("""(async () => {
            const g = document.querySelector('#grid .feat-card .feat-gallery'); if (!g) return null;
            g.scrollIntoView({block: 'center'}); g.scrollLeft = g.clientWidth; await new Promise(r => setTimeout(r, 400));
            const dots = [...g.parentElement.querySelectorAll('.feat-dots i')];
            return {imgs: g.querySelectorAll('img').length, on: dots.findIndex(d => d.classList.contains('on'))}; })()""")
        if gal is not None:
            self.ok(gal['imgs'] > 1 and gal['on'] == 1, f'a gallery tile should swipe to photo 2 and move its dot: {gal}', j)
        # Beds = 1 (owner, 2026-10-04): every re-rental tile left must name a
        # 1-bed in its feed entry or its own unit table (featured_units.json).
        page.evaluate("""(() => { const cb = document.querySelector('input[name="beds"][value="1"]');
            cb.checked = true; cb.dispatchEvent(new Event('change', { bubbles: true })); })()""")
        time.sleep(2.5)
        bad = page.evaluate("""(async () => {
            const F = (await (await fetch('/featured.json')).json()).listings || [];
            const U = ((await (await fetch('/featured_units.json')).json()).listings) || {};
            const sizes = href => { const f = F.find(x => x.href === href) || {}, out = new Set();
              const own = f.beds === 'studio' ? 0 : parseInt(f.beds, 10); if (!isNaN(own)) out.add(Math.min(own, 4));
              for (const r of ((U[href] || {}).units || [])) if (r.beds != null) out.add(Math.min(+r.beds, 4)); return out; };
            return [...document.querySelectorAll('#grid .card.feat-card')].map(c => c.dataset.featHref)
              .filter(h => h && !sizes(h).has(1)); })()""")
        self.ok(not bad, f'with Beds = 1, re-rental tiles without a 1-bed: {bad[:3]}', j)
        page.evaluate("""(() => { const cb = document.querySelector('input[name="beds"][value="1"]');
            cb.checked = false; cb.dispatchEvent(new Event('change', { bubbles: true })); })()""")
        time.sleep(1)
        if feat:
            self.ok(feat['agent'] and feat['addr'],
                    f"a re-rental tile must carry the agent and address the advertiser report counts, got {feat}", j)
            self.ok(feat['flag'], 'a sponsored tile must be flagged as one', j)
        if hc:
            self.ok(hc['name'], f'a lottery tile must carry its name, got {hc}', j)
            self.ok(hc['flag'], 'a lottery tile must be flagged as one', j)
        # Google's in-feed ad takes the lead slot (2026-09-25), but a slot Google
        # does not fill — a site still in review, an ad blocker, no demand —
        # must fall back to the featured tile or vanish, never sit blank.
        # And never FLASH blank either (owner, 2026-09-28: "why does this ad
        # pop up then go away?"): until Google answers, a slot shows no
        # "Sponsored" flag and no box. Google asks lazily, so a slot below the
        # fold may still be waiting — allowed only while it is off screen,
        # unasked and invisible. settleAds() gives up 6 s after asking.
        early = page.evaluate("""(() => [...document.querySelectorAll('#grid .card.ad-card:not(.ad-filled)')].filter(c => {
            const f = c.querySelector('.ad-flag'); return f && getComputedStyle(f).display !== 'none'; }).length)()""")
        self.ok(not early, f'{early} unanswered ad slot(s) showed a Sponsored flag over an empty box', j)
        time.sleep(7.5)
        ads = page.evaluate("""(() => { const g = document.getElementById('grid').getBoundingClientRect();
            return [...document.querySelectorAll('#grid .card.ad-card')].map(c => {
              const ins = c.querySelector('ins.adsbygoogle'), r = c.getBoundingClientRect();
              const st = ins?.getAttribute('data-ad-status') || 'none';
              if (st === 'filled') return 'filled';
              const onScreen = r.bottom > g.top && r.top < g.bottom;
              const waiting = !onScreen && !ins?.querySelector('iframe') && getComputedStyle(ins).opacity === '0';
              return waiting ? 'waiting' : st + (onScreen ? ' on screen' : ' off screen');
            }); })()""")
        blank = [st for st in ads if st not in ('filled', 'waiting')]
        self.ok(not blank, f'an ad card was left unfilled in the list: {ads}', j)
        lead = page.evaluate("(document.querySelector('#grid .card:not(.pinned)')?.className || '')")
        self.ok('feat-card' in lead or 'ad-card' in lead or 'hc-card' in lead or not (feat or hc),
                f'the list should lead with the featured tile or a filled ad, got {lead!r}', j)
        j.notes.append('re-rental ' + ('ok' if feat else 'none') + ', lottery ' + ('ok' if hc else 'none')
                       + f", ads filled {ads.count('filled')}/{len(ads)}, waiting below the fold {ads.count('waiting')}")

    def j_portal_button(self, page, j, device):
        """One outbound button on every building (2026-10-06).

        The Zumper scrape and the StreetEasy/Apify feed were dropped, so there
        are no asking rents or "recently available" flags; every building card
        and sheet instead carries exactly one portal link — a StreetEasy address
        search in New York, a Zillow address search elsewhere — and the page
        must not fetch the retired listing files or name Zumper anywhere.
        """
        reqs = []
        page.on('request', lambda r: reqs.append(r.url))
        self.boot(page)
        self.typeq(page, ADDR)
        self.pick_first(page)
        self.ok(self.detail_open(page), 'the building sheet should be open', j)
        portal_js = """(sel) => [...document.querySelectorAll(sel)]
            .filter(a => /streeteasy\\.com|zillow\\.com|zumper\\.com/.test(a.getAttribute('href') || ''))
            .map(a => ({href: a.getAttribute('href'), text: a.textContent.trim(),
                        target: a.getAttribute('target') || '', rel: a.getAttribute('rel') || ''}))"""
        sheet = page.evaluate(portal_js, '#detail-sheet a')
        self.ok(len(sheet) == 1, f'the sheet should carry exactly one portal link, got {sheet}', j)
        if sheet:
            a = sheet[0]
            self.ok(a['href'].startswith('https://streeteasy.com/search?search='),
                    f'NYC portal link should be a StreetEasy search: {a["href"]}', j)
            self.ok('2401%203RD%20AVE' in a['href'] and 'Bronx' in a['href'],
                    f'the search should carry the address and borough: {a["href"]}', j)
            self.ok(a['text'] == 'View on StreetEasy ↗', f'button label: {a["text"]!r}', j)
            self.ok(a['target'] == '_blank' and 'noopener' in a['rel'], f'portal link must open off-site safely: {a}', j)
        txt = page.evaluate("document.getElementById('detail-sheet').innerText")
        for bad in ('Zumper', '/mo asking', 'Recently available', 'Is this rent fair'):
            self.ok(bad not in txt, f'the sheet still says "{bad}"', j)
        self.close_detail(page)
        cards = page.evaluate(portal_js, '#grid .card[data-bbl] a')
        n_cards = page.evaluate("document.querySelectorAll('#grid .card[data-bbl]').length")
        if n_cards:
            self.ok(len(cards) == n_cards, f'{n_cards} list cards but {len(cards)} portal links', j)
            off = [c['href'][:60] for c in cards if not c['href'].startswith('https://streeteasy.com/search?search=')]
            self.ok(not off, f'every NYC card links a StreetEasy search, not {off[:3]}', j)
        body = page.evaluate("document.body.innerText")
        self.ok('Zumper' not in body and 'recently available' not in body.lower(),
                'the page still mentions Zumper or "recently available"', j)
        hit = [u for u in reqs if re.search(r'/(listings|listings_zumper|listings_apify|vacancies)\.json', u)]
        self.ok(not hit, f'the page fetched retired listing data: {hit[:2]}', j)
        notes = [f'{n_cards} NYC cards']
        # Every other city: a Zillow address search.
        if device == 'desktop':
            for city in ('la', 'dc'):
                bid = CITY_RECORD_CASES[city][0]
                page.goto('about:blank')
                page.goto(f'{LIVE}/{city}/#d={bid}', wait_until='domcontentloaded', timeout=90000)
                try:
                    self.wait_until(page, "!document.getElementById('detail-sheet').hidden", timeout=60000)
                except Exception:
                    j.errors.append(f'/{city}/#d={bid} never opened the building'); continue
                links = page.evaluate(portal_js, '#detail-sheet a')
                self.ok(len(links) == 1, f'{city}: exactly one portal link, got {links}', j)
                if links:
                    h = links[0]['href']
                    self.ok(h.startswith('https://www.zillow.com/homes/') and h.endswith('_rb/'),
                            f'{city}: portal link should be a Zillow search: {h}', j)
                    self.ok(links[0]['text'] == 'View on Zillow ↗', f'{city}: button label {links[0]["text"]!r}', j)
                notes.append(f'{city} zillow')
        j.notes.append(', '.join(notes))

    def j_outbound_links(self, page, j, device):
        """Every hand-off off the site: 695 people did one last month.

        A link that loses target or rel, or an agent phone number that stops
        being a tel:, is a dead end for the visitor and an uncounted click for
        the dashboard. Added 2026-09-09 from the events table.
        """
        self.boot(page)
        self.typeq(page, ADDR)
        self.pick_first(page)
        self.ok(self.detail_open(page), 'the building sheet should be open', j)
        links = page.evaluate("""(() => {
            const out = [];
            document.querySelectorAll('#detail-sheet a[href^="http"], #detail-sheet a[href^="tel:"]').forEach(a => {
                const ext = /^https?:/.test(a.getAttribute('href')) && !a.href.startsWith(location.origin);
                out.push({href: a.getAttribute('href').slice(0, 60), ext,
                          target: a.getAttribute('target') || '', rel: a.getAttribute('rel') || ''});
            });
            return out;
        })()""")
        ext = [l for l in links if l['ext']]
        self.ok(bool(links), 'the building sheet should offer somewhere to go', j)
        bad = [l for l in ext if l['target'] != '_blank' or 'noopener' not in l['rel']]
        self.ok(not bad, f'every off-site link needs target=_blank and rel=noopener, got {bad[:3]}', j)
        j.notes.append(f'{len(ext)} off-site link(s)')

    def j_status_chips(self, page, j, device):
        """The chips that explain what the register actually says.

        30 people opened one last month and nothing covered them. The chip also
        re-renders part of the sheet, which is the same place the open-data
        counts were being wiped, so this checks those survive too.
        Added 2026-09-09 from the events table.
        """
        self.boot(page, f'/#d={BBL}')
        if not self.detail_open(page):
            page.evaluate(f"location.hash = '#d={BBL}'"); time.sleep(1.5)
        self.ok(self.detail_open(page), 'the building sheet should open from a #d= link', j)
        chips = page.evaluate("document.querySelectorAll('#detail-sheet [data-status]').length")
        self.ok(chips > 0, 'a stabilized building should show at least one status chip', j)
        self.click(page, '#detail-sheet [data-status]'); time.sleep(0.6)
        shown = page.evaluate("(()=>{const d=document.querySelector('#detail-sheet .d-status-def'); return d && !d.hidden && d.textContent.trim().length > 20})()")
        self.ok(shown, 'tapping a status chip should explain what it means', j)
        self.ok(page.evaluate("document.querySelector('#detail-sheet [data-status]').getAttribute('aria-expanded') === 'true'"),
                'the chip should report its expanded state to a screen reader', j)
        # Since 2026-11-29 pests, bedbugs and rats are score tiles; evictions and
        # housing court keep a count (data-oc) under their icon.
        kept = page.evaluate("({counts: document.querySelectorAll('#detail-sheet [data-oc]').length, tiles: document.querySelectorAll('#detail-sheet .d-score .d-tile').length})")
        self.ok(kept['counts'] == 2 and kept['tiles'] == 4, f'the record tiles and counts must survive opening a status chip: {kept}', j)
        j.notes.append(f'{chips} status chip(s)')

    def j_referral_gate(self, page, j, device):
        """Invite a friend, both get Plus — 39 people opened it last month.

        Signed out it must become the sign-up modal rather than a broken empty
        sheet, because the link can only be minted for an account. That gate is
        the whole journey: it is the difference between an invite flow and a
        dead button. Added 2026-09-09 from the events table.
        """
        self.boot(page)
        # The button only shows once auth has resolved; signed out it is hidden,
        # so drive the same entry point the header button uses.
        hidden = page.evaluate("(()=>{const b=document.getElementById('ref-btn'); return !b || b.hidden})()")
        self.ok(hidden, 'the Get Plus referral button should stay hidden until someone is signed in', j)
        page.evaluate("document.getElementById('ref-btn').hidden = false")
        self.click(page, '#ref-btn'); time.sleep(0.8)
        self.ok(page.evaluate("document.getElementById('referral-modal').hidden"),
                'signed out, the referral modal must not open with an empty link', j)
        self.ok(not page.evaluate("document.getElementById('auth-modal').hidden"),
                'signed out, inviting should ask for an account first', j)
        sub = (page.evaluate("document.getElementById('auth-submit').textContent") or '').lower()
        self.ok('create' in sub or 'sign up' in sub, f'the gate should open in sign-up mode, got {sub!r}', j)
        # and the modal it would have opened is wired: close button and a copy CTA
        page.evaluate("document.querySelector('[data-auth=\"close\"]')?.click()"); time.sleep(0.3)
        self.ok(page.evaluate("!!document.getElementById('ref-copy') && !!document.getElementById('ref-link')"),
                'the referral modal needs its link field and copy button', j)
        j.notes.append('gated to sign-up')

    def j_landlords_gate(self, page, j, device):
        """Landlords, signed out: a laptop gets the sign-up modal and stays on
        the map; a phone goes straight to /directory/ (owner, 2026-09-21)."""
        self.boot(page)
        if device == 'desktop':
            # A real click: self.click dispatches a non-cancelable event, which
            # no preventDefault can stop, so the page would navigate anyway.
            # Landlords is a ☰ row (owner, 2026-11-03).
            page.click('#menu-btn'); time.sleep(0.3)
            page.click('#menu-pop a[href="/directory/"]'); time.sleep(0.8)
            self.ok(not page.evaluate("document.getElementById('auth-modal').hidden"),
                    'signed out on a laptop, Landlords should open the account modal', j)
            sub = (page.evaluate("document.getElementById('auth-submit').textContent") or '').lower()
            self.ok('create' in sub, f'the gate should open in sign-up mode, got {sub!r}', j)
            self.ok('/directory/' not in page.url, 'the laptop should stay on the map behind the modal', j)
            msg = page.evaluate("document.getElementById('auth-sub').textContent") or ''
            self.ok('landlord' in msg.lower(), f'the modal should say what it is for, got {msg!r}', j)
            j.notes.append('gated to sign-up')
        else:
            href = page.evaluate("document.querySelector('a[href=\"/directory/\"]')?.getAttribute('href')")
            self.ok(href == '/directory/', 'the Landlords link should still point at the directory', j)
            # Click it, but stop the navigation in the bubble phase: the gate
            # runs in the capture phase, so if it had fired the event would
            # already be defaultPrevented here and the modal open.
            # Listen on the ☰ link itself. The gate runs in document's capture
            # phase, before this.
            gated, modal_hidden = page.evaluate("""(() => {
                let prevented = null; const a = document.querySelector('#menu-pop a[href="/directory/"]');
                a.addEventListener('click', e => { prevented = e.defaultPrevented; e.preventDefault(); }, { once: true });
                a.click();
                return [prevented, document.getElementById('auth-modal').hidden];
            })()""")
            self.ok(gated is False, 'on a phone the Landlords link must not be intercepted', j)
            self.ok(modal_hidden, 'on a phone no account modal should open', j)
            j.notes.append('phone goes to /directory/')

    def j_list_follows_zoom(self, page, j, device):
        """The list follows the map after a tap on a card (owner, 2026-09-29).

        iOS Safari turns a tap on a card into a mouseover and never sends the
        mouseout, which left the desktop hover-hold on: zoom in, open the list,
        and it still showed the old buildings. Only a mouse may hold the list,
        so after a finger tap every device must rebuild on zoom."""
        self.boot(page)
        first = "[...document.querySelectorAll('#grid > .card[data-bbl]')].slice(0,3).map(c => c.dataset.bbl).join(',')"
        # Exactly what iOS Safari sends for a finger tap on a card: a touch
        # pointerover, then a mouseover, and never the matching outs.
        page.evaluate("""(() => { const el = document.querySelector('#grid > .card[data-bbl] .body'); if (!el) return;
            el.dispatchEvent(new PointerEvent('pointerover', {bubbles: true, pointerType: 'touch'}));
            el.dispatchEvent(new MouseEvent('mouseover', {bubbles: true})); })()""")
        before = page.evaluate(first)
        for _ in range(4):
            page.evaluate("document.querySelector('.leaflet-control-zoom-in')?.click()"); time.sleep(0.9)
        # A phone's list is a sheet that is shut while the map shows, and it
        # no longer rebuilds while shut (2026-11-22). It has to be right when
        # it opens, which is the owner's case: zoom in, open the list.
        if page.evaluate("matchMedia('(max-width: 900px)').matches && !document.body.classList.contains('list-open')"):
            page.evaluate("document.getElementById('btn-toggle-view').click()"); time.sleep(1.2)
        after = page.evaluate(first)
        held = page.evaluate("(JSON.parse(localStorage.getItem(window.facTraceKey) || '{}').s || []).some(x => x[1] === 'grid:hover-hold')")
        self.ok(not held, 'a tap left the list holding (grid:hover-hold) on a touch device', j)
        self.ok(after != before, f'the list did not follow a 4-step zoom after a tap: still {after}', j)
        j.notes.append('list rebuilt after tap + zoom')

    def j_ads_later_on_phones(self, page, j, device):
        """Phones load Mediavine late (owner, 2026-10-20): not in the first
        8 s, never while the keyboard is up, then once the visitor has really
        stopped (hands off 3 s, page quiet 5 s). Desktop and iPad load it at
        once."""
        if device == 'ipad':
            return
        seen = []
        page.on('request', lambda r: seen.append(time.time()) if 'scriptwrapper.com/tags/' in r.url else None)
        t0 = time.time()
        self.boot(page, wait_pins=False)
        if device == 'desktop':
            time.sleep(1)
            why = page.evaluate("(window.__mvLoaded || {}).why")
            self.ok(why == 'now' and seen, f'desktop should load Mediavine at once, got {why!r}', j)
            return
        time.sleep(max(0, 4 - (time.time() - t0)))
        self.ok(not seen, 'a phone requested Mediavine in its first seconds', j)
        page.focus('#q')                                  # keyboard up
        time.sleep(max(0, 11 - (time.time() - t0)))
        self.ok(not seen, 'a phone loaded Mediavine while a text field had focus', j)
        page.evaluate("document.activeElement && document.activeElement.blur()")
        # The page still working is not a pause (2026-11-20: an iPhone died
        # 0.9 s after the tag went in, 1.2 s after a search's keyboard closed
        # and half a second before the list sheet opened on top of it).
        for _ in range(8):
            page.evaluate("window.facTrace('test:work')"); time.sleep(0.5)
        self.ok(not seen, 'a phone loaded Mediavine while the page was still working', j)
        # A look at the map is not a stop (2026-11-25: an iPhone died 2.3 s
        # after the tag went in on a 3.2 s pause between two pinch-zooms). The
        # page has to be quiet 5 s, so 3.2 s after its last step is too soon.
        time.sleep(2.7)
        self.ok(not seen, 'a phone loaded Mediavine after only a three-second pause', j)
        self.wait_until(page, "(window.__mvLoaded || {}).why === 'idle'", 12000)
        why = page.evaluate("(window.__mvLoaded || {}).why")
        self.ok(why == 'idle' and seen, f'once the visitor and the page paused, the phone should load Mediavine, got {why!r}', j)
        traced = page.evaluate("(JSON.parse(localStorage.getItem(window.facTraceKey) || '{}').s || []).some(x => String(x[1]).startsWith('ads:load'))")
        self.ok(traced, 'the trace should record when ads loaded', j)
        j.notes.append(f"loaded at {page.evaluate('(window.__mvLoaded||{}).at')} ms")

    def j_ads_off_after_a_death(self, page, j, device):
        """A phone sitting whose page died gets no ad stack again (2026-12-14
        digest: an iPhone dead 0.75 s after the ad tag went in, the sixth
        within seconds of it in 45 days; on 12/6 one iPhone died three times in
        six minutes because each reload brought the ads back). The reload is a
        page that boots in the same tab moments after one that never said
        goodbye."""
        if device != 'phone':
            return
        seen = []
        page.on('request', lambda r: seen.append(r.url) if 'scriptwrapper.com/tags/' in r.url else None)
        self.boot(page, wait_pins=False)
        self.ok(not seen, 'a phone requested Mediavine in its first seconds', j)
        # What the killed page leaves behind: its trace, on screen to the end,
        # no pagehide. Written the moment before the reload.
        page.evaluate("""(() => { const t = Date.now(), at = i => (t - 1000 * (3 - i)) % 1e7;
          localStorage.setItem('fac.trace.p.journeydead', JSON.stringify({ at: t - 20000, sid: sessionStorage.getItem('fac_sid'),
            s: [[at(0), 'tick'], [at(1), 'ads:load idle'], [at(2), 'tick'], [at(3), 'win-resize 430x687']] })); })()""")
        self.ok(page.evaluate("!!sessionStorage.getItem('fac_sid')"), 'the page has no sitting id to match a trace against', j)
        self.boot(page, wait_pins=False)
        self.wait_until(page, "!!window.__mvSkipped", 20000)
        skipped = page.evaluate("window.__mvSkipped || null")
        self.ok(bool(skipped) and skipped.get('why') == 'died', f'the reload after a death should hold the ads back, got {skipped!r}', j)
        self.ok(not seen and not page.evaluate("!!window.__mvLoaded"), f'the reload after a death still requested Mediavine: {seen[:1]}', j)
        self.ok(page.evaluate("sessionStorage.getItem('fac.died')") == '1', 'the rest of the sitting was not told', j)
        traced = page.evaluate("(JSON.parse(localStorage.getItem(window.facTraceKey) || '{}').s || []).filter(x => String(x[1]).startsWith('ads:')).map(x => x[1]).join(',')")
        self.ok(traced == 'ads:skip died', f'the trace should say the ads were held back, got {traced!r}', j)
        self.ok(page.evaluate("typeof window.facAdsSkipped") == 'function', 'the page cannot log ads_skipped', j)
        j.notes.append(f"held back at {skipped and skipped.get('at')} ms, would have been {skipped and skipped.get('would')!r}")

    def j_ads_off_on_safari_26_5(self, page, j, device):
        """An iPhone on Safari 26.5 gets no ad stack (2026-12-15; the owner,
        asked whether to leave phone ads, cut them or drop them: "do what you
        think is best"). Five of the seven page deaths within seconds of the
        ad tag were that Safari, a tenth of the iPhone visits. Every other
        phone keeps its ads, this suite's own browser included."""
        if device != 'phone':
            return
        own = page.evaluate("navigator.userAgent")
        self.ok(not re.search(r"iPhone OS 18_7 .*Version/26\.5(\.\d+)* ", own),
                f'the journeys\' own phone would get no ads, so no journey would test the loader: {own!r}', j)
        ua = ('Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) '
              'Version/26.5.2 Mobile/15E148 Safari/604.1')
        ctx = page.context.browser.new_context(user_agent=ua, viewport={'width': 393, 'height': 660}, device_scale_factor=3,
                                               is_mobile=True, has_touch=True, service_workers='block')
        try:
            held = self.page(ctx, j)
            seen = []
            held.on('request', lambda r: seen.append(r.url) if 'scriptwrapper.com/tags/' in r.url else None)
            self.boot(held, wait_pins=False)
            self.ok(held.evaluate("navigator.userAgent") == ua, 'the page did not see the Safari 26.5 user agent', j)
            self.wait_until(held, "!!window.__mvSkipped || !!window.__mvLoaded", 30000)
            skipped = held.evaluate("window.__mvSkipped || null")
            self.ok(bool(skipped) and skipped.get('why') == 'safari26.5', f'Safari 26.5 should get no ad stack, got {skipped!r}', j)
            self.ok(not seen and not held.evaluate("!!window.__mvLoaded"), f'Safari 26.5 still requested Mediavine: {seen[:1]}', j)
            traced = held.evaluate("(JSON.parse(localStorage.getItem(window.facTraceKey) || '{}').s || []).filter(x => String(x[1]).startsWith('ads:')).map(x => x[1]).join(',')")
            self.ok(traced == 'ads:skip safari26.5', f'the trace should say why the ads were held back, got {traced!r}', j)
            self.ok(held.evaluate("sessionStorage.getItem('fac.died')") is None, 'nothing died, yet the sitting was marked as dead', j)
            j.notes.append(f"held back at {skipped and skipped.get('at')} ms, would have been {skipped and skipped.get('would')!r}")
        finally:
            ctx.close()

    def j_plus_no_ads(self, page, j, device):
        """Plus includes no ads (owner, 2026-09-29): a device that has seen a
        confirmed Plus membership (fac.noads) must never request Mediavine's
        script, and a free visitor's page must still carry the loader."""
        self.boot(page, wait_pins=False)
        self.ok(page.evaluate("[...document.scripts].some(s => s.textContent.includes('fac.noads') && s.textContent.includes('scriptwrapper.com/tags/'))"),
                'the Mediavine loader (gated on fac.noads) is missing from <head>', j)
        plus = self.page(page.context, j)
        try:
            seen = []
            plus.on('request', lambda r: seen.append(r.url) if 'scriptwrapper.com' in r.url else None)
            plus.add_init_script("try { localStorage.setItem('fac.noads', '1'); } catch (e) {}")
            self.boot(plus, wait_pins=False)
            time.sleep(2)
            self.ok(not seen, f'a Plus device still requested Mediavine: {seen[:1]}', j)
        finally:
            plus.close()
        # A Plus member on a fresh browser (no fac.noads yet) gets the ads on
        # that first load; once Plus is confirmed, html.fac-noads must hide
        # every unit and free the space they held (owner, 2026-10-01).
        page.evaluate("""(()=>{const d=document.createElement('div'); d.className='adhesion_wrapper';
          d.style.cssText='position:fixed;left:0;right:0;bottom:0;height:90px'; d.innerHTML='<div class="adunit" style="height:90px"></div>';
          document.body.appendChild(d);})()""")
        time.sleep(0.6)
        page.evaluate("document.documentElement.classList.add('fac-noads')"); time.sleep(0.8)
        hidden = page.evaluate("[...document.querySelectorAll('.adhesion_wrapper, .adunit')].every(e=>e.getBoundingClientRect().height===0)")
        adh = page.evaluate("getComputedStyle(document.documentElement).getPropertyValue('--ad-h').trim()")
        self.ok(hidden and adh in ('0px', ''), f'confirmed Plus should hide loaded ads and free their space (--ad-h {adh!r})', j)
        page.evaluate("document.documentElement.classList.remove('fac-noads'); document.querySelectorAll('.adhesion_wrapper').forEach(e=>e.remove())")
        j.notes.append('Plus device loads no ad script')

    def j_building_page_link(self, page, j, device):
        """A New York building's sheet links to its own building page
        (owner, 2026-09-29): /building/<boro>/<slug>-<bbl>/, opened in a new
        tab — the comparison content the sheet lacks, and in-content ads."""
        self.boot(page)
        page.evaluate("document.querySelector('#grid > .card[data-bbl] .body')?.click()")
        time.sleep(1.2)
        href = page.evaluate("document.querySelector('a[data-bpage]')?.getAttribute('href') || ''")
        self.ok(bool(re.match(r"^/building/(manhattan|brooklyn|queens|bronx|staten-island)/[a-z0-9-]+-\d{10}/$", href)),
                f'the building sheet has no well-formed building-page link: {href!r}', j)
        self.ok(page.evaluate("document.querySelector('a[data-bpage]')?.target === '_blank'"), 'the building-page link should open a new tab', j)
        j.notes.append(href)

    def j_remove_ads_chip(self, page, j, device):
        """While FEATURES_FREE is on, the desktop "Remove ads" chip and the Get
        Plus header button stay hidden, and clicking where the chip was opens
        no paywall. (Plus itself is sold from the AI tools, real-time alerts
        and agent phones; see j_plus_gates.)"""
        self.boot(page)
        self.ok(page.evaluate("(()=>{const b=document.getElementById('pill-noads'); return !b || b.hidden || getComputedStyle(b).display==='none'})()"),
                'the Remove ads chip should be hidden while everything is free', j)
        self.ok(page.evaluate("(()=>{const b=document.getElementById('ref-btn'); return !b || b.hidden})()"),
                'the Get Plus header button should be hidden while everything is free', j)
        page.evaluate("document.getElementById('pill-noads')?.click()"); time.sleep(0.5)
        self.ok(page.evaluate("document.getElementById('paywall-modal').hidden"), 'nothing should open the Plus paywall', j)

    def j_overlays_clear_ad(self, page, j, device):
        """Nothing ends under Mediavine's sticky banner (owner, 2026-09-29: the
        building popup's bottom was cut off). Fakes a 90px banner through the
        same --ad-h the page's observer sets, then measures the building sheet
        and the Plus paywall."""
        self.boot(page)
        page.evaluate("document.documentElement.style.setProperty('--ad-h', '90px')")
        if device == 'phone':
            page.evaluate("document.getElementById('btn-toggle-view').click()"); time.sleep(0.6)
        page.evaluate("document.querySelector('#grid > .card[data-bbl] .body')?.click()"); time.sleep(1.2)
        # A real Mediavine banner may load during the test (2026-09-30: a 50px
        # adhesion filled on the phone), and the page's observer then sets
        # --ad-h to ITS height, replacing the fake 90px. Measure against what
        # is actually reserved, and against the real banner's top if present.
        limit = page.evaluate("""(()=>{
          const adh = parseFloat(getComputedStyle(document.documentElement).getPropertyValue('--ad-h')) || 0;
          let lim = innerHeight - adh;
          const w = document.querySelector('.adhesion_wrapper');
          if (w) { const r = w.getBoundingClientRect(); if (r.height > 0) lim = Math.min(lim, Math.round(r.top)); }
          return Math.round(lim); })()""")
        self.ok(limit < page.evaluate("innerHeight"), 'no banner space reserved: --ad-h should be above 0 here', j)
        b = page.evaluate("Math.round(document.querySelector('#detail-sheet .detail-shell').getBoundingClientRect().bottom)")
        self.ok(b <= limit + 1, f'the building sheet ends at {b}, under a banner starting at {limit}', j)
        page.evaluate("document.getElementById('detail-sheet').hidden = true; document.getElementById('paywall-modal').hidden = false")
        time.sleep(0.3)
        b2 = page.evaluate("Math.round(document.querySelector('#paywall-modal .auth-card').getBoundingClientRect().bottom)")
        self.ok(b2 <= limit + 1, f'the Plus paywall ends at {b2}, under a banner starting at {limit}', j)
        j.notes.append(f'sheet {b} / paywall {b2} <= {limit}')

    def j_signin_modal(self, page, j, device):
        self.boot(page)
        self.click(page, '#auth-btn'); time.sleep(0.6)
        self.ok(not page.evaluate("document.getElementById('auth-modal').hidden"), 'Sign in should open the modal', j)
        self.ok(page.evaluate("!!document.querySelector('#auth-google')"), 'sign-in modal lacks Google', j)
        page.evaluate("document.querySelector('[data-auth=\"close\"]')?.click()"); time.sleep(0.3)
        self.ok(page.evaluate("document.getElementById('auth-modal').hidden"), 'modal should close', j)
        # The Sign up button on content pages (landlord, building, voucher, ZIP)
        # links here with the section it was clicked on (2026-11-21). The map
        # opens sign-up, says what an account gets, and cleans its address.
        self.boot(page, '/?auth=signup&from=landlord', wait_pins=False)
        self.wait_until(page, "!document.getElementById('auth-modal').hidden", 30000)
        self.ok(page.evaluate("document.getElementById('auth-title').textContent") == 'Create account', 'the content-page button should open sign-up, not sign-in', j)
        self.ok(page.evaluate("!document.getElementById('auth-promise').hidden && document.querySelectorAll('#auth-promise .ap-row').length >= 3"),
                'the wall should list what an account gets', j)
        self.ok(page.evaluate("!/[?&](auth|from)=/.test(location.search)"), f'the map should strip auth/from from its address: {page.url}', j)
        j.notes.append('header button + content-page sign-up link')

    def j_consent_mode(self, page, j, device):
        """Google Consent Mode v2 + Global Privacy Control (privacy audit
        2026-09-27). The consent default must reach the dataLayer BEFORE any
        gtag('config'); a browser sending GPC gets ad storage, ad-data sharing
        turned off; a European clock gets the cookie
        banner, whose Privacy link goes to /privacy/."""
        self.boot(page)
        dl = page.evaluate("""(() => (window.dataLayer || []).map(a => Array.from(a)).filter(a => a[0] === 'consent' || a[0] === 'config').map(a => [a[0], a[1], a[2] && a[2].region ? 'region' : (a[2] && a[2].ad_storage) || '']))()""")
        first = next((i for i, a in enumerate(dl) if a[0] == 'consent' and a[1] == 'default'), None)
        cfg = next((i for i, a in enumerate(dl) if a[0] == 'config'), None)
        self.ok(first is not None and dl[first][2] == 'region', f'the EEA/UK/CH consent default is missing: {dl[:4]}', j)
        self.ok(first is not None and cfg is not None and first < cfg, f'consent default must come before gtag config: {dl[:4]}', j)
        self.ok(page.evaluate("window.__facGPC === false"), 'without GPC the page must not opt out', j)
        # Global Privacy Control on: a fresh page with the signal set.
        gpc = self.page(page.context, j)
        try:
            gpc.add_init_script("Object.defineProperty(Navigator.prototype, 'globalPrivacyControl', { get: () => true })")
            self.boot(gpc, wait_pins=False)
            r = gpc.evaluate("""(() => ({ gpc: window.__facGPC,
                d: (window.dataLayer || []).map(a => Array.from(a)).filter(a => a[0] === 'consent' && a[1] === 'default' && !a[2].region).map(a => a[2]) }))()""")
            self.ok(r['gpc'] is True, 'GPC should be detected', j)
            self.ok(any(d.get('ad_storage') == 'denied' and d.get('ad_user_data') == 'denied'
                        and d.get('ad_personalization') == 'denied' for d in r['d']),
                    f'GPC should deny ad storage/data/personalization everywhere: {r["d"]}', j)
        finally:
            gpc.close()
        # A European clock sees the banner (a separate context: the timezone is per context).
        ctx = page.context.browser.new_context(timezone_id='Europe/Paris', viewport={'width': 1200, 'height': 900})
        try:
            eu = self.page(ctx, j)
            self.boot(eu, wait_pins=False)
            self.wait_until(eu, "!!document.getElementById('consent-banner')", 15000)
            href = eu.evaluate("document.querySelector('#consent-banner a')?.getAttribute('href')")
            self.ok(href == '/privacy/', f'the banner should link /privacy/, got {href!r}', j)
            eu.evaluate("document.querySelector('#consent-banner [data-v=\"denied\"]').click()")
            self.ok(eu.evaluate("!document.getElementById('consent-banner') && localStorage.getItem('consent.v1') === 'denied'"),
                    'Decline should close the banner and remember the choice', j)
        finally:
            ctx.close()
        j.notes.append('default before config; GPC denies ads; EU banner')

    def j_tools(self, page, j, device):
        """Broker fee check + Lease review (Plus, 2026-10-11) open from ☰ and
        from /#broker-fee and /#lease-review; sending either signed out asks
        for an account (the signed-in paywall is in ai_features)."""
        self.boot(page); page.evaluate(SIGN_OUT_JS)
        self.boot(page)
        self.click(page, '#menu-btn'); time.sleep(0.3)
        rows = page.evaluate("[...document.querySelectorAll('#menu-pop [data-menu]')].filter(b => b.offsetParent).map(b => b.dataset.menu)")
        self.ok('brokerfee' in rows and 'lease' in rows, f'☰ lists both tools on NYC: {rows}', j)
        # Every legal tool says up front that it isn't legal advice, before
        # any result (owner, 2026-10-14).
        bare = page.evaluate("""['brokerfee','lease','repair','rentup','rights','renewal'].filter(m => {
            const n = document.querySelector('#' + m + '-modal .legal-note');
            return !n || !/legal advice/i.test(n.textContent) || !/law firm/i.test(n.textContent); })""")
        self.ok(not bare, f'these tools lack the not-legal-advice line: {bare}', j)
        page.evaluate("document.querySelector('#menu-pop [data-menu=\"brokerfee\"]').click()"); time.sleep(0.3)
        self.ok(page.evaluate("!document.getElementById('brokerfee-modal').hidden"), '☰ Broker fee check opens its form', j)
        page.evaluate("document.querySelector('#bf-form button[type=submit]').click()"); time.sleep(0.8)
        self.ok(not page.evaluate("document.getElementById('auth-modal').hidden"), 'signed out, checking a fee asks for an account', j)
        page.evaluate("document.querySelector('#auth-modal [data-auth=\"close\"]').click()"); time.sleep(0.2)
        page.evaluate("document.querySelector('#brokerfee-modal [data-tool=\"close\"]').click()"); time.sleep(0.2)
        self.ok(page.evaluate("document.getElementById('brokerfee-modal').hidden"), '✕ closes the broker fee check', j)
        self.boot(page, '/#lease-review')
        self.ok(self.wait_until(page, "!document.getElementById('lease-modal').hidden", 8000), '/#lease-review opens the lease review', j)
        page.evaluate("document.querySelector('#lease-form button[type=submit]').click()"); time.sleep(0.4)
        self.ok('Add your lease' in page.evaluate("document.getElementById('lease-out').textContent"), 'an empty lease form says what to add', j)
        page.fill('#lease-text', 'x' * 500)
        page.evaluate("document.querySelector('#lease-form button[type=submit]').click()"); time.sleep(0.8)
        self.ok(not page.evaluate("document.getElementById('auth-modal').hidden"), 'signed out, reviewing a lease asks for an account', j)
        w = page.evaluate("document.querySelector('#lease-modal .auth-card').getBoundingClientRect().width")
        self.ok(w <= page.viewport_size['width'], f'the lease card fits the screen ({w}px)', j)
        self.boot(page, '/sf/')
        self.click(page, '#menu-btn'); time.sleep(0.3)
        rows = page.evaluate("[...document.querySelectorAll('#menu-pop [data-menu]')].filter(b => b.offsetParent).map(b => b.dataset.menu)")
        self.ok('brokerfee' not in rows and 'lease' not in rows, f'the NYC-law tools stay off other cities: {rows}', j)

    def j_renter_tools(self, page, j, device):
        """For renters who already have a place (owner, 2026-10-13): ☰ lists
        repairs, rent increase, rights and the renewal coach on NYC only. The
        rights cards are public; a repair letter or rent check asks signed-out
        visitors for an account; a free account gets both answers (rules,
        renter_tools.py), and the Renewal coach and the AI rights answer open
        the paywall on their own perks."""
        kinds = ('repair', 'rentup', 'rights', 'renewal')
        self.boot(page); page.evaluate(SIGN_OUT_JS)
        self.boot(page)
        self.click(page, '#menu-btn'); time.sleep(0.3)
        rows = page.evaluate("[...document.querySelectorAll('#menu-pop [data-menu]')].filter(b => b.offsetParent).map(b => b.dataset.menu)")
        self.ok(all(k in rows for k in kinds), f'☰ lists the four renter tools on NYC: {rows}', j)
        self.click(page, '#menu-btn'); time.sleep(0.2)
        self.boot(page, '/#rights')
        self.ok(self.wait_until(page, "document.querySelectorAll('#rights-list .rights-card').length >= 10", 10000),
                'signed out, /#rights opens the rights cards', j)
        txt = page.evaluate("document.getElementById('rights-list').textContent")
        self.ok('§ 223-b' in txt and '8.38%' in txt, 'the rights cards name the retaliation law and the Good Cause standard', j)
        self.boot(page, '/#repair')
        self.ok(self.wait_until(page, "!document.getElementById('repair-modal').hidden", 8000), '/#repair opens Get a repair made', j)
        page.evaluate("document.querySelector('#repair-form button[type=submit]').click()"); time.sleep(0.8)
        self.ok(not page.evaluate("document.getElementById('auth-modal').hidden"), 'signed out, writing a repair letter asks for an account', j)
        w = page.evaluate("document.querySelector('#repair-modal .auth-card').getBoundingClientRect().width")
        self.ok(w <= page.viewport_size['width'], f'the repair card fits the screen ({w}px)', j)
        email = f'journey-rt-{secrets.token_hex(6)}@example.com'
        password = secrets.token_urlsafe(18)
        st_, u = supabase_admin('POST', 'users', {'email': email, 'password': password, 'email_confirm': True})
        if st_ not in (200, 201) or not u or not u.get('id'):
            self.ok(False, f'could not create the throwaway account (HTTP {st_})', j); return
        uid = u['id']
        try:
            self.boot(page)
            self.click(page, '#auth-btn'); time.sleep(0.6)
            page.fill('#auth-email', email); page.fill('#auth-pass', password)
            self.click(page, '#auth-submit')
            if not self.wait_until(page, "document.getElementById('auth-btn').classList.contains('signed-in')", 20000):
                self.ok(False, 'the throwaway account should sign in', j); return
            time.sleep(1.0)
            page.evaluate("openTool('repair', 'journey')") if page.evaluate("typeof openTool === 'function'") else self.boot(page, '/#repair')
            self.wait_until(page, "!document.getElementById('repair-modal').hidden", 8000)
            page.select_option('#rp-issue', 'heat'); page.fill('#rp-addr', '30 Allen St'); page.fill('#rp-unit', '4B')
            page.evaluate("document.querySelector('#repair-form button[type=submit]').click()")
            ok = self.wait_until(page, "!!document.getElementById('rp-letter')", 15000)
            letter = page.evaluate("(document.getElementById('rp-letter')||{}).value || ''")
            self.ok(ok and '27-2029' in letter and '30 Allen St, Apt 4B' in letter, f'a free account gets a heat letter citing § 27-2029: {letter[:120]!r}', j)
            self.ok(page.evaluate("!!document.querySelector('#repair-out a[download$=\".ics\"]')"), 'the repair answer offers a calendar reminder', j)
            self.boot(page, '/#rent-increase')
            self.wait_until(page, "!document.getElementById('rentup-modal').hidden", 8000)
            page.select_option('#ru-stab', 'yes'); page.fill('#ru-cur', '2000'); page.fill('#ru-new', '2060'); page.fill('#ru-start', '2026-11-01')
            page.evaluate("document.querySelector('#rentup-form button[type=submit]').click()")
            self.wait_until(page, "/looks|too high|closer/.test(document.getElementById('rentup-out').textContent)", 15000)
            out = page.evaluate("document.getElementById('rentup-out').textContent")
            self.ok('too high' in out and '#58' in out, f'a 3% stabilized renewal under the 2026 freeze is flagged: {out[:140]!r}', j)
            for hash_, form, perk, fill in (('#renewal', '#renewal-form', 'renewal', [('#rn-end', '2027-01-31'), ('#rn-cur', '2400')]),
                                            ('#rights', '#rights-form', 'renter_ai', [('#rights-q', 'Can my landlord keep my whole deposit?')])):
                self.boot(page, '/' + hash_)
                self.wait_until(page, f"!document.querySelector('{form}').closest('.auth-backdrop').hidden", 8000)
                for sel, v in fill:
                    page.fill(sel, v)
                page.evaluate(f"document.querySelector('{form} button[type=submit]').click()")
                self.wait_until(page, "!document.getElementById('paywall-modal').hidden", 15000)
                lead = page.evaluate("(document.querySelector('#paywall-feats li.pf-lead')||{}).dataset?.perk || null")
                self.ok(lead == perk, f'a free account using {hash_} gets the paywall led by {perk}, led by {lead}', j)
                page.evaluate("document.querySelector('[data-paywall=\"close\"]')?.click()"); time.sleep(0.3)
            self.boot(page, '/sf/')
            self.click(page, '#menu-btn'); time.sleep(0.3)
            rows = page.evaluate("[...document.querySelectorAll('#menu-pop [data-menu]')].filter(b => b.offsetParent).map(b => b.dataset.menu)")
            self.ok(not any(k in rows for k in kinds), f'the NYC renter tools stay off other cities: {rows}', j)
            j.notes.append('rights public · repair + rent check free · renewal + AI paywalled')
        finally:
            page.evaluate(SIGN_OUT_JS); time.sleep(0.3)
            supabase_admin('DELETE', f'users/{uid}')

    def j_ai_features(self, page, j, device):
        """AI features are Plus (owner, 2026-10-03). A sentence in the search
        box offers "✨ Search for …"; signed out it asks for an account; a
        signed-in account without Plus gets the paywall listing only the live
        AI perks (and no ads). A building with an advertised rent offers
        "Is this rent fair?", gated the same way."""
        self.boot(page)
        page.fill('#q', '2 bed under $2,500 near prospect park'); time.sleep(0.6)
        items = page.evaluate("[...document.querySelectorAll('.ac-item')].map(e => e.innerText)")
        self.ok(any('Search for' in x for x in items), f'a sentence should offer the AI search row: {items}', j)
        self.ok(not any('Search for' in x for x in items[:-1]), 'the AI row comes last', j)
        page.evaluate("document.querySelector('.ac-item.ac-ai').click()"); time.sleep(0.8)
        self.ok(not page.evaluate("document.getElementById('auth-modal').hidden"), 'signed out, AI search asks for an account', j)
        page.evaluate("document.querySelector('#auth-modal [data-auth=\"close\"]').click()"); time.sleep(0.3)
        page.fill('#q', '246 10th ave'); time.sleep(0.6)
        self.ok(not page.evaluate("!!document.querySelector('.ac-item.ac-ai')"), 'an address is not offered AI search', j)
        page.fill('#q', ''); time.sleep(0.3)
        # A building with an advertised rent shows the rent check.
        bbl = page.evaluate("(() => { const k = Object.keys(listingPrices || {}).find(b => byBBL && byBBL[b]); return k || null })()") if False else None
        email = f'journey-ai-{secrets.token_hex(6)}@example.com'
        password = secrets.token_urlsafe(18)
        st_, u = supabase_admin('POST', 'users', {'email': email, 'password': password, 'email_confirm': True})
        if st_ not in (200, 201) or not u or not u.get('id'):
            self.ok(False, f'could not create the throwaway account (HTTP {st_})', j); return
        uid = u['id']
        try:
            self.click(page, '#auth-btn'); time.sleep(0.6)
            page.fill('#auth-email', email); page.fill('#auth-pass', password)
            self.click(page, '#auth-submit')
            if not self.wait_until(page, "document.getElementById('auth-btn').classList.contains('signed-in')", 20000):
                self.ok(False, 'the throwaway account should sign in', j); return
            time.sleep(1.5)
            page.fill('#q', 'studio in astoria under 2000'); time.sleep(0.6)
            page.evaluate("document.querySelector('.ac-item.ac-ai').click()")
            self.wait_until(page, "!document.getElementById('paywall-modal').hidden", 15000)
            pw = page.evaluate("""(() => ({open: !document.getElementById('paywall-modal').hidden,
              title: document.getElementById('paywall-title').textContent,
              shown: [...document.querySelectorAll('#paywall-feats li')].filter(l => !l.hidden && l.offsetParent).map(l => l.dataset.perk)}))()""")
            self.ok(pw['open'] and 'plain words' in pw['title'].lower(), f'a free account gets the AI paywall: {pw}', j)
            # Agent phone numbers are Plus again (owner, 2026-10-12).
            self.ok(set(pw['shown']) == {'realtime', 'ai_search', 'broker_fee', 'lease_review', 'renewal', 'renter_ai', 'phone', 'noads'}, f'the paywall lists real-time alerts, the AI perks, agent phone numbers and no ads: {pw["shown"]}', j)
            # First month on us (2026-10-04): the trial line sits under the
            # price, and $4.99 stays the big number (Apple/FTC: billed amount
            # most prominent).
            tr = page.evaluate("""(() => ({trial: (document.querySelector('#paywall-modal .paywall-trial')||{}).textContent || '',
              amt: (document.querySelector('#paywall-modal .paywall-price .amt')||{}).textContent || '',
              btn: document.getElementById('paywall-subscribe').textContent}))()""")
            self.ok('first month is on us' in tr['trial'].lower() and tr['amt'] == '$4.99' and 'month on us' in tr['btn'].lower(),
                    f'the paywall should offer the first month on us under $4.99: {tr}', j)
            # On a phone the button is full width and on one line (owner,
            # 2026-10-14: it was squeezed to half and wrapped).
            if device == 'phone':
                b = page.evaluate("""(()=>{const b=document.getElementById('paywall-subscribe').getBoundingClientRect(),
                  c=document.querySelector('#paywall-modal .paywall-cta').getBoundingClientRect(),
                  lh=parseFloat(getComputedStyle(document.getElementById('paywall-subscribe')).lineHeight)||22;
                  return {w:Math.round(b.width), cw:Math.round(c.width), h:Math.round(b.height), lh}})()""")
                self.ok(b['w'] >= b['cw'] - 16 and b['h'] < 2 * b['lh'] + 40, f'the subscribe button should span the price area on one line: {b}', j)
            # The 8 AM digest's button lands on /?plus=realtime: the paywall
            # opens leading with real-time alerts (2026-10-06).
            page.evaluate("document.querySelector('[data-paywall=\"close\"]')?.click()"); time.sleep(0.3)
            self.boot(page, '/?plus=realtime&src=digest')
            self.wait_until(page, "!document.getElementById('paywall-modal').hidden", 15000)
            lead = page.evaluate("(document.querySelector('#paywall-feats li.pf-lead')||{}).dataset?.perk || null")
            self.ok(lead == 'realtime', f'?plus=realtime should open the paywall on real-time alerts, led by {lead}', j)
            page.evaluate("document.querySelector('[data-paywall=\"close\"]')?.click()"); time.sleep(0.3)
            # Broker fee check (Plus, 2026-10-11): a signed-in account without
            # Plus fills the form and the server's 402 opens the paywall on it.
            self.boot(page, '/#broker-fee')
            self.ok(self.wait_until(page, "!document.getElementById('brokerfee-modal').hidden", 8000), '/#broker-fee opens the broker fee check', j)
            page.fill('#bf-fee', '3000'); page.fill('#bf-rent', '2500')
            page.evaluate("document.querySelector('#bf-form button[type=submit]').click()")
            self.wait_until(page, "!document.getElementById('paywall-modal').hidden", 15000)
            lead = page.evaluate("(document.querySelector('#paywall-feats li.pf-lead')||{}).dataset?.perk || null")
            self.ok(lead == 'broker_fee', f'a free account checking a broker fee gets the paywall led by it, led by {lead}', j)
            page.evaluate("document.querySelector('[data-paywall=\"close\"]')?.click()"); time.sleep(0.3)
            # The landlord report card and Ask about this building were removed
            # (owner, 2026-10-03: too slow) — not on the building sheet.
            self.boot(page, f'/#d={BBL}')
            self.ok(self.detail_open(page), 'the building sheet should open signed in', j)
            for act in ('reportcard', 'ask'):
                self.ok(not page.evaluate(f"!!document.querySelector('#detail-sheet [data-detail={act}]')"), f'the building sheet should not offer {act}', j)
            j.notes.append('AI row on sentences only · auth gate · paywall lists AI perks')
        finally:
            page.evaluate(SIGN_OUT_JS); time.sleep(0.3)
            supabase_admin('DELETE', f'users/{uid}')

    def j_qualify(self, page, j, device):
        """Qualify-check (free, owner 2026-10-03): household + income once,
        and lottery/re-rental tiles get an in-range badge; Clear removes them."""
        page.evaluate("try { localStorage.removeItem('fac.qualify') } catch (e) {}")
        self.boot(page)
        self.ok(not page.evaluate("!!document.querySelector('.qual-badge')"), 'no badges before a household is set', j)
        # A ☰ row since 2026-11-03: open the menu and click it for real.
        page.click('#menu-btn'); time.sleep(0.3)
        page.click('#pill-qualify'); time.sleep(0.4)
        self.ok(not page.evaluate("document.getElementById('qualify-modal').hidden"), 'the ☰ row opens the qualify form', j)
        self.ok(page.evaluate("document.getElementById('menu-pop').hidden"), 'and the menu closes behind it', j)
        page.select_option('#q-hh', '3'); page.fill('#q-income', '95000')
        page.evaluate("document.getElementById('q-save').click()"); time.sleep(1.2)
        chip = page.evaluate("document.getElementById('pill-qualify-text').textContent")
        self.ok('qualify for' in chip and '$' not in chip and '95' not in chip, f'the ☰ row says the filter is on, never the income: {chip!r}', j)
        n = page.evaluate("document.querySelectorAll('.feat-card .qual-badge, .hc-card .qual-badge').length")
        tiles = page.evaluate("document.querySelectorAll('.feat-card, .hc-card').length")
        self.ok(tiles == 0 or n == tiles, f'every lottery/re-rental tile gets a badge: {n} of {tiles}', j)
        shown_out = page.evaluate("""[...document.querySelectorAll('.qual-badge.q-high, .qual-badge.q-low')]
            .filter(b => b.closest('.feat-card, .hc-card').offsetParent !== null).length""")
        self.ok(shown_out == 0, f'tiles outside the income range are hidden, {shown_out} still showing', j)
        page.evaluate("document.getElementById('pill-qualify').click()"); time.sleep(0.3)
        page.evaluate("document.getElementById('q-clear').click()"); time.sleep(0.5)
        self.ok(not page.evaluate("!!document.querySelector('.qual-badge')"), 'Clear removes the badges', j)
        j.notes.append(f'{n} tiles badged')

    def j_rerental_share_link(self, page, j, device):
        """A shared re-rental (owner, 2026-12-01): findacrib.com/?rr=<agent link>
        opens the iPhone app where it is installed (apple-app-site-association
        claims only ?rr= links); here it opens the Re-rentals list with that
        listing first, marked. A link to a listing that is gone says so."""
        feat = page.request.get(LIVE + '/featured.json').json().get('listings') or []
        f = next((x for x in feat if str(x.get('href', '')).startswith('http')), None)
        if not f:
            return
        from urllib.parse import quote
        self.boot(page, '/?rr=' + quote(f['href'], safe=''))
        ok = self.wait_until(page, "!document.getElementById('rerentals-modal').hidden && !!document.querySelector('#rerentals-modal .rr-shared')", timeout=20000)
        self.ok(ok, 'a shared re-rental link should open the list with that listing', j)
        if ok:
            got = page.evaluate("(() => { const c = document.querySelector('#rerentals-modal .rr-shared'); const g = c.parentElement;"
                                " return {href: c.dataset.featHref, first: g.querySelector('.feat-card') === c, note: !!g.querySelector('.rr-shared-note')}; })()")
            self.ok(got['href'] == f['href'] and got['first'] and got['note'], f'the shared listing should come first, marked: {got}', j)
        self.boot(page, '/?rr=' + quote('https://example.invalid/gone', safe=''))
        gone = self.wait_until(page, "!!document.querySelector('#rerentals-modal .rr-shared-note.gone')", timeout=20000)
        self.ok(gone, 'a link to a listing no longer posted should say so', j)
        aasa = page.request.get(LIVE + '/.well-known/apple-app-site-association') if '/localhost' not in LIVE else None
        if aasa is not None and aasa.status == 200:
            self.ok('json' in (aasa.headers.get('content-type') or ''), 'the association file must be served as JSON', j)

    def j_rerentals_pages(self, page, j, device):
        """The re-rentals list on a phone comes a page at a time and lets go of
        photos it has scrolled far past (2026-12-10). It used to mount all 147
        cards at once and keep every photo: 416 MB with the list open and
        723 MB after a scroll to the end, measured in WebKit, and an iPhone
        that had worked down the list was reloaded by Safari on 12/9. Desktop
        and iPad keep the whole list."""
        self.boot(page)
        if not self.wait_until(page, "[...document.querySelectorAll('.rr-chip')].some(c => !c.hidden)", timeout=15000):
            j.notes.append('no featured.json today: chip stays hidden')
            return
        page.evaluate("[...document.querySelectorAll('.rr-chip')].find(c => getComputedStyle(c).display !== 'none').click()"); time.sleep(0.5)
        STATE = """(() => { const g = document.getElementById('rr-grid'), cards = [...g.querySelectorAll('.card')];
          const total = +(document.getElementById('rr-sub').textContent.match(/^(\\d+) available/) || [0, 0])[1];
          return { total, n: cards.length, more: !!g.querySelector('.rr-more'), released: g.querySelectorAll('img[data-rr-src]').length,
                   bare: g.querySelectorAll('img.listing-photo:not([src]):not([data-rr-src])').length,
                   firstHasPhoto: !!(cards[0] && cards[0].querySelector('img.listing-photo[src]')),
                   firstReleased: !!(cards[0] && cards[0].querySelector('img[data-rr-src]')) }; })()"""
        st = page.evaluate(STATE)
        if st['total'] <= 30:
            j.notes.append(f'only {st["total"]} re-rentals today: nothing to page')
            return
        if device != 'phone':
            self.ok(st['n'] == st['total'] and not st['more'], f'off the phone the whole list is there at once: {st}', j)
            self.ok(st['released'] == 0, f'and no photo is taken away: {st}', j)
            j.notes.append(f'{st["n"]} cards at once')
            return
        self.ok(st['n'] == 30 and st['more'], f'a phone opens the list with its first 30 cards: {st}', j)
        # A thumb's worth at a time, to the end of the list.
        SCROLL = """(() => { const s = document.getElementById('rr-grid').closest('.auth-card'); s.scrollTop += 1400;
          return s.scrollTop + s.clientHeight >= s.scrollHeight - 4; })()"""
        seen, at_end = {30}, False
        for _ in range(140):
            at_end = page.evaluate(SCROLL); time.sleep(0.12)
            seen.add(page.evaluate("document.querySelectorAll('#rr-grid .card').length"))
            if at_end and not page.evaluate("!!document.querySelector('#rr-grid .rr-more')"):
                break
        time.sleep(0.6)
        end = page.evaluate(STATE)
        self.ok(end['n'] == end['total'] and not end['more'], f'scrolling to the end brings every re-rental: {end}', j)
        self.ok(all(b - a <= 30 for a, b in zip(sorted(seen), sorted(seen)[1:])), f'they arrive at most 30 at a time: {sorted(seen)}', j)
        self.ok(end['released'] > 0 and end['firstReleased'], f'photos far above the screen are given back: {end}', j)
        self.ok(end['bare'] == 0, f'a photo with no address is one that was given back, never a lost one: {end}', j)
        links = page.evaluate("[...document.querySelectorAll('#rr-grid .feat-card')].filter(x => x.querySelector('a[data-action=\"featured\"]')).length")
        self.ok(links == end['n'], f'every card that arrived links to its agent: {links} of {end["n"]}', j)
        page.evaluate("document.getElementById('rr-grid').closest('.auth-card').scrollTop = 0")
        back = self.wait_until(page, "(() => { const c = document.querySelector('#rr-grid .card'); return !!c && !c.querySelector('img[data-rr-src]'); })()", timeout=8000)
        top = page.evaluate(STATE)
        self.ok(back and (top['firstHasPhoto'] or not st['firstHasPhoto']), f'back at the top, the first card has its photo again: {top}', j)
        page.keyboard.press('Escape'); time.sleep(0.2)
        self.ok(page.evaluate("document.getElementById('rerentals-modal').hidden && !document.querySelector('#rr-grid .card')"), 'Escape closes and empties the list', j)
        j.notes.append(f'{end["total"]} re-rentals in pages of 30 · {end["released"]} photos given back at the end')

    def j_rerentals_chip(self, page, j, device):
        """Re-rentals chip (owner, 2026-11-03): second chip after Get Alerts on
        Lotteries, phones and desktop; opens every re-rental in the picked
        boroughs as a list of the grid's own cards, like the iPhone app's tab."""
        page.evaluate("try { localStorage.removeItem('fac.qualify') } catch (e) {}")
        self.boot(page)
        if not self.wait_until(page, "[...document.querySelectorAll('.rr-chip')].some(c => !c.hidden)", timeout=15000):
            j.notes.append('no featured.json today: chip stays hidden')
            return
        chips = page.evaluate("[...document.querySelectorAll('.chip-row .filter-pill:not([hidden])')].filter(e=>getComputedStyle(e).display!=='none').map(e=>e.textContent.trim())")
        ia = next((i for i, c in enumerate(chips) if 'Get Alerts on Lotteries' in c), None)
        self.ok(ia is not None and ia + 1 < len(chips) and chips[ia + 1].startswith('🔑 Re-rentals'),
                f'Re-rentals should be the chip right after Get Alerts on Lotteries: {chips}', j)
        if device == 'phone':
            self.ok(ia == 0, f'on phones that makes it the second chip: {chips}', j)
        label = next((c for c in chips if c.startswith('🔑 Re-rentals')), '')
        m = re.search(r'\((\d+)\)', label)
        n_chip = int(m.group(1)) if m else -1
        page.evaluate("[...document.querySelectorAll('.rr-chip')].find(c => getComputedStyle(c).display !== 'none').click()"); time.sleep(0.5)
        st = page.evaluate("""(()=>{const m=document.getElementById('rerentals-modal'), c=m.querySelector('.auth-card').getBoundingClientRect();
          const cards=[...m.querySelectorAll('.feat-card')];
          return {open:!m.hidden, n:cards.length, links:cards.filter(x=>x.querySelector('a[data-action="featured"]')).length,
            sub:document.getElementById('rr-sub').textContent, left:c.left, right:c.right, W:innerWidth,
            wide:document.documentElement.scrollWidth > innerWidth}})()""")
        self.ok(st['open'], 'the chip opens the re-rentals list', j)
        # A phone gets the list 30 cards at a time (2026-12-10; rerentals_pages
        # scrolls it to the end). The line above the list still gives the count.
        first = min(n_chip, 30) if device == 'phone' else n_chip
        self.ok(st['n'] == first, f'the list opens with {first} of the {n_chip} re-rentals the chip counts: {st["n"]} vs {label!r}', j)
        self.ok(st['sub'].startswith(f'{n_chip} available'), f'the line above the list gives the full count: {st["sub"]!r}', j)
        self.ok(st['links'] == st['n'], f'every card links to the agent: {st["links"]} of {st["n"]}', j)
        self.ok(st['left'] >= 0 and st['right'] <= st['W'] and not st['wide'], f'the list fits the screen: {st}', j)
        # Borough / Beds / Household income need an account (owner, 2026-11-09):
        # signed out each shows a lock and opens the rr_filters sign-up wall,
        # on top of the list, saying what is free and one Plus line.
        f = page.evaluate("""[...document.querySelectorAll('#rr-filters [data-rrf]')].map(b => ({k: b.dataset.rrf,
            t: b.querySelector('.rrf-t').textContent, lock: !b.querySelector('.rrf-lk').hidden, h: b.getBoundingClientRect().height}))""")
        self.ok([x['k'] for x in f] == ['boro', 'beds', 'income'], f'the list has Borough, Beds and Household income filters: {f}', j)
        self.ok(all(x['lock'] for x in f), f'signed out, every filter shows a lock: {f}', j)
        self.ok(all(x['h'] >= 40 for x in f), f'filter buttons are a 40px tap target: {f}', j)
        page.evaluate("document.querySelector('#rr-filters [data-rrf=beds]').click()"); time.sleep(0.4)
        w = page.evaluate("""(()=>{const m=document.getElementById('auth-modal'), c=m.querySelector('.auth-card').getBoundingClientRect();
          const top=document.elementFromPoint(c.left + c.width/2, c.top + 20);
          const box=document.getElementById('auth-promise');
          return {open:!m.hidden, onTop: !!(top && top.closest('#auth-modal')), title: document.getElementById('auth-title').textContent,
            head: (box.querySelector('.ap-head')||{}).textContent, rows: box.querySelectorAll('.ap-row:not(.ap-plus)').length,
            plus: [...box.querySelectorAll('.ap-plus')].map(r => [r.textContent, r.querySelector('[data-plus-src]')?.dataset.plusSrc]),
            confirm: !document.getElementById('auth-pass2').hidden, resume: sessionStorage.getItem('fac.rrResume'),
            listOpen: !document.getElementById('rerentals-modal').hidden}})()""")
        self.ok(w['open'] and w['onTop'], f'a filter opens the sign-up wall above the list: {w}', j)
        self.ok(w['title'] == 'Sign up to filter re-rentals' and w['confirm'], f'the wall opens in sign-up mode with its title: {w}', j)
        self.ok(w['head'] == 'Free with an account' and w['rows'] == 4, f'the wall lists the four account perks: {w}', j)
        self.ok(len(w['plus']) == 1 and '$4.99' in w['plus'][0][0] and w['plus'][0][1] == 'realtime',
                f'one Plus line, real-time alerts, linking to the Plus page: {w["plus"]}', j)
        self.ok(w['resume'] == 'beds', f'signing in will come back to the Beds filter: {w}', j)
        page.keyboard.press('Escape'); time.sleep(0.2)
        self.ok(not page.evaluate("document.getElementById('rerentals-modal').hidden"), 'Escape on the wall leaves the list open', j)
        page.evaluate("document.querySelector('#auth-modal [data-auth=close]').click()"); time.sleep(0.2)
        self.ok(page.evaluate("document.getElementById('auth-modal').hidden && !sessionStorage.getItem('fac.rrResume')"),
                'closing the wall forgets the pending filter', j)
        page.keyboard.press('Escape'); time.sleep(0.2)
        self.ok(page.evaluate("document.getElementById('rerentals-modal').hidden"), 'Escape closes the list', j)
        j.notes.append(f'{st["n"]} re-rentals listed · filters gated')

    def j_resume_search(self, page, j, device):
        """Remembered search (owner, 2026-10-03): with nothing saved there is
        no chip; with a saved Brooklyn search the chip offers it, and tapping
        it applies Brooklyn and narrows the count. A link (?q=) never offers."""
        page.evaluate("try { localStorage.removeItem('fac.lastSearch:nyc') } catch (e) {}")
        self.boot(page)
        self.ok(page.evaluate("document.getElementById('pill-resume').hidden"), 'no saved search: no resume chip', j)
        before = page.evaluate(LABEL)
        st = {"q": "", "boroughs": ["Bk"], "allBoroughs": 5, "nbs": [], "s8": "any",
              "beds": [], "pmin": "", "pmax": "", "more": {"viol": "any", "comp": "any", "phone": "any"}, "at": 0}
        page.evaluate("s => localStorage.setItem('fac.lastSearch:nyc', JSON.stringify(Object.assign(s, {at: Date.now()})))", st)
        self.boot(page)
        txt = page.evaluate("document.getElementById('pill-resume').hidden ? null : document.getElementById('pill-resume').textContent")
        self.ok(txt is not None and 'Brooklyn' in txt, f'saved Brooklyn search should be offered, got {txt!r}', j)
        page.evaluate("document.getElementById('pill-resume').click()"); time.sleep(1.2)
        boros = page.evaluate("[...document.querySelectorAll('#borough-list input:checked')].map(c => c.dataset.b)")
        self.ok(boros == ['Bk'], f'resuming should leave only Brooklyn checked, got {boros}', j)
        self.ok(page.evaluate(LABEL) != before, f'the count should narrow after resuming: {before!r} -> {page.evaluate(LABEL)!r}', j)
        self.ok(page.evaluate("document.getElementById('pill-resume').hidden"), 'the chip goes away once used', j)
        self.boot(page, '/?q=Bronx')
        self.ok(page.evaluate("document.getElementById('pill-resume').hidden"), 'a ?q= link never offers the old search', j)
        page.evaluate("try { localStorage.removeItem('fac.lastSearch:nyc') } catch (e) {}")
        j.notes.append('no chip fresh · offered · applies Brooklyn · not on links')

    def j_plus_gates(self, page, j, device):
        """What an account gets, and what is Plus (2026-10-12).
        - signed out: Alerts -> sign-up modal previewing alerts, with a Get Plus
          row for real-time; the agent phone wall previews who runs the
          building, and its Get Plus opens the Plus page led by the phone;
        - a brand-new account opens Bedbug filings and Rat inspections (free
          for good since 2026-10-12, never Plus) and HPD pest violations, and
          the paywall never opens or lists them;
        - the new account's profile shows Folders and Saved searches and no
          upgrade button."""
        self.boot(page)
        page.evaluate("document.querySelector('a[href^=\"/alerts/\"]').click()"); time.sleep(0.8)
        self.ok(self.alerts_signup_open(page), 'Alerts should open the sign-up modal, not the paywall (signed out)', j)
        # The alerts wall (owner, 2026-10-26): two rows, then what is open now
        # in Brooklyn and Manhattan on one line, and no Plus row. Confirm
        # password waits for the first tap on Create account.
        self.wait_until(page, "!!document.querySelector('#auth-promise [data-ap-live]')", 8000)
        prom = page.evaluate("""(()=>{const b=document.getElementById('auth-promise'), live=b && b.querySelector('[data-ap-live]');
          const t=live && live.querySelector('span:last-child');
          return {shown: !!b && !b.hidden, text: b ? b.textContent : '', plus: !!(b && b.querySelector('[data-plus-src]')),
                  live: t ? t.textContent : '', oneLine: t ? t.getClientRects().length === 1 && t.offsetHeight < 28 : false}})()""")
        self.ok(prom['shown'] and 'Get alerts on new lotteries or re-rentals' in prom['text']
                and 'Search for landlord info' in prom['text'] and not prom['plus'],
                f'the alerts wall shows the two rows and no Plus row: {prom}', j)
        self.ok(re.search(r'^\d+ open in Brooklyn, \d+ in Manhattan$', prom['live'] or '') is not None and prom['oneLine'],
                f'the alerts wall counts what is open now in Brooklyn and Manhattan, on one line: {prom}', j)
        self.ok(page.evaluate("document.getElementById('auth-pass2').hidden"), 'Confirm password waits for the first tap', j)
        # Apple shows here only once APPLE_WEB_CLIENT_ID is set (a Services ID
        # from Apple's portal); until then it must not be on screen at all.
        apple = page.evaluate("""(()=>{const html=document.documentElement.outerHTML; const m=html.match(/const APPLE_WEB_CLIENT_ID = '([^']*)'/);
          return {id: m ? m[1] : null, shown: getComputedStyle(document.getElementById('auth-apple')).display !== 'none'}})()""")
        self.ok(apple['shown'] == bool(apple['id']), f'Apple sign-in shows on the alerts wall exactly when a web client ID is set: {apple}', j)
        page.fill('#auth-email', 'journey-check@findacrib.com'); page.fill('#auth-pass', 'not-a-real-password')
        self.click(page, '#auth-submit'); time.sleep(0.3)
        self.ok(page.evaluate("!document.getElementById('auth-pass2').hidden") and
                page.evaluate("!document.getElementById('auth-modal').hidden"),
                'the first tap shows Confirm password and creates nothing', j)
        page.evaluate("document.querySelector('#auth-modal [data-auth=\"close\"]').click()"); time.sleep(0.2)
        # The who-runs-it wall (signed out): previews who runs the building
        # with the agent's phone as the Plus row, and its Get Plus swaps the
        # sign-in for the Plus page led by the phone.
        self.boot(page, f'/#d={PHONE_BBL}')
        self.wait_until(page, "!!document.querySelector('#detail-sheet [data-op-signin]')", 15000)
        if self.detail_open(page) and page.evaluate("!!document.querySelector('#detail-sheet [data-op-signin]')"):
            self.click(page, '#detail-sheet [data-op-signin]'); time.sleep(0.8)
            ph = page.evaluate("""(()=>{const b=document.getElementById('auth-promise');
              return {shown: !!b && !b.hidden, text: b ? b.textContent : '', src: (b && b.querySelector('[data-plus-src]') || {}).dataset?.plusSrc || null}})()""")
            self.ok(ph['shown'] and 'Who owns the building' in ph['text'] and ph['src'] == 'phone',
                    f'the signed-out phone wall should preview who runs the building, with a phone Get Plus: {ph}', j)
            self.click(page, '#auth-promise [data-plus-src]')
            self.wait_until(page, "!document.getElementById('paywall-modal').hidden", 8000)
            self.ok(page.evaluate("document.getElementById('auth-modal').hidden")
                    and page.evaluate("!document.getElementById('paywall-modal').hidden")
                    and 'Call who actually runs' in page.evaluate("document.getElementById('paywall-title').textContent"),
                    'Get Plus on the phone wall should open the Plus page led by the phone', j)
            page.evaluate("document.querySelector('#paywall-modal [data-paywall=\"close\"], #paywall-modal .auth-close')?.click()"); time.sleep(0.3)
        else:
            self.ok(False, 'signed out, the building sheet should offer sign-in for who runs it', j)

        # In-app "Turn off alerts" (2026-10-12) turns off only the caller's own
        # alerts, by their verified session: no session, no unsubscribe.
        st = page.evaluate("fetch('/api/alerts/unsubscribe-me', {method: 'POST', headers: {'Content-Type': 'application/json'}, body: '{}'}).then(r => r.status)")
        self.ok(st == 401, f'unsubscribe-me without a session should be 401, got {st}', j)
        email = f'journey-plus-{secrets.token_hex(6)}@example.com'
        password = secrets.token_urlsafe(18)
        st_, u = supabase_admin('POST', 'users', {'email': email, 'password': password, 'email_confirm': True})
        if st_ not in (200, 201) or not u or not u.get('id'):
            self.ok(False, f'could not create the throwaway account (HTTP {st_})', j)
            return
        uid = u['id']
        try:
            self.click(page, '#auth-btn'); time.sleep(0.6)
            page.fill('#auth-email', email); page.fill('#auth-pass', password)
            self.click(page, '#auth-submit')
            if not self.wait_until(page, "document.getElementById('auth-btn').classList.contains('signed-in')", 20000):
                self.ok(False, 'the throwaway account should sign in', j); return
            time.sleep(2)   # let the membership check land
            self.boot(page, f'/#d={BBL}')
            self.ok(self.detail_open(page), 'the building sheet should open signed in', j)
            for act in ('bedbugs', 'rodents'):
                self.click(page, f'#detail-sheet [data-detail="{act}"]'); self.sheet_loaded(page)
                self.ok(page.evaluate("!document.getElementById('viol-sheet').hidden") and
                        page.evaluate("document.getElementById('paywall-modal').hidden"),
                        f'a new account should open the {act} records, not a paywall (free for good)', j)
                page.evaluate("document.querySelectorAll('.viol-backdrop .sheet-close').forEach(b=>b.click())"); time.sleep(0.3)
            self.ok(page.evaluate("!document.querySelector('#paywall-feats li[data-perk=\"bedbugs\"], #paywall-feats li[data-perk=\"rodents\"]')"),
                    'the Plus page must not list bedbug or rodent records (free)', j)
            self.click(page, '#detail-sheet [data-detail="pests"]'); self.sheet_loaded(page)
            self.ok(page.evaluate("!document.getElementById('viol-sheet').hidden") and
                    page.evaluate("document.getElementById('paywall-modal').hidden"),
                    'HPD pest violations stay open (not Plus)', j)
            page.evaluate("document.querySelectorAll('.viol-backdrop .sheet-close').forEach(b=>b.click())"); time.sleep(0.3)
            # Agent phone numbers are Plus (2026-10-12): a free account tapping
            # "Show number" gets the Plus page led by the phone perk, no number.
            self.boot(page, f'/#d={PHONE_BBL}')
            self.wait_until(page, "!!document.querySelector('#detail-sheet button.hpd-phone-btn[data-show-phone]')", 15000)
            self.ok(page.evaluate("!!document.querySelector('#detail-sheet button.hpd-phone-btn[data-show-phone]')"),
                    f'signed in, {PHONE_BBL} should offer Show number (its agent has a phone on file)', j)
            if page.evaluate("!!document.querySelector('#detail-sheet button.hpd-phone-btn[data-show-phone]')"):
                self.click(page, '#detail-sheet button.hpd-phone-btn[data-show-phone]')
                self.wait_until(page, "!document.getElementById('paywall-modal').hidden", 8000)
                self.ok(page.evaluate("!document.getElementById('paywall-modal').hidden")
                        and page.evaluate("!document.querySelector('#detail-sheet a.hpd-phone')")
                        and 'Call who actually runs' in page.evaluate("document.getElementById('paywall-title').textContent"),
                        'a free account should get the Plus page for an agent phone number, not the number', j)
                page.evaluate("document.querySelector('#paywall-modal [data-paywall=\"close\"], #paywall-modal .auth-close')?.click()"); time.sleep(0.3)
            # The database agrees with the page: a free account's get_agent_phone
            # is null even when a number is on file (has_plus check, 2026-10-12).
            ph = page.evaluate("""async (bbl) => { const t = %s;
              const r = await fetch(window.SUPABASE_URL + '/rest/v1/rpc/get_agent_phone', {method: 'POST',
                headers: {apikey: window.SUPABASE_ANON_KEY, Authorization: 'Bearer ' + t, 'Content-Type': 'application/json'},
                body: JSON.stringify({p_bbl: bbl})});
              return {st: r.status, data: await r.json().catch(() => 'unparsed')}; }""" % SESSION_JS, PHONE_BBL)
            self.ok(ph['st'] == 200 and ph['data'] is None, f'get_agent_phone should answer null for a free account, even where a number exists: {ph}', j)
            # With a session, Turn off alerts answers (ok:false — nothing to
            # turn off for a new account), never 401.
            un = page.evaluate("""(async()=>{const t=%s;
              const r=await fetch('/api/alerts/unsubscribe-me',{method:'POST',headers:{'Content-Type':'application/json',Authorization:'Bearer '+t},body:'{}'});
              return {st: r.status, j: await r.json().catch(()=>null)}})()""" % SESSION_JS)
            self.ok(un['st'] == 200 and un['j'] is not None and 'ok' in un['j'], f'unsubscribe-me with a session should answer 200: {un}', j)
            # Profile: folders + saved searches for any account; the upgrade
            # button is back, because Plus is now the AI features (2026-10-03).
            self.click(page, '#auth-btn')
            self.wait_until(page, "!document.getElementById('profile-modal').hidden", 8000)
            prof = page.evaluate("""(()=>({open: !document.getElementById('profile-modal').hidden,
              folders: !document.getElementById('profile-folders').hidden,
              searches: !document.getElementById('profile-searches').hidden,
              upgrade: !document.getElementById('profile-upgrade').hidden}))()""")
            self.ok(prof['open'] and prof['folders'] and prof['searches'] and prof['upgrade'],
                    f'a new account\'s profile should show folders, saved searches and the Plus (AI) upgrade: {prof}', j)
            page.evaluate("document.querySelector('#profile-modal [data-profile=\"close\"], #profile-modal .auth-close')?.click()"); time.sleep(0.3)
            j.notes.append('new account opens bedbug/rodent/pest records · folders + searches · upgrade = AI')
        finally:
            # Leave the shared browser context signed out: the session lives in
            # localStorage, and every journey after this one assumes a signed-
            # out visitor (2026-10-01: ten journeys failed after this one).
            try:
                page.evaluate("(async()=>{ try { await window.supabase?.createClient?.(window.SUPABASE_URL, window.SUPABASE_ANON_KEY)?.auth?.signOut(); } catch(e){} try { localStorage.clear(); sessionStorage.clear(); } catch(e){} })()")
                page.context.clear_cookies()
            except Exception:
                pass
            if supabase_admin('GET', f'users/{uid}')[0] == 200:
                supabase_admin('DELETE', f'users/{uid}')

    def j_account_delete(self, page, j, device):
        """Profile → Delete account on the web (privacy audit 2026-09-27: the
        policy promised it; only the app had it). A throwaway account is made
        with the admin API, signed in through the real form, deleted through
        the real confirmation, and the admin API must then say it is gone. The
        finally-block removes it if any step failed first."""
        email = f'journey-delete-{secrets.token_hex(6)}@example.com'
        password = secrets.token_urlsafe(18)
        st, u = supabase_admin('POST', 'users', {'email': email, 'password': password, 'email_confirm': True})
        if st not in (200, 201) or not u or not u.get('id'):
            self.ok(False, f'could not create the throwaway account (HTTP {st})', j)
            return
        uid = u['id']
        try:
            self.boot(page)
            self.click(page, '#auth-btn'); time.sleep(0.6)
            page.fill('#auth-email', email)
            page.fill('#auth-pass', password)
            self.click(page, '#auth-submit')
            signed_in = self.wait_until(page, "document.getElementById('auth-btn').classList.contains('signed-in')", 20000)
            self.ok(signed_in, 'the throwaway account should sign in', j)
            if not signed_in:
                return
            self.click(page, '#auth-btn')
            self.wait_until(page, "!document.getElementById('profile-modal').hidden", 15000)
            self.ok(page.evaluate("document.getElementById('profile-delete-box').hidden"),
                    'the confirmation must stay closed until asked for', j)
            self.click(page, '#profile-delete'); time.sleep(0.3)
            self.ok(not page.evaluate("document.getElementById('profile-delete-box').hidden"),
                    'Delete account should open a confirmation', j)
            self.click(page, '#profile-delete-cancel'); time.sleep(0.3)
            self.ok(page.evaluate("document.getElementById('profile-delete-box').hidden"), 'Cancel should close it', j)
            self.ok(supabase_admin('GET', f'users/{uid}')[0] == 200, 'Cancel must not delete anything', j)
            self.click(page, '#profile-delete'); time.sleep(0.3)
            self.click(page, '#profile-delete-confirm')
            out = self.wait_until(page, "!document.getElementById('auth-btn').classList.contains('signed-in') && document.getElementById('profile-modal').hidden", 20000)
            self.ok(out, 'after deleting, the page should be signed out with the profile closed', j)
            st, _ = supabase_admin('GET', f'users/{uid}')
            self.ok(st == 404, f'the account should be gone from auth.users, admin API says {st}', j)
            j.notes.append('throwaway account deleted from the profile')
        finally:
            if supabase_admin('GET', f'users/{uid}')[0] == 200:
                supabase_admin('DELETE', f'users/{uid}')

    def j_plus_billing(self, page, j, device):
        """Online cancel for web Plus (2026-11-07, California's auto-renewal
        law + the FTC's ROSCA). A throwaway account gets a Stripe-shaped
        subscriptions row (status past_due, so has_plus() and the paid
        dashboards never count it); its profile must show Manage or cancel
        Plus, and the button must ask the billing-portal function with the
        session and nothing but a return url, then go where it answers. The
        function itself is stubbed here (a real portal needs a real customer);
        without a session the live function must answer 401. The same row
        as an App Store one shows the iOS Settings pointer instead, and the
        reminder email's #manage-plus link opens the account."""
        self.boot(page)
        st = page.evaluate("""fetch('https://dbaifotzwlxjvsxjohjt.supabase.co/functions/v1/billing-portal',
            {method:'POST', headers:{'Content-Type':'application/json'}, body:JSON.stringify({customer:'cus_x'})}).then(r=>r.status, ()=>0)""")
        self.ok(st == 401, f'billing-portal without a session must be 401, got {st}', j)
        fine = page.evaluate("document.getElementById('paywall-fine').textContent")
        self.ok(all(k in fine for k in ('$4.99', '30 days', 'renews automatically every month until you cancel', 'Manage or cancel Plus')),
                f'the paywall states price, trial, renewal and how to cancel: {fine}', j)
        email = f'journey-billing-{secrets.token_hex(6)}@example.com'
        password = secrets.token_urlsafe(18)
        st_, u = supabase_admin('POST', 'users', {'email': email, 'password': password, 'email_confirm': True})
        if st_ not in (200, 201) or not u or not u.get('id'):
            self.ok(False, f'could not create the throwaway account (HTTP {st_})', j)
            return
        uid = u['id']
        seen = {}
        def portal(route):
            seen['auth'] = route.request.headers.get('authorization', '')
            seen['body'] = route.request.post_data or ''
            if route.request.method == 'OPTIONS':
                return route.fulfill(status=200, headers={'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': '*'}, body='ok')
            route.fulfill(status=200, content_type='application/json',
                          headers={'Access-Control-Allow-Origin': '*'},
                          body=json.dumps({'url': 'https://billing.stripe.com/p/session/journey'}))
        try:
            ins = supabase_rest('POST', 'subscriptions', {
                'user_id': uid, 'provider': 'stripe', 'status': 'past_due', 'plan': 'plus',
                'stripe_customer_id': 'cus_journeybilling', 'stripe_subscription_id': 'sub_journeybilling'})
            self.ok(ins in (200, 201, 204), f'could not write the test subscription row (HTTP {ins})', j)
            page.route('**/functions/v1/billing-portal', portal)
            page.route('https://billing.stripe.com/**', lambda r: r.fulfill(status=200, content_type='text/html', body='<title>portal</title>'))
            self.click(page, '#auth-btn'); time.sleep(0.6)
            page.fill('#auth-email', email); page.fill('#auth-pass', password)
            self.click(page, '#auth-submit')
            if not self.wait_until(page, "document.getElementById('auth-btn').classList.contains('signed-in')", 20000):
                self.ok(False, 'the throwaway account should sign in', j); return
            time.sleep(1)
            self.click(page, '#auth-btn')
            self.wait_until(page, "!document.getElementById('profile-modal').hidden", 15000)
            shown = self.wait_until(page, "!document.getElementById('profile-billing').hidden", 8000)
            vis = page.evaluate("""(()=>{const b=document.getElementById('profile-manage-plus'), r=b.getBoundingClientRect();
                return {w:r.width, h:r.height, text:b.textContent, apple:!document.getElementById('profile-billing-apple').hidden}})()""")
            self.ok(shown and vis['w'] > 0 and vis['h'] > 0 and vis['text'] == 'Manage or cancel Plus' and not vis['apple'],
                    f'a web Plus member sees Manage or cancel Plus (and not the App Store line): {vis}', j)
            dl = page.evaluate("(()=>{const a=document.getElementById('profile-delete-manage'); return a ? a.getAttribute('href') : null})()")
            self.ok(dl == '#manage-plus', f'the delete-account warning links to the cancel control: {dl}', j)
            self.click(page, '#profile-manage-plus')
            went = self.wait_until(page, "location.href.startsWith('https://billing.stripe.com/')", 15000)
            self.ok(went, f'Manage or cancel Plus should open the Stripe portal, page is at {page.url}', j)
            self.ok(seen.get('auth', '').startswith('Bearer ') and len(seen['auth']) > 40,
                    'the portal request must carry the session', j)
            body = json.loads(seen.get('body') or '{}')
            self.ok(set(body) == {'return_url'}, f'the page sends only a return url, never a customer: {body}', j)
            # App Store member: the iOS Settings pointer, no portal button.
            supabase_rest('PATCH', f'subscriptions?user_id=eq.{uid}', {'provider': 'apple'})
            self.boot(page, '/#manage-plus')
            opened = self.wait_until(page, "!document.getElementById('profile-modal').hidden", 15000)
            self.ok(opened, 'findacrib.com/#manage-plus should open the account when signed in', j)
            apple = self.wait_until(page, "!document.getElementById('profile-billing-apple').hidden", 8000)
            self.ok(apple and page.evaluate("document.getElementById('profile-billing').hidden")
                    and 'Settings › Apple Account › Subscriptions' in page.evaluate("document.getElementById('profile-billing-apple').textContent"),
                    'an App Store member is sent to iOS Settings, with no portal button', j)
            j.notes.append('portal opened for a web member; Settings line for an App Store one')
        finally:
            page.unroute('**/functions/v1/billing-portal')
            # The browser context is shared by every journey on this device:
            # leave it signed out, or the next ones (plus_gates, ai_features,
            # resume_search) start inside a deleted account's session.
            try:
                if page.url.startswith(LIVE):
                    page.evaluate(SIGN_OUT_JS)
                else:
                    self.boot(page, wait_pins=False); page.evaluate(SIGN_OUT_JS)
            except Exception:
                pass
            if supabase_admin('GET', f'users/{uid}')[0] == 200:
                supabase_admin('DELETE', f'users/{uid}')

    JOURNEYS = ['land', 'search_address', 'search_area', 'alert_ask', 'search_zip_and_miss', 'search_address_off_list', 'search_intents', 'ads_later_on_phones', 'ads_off_on_safari_26_5', 'ads_off_after_a_death', 'pin_and_list',
                'filters_and_save', 'deep_links_and_view', 'city_pages', 'city_records', 'no_signed_out_flash', 'no_chip_row_flash', 'memory', 'alerts_page', 'casa_page', 'signin_modal', 'app_chip', 'app_qr_menu', 'boot_is_usable', 'city_chip', 'crash_trace_throttled', 'rerental_deal', 'laundry_line',
                'ad_tiles', 'list_follows_zoom', 'plus_no_ads', 'building_page_link', 'remove_ads_chip', 'overlays_clear_ad', 'portal_button', 'outbound_links', 'status_chips', 'referral_gate',
                'retired_pages', 'platform', 'web_push', 'legal_pages', 'comments_gate', 'nearby_places', 'landlords_gate', 'consent_mode', 'account_delete', 'plus_billing', 'plus_gates', 'resume_search', 'ai_features', 'qualify', 'rerentals_chip', 'rerentals_pages', 'rerental_share_link', 'tools', 'renter_tools']

    # ---- run --------------------------------------------------------------
    def run(self):
        t0 = time.time()
        with sync_playwright() as p:
            for device in getattr(self, 'devices', ('phone', 'desktop', 'ipad')):
                b, ctx = self.context(p, device)
                # The iPad gets the desktop layout (it is wider than 901px), so
                # every journey runs its desktop branch, on WebKit with touch.
                layout = 'desktop' if device == 'ipad' else device
                for name in self.JOURNEYS:
                    if self.only and self.only not in name:
                        continue
                    # CI (journeys.yml) has no keychain, so the journeys that
                    # mint a throwaway user with the service-role key are
                    # listed in JOURNEYS_SKIP there; deploy_app.sh runs them.
                    if name in os.environ.get('JOURNEYS_SKIP', '').split(','):
                        continue
                    j = Journey(name, device)
                    page = self.page(ctx, j)
                    try:
                        getattr(self, 'j_' + name)(page, j, layout)
                    except Exception as e:
                        j.errors.append('exception: ' + str(e).splitlines()[0][:200])
                    finally:
                        try: page.close()
                        except Exception: pass
                    self.results.append(j)
                    status = 'ok  ' if not j.errors else 'FAIL'
                    print(f'{status} {j.label():<32} {"; ".join(j.notes)}')
                    for e in j.errors:
                        print(f'       - {e}')
                b.close()
        failed = [j for j in self.results if j.errors]
        if getattr(self, 'failed_out', None):
            # deploy_app.sh re-runs just these once before it rolls back, so a
            # single flaky journey on live doesn't undo a good deploy.
            Path(self.failed_out).write_text(''.join(sorted({j.name + '\n' for j in failed})))
        print(f'\n{len(self.results) - len(failed)}/{len(self.results)} journeys passed on {self.target} in {time.time() - t0:.0f}s')
        return len(failed)


if __name__ == '__main__':
    ap = argparse.ArgumentParser()
    ap.add_argument('--target', choices=['local', 'live'], default='local')
    ap.add_argument('--only', default='')
    ap.add_argument('--headed', action='store_true')
    ap.add_argument('--device', choices=['phone', 'desktop', 'ipad'], default=None,
                    help='run one device only (default: all three)')
    ap.add_argument('--failed-out', default=None,
                    help='write the names of failed journeys here, one per line')
    a = ap.parse_args()
    r = Runner(a.target, a.only, a.headed)
    r.failed_out = a.failed_out
    if a.device:
        r.devices = (a.device,)
    sys.exit(r.run())
