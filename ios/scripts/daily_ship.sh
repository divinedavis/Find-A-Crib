#!/usr/bin/env bash
# One Find A Crib TestFlight build a day (owner, 2026-10-21: "bundle the
# builds and ship once a day for this app and fac"). launchd
# com.findacrib.daily-ship runs this at 03:05 (scripts/install_daily_ship.sh),
# from its own worktree, ~/projects/dhcr-map-daily, kept on origin/main and
# used by nothing else, so no session's uncommitted work is ever shipped.
# Sessions merge finished iOS work to main during the day and don't ship it.
#
#   1. nothing to do unless main has iOS app changes since the last
#      "iOS: build N" commit;
#   2. a start after 09:00 (the Mac slept through 03:05) waits for tonight;
#   3. waits for any other build or ship on this Mac (one at a time), until 09:00;
#   4. runs scripts/ship.sh (iPhone + iPad suites, perf gate, upload), which
#      commits and pushes the bump to main itself.
# Failures notify and land in ios/build.nosync/daily-ship.log.
#
#   scripts/daily_ship.sh [--dry-run]     (DAILY_SHIP_NOW=1: run after 09:00 too)
set -euo pipefail
# A build runs 40+ minutes; on battery this Mac idle-sleeps after 1 minute
# (pmset sleep 1), so hold the Mac awake for the whole run. Closing the lid
# still sleeps it.
# On battery the scheduled 2:58 AM wake is only a "dark wake": Marracat's job
# dozed and dark-woke 26 times on 2026-11-03 and a 10-minute test pass ended
# at 08:38 (pmset -g log). Declaring user activity turns a dark wake into a
# full one (lid open); the assertion below then holds it.
if [[ -z "${DAILY_SHIP_AWAKE:-}" ]]; then
    /usr/bin/caffeinate -u -t 30 &
    exec env DAILY_SHIP_AWAKE=1 /usr/bin/caffeinate -i "$0" "$@"
fi
cd "$(dirname "$0")/.."
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
APP_PATHS=(FindACrib FindACribTests FindACribUITests FindACribIntentUITests FindACribWidgets Shared project.yml ExportOptions.plist)
DRY=0; [[ "${1:-}" == "--dry-run" ]] && DRY=1
mkdir -p build.nosync

