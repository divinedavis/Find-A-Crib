#!/usr/bin/env bash
# Sourced by every script that builds, tests, launches or archives the Find A
# Crib iOS app: picks Xcode 27.1 or newer. From April 2027 App Store Connect
# only accepts builds made with Xcode 27 (the iOS 27 SDK), and since December
# 2026 it says so on every upload; the Mac's default Xcode (xcode-select) is
# still 26.x and changing it needs the owner's password. Nothing here changes
# xcode-select: it only exports DEVELOPER_DIR for the calling script and the
# scripts it runs, so the tests, the perf numbers and the archive all come
# from the one Xcode.
#
#   FAC_XCODE=/Applications/Xcode-27.2.app ./scripts/ship.sh   # pick one by hand
#
# Exits the calling script with a clear message when no suitable Xcode is
# installed. Same pattern as Crease's and Velo Maps' scripts/xcode27.sh.

fac_xcode_version() {   # prints "27.1" for an Xcode.app, or nothing
  "$1/Contents/Developer/usr/bin/xcodebuild" -version 2>/dev/null | awk '/^Xcode /{print $2; exit}'
}

fac_xcode_ok() {        # Xcode 27.1 or newer
  local v; v=$(fac_xcode_version "$1")
  [ -n "$v" ] && awk -v v="$v" 'BEGIN { split(v, p, "."); exit !((p[1] > 27) || (p[1] == 27 && p[2] + 0 >= 1)) }'
}

if [ -z "${FAC_XCODE_READY:-}" ]; then
  _fac_xcode=""
  if [ -n "${FAC_XCODE:-}" ]; then
    fac_xcode_ok "$FAC_XCODE" || {
      echo "ERROR: FAC_XCODE=$FAC_XCODE is not Xcode 27.1 or newer (found: $(fac_xcode_version "$FAC_XCODE" || true))." >&2
      exit 1
    }
    _fac_xcode="$FAC_XCODE"
  fi
  # FAC_XCODE_SEARCH: where to look (the tests of this script point it elsewhere).
  for _x in ${FAC_XCODE_SEARCH:-/Applications/Xcode-27.1*.app /Applications/Xcode-27*.app /Applications/Xcode.app /Applications/Xcode-beta.app}; do
    [ -z "$_fac_xcode" ] || break
    [ -d "$_x" ] && fac_xcode_ok "$_x" && _fac_xcode="$_x"
  done
  if [ -z "$_fac_xcode" ]; then
    echo "ERROR: Xcode 27.1 (or newer) is not installed. Find A Crib builds with Xcode 27 because App Store" >&2
    echo "       Connect stops taking Xcode 26 builds in April 2027. Install Xcode 27.1 in /Applications," >&2
    echo "       or point FAC_XCODE at it: FAC_XCODE=/path/to/Xcode.app $0 ..." >&2
    exit 1
  fi
  export DEVELOPER_DIR="$_fac_xcode/Contents/Developer"
  export FAC_XCODE_READY=1
  echo "xcode: $(fac_xcode_version "$_fac_xcode") ($_fac_xcode)" >&2
  unset _x _fac_xcode
fi
