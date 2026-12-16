#!/bin/zsh
# Install the signed local build. Only replace the exact Flux bundle from this project.
set -euo pipefail
cd "$(dirname "$0")/.."
candidate="$PWD/DerivedData/Build/Products/Release/Flux.app"
installed="/Applications/Flux.app"
registrar=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
[[ -w /Applications && ! -L "$installed" ]] || { echo "Cannot write the Applications folder safely."; exit 1; }
codesign --verify --deep --strict "$candidate"
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$candidate/Contents/Info.plist")" == io.github.paulomoguerra.flux ]]
if [[ -e "$installed" ]]; then
    [[ "$(codesign -dv --verbose=2 "$candidate" 2>&1 | grep -E '^Identifier=|^TeamIdentifier=')" == "$(codesign -dv --verbose=2 "$installed" 2>&1 | grep -E '^Identifier=|^TeamIdentifier=')" ]] || { echo "Existing application identity differs."; exit 1; }
fi
stage=$(mktemp -d "$PWD/DerivedData/rollout.XXXXXX")
ditto "$candidate" "$stage/Flux.app"
codesign --verify --deep --strict "$stage/Flux.app"
swift - "$installed" "$candidate" "$PWD/DerivedData/Build/Products/Debug/Flux.app" <<'SWIFT'
import AppKit
let urls = Set(CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0).standardizedFileURL.path })
let current = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.paulomoguerra.flux")
    .filter { app in app.bundleURL.map { urls.contains($0.standardizedFileURL.path) } ?? false }
for app in current {
    guard app.terminate() else { exit(1) }
}
for _ in 0..<40 {
    if current.allSatisfy({ $0.isTerminated }) { exit(0) }
    RunLoop.current.run(until: Date().addingTimeInterval(0.2))
}
exit(1)
SWIFT
if [[ -e "$installed" ]]; then
    mv "$installed" "$stage/previous.bundle"
    echo "Backup: $stage/previous.bundle"
fi
if ! mv "$stage/Flux.app" "$installed" || ! codesign --verify --deep --strict "$installed" || ! cmp "$installed/Contents/MacOS/Flux" "$candidate/Contents/MacOS/Flux"; then
    if [[ -e "$installed" ]]; then mv "$installed" "$stage/failed.bundle"; fi
    if [[ -e "$stage/previous.bundle" ]]; then mv "$stage/previous.bundle" "$installed"; fi
    exit 1
fi
# Debug and rehearsal copies share the bundle ID. Leave them on disk, outside normal app lookup.
if [[ -x "$registrar" ]]; then
    for copy in "$PWD"/DerivedData/Build/Products/{Debug,Release}/Flux.app(N) "$PWD"/DerivedData/Flux-rehearsal.*/Flux.app(N); do
        "$registrar" -u "$copy" >/dev/null 2>&1 || true
    done
    "$registrar" -f "$installed" >/dev/null 2>&1 || true
fi
/usr/bin/open -g "$installed"
echo "Installed $installed"
