# Sourced by every script that builds, tests or archives Find A Crib: picks
# Xcode 27.1 or newer and exports DEVELOPER_DIR for everything after it.
#
# The app compiles against the iOS 27 SDK (App Intents for Siri and Spotlight,
# MetricKit state reporting, the model search over Spotlight, AppIntentsTesting
# in FindACribIntentUITests), and this Mac's default Xcode (xcode-select) is
# still 26.x. Nothing here changes xcode-select. Same idea as Velo Maps'
# scripts/xcode27.sh.
#
#   FAC_XCODE=/Applications/Xcode-27.2.app ./scripts/ship.sh   # pick one by hand
#
# Exits the calling script with a clear message when no suitable Xcode exists.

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
  # FAC_XCODE_SEARCH: where to look (a test of this script can point it elsewhere).
  for _x in ${FAC_XCODE_SEARCH:-/Applications/Xcode-27.1*.app /Applications/Xcode-27*.app /Applications/Xcode.app /Applications/Xcode-beta.app}; do
    [ -z "$_fac_xcode" ] || break
    [ -d "$_x" ] && fac_xcode_ok "$_x" && _fac_xcode="$_x"
  done
  if [ -z "$_fac_xcode" ]; then
    echo "ERROR: Xcode 27.1 (or newer) is not installed. Find A Crib uses the iOS 27 SDK and will not build" >&2
    echo "       with Xcode $(xcodebuild -version 2>/dev/null | awk '/^Xcode /{print $2; exit}'). Install Xcode 27.1 in /Applications," >&2
    echo "       or point FAC_XCODE at it: FAC_XCODE=/path/to/Xcode.app $0 ..." >&2
    exit 1
  fi
  export DEVELOPER_DIR="$_fac_xcode/Contents/Developer"
  export FAC_XCODE_READY=1
  echo "xcode: $(fac_xcode_version "$_fac_xcode") ($_fac_xcode)" >&2
  unset _x _fac_xcode
fi
