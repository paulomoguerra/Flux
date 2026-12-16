#!/bin/zsh
# Read-only check for direct distribution. Never sends the app to Apple.
set -eu
cd "$(dirname "$0")/.."
app="$PWD/DerivedData/Build/Products/Release/Flux.app"
if (( $# )); then app="$1"; fi
[[ -d "$app" ]] || { echo "Missing application bundle"; exit 2; }
failed=0
check() {
  local name="$1"
  shift
  if "$@" >/dev/null 2>&1; then
    echo "PASS $name"
  else
    echo "FAIL $name"
    failed=1
  fi
}
check "Bundle metadata" /usr/bin/plutil -lint "$app/Contents/Info.plist"
check "Application and nested signatures" /usr/bin/codesign --verify --deep --strict "$app"
details=$(/usr/bin/codesign -dvvv "$app" 2>&1 || true)
check "Developer ID Application" /usr/bin/grep -q '^Authority=Developer ID Application:' <<<"$details"
check "Hardened runtime" /usr/bin/grep -q 'flags=.*runtime' <<<"$details"
check "Secure timestamp" /usr/bin/grep -q '^Timestamp=' <<<"$details"
check "Stapled notarization ticket" /usr/bin/xcrun stapler validate "$app"
check "Gatekeeper" /usr/sbin/spctl --assess --type execute "$app"
exit "$failed"
