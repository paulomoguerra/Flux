import Foundation
import Testing
@testable import Flux

#if DEBUG

/// The XCTest host keeps to its own profile. Its preferences, its support files and its vault are never the real ones.
@MainActor
@Suite struct AgentSessionIsolationTests {
    private var realSupportDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Flux", isDirectory: true)
    }

    @Test func theTestHostRunsUnderItsOwnProfile() throws {
        #expect(Paths.isUnderTest)
        let profile = try #require(Paths.profile)
        #expect(profile.hasPrefix("XCTest-"))
    }

    @Test func itsSupportDirectoryFollowsItsProfileAndIsNotTheRealOne() throws {
        let profile = try #require(Paths.profile)
        #expect(Paths.supportDirectory.lastPathComponent == "Flux-\(profile)")
        #expect(Paths.supportDirectory.standardizedFileURL != realSupportDirectory.standardizedFileURL)
    }

    @Test func itsPreferencesAreASeparateStore() {
        #expect(AppSettings.store !== UserDefaults.standard)
        let key = "xctest.isolation.\(UUID().uuidString)"
        AppSettings.store.set("isolated", forKey: key)
        #expect(UserDefaults.standard.object(forKey: key) == nil, "a test never writes the real preferences")
        AppSettings.store.removeObject(forKey: key)
    }

    @Test func itsVaultIsInsideItsOwnProfileAndNotInTheRealHomeVault() {
        let vault = AppSettings.shared.vaultURL.standardizedFileURL.path
        let realVault = (NSHomeDirectory() as NSString).appendingPathComponent("FluxVault")
        #expect(vault != realVault, "a test never seeds the real vault")
        #expect(vault.hasPrefix(Paths.supportDirectory.standardizedFileURL.path))
    }
}
#endif
