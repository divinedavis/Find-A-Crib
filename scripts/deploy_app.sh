#!/usr/bin/env bash
# Deploy the app shell (web/index.html + the city pages it generates + web/static/)
# to the findacrib.com docroot. Source files live in web/ since 2026-11-13;
# SHIPPED below is docroot-relative, so every URL is unchanged. It refuses to
# deploy unless the user journeys pass.
#
#   scripts/deploy_app.sh            # test local -> deploy -> test live
#   scripts/deploy_app.sh --skip-tests   # only when you know why
#
# The journeys (tests/journeys.py) drive the real page as an iPhone and as a
# desktop browser through every visitor path. They run twice: against the
# local index.html before anything is copied, and against the live site after.
# The unit tests (tests/run_unit.py) run first. Before the copy, the files
# about to be replaced are snapshotted on the box under $BACKUPS; if the live
# pass fails, the failed journeys get one re-run (live has real network
# flake), and anything still failing rolls the docroot back to that snapshot
# and exits 1. scripts/rollback_app.sh restores any snapshot by hand. See
# tests/DEVICE.md for the real-iPhone lane, which this script cannot run.
#
# What this script does NOT deploy, and where those pages go instead:
# /developers/, /embed/ and /marketing-agents/ are hand-authored HTML that was
# never on the scp list below and had no deploy path anywhere until
# 2026-09-13. They now ride the nightly SEO rsync — build_seo.py's
# stage_static_pages() copies them into $BUILD/seo and scripts/refresh_seo.sh
# rsyncs that into the docroot. Do not add them here as well; one deploy path
# per file, and the nightly one is the one that runs without a human.
set -euo pipefail
cd "$(dirname "$0")/.."
HOST=root@142.93.183.172
DOC=/var/www/rent-map
PY=${PY:-$HOME/.venvs/dhcr-map/bin/python}
SKIP=${1:-}
BACKUPS=/var/backups/findacrib-app
# Everything the copy below replaces, relative to $DOC. Keep in step with it.
# Re-run a step when it failed on the network rather than on the page: up to
# two more tries, 15 s apart, only if its output shows a dropped connection.
# "Connection reset by peer" stopped web_chat_e2e and a live journey several
# times in October 2026, each a full redeploy to get past; a real failure
# still fails at once. Prints the step's output either way.
NET_ERR='Connection reset|reset by peer|ECONNRESET|RemoteDisconnected|Network is unreachable|net::ERR_|URLError|timed out|Temporary failure in name resolution'
net_retry() {
  local out; out=$(mktemp)
  for try in 1 2 3; do
    if "$@" >"$out" 2>&1; then cat "$out"; rm -f "$out"; return 0; fi
    cat "$out"
    grep -qE "$NET_ERR" "$out" && [ "$try" -lt 3 ] || { rm -f "$out"; return 1; }
    echo "== network drop, retrying ($((try + 1))/3): $*"; sleep 15
  done
}
SHIPPED=".well-known/apple-app-site-association index.html housing_law_firms.json casa/index.html la/index.html sf/index.html dc/index.html westchester/index.html static/supercluster/supercluster.min.js static/mapillary-preview.js static/apple-street-preview.js static/apple-street-frame.html static/chat/noble-chacha.js static/chat/noble-mlkem.js static/chat/chat-crypto.js static/chat/chat-ui.js static/chat/chat.css sw.js manifest.json icon-maskable-512.png static/platform/vitals.js static/platform/monitor.js privacy/index.html"

if [ "$SKIP" != "--skip-tests" ]; then
  echo "== unit tests"
  "$PY" tests/run_unit.py 2>/dev/null
fi

echo "== regenerating city pages from index.html"
"$PY" pipeline/build_city_pages.py | tail -1

if [ "$SKIP" != "--skip-tests" ]; then
  "$PY" tests/apple_street_preview.py
  "$PY" tests/street_view.py
  # Building chat: browser <-> iPhone crypto, then two real accounts chatting.
  python3 tests/chat_crypto_interop.py
  net_retry "$PY" tests/web_chat_e2e.py --engine webkit
  echo "== journeys against the local build"
  # One re-run for a journey that fails, as the live pass already does: four
  # deploys on 2026-10-03 stopped on a different one-off flake each time
  # (WebKit NotReadableError, a profile modal 1.5 s late, a QR read in dark
  # mode, the Mac's network dropping), every one passing 3/3 when re-run.
  # A journey that fails twice still stops the deploy.
  LFAILED=$(mktemp)
  if ! "$PY" tests/journeys.py --target local --failed-out "$LFAILED"; then
    # A run that died (killed, crashed) writes no list: an empty re-run list
    # would wave the deploy through without a single journey passing
    # (2026-11-07). No list = stop.
    [ -s "$LFAILED" ] || { echo "!! local journeys exited without a failed list (killed or crashed) — not deploying"; exit 1; }
    echo "== re-running the failed local journeys once: $(tr '\n' ' ' <"$LFAILED")"
    while read -r name; do
      net_retry "$PY" tests/journeys.py --target local --only "$name" || { echo "!! $name failed twice on the local build"; exit 1; }
    done <"$LFAILED"
  fi
