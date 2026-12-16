import AppKit

if CommandLine.arguments.contains("--import-decisions-key") {
    do {
        try DecisionsKey.save(FileHandle.standardInput.readDataToEndOfFile())
        guard DecisionsKey.installed else { exit(2) }
        print("Decisions credential saved in Keychain.")
        exit(0)
    } catch {
        fputs("Unable to save the Decisions credential.\n", stderr)
        exit(1)
    }
}
if CommandLine.arguments.contains("--mcp-bridge") {
    MCPBridge.run()
}
#if DEBUG
if CommandLine.arguments.contains("--headless") {
    Headless.run()
}
#endif
FluxApp.main()
