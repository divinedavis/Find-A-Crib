#!/usr/bin/env bash
# Publish a new NYC building set: the once-a-year swap after DHCR posts a new
# rent-stabilized building list (docs/data-pipeline.md, "Taking a new DHCR
# building list"). Everything else about these files is the server's own work:
# refresh_hpd_counts.py rewrites the counts in place every night and
# split_hpd.py derives the two files the app loads. So this script is only for
# the day the SET changes, which no job on the server can do (the geo
# intermediates and the saved agent phones live on a workstation).
#
#   scripts/deploy_dhcr_list.sh --dry-run    # check and compare, change nothing
#   scripts/deploy_dhcr_list.sh              # publish
#
# What it does, in order:
#   1. refuses a file that is broken, has a spoiled house number, or has lost
#      more than 10% of its rows against the copy the site serves;
#   2. keeps the served copy in /var/backups/findacrib/ on the server;
#   3. puts the new buildings.min.json and its .gz in place with a rename each
#      (never a half-written file), owned as before;
#   4. runs split_hpd.py there, so buildings.slim.json / buildings.hpd.json
#      match, and restarts the API, which holds the old file in memory;
#   5. hands the page builder and the API the owner contacts and council
#      districts built from the new set (they have no other way in).
# The building pages follow at the next nightly SEO build, which also removes
# the pages of buildings that left the list (build_seo.py, RETIRE_MAX).
set -euo pipefail
cd "$(dirname "$0")/.."
HOST=${FAC_HOST:-root@142.93.183.172}
DOC=/var/www/rent-map
BUILD=/root/dhcr-build
API=/root/findacrib-api
DRY=0; [ "${1:-}" = "--dry-run" ] && DRY=1
PY=${PY:-python3}
NEW=data/buildings.min.json
STAMP=$(date -u +%Y%m%dT%H%M%SZ)

[ -f "$NEW" ] || { echo "!! no $NEW: run the pipeline first"; exit 1; }
for f in hpd_contacts.json data/council_districts.json; do
  [ -f "$f" ] || { echo "!! no $f: run build_hpd_contacts.py and build_council.py first"; exit 1; }
  # Built before the set was? Then it describes last year's buildings.
  [ "$f" -nt buildings_geo_nta.json ] || { echo "!! $f is older than buildings_geo_nta.json: rebuild it from the new set"; exit 1; }
done

echo "== checking $NEW"
gzip -9 -kf "$NEW"
"$PY" scripts/check_data_file.py "$NEW" "$DOC/buildings.min.json"
"$PY" - "$NEW" <<'PY'
import json, re, sys
blds = json.load(open(sys.argv[1]))
odd = [b["a"] for b in blds if re.match(r"^\d+[./]\d", b.get("a") or "")]
if odd:
    sys.exit(f"!! {len(odd)} house numbers read as dates or decimals, e.g. {odd[:5]}")
bad = [b["bbl"] for b in blds if not (b.get("lat") and b.get("lng") and re.fullmatch(r"[1-5]\d{9}", b["bbl"]))]
if bad:
    sys.exit(f"!! {len(bad)} records without a place or with a bad lot number, e.g. {bad[:5]}")
if len({b["bbl"] for b in blds}) != len(blds):
    sys.exit("!! the same lot appears twice")
nowhere = [b["bbl"] for b in blds if not b.get("nb")]
if nowhere:
    sys.exit(f"!! {len(nowhere)} buildings have no neighborhood (the page builder needs one), e.g. {nowhere[:5]}")
with_h = sum(1 for b in blds if b.get("h"))
if with_h < 0.9 * len(blds):
    sys.exit(f"!! only {with_h:,} of {len(blds):,} buildings carry HPD data: slim.py ran before fetch_hpd.py finished")
print(f"   {len(blds):,} buildings, {with_h:,} with HPD data, "
      f"{sum(1 for b in blds if (b.get('h') or {}).get('ph')):,} with an agent phone on file")
PY

echo "== against the copy the site serves"
ssh "$HOST" "cat $DOC/buildings.min.json" | "$PY" -c '
import json, sys
old = {b["bbl"] for b in json.load(sys.stdin)}
new = {b["bbl"] for b in json.load(open(sys.argv[1]))}
print(f"   serving {len(old):,}; new file {len(new):,}; joining {len(new - old):,}; leaving {len(old - new):,}")
' "$NEW"

if [ "$DRY" = 1 ]; then echo "--dry-run: nothing changed"; exit 0; fi

echo "== publishing"
scp -q "$NEW" "$HOST:$DOC/.bmj-new-$STAMP"
scp -q "$NEW.gz" "$HOST:$DOC/.bmjgz-new-$STAMP"
scp -q hpd_contacts.json "$HOST:/tmp/hpd_contacts-$STAMP.json"
scp -q data/council_districts.json "$HOST:/tmp/council_districts-$STAMP.json"
ssh "$HOST" "set -euo pipefail
  mkdir -p /var/backups/findacrib
  cp -p $DOC/buildings.min.json /var/backups/findacrib/buildings.min.$STAMP.json
  own=\$(stat -c %U:%G $DOC/buildings.min.json)
  chown \$own $DOC/.bmj-new-$STAMP $DOC/.bmjgz-new-$STAMP
  chmod 644 $DOC/.bmj-new-$STAMP $DOC/.bmjgz-new-$STAMP
  mv -f $DOC/.bmj-new-$STAMP $DOC/buildings.min.json
  mv -f $DOC/.bmjgz-new-$STAMP $DOC/buildings.min.json.gz
  sudo -u scraper python3 /root/Find-A-Crib/pipeline/split_hpd.py --docroot $DOC
  install -o scraper -g scraper -m 644 /tmp/hpd_contacts-$STAMP.json $BUILD/hpd_contacts.json
  install -o scraper -g scraper -m 644 /tmp/council_districts-$STAMP.json $BUILD/council_districts.json
  install -o root -g root -m 644 /tmp/hpd_contacts-$STAMP.json $API/hpd_contacts.json
  rm -f /tmp/hpd_contacts-$STAMP.json /tmp/council_districts-$STAMP.json
  systemctl restart findacrib-api
  echo \"   kept the old file at /var/backups/findacrib/buildings.min.$STAMP.json\""

echo "== what the site serves now"
for f in buildings.min.json buildings.slim.json buildings.hpd.json; do
  printf '%-24s %s  %s bytes gz\n' "/$f" \
    "$(curl -s -o /dev/null -w '%{http_code}' "https://findacrib.com/$f")" \
    "$(curl -s -o /dev/null -w '%{size_download}' -H 'Accept-Encoding: gzip' "https://findacrib.com/$f")"
done
curl -s -H 'Accept-Encoding: gzip' https://findacrib.com/buildings.slim.json | gunzip | "$PY" -c '
import json, sys
print(f"   buildings.slim.json: {len(json.load(sys.stdin)):,} buildings")'