fi

echo "== snapshotting what is live now"
SNAP=$(date -u +%Y%m%dT%H%M%SZ)
ssh "$HOST" "set -e; mkdir -p $BACKUPS/$SNAP; cd $DOC
  for f in $SHIPPED; do [ -f \$f ] && install -D -m 644 \$f $BACKUPS/$SNAP/\$f; done
  ls -1d $BACKUPS/*/ | head -n -15 | xargs -r rm -rf"
echo "   $BACKUPS/$SNAP (scripts/rollback_app.sh $SNAP)"

echo "== deploying"
ssh "$HOST" "mkdir -p $DOC/static/supercluster"
scp -q web/static/supercluster/supercluster.min.js "$HOST:$DOC/static/supercluster/supercluster.min.js"
scp -q web/static/mapillary-preview.js web/static/apple-street-preview.js web/static/apple-street-frame.html "$HOST:$DOC/static/"
scp -q web/index.html "$HOST:$DOC/index.html"
# The borough housing-law-firm list the building sheet reads (2026-10-14);
# the app bundles the same file (tests/test_nearby_legal.py keeps them equal).
scp -q data/housing_law_firms.json "$HOST:$DOC/housing_law_firms.json"
# Your Crib (2026-10-15): 311 calls and crime near your building; Plus alerts.
ssh "$HOST" "install -d -m 755 $DOC/casa"
scp -q web/casa/index.html "$HOST:$DOC/casa/index.html"
# Building chat on the web (2026-10-19): Your Crib's chat panel + its crypto.
ssh "$HOST" "install -d -m 755 $DOC/static/chat"
scp -q web/static/chat/noble-chacha.js web/static/chat/noble-mlkem.js web/static/chat/chat-crypto.js web/static/chat/chat-ui.js web/static/chat/chat.css "$HOST:$DOC/static/chat/"
for c in la sf dc westchester; do scp -q "web/$c/index.html" "$HOST:$DOC/$c/index.html"; done
# Installable and offline (2026-11-10): the service worker, the web manifest
# and its maskable icon, and the real-visit speed reporter.
ssh "$HOST" "install -d -m 755 $DOC/static/platform"
scp -q web/sw.js web/manifest.json web/icon-maskable-512.png "$HOST:$DOC/"
scp -q web/static/platform/vitals.js "$HOST:$DOC/static/platform/vitals.js"
# Taps and request timings for the owner's Monitor page (2026-11-15).
scp -q web/static/platform/monitor.js "$HOST:$DOC/static/platform/monitor.js"
# The privacy page had no deploy path (copied by hand); it says what the
# features above keep, so it ships with them. legal_pages checks it live.
scp -q web/privacy/index.html "$HOST:$DOC/privacy/index.html"
# Universal links (2026-12-01): the iPhone app claims findacrib.com/?rr=
# share links. Apple fetches this file (served as JSON, see deploy/nginx).
ssh "$HOST" "install -d -m 755 $DOC/.well-known"
scp -q web/.well-known/apple-app-site-association "$HOST:$DOC/.well-known/apple-app-site-association"
for u in / /.well-known/apple-app-site-association /housing_law_firms.json /la/ /sf/ /dc/ /westchester/ /static/supercluster/supercluster.min.js /static/chat/chat-ui.js /sw.js /manifest.json /icon-maskable-512.png /static/platform/vitals.js /static/platform/monitor.js; do
  printf '%-45s %s\n' "$u" "$(curl -s -o /dev/null -w '%{http_code}' "https://findacrib.com$u")"
done
scripts/check_docroot_leaks.sh

if [ "$SKIP" != "--skip-tests" ]; then
  echo "== journeys against the live site"
  FAILED=$(mktemp)
  if ! "$PY" tests/journeys.py --target live --failed-out "$FAILED"; then
    echo "== re-running the failed journeys once: $(tr '\n' ' ' <"$FAILED")"
    STILL=0
    [ -s "$FAILED" ] || { echo "!! live journeys exited without a failed list (killed or crashed)"; STILL=1; }
    while read -r name; do
      net_retry "$PY" tests/journeys.py --target live --only "$name" || STILL=1
    done <"$FAILED"
    if [ "$STILL" = 1 ]; then
      echo "!! live journeys still failing — rolling back to $SNAP"
      scripts/rollback_app.sh "$SNAP"
      exit 1
    fi
  fi
  rm -f "$FAILED"
  echo "== building chat against the live site"
  net_retry "$PY" tests/web_chat_e2e.py --engine webkit --target live || { echo "!! live chat failed — rolling back to $SNAP"; scripts/rollback_app.sh "$SNAP"; exit 1; }
fi
