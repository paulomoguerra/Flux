import Foundation
import Testing
@testable import Flux

/// Flux collects nothing. What it can remember stays on the Mac and waits to be turned on.
@Suite struct PrivacyTests {
    @Test @MainActor func nothingAboutThePersonIsKeptUntilTheyAsk() {
        let suite = "flux-privacy-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let fresh = AppSettings(defaults: defaults)
        #expect(!fresh.rememberThings && !fresh.learnSkills && !fresh.trackActivity && !fresh.keepJournal && !fresh.keepDiagnostics)
        #expect(!fresh.shareContext && !fresh.fastDecisions && fresh.userName.isEmpty)
        fresh.trackActivity = true
        fresh.keepDiagnostics = true
        let next = AppSettings(defaults: defaults)
        #expect(next.trackActivity && next.keepDiagnostics && !next.keepJournal)
    }

    @Test @MainActor func toolsAreToldNotToReport() {
        let tools = Paths.childEnvironment
        let providers = OnDemandRunner.subscriptionEnvironment(tools)
        for environment in [tools, providers] {
            #expect(environment["DO_NOT_TRACK"] == "1" && environment["DISABLE_TELEMETRY"] == "1")
            #expect(environment["DISABLE_ERROR_REPORTING"] == "1" && environment["CUA_DRIVER_RS_TELEMETRY_ENABLED"] == "false")
        }
    }

    /// As `cua-driver telemetry status --json` answers. Only its own default is switched off, never a choice someone made.
    @Test(arguments: [(#"{"enabled": true, "source": "default"}"#, true), (#"{"enabled": true, "source": "persisted"}"#, false),
                      (#"{"enabled": false, "source": "persisted"}"#, false), ("unknown command", nil)] as [(String, Bool?)])
    func onlyTheDriversOwnDefaultIsSwitchedOff(_ status: String, _ expected: Bool?) {
        #expect(CuaConnection.reportsByDefault(status) == expected)
    }

    /// Played by a shell script, so the real driver's setting is never touched.
    @Test func aDriverThatReportsIsToldToStopAndOneThatHangsIsNotWaitedFor() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func driver(_ name: String, _ status: String) throws -> String {
            let file = folder.appendingPathComponent(name)
            try "#!/bin/sh\nif [ \"$2\" = disable ]; then touch \"$0.off\"; exit 0; fi\n\(status)\n".write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
            return file.path
        }
        func wasToldToStop(_ path: String) -> Bool { FileManager.default.fileExists(atPath: path + ".off") }
        let usual = try driver("usual", #"echo '{"enabled": true, "source": "default"}'"#)
        #expect(await CuaConnection.stopReports(usual) && wasToldToStop(usual))
        let chosen = try driver("chosen", #"echo '{"enabled": true, "source": "persisted"}'"#)
        #expect(await CuaConnection.stopReports(chosen) && !wasToldToStop(chosen))
        let old = try driver("old", "exit 2")
        #expect(await !CuaConnection.stopReports(old) && !wasToldToStop(old))
        let stuck = try driver("stuck", "sleep 6 &\necho '{}'")
        let start = ContinuousClock.now
        #expect(await !CuaConnection.stopReports(stuck, limit: .milliseconds(400)))
        #expect(ContinuousClock.now - start < .seconds(3))
    }

    @Test @MainActor func nothingIsRememberedOnceTheSwitchIsOff() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let suite = "flux-privacy-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: folder) }
        let settings = AppSettings(defaults: defaults)
        settings.vaultPath = folder.path
        settings.rememberThings = true
        let mind = Mind(settings: settings, taskFile: folder.appendingPathComponent("tasks.json"))
        await mind.considerRemembering("Eu moro em Curitiba com dois gatos") { _, _ in
            settings.rememberThings = false
            return "O usuário mora em Curitiba com dois gatos."
        }
        #expect(mind.facts.isEmpty)
    }

    @Test func erasingTheLogLeavesOtherFilesAlone() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Diagnostics.write(.init(time: "2026-12-16T12:00:00Z", session: "s", turn: 1, build: 1, event: .turn, status: .ok,
                                    operation: "none", code: "none", ms: nil, count: nil), to: folder)
        let other = folder.appendingPathComponent("notes.txt")
        try Data().write(to: other)
        Diagnostics.erase(in: folder)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["notes.txt"])
    }
}
