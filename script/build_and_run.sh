#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/DerivedData/Build/Products/Debug/Flux.app"
zsh Scripts/build.sh Debug
swift - "$app" <<'SWIFT'
import AppKit
let url = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let running = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.paulomoguerra.flux")
    .filter { $0.bundleURL?.standardizedFileURL == url }
for process in running { guard process.terminate() else {exit(1)} }
for _ in 0..<30 {
    if running.allSatisfy({ $0.isTerminated }) {exit(0)}
    RunLoop.current.run(until: Date().addingTimeInterval(0.15))
}
exit(1)
SWIFT
open -n "$app"
if [[ "${1:-}" == "--verify" ]]; then
    sleep 2
    ps -axo comm= | grep -Fx "$app/Contents/MacOS/Flux"
fi
