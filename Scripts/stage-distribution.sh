#!/bin/zsh
# Sign a separate copy for direct distribution. No upload, account changes, or app replacement.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/DerivedData/Build/Products/Release/Flux.app"
[[ -x "$app/Contents/MacOS/Flux" ]] || { echo "Build Release first."; exit 2; }
/usr/bin/codesign --verify --strict --deep "$app"
if [[ -n "$(find "$app/Contents" -mindepth 2 \( -name '*.framework' -o -name '*.dylib' -o -name '*.xpc' -o -name '*.app' \) -print -quit)" ]]; then
    echo "Nested code changed. Review signing order before distribution."
    exit 2
fi
if [[ "$#" != 1 ]]; then echo "Specify --rehearse or a Developer ID Application signing identity."; exit 2; fi
if [[ "$1" == "--rehearse" ]]; then
    identity=-
    stamp=--timestamp=none
    kind=rehearsal
else
    identity="$1"
    if ! /usr/bin/security find-identity -p codesigning -v | /usr/bin/awk -v sha="$identity" '$2==sha && /"Developer ID Application:/ {found=1} END {exit !found}'; then
        echo "Pass the SHA-1 identifier of a valid Developer ID Application signing identity."
        exit 2
    fi
    stamp=--timestamp
    kind=candidate
fi
dir=$(mktemp -d "$PWD/DerivedData/Flux-$kind.XXXXXX")
ditto "$app" "$dir/Flux.app"
/usr/bin/codesign --force --options runtime "$stamp" --entitlements Scripts/Distribution.entitlements --sign "$identity" "$dir/Flux.app"
/usr/bin/codesign --verify --deep --strict "$dir/Flux.app"
/usr/bin/codesign -dvvv "$dir/Flux.app" 2>&1 | /usr/bin/grep 'flags=.*runtime' >/dev/null
if [[ "$kind" == candidate ]]; then
    /usr/bin/ditto -c -k --keepParent "$dir/Flux.app" "$dir/Flux-to-notarize.zip"
fi
echo "$dir/Flux.app"