say() { echo "$(date '+%F %T') $1"; }
notify() {
    say "$1"
    osascript -e "display notification \"$1 (ios/build.nosync/daily-ship.log)\" with title \"Find A Crib daily build\"" 2>/dev/null || true
}
# Any other project's or session's build. Bracketed patterns so this script
# never matches itself.
# No grep -q: under pipefail it exits on the first match, ps dies of SIGPIPE
# and busy reads "not busy" (both nightly builds ran at once, 2026-10-23).
# Marracat's 03:00 job counts as busy for its whole run, not only while it
# compiles: its catalog steps come first, and at 03:05 no xcodebuild had
# started yet, so this build would have begun alongside it (owner,
# 2026-10-24: "once marracat is done, put this in test flight").
busy() {
    # By executable, not command-line text: a session's shell that merely
    # mentions "xcodebuild build" while waiting read as busy (2026-10-24).
    ps -axo comm=,args= | awk '$1 ~ /(^|\/)xcodebuild$/ || ($1 ~ /(^|\/)altool$/ && / --upload/) ||
        ($1 ~ /(^|\/)(ba)?sh$/ && (/ [^ ]*scripts\/ship\.sh( |$)/ || /Marracat\/scripts\/daily_ship\.sh/)) {f=1} END {exit !f}'
}
past_cutoff() { (( 10#$(date +%H) >= 9 )); }
# The shared build lock (scripts/build_lock.sh) as well as busy(): the lock
# is exact for scripts that take it; busy() still covers ones that don't yet.
source scripts/build_lock.sh

say "=== daily build"
if [[ "$(pmset -g batt 2>/dev/null)" == *"'Battery Power'"* ]]; then
    notify "the Mac is on battery: tonight's build may stall or sleep. Leave it plugged in with the lid open"
fi
if past_cutoff && [[ "${DAILY_SHIP_NOW:-0}" != "1" ]]; then
    notify "the Mac was asleep at 03:05; today's changes ship tonight"; exit 0
fi
git fetch -q origin
# A ship whose bump didn't push leaves a commit here: send it before moving on,
# or the next build would reuse its number.
if [[ -n "$(git log --oneline origin/main..HEAD)" ]]; then
    git rebase -q origin/main && git push -q origin HEAD:main || { notify "an earlier build's bump won't push; skipped"; exit 1; }
fi
git reset -q --hard && git checkout -q --detach origin/main

last=$(git log -1 --format=%H --grep='^iOS: build [0-9]' origin/main)
changes=$(git log --format='- %s' --no-merges "$last"..HEAD -- "${APP_PATHS[@]}" | grep -vE '^- iOS: build [0-9]' || true)
if [[ -z "$changes" ]]; then say "no iOS app changes since $(git log -1 --format=%h "$last"); nothing to ship"; exit 0; fi
say "iOS app changes since the last build:"; echo "$changes"
(( DRY )) && { say "dry run: would ship"; exit 0; }

until ! busy && build_lock_try "Find A Crib daily_ship.sh"; do
    past_cutoff && [[ "${DAILY_SHIP_NOW:-0}" != "1" ]] && { notify "no build today: another build kept the Mac busy ($(build_lock_holder))"; exit 1; }
    sleep 300
done
# Look again after waiting: a manual run may have shipped these changes
# while this one waited (2026-10-24: 03:05's run waited out a manual one
# that shipped 155, then shipped the same app again as 156).
git fetch -q origin && git reset -q --hard && git checkout -q --detach origin/main
last=$(git log -1 --format=%H --grep='^iOS: build [0-9]' origin/main)
if [[ -z "$(git log --format=%h --no-merges "$last"..HEAD -- "${APP_PATHS[@]}" | head -1)" ]]; then
    say "already shipped while waiting (build $(grep -m1 'CURRENT_PROJECT_VERSION:' project.yml | sed -E 's/.*"([0-9]+)".*/\1/')); nothing to ship"; exit 0
fi

# What broke, in the notification itself (2026-10-24): the first failing
# tests from this run's logs, else the last error line.
why() {
    local t
    t=$(find build.nosync -maxdepth 1 -name 'test-*.log' -newer build.nosync/ship-run.log.start 2>/dev/null \
          | xargs grep -hoE "\-\[[A-Za-z]+\.[A-Za-z]+ test[A-Za-z0-9_]+\]' failed" 2>/dev/null \
          | sed -E "s/.*\.([A-Za-z]+) (test[A-Za-z0-9_]+).*/\1.\2/" | sort -u | head -2 | paste -sd ',' - || true)
    [[ -n "$t" ]] && { echo "failed: $t"; return; }
    grep -E "error:" build.nosync/ship-run.log | tail -1 | cut -c1-120 | tr -d '"\\'
}
run_ship() {
    touch build.nosync/ship-run.log.start
    local rc=0
    ./scripts/ship.sh 2>&1 | tee build.nosync/ship-run.log || rc=$?
    # ship_log.sh's watcher prints the SHIP SUMMARY line a moment after
    # ship.sh exits; give it that moment before this job can end.
    sleep 2
    return "$rc"
}
if ! run_ship; then
    # One automatic retry before the 09:00 cutoff (2026-10-24) when nothing was
    # bumped or uploaded yet (project.yml untouched) and the run had reached the
    # tests (so not a compile error or a lint, which a retry can't fix): a late flake under load
    # shouldn't wait for a person, as on 23 and 24 Oct. A second failure stops.
    if ! past_cutoff && git diff --quiet -- project.yml \
         && grep -qE "quick pass on iPhone|running every test|unit tests only" build.nosync/ship-run.log; then
        notify "retrying once: $(why)"
        git reset -q --hard && git checkout -q --detach origin/main
        run_ship || { notify "ship failed twice: $(why)"; exit 1; }
    else
        notify "ship failed: $(why)"; exit 1
    fi
fi
notify "build $(grep -m1 'CURRENT_PROJECT_VERSION:' project.yml | sed -E 's/.*"([0-9]+)".*/\1/') is on its way to TestFlight"
