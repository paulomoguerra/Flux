import Testing
import Foundation
@testable import Flux

@Suite struct SpeakerAndPageTests {
    private func unit(_ x: Float) -> [Float] {
        [x, sqrt(1 - x*x)] + [Float](repeating: 0, count: SpeakerProfile.dimension - 2)
    }

    @Test func enrollmentRejectsBadOrMixedReadings() throws {
        let voice = unit(1)
        #expect(throws: SpeakerProfile.Problem.self) { try SpeakerProfile([voice, voice]) }
        #expect(throws: SpeakerProfile.Problem.self) { try SpeakerProfile([voice, unit(0), voice]) }
        #expect(throws: SpeakerProfile.Problem.self) { try SpeakerProfile([voice, voice, [1]]) }
        #expect(!SpeakerProfile.valid(Array(repeating: Float.nan, count: 192)))
        #expect(!SpeakerProfile.valid(Array(repeating: Float.zero, count: 192)))
        #expect(!SpeakerWeights.verified(Data("truncated weights".utf8)))
    }

    @Test func everyPartOfTheUtteranceMustMatch() throws {
        let voice = unit(1)
        let profile = try SpeakerProfile([voice, voice, voice])
        #expect(profile.accepts([unit(0.7), unit(0.8)], strict: true))
        #expect(!profile.accepts([unit(0.9), unit(0.2), unit(0.9)], strict: true))
        #expect(!profile.accepts([], strict: false))
        #expect(!profile.accepts([[.nan]], strict: false))
        #expect(!profile.accepts([unit(0.4)], strict: true))
        #expect(profile.accepts([unit(0.4)], strict: false))
        #expect(try JSONDecoder().decode(SpeakerProfile.self, from: JSONEncoder().encode(profile)) == profile)
    }

    @Test @MainActor func noLiveSpeculationWhenFiltering() throws {
        let suite = "voice-filter.tests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        #expect(settings.recognizer == .cohere && !settings.hearsLive)
        settings.recognizer = .apple
        #expect(!settings.onlyMyVoice && settings.strictVoice && settings.hearsLive)
        settings.onlyMyVoice = true
        let restored = AppSettings(defaults: defaults)
        #expect(restored.onlyMyVoice && !restored.hearsLive && restored.recognizer == .apple)
        restored.onlyMyVoice = false
        #expect(restored.hearsLive)
    }

    @Test func localTemplateCanBeReplacedAndDeleted() throws {
        let store = VoiceProfileStore(account: "FluxTests-\(UUID())")
        defer { try? store.delete() }
        let first = try SpeakerProfile([unit(1), unit(1), unit(1)])
        let second = try SpeakerProfile([unit(0), unit(0), unit(0)])
        #expect(try store.load() == nil)
        try store.save(first)
        #expect(try store.load() == first)
        try store.save(second)
        #expect(try store.load() == second)
        try store.delete()
        #expect(try store.load() == nil)
    }

    private func page(_ shift: Int, base: Int = 0, title: String = "News", editing: Bool = false) -> [[String: Any]] {
        func node(_ n: Int, parent: Int, role: String, value: String, y: Int, height: Int) -> [String:Any] {
            ["element_index":base+n,"parent_index":base+parent,"role":role,"label":value,
             "frame":["x":20,"y":y,"w":850,"h":height]]
        }
        var input = node(1, parent: 0, role: "AXTextField", value: "", y: 25, height: 30)
        input["focused"] = editing
        let content = node(2, parent: 0, role: "AXWebArea", value: title, y: 100, height: 600)
        let sidebar = node(3, parent: 0, role: "AXScrollArea", value: "Favorites", y: 100, height: 600)
        return [input, content, sidebar] + (0...6).map { i in
            node(i + 4, parent: 2, role: "AXStaticText", value: "Paragraph \(i)", y: max(100, 120 + i * 89 - shift), height: 20)
        }
    }

    @Test func freshDocumentAndVerifiedMotion() throws {
        let old = try #require(PageViewport(elements: page(0), title: "News"))
        let next = try #require(PageViewport(elements: page(160, base: 100), title: "News"))
        #expect(old.row == 2 && next.row == 102)
        #expect(old.movement(to: next, down: true) == .requested)
        #expect(old.movement(to: next, down: false) == .opposite)
        #expect(old.movement(to: old, down: false) == .stationary)
        let changed = try #require(PageViewport(elements: page(160), title: "Article"))
        #expect(old.movement(to: changed, down: true) == .changed)
        #expect(!PageViewport.Feedback.uncertain.succeeded)
        #expect(Toolbox.isFailure(PageViewport.Feedback.refused.outcome.text))
    }

    @Test func noKeysInEditorOrAmbiguousPage() {
        #expect(PageViewport(elements: page(0, editing: true), title: "News")?.editing == true)
        #expect(PageViewport(elements: page(0) + page(0, base: 100), title: "News") == nil)
        #expect(PageViewport(elements: page(0) + [["role":"AXSheet"]], title: "News") == nil)
        #expect(PageViewport(elements: [], title: "News") == nil)
    }
}
