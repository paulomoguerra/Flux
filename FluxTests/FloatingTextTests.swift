import AppKit
import SwiftUI
import Testing
@testable import Flux

@Suite struct FloatingTextTests {
    private let screen = CGRect(x: 0, y: 25, width: 1440, height: 800)
    private let text = CGSize(width: 330, height: 64)

    private func reply(_ phase: Phase, _ stream: String = "", _ entry: TranscriptEntry? = nil) -> FloatingReply? {
        .current(phase: phase, stream: stream, feedback: entry)
    }

    @Test func showsAnswersAndNothingElse() {
        let answer = TranscriptEntry(kind: .flux, text: "Camberra.")
        #expect(reply(.listening, "", answer) == FloatingReply(text: "Camberra.", entry: answer.id))
        #expect(reply(.speaking, "", answer)?.writing == false)
        #expect(reply(.thinking, "Cam", nil)?.writing == true)
        // Said in the middle of a job: finished, though the job goes on.
        #expect(reply(.acting("press Enviar"), "Camberra.", answer)?.writing == false)
        for phase in [Phase.thinking, .acting("open"), .delegating("Codex"), .transcribing] { #expect(reply(phase, "", answer) == nil) }
        #expect(reply(.confirming("Envio?"), "Vou enviar", answer) == nil)
        #expect(reply(.idle, "", .init(kind: .alert, text: "Falhou")) == nil)
        var notice = TranscriptEntry(kind: .flux, text: "Terminou.")
        notice.stays = true
        #expect(reply(.idle, "", notice) == nil)
    }

    @Test func theSameAnswerKeepsItsPlaceAndAnotherDoesNot() {
        let id = UUID()
        #expect(FloatingReply(text: "Camberra fica", entry: nil).continues(.init(text: "Camberra", entry: nil)))
        #expect(FloatingReply(text: "Camberra.", entry: id).continues(.init(text: "Camberra", entry: nil)))
        #expect(FloatingReply(text: "Camberra. É a capital.", entry: id).continues(.init(text: "Camberra.", entry: id)))
        #expect(!FloatingReply(text: "Mandei.", entry: UUID()).continues(.init(text: "Camberra.", entry: id)))
        #expect(FloatingReply(text: "Feito.", entry: id).readingTime == 4.5)
        #expect(FloatingReply(text: String(repeating: "a", count: 2000), entry: id).readingTime == 45)
    }

    @Test func goesAlongAndThenSettles() {
        var place = FloatingPlace(pointer: CGPoint(x: 100, y: 100), subject: nil)
        let frame = CGRect(x: 600, y: 600, width: 200, height: 60)
        place.pointerAt(CGPoint(x: 200, y: 200), now: 1, text: frame)
        #expect(place.following && place.anchor == .pointer(CGPoint(x: 200, y: 200)))
        place.pointerAt(CGPoint(x: 300, y: 200), now: 1.3, text: frame)
        place.pointerAt(CGPoint(x: 300, y: 200), now: 1.6, text: frame)
        #expect(place.following)
        place.pointerAt(CGPoint(x: 300, y: 200), now: 1.8, text: frame)
        #expect(!place.following)
        // Settled: the pointer goes about its business and the text can be read.
        place.pointerAt(CGPoint(x: 900, y: 500), now: 2, text: frame)
        #expect(!place.following && place.anchor == .pointer(CGPoint(x: 300, y: 200)))
        // Until it comes onto the text.
        place.pointerAt(CGPoint(x: 700, y: 620), now: 3, text: frame)
        #expect(place.following && place.anchor == .pointer(CGPoint(x: 700, y: 620)))
    }

    @Test func settlesAtOnceWhenThePointerIsStill() {
        var place = FloatingPlace(pointer: CGPoint(x: 100, y: 100), subject: nil)
        place.pointerAt(CGPoint(x: 101, y: 100), now: 1, text: .zero)
        #expect(!place.following)
    }

    @Test func staysNextToWhatWasPressed() {
        let button = CGRect(x: 400, y: 300, width: 70, height: 34), field = CGRect(x: 100, y: 200, width: 1000, height: 60)
        var place = FloatingPlace(pointer: CGPoint(x: 900, y: 700), subject: button)
        place.pointerAt(CGPoint(x: 950, y: 700), now: 1, text: .zero)
        #expect(place.origin(size: CGSize(width: 75, height: 41), room: .zero, in: screen, avoiding: nil) == CGPoint(x: 400, y: 344))
        #expect(FloatingPlace(pointer: .zero, subject: field).origin(size: text, room: .zero, in: screen, avoiding: nil) == CGPoint(x: 756, y: 270))
        let low = FloatingPlace(pointer: .zero, subject: CGRect(x: 1400, y: 780, width: 36, height: 36))
        let spot = low.origin(size: text, room: .zero, in: screen, avoiding: nil)
        #expect(spot == CGPoint(x: 1098, y: 704))
    }

    @Test(arguments: [CGPoint(x: 0, y: 25), CGPoint(x: 1439, y: 25), CGPoint(x: 0, y: 824), CGPoint(x: 1439, y: 824), CGPoint(x: 720, y: 400), CGPoint(x: 1200, y: 780)],
          [CGSize(width: 60, height: 41), CGSize(width: 330, height: 64), CGSize(width: 330, height: 420)])
    func neverUnderThePointerNorOffTheScreen(pointer: CGPoint, size: CGSize) {
        let spot = FloatingPlace(pointer: pointer, subject: nil).origin(size: size, room: .zero, in: screen, avoiding: nil)
        let frame = CGRect(origin: spot, size: size)
        #expect(screen.contains(frame) && !frame.contains(pointer))
    }

    @Test func keepsClearOfThePill() {
        let pill = CGRect(x: 560, y: 35, width: 290, height: 44)
        for x in stride(from: 300.0, through: 1100, by: 50) {
            let spot = FloatingPlace(pointer: CGPoint(x: x, y: 40), subject: nil).origin(size: text, room: .zero, in: screen, avoiding: pill)
            #expect(!CGRect(origin: spot, size: text).intersects(pill))
        }
    }

    /// Near the right edge the first word already leaves room for the rest.
    @Test func growingDoesNotChangeSides() {
        let place = FloatingPlace(pointer: CGPoint(x: 1300, y: 760), subject: nil), room = CGSize(width: 330, height: 84)
        let spots = [CGSize(width: 50, height: 41), CGSize(width: 250, height: 41), CGSize(width: 330, height: 84)].map {
            place.origin(size: $0, room: room, in: screen, avoiding: nil)
        }
        #expect(Set(spots.map(\.x)).count == 1 && Set(spots.map(\.y)).count == 1)
    }

    @Test @MainActor func theSentenceUnderThePickerNamesWhoAnswers() throws {
        let name = "FloatingTextTests.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(true, forKey: "movedToSystemModels")
        defaults.set(true, forKey: "expandedPill")
        let settings = AppSettings(defaults: defaults)
        #expect(!settings.expandedPill)
        settings.expandedPill = true
        #expect(AppSettings(defaults: defaults).expandedPill)
        #expect(settings.modelsInUse(pt: true) == nil)
        settings.select(.codex)
        #expect(settings.modelsInUse(pt: true) == "Ouve com o macOS e responde com o \(settings.codexModel.name). Nada para carregar.")
        settings.select(.claudeCode)
        #expect(settings.modelsInUse(pt: false)?.contains(settings.claudeModel.title) == true)
    }

    /// Set TEST_RUNNER_FLUX_FLOATING=/path.png to look at the text.
    @MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FLUX_FLOATING"] != nil))
    func picture() throws {
        let long = "Seco demais. “Orçamento” não diz de quê; eu poria o nome do projeto e a data."
        func scene(_ back: Color, neon: Bool = false) -> some View {
            VStack(alignment: .leading, spacing: 16) {
                FloatingText(text: "Anexei.", writing: false, neon: neon)
                FloatingText(text: "Seco demais. “Orçamento” não", writing: true, neon: neon)
                FloatingText(text: long, writing: false, neon: neon)
                FloatingText(text: String(repeating: long + " ", count: 5), writing: false, neon: neon, height: 180)
            }.padding(24).frame(width: 380, alignment: .leading).background(back)
        }
        let renderer = ImageRenderer(content: HStack(spacing: 0) { scene(Color(white: 0.98)); scene(Color(white: 0.16)); scene(Color(white: 0.16), neon: true) })
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: ProcessInfo.processInfo.environment["FLUX_FLOATING"]!))
    }
}
