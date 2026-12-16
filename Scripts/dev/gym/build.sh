#!/bin/zsh
# Builds the practice app into DerivedData/FluxGym.app.
set -e
cd "$(dirname "$0")/../../.."
APP=DerivedData/FluxGym.app/Contents
mkdir -p $APP/MacOS
swiftc -O -suppress-warnings Scripts/dev/gym/main.swift -o $APP/MacOS/FluxGym
cat > $APP/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>io.github.paulomoguerra.fluxgym</string><key>CFBundleName</key><string>Flux Gym</string><key>CFBundleExecutable</key><string>FluxGym</string><key>CFBundlePackageType</key><string>APPL</string><key>LSMinimumSystemVersion</key><string>26.0</string></dict></plist>
P
codesign -fs - DerivedData/FluxGym.app 2>/dev/null
