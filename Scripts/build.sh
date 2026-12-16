#!/bin/zsh
# Builds Flux.app. Usage: Scripts/build.sh [Debug|Release] [--install]
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-Release}"
zsh Scripts/generate.sh
LOG="DerivedData/last-build.log"
mkdir -p DerivedData
xcodebuild -project Flux.xcodeproj -scheme Flux -configuration "$CONFIG" \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData build > "$LOG" 2>&1 || true
grep -E "error:|BUILD (SUCCEEDED|FAILED)" "$LOG" | sort -u || true
grep -q "BUILD SUCCEEDED" "$LOG" || { echo "Build failed; see $LOG"; exit 1; }
APP="DerivedData/Build/Products/$CONFIG/Flux.app"
echo "Built $APP"
if [[ "${2:-}" == "--install" ]]; then
  if [[ "$CONFIG" == Release ]]; then
    exec zsh Scripts/install-release.sh
  fi
  echo "Run the debug build directly from $APP. Use Release --install to update /Applications."
  exit 2
fi
