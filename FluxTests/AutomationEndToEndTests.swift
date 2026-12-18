import AppKit
import Foundation
import Testing
@testable import Flux

/// End to end, on this process only: real AppKit controls in a window that is never shown, the real normalization of what the tree says,
/// the real vault, real files in a temporary Downloads folder, and an opener that only records what it was asked to open.
/// Nothing here reads another app, moves focus, posts an event or asks macOS for a permission.

/// Records the events a teaching gets. It stands in for the live observer, which needs Accessibility and a global monitor.
@MainActor final class TestTeachingSource: TeachingSource {
    var permitted = true
    private(set) var startCount = 0
    private(set) var stopCount = 0
    private var deliver: ((TeachEvent) -> Void)?

    func start(_ deliver: @escaping (TeachEvent) -> Void) -> Bool {
        guard permitted else { return false }
        startCount += 1
        self.deliver = deliver
        return true
    }

    func stop() {
        stopCount += 1
        deliver = nil
    }

    /// A click on this control, as the live observer would deliver it: through the same normalization.
    func send(_ hit: AccessibilityHit) {
        deliver?(TeachingObserver.event(for: hit))
    }
}

/// Counts real button presses: a target-action pair, fired by `performClick`, with no window on screen.
@MainActor final class ClickCounter: NSObject {
    private(set) var count = 0
    @objc func tapped() { count += 1 }
}

/// Replay hands over the buttons of a local window. The window is created and never ordered front. A press is `performClick`, which runs the
/// button's own action in this process; it is not a global event, so no other app is touched and no focus moves.
@MainActor final class LocalWindowHands: ReplayHands {
    static let bundle = "local.flux.tests.window"
    static let appName = "Janela de teste"

    let window: NSWindow
    var front: String? = LocalWindowHands.bundle
    var title = LocalWindowHands.appName
    var dialog = false
    /// Runs right after each press, so a test can act between two steps: queue a second request, stop, or cancel.
    var afterPress: (@MainActor (Int) async -> Void)?

    init(controls: [NSControl]) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 320), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        for (index, control) in controls.enumerated() {
            control.frame = NSRect(x: 16, y: 16 + index * 34, width: 160, height: 24)
            window.contentView?.addSubview(control)
        }
    }

    var controls: [NSControl] { window.contentView?.subviews.compactMap { $0 as? NSControl } ?? [] }

    func focus(bundleID: String, app: String) async -> Bool {
        guard bundleID == Self.bundle else { return false }
        front = bundleID
        return true
    }

    func reading() async -> ReplayReading? {
        let read = controls.enumerated().map { index, control in
            ReplayControl(row: index, role: TeachingSession.plain(control.accessibilityRole()?.rawValue ?? ""),
                          label: control.accessibilityTitle() ?? "", enabled: control.isEnabled)
        }
        return ReplayReading(title: title, front: front, controls: read, dialogOpen: dialog)
    }

    func press(row: Int) async -> PressResult {
        controls[row].performClick(nil)
        await afterPress?(row)
        return .done
    }
}

/// Makes the accessibility reading of a control of this process: the roles, titles and descriptions AppKit reports for it.
/// This is the in-process counterpart of the live reader, which asks the system tree for the same fields.
/// AppKit reports a control's role only while the control is on screen, and these windows are never shown. So each control gets the role
/// AppKit gives it on screen (AXButton, AXTextField, and AXSecureTextField as subrole), through the same accessibility API. The titles, the
/// names and the normalization are what is under test; the roles are the real AppKit names.
@MainActor private func inProcessHit(_ control: NSView, ownProcess: Bool = false) -> AccessibilityHit {
    AccessibilityHit(app: LocalWindowHands.appName, bundleID: LocalWindowHands.bundle, windowTitle: LocalWindowHands.appName,
                     role: control.accessibilityRole()?.rawValue ?? "", subrole: control.accessibilitySubrole()?.rawValue ?? "",
                     title: control.accessibilityTitle() ?? "", description: control.accessibilityLabel() ?? "", ownProcess: ownProcess)
}

/// Holds what the facade said, in order.
@MainActor final class SaidBox {
    var lines: [String] = []
    /// Records every line the facade says aloud.
    func record(_ line: String) { lines.append(line) }
}

/// Records every URL the live world asked to open.
@MainActor final class OpenRecorder {
    var urls: [URL] = []
    var reveals = 0
    func open(_ url: URL) -> Bool {
        urls.append(url)
        return true
    }
}

@MainActor
struct AutomationEndToEndTests {
    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("flux-e2e-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func settings(remember: Bool = true) -> AppSettings {
        let suite = "flux-e2e-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        let value = AppSettings(defaults: defaults)
        value.rememberThings = remember
        return value
    }

    private func makeFacade(vault: URL, hands: ReplayHands, world: JobWorld, source: TeachingSource? = nil, clock: FakeClock,
                            said: SaidBox, remember: Bool = true,
                            front: (app: String, bundleID: String, windowTitle: String)? = (LocalWindowHands.appName, LocalWindowHands.bundle, LocalWindowHands.appName)) -> FluxAutomations {
        let flux = FluxAutomations(settings: settings(remember: remember), vault: vault,
                                   jobsFile: vault.appendingPathComponent("Automations/jobs.json"), hands: hands, world: world,
                                   watchWindow: { _ in "vigiando" }, front: { front }, observer: source, clock: clock.read)
        flux.notify = { said.record($0) }
        return flux
    }

    private func skillStore(_ vault: URL) -> TaughtSkillStore {
        TaughtSkillStore(folder: vault.appendingPathComponent("Ensinadas", isDirectory: true))
    }

    private func button(_ title: String, _ counter: ClickCounter) -> NSButton {
        let control = NSButton(title: title, target: counter, action: #selector(ClickCounter.tapped))
        control.setButtonType(.momentaryPushIn)
        control.setAccessibilityRole(.button)
        return control
    }

    private func textField(_ text: String) -> NSTextField {
        let field = NSTextField(string: text)
        field.setAccessibilityRole(.textField)
        return field
    }

    private func secureField(_ text: String) -> NSSecureTextField {
        let field = NSSecureTextField(string: text)
        field.setAccessibilityRole(.textField)
        field.setAccessibilitySubrole(.secureTextField)
        return field
    }

    private func saveSkill(_ vault: URL, _ name: String, _ steps: [TaughtStep]) throws {
        try skillStore(vault).save(TaughtSkill(name: name, createdAt: Date(), steps: steps))
    }

    private func pressStep(_ label: String) -> TaughtStep {
        .press(app: LocalWindowHands.appName, bundleID: LocalWindowHands.bundle, role: "Button", label: label)
    }

    private var focusStep: TaughtStep { .focus(app: LocalWindowHands.appName, bundleID: LocalWindowHands.bundle) }

    /// Writes a file of real bytes into the folder, so the size stays the same across two checks.
    private func drop(_ name: String, in folder: URL, bytes: Int = 64) throws {
        try Data(repeating: 0x41, count: bytes).write(to: folder.appendingPathComponent(name))
    }

    // MARK: - Normalization of the real controls

    @Test func aRealButtonNormalizesToAnExactAXButtonWithItsTitle() {
        let counter = ClickCounter()
        let hit = inProcessHit(button("Nova aba", counter))
        #expect(hit.role == "AXButton")
        #expect(hit.subrole == "")
        #expect(hit.label == "Nova aba")
        #expect(TeachingObserver.event(for: hit) == .clicked(app: LocalWindowHands.appName, bundleID: LocalWindowHands.bundle,
                                                             windowTitle: LocalWindowHands.appName, role: "AXButton", subrole: "",
                                                             label: "Nova aba", ownProcess: false))
    }

    @Test func aSecureFieldIsNormalizedAsSecureAndItsValueIsNeverRead() {
        let hit = inProcessHit(secureField("senha-123"))
        #expect(hit.role == "AXTextField")
        #expect(hit.subrole.contains("SecureTextField"))
        #expect(!hit.label.contains("senha-123"), "the value of a field is never part of what is read")
    }

    @Test func aTextFieldIsNormalizedAsAFieldWhateverItHolds() {
        let hit = inProcessHit(textField("segredo digitado"))
        #expect(hit.role == "AXTextField")
        #expect(!hit.label.contains("segredo digitado"))
    }

    // MARK: - Demonstration, confirmation into the vault, restart

    @Test func aDemonstrationWithRealButtonsIsConfirmedIntoTheVaultAndSurvivesARestart() async throws {
        let vault = try tempFolder()
        let clock = FakeClock(), said = SaidBox(), source = TestTeachingSource()
        let counter = ClickCounter()
        let nova = button("Nova aba", counter)
        let hands = LocalWindowHands(controls: [nova])
        let flux = makeFacade(vault: vault, hands: hands, world: FakeWorld(), source: source, clock: clock, said: said)

        let started = await flux.handle("vou te ensinar", pt: true)
        #expect(started?.contains("Ensinando agora") == true)
        #expect(source.startCount == 1)

        source.send(inProcessHit(nova))
        source.send(inProcessHit(textField("segredo digitado")))
        source.send(inProcessHit(secureField("senha-123")))
        #expect(said.lines.contains { $0.contains("Anotei: “Nova aba”") })
        #expect(said.lines.contains { $0.contains("não anoto o que você digita") })
        #expect(said.lines.contains { $0.contains("Campo de senha") })
        #expect(counter.count == 0, "a demonstration never presses anything")

        let asked = await flux.handle("terminei de ensinar", pt: true)
        #expect(asked?.contains("Qual nome") == true)
        #expect(source.stopCount >= 1, "the observer is stopped when the teaching stops")
        #expect(skillStore(vault).all().isEmpty, "nothing is in the vault before the confirmation")

        _ = await flux.handle("Abrir aba", pt: true)
        let saved = await flux.handle("guarda", pt: true)
        #expect(saved?.contains("Guardei “Abrir aba”") == true)

        let stored = skillStore(vault).all()
        #expect(stored.map(\.name) == ["Abrir aba"])
        #expect(stored.first?.steps == [focusStep, pressStep("Nova aba")])
        let text = try String(contentsOf: skillStore(vault).file(for: "Abrir aba"), encoding: .utf8)
        #expect(!text.contains("segredo digitado") && !text.contains("senha-123"), "no typed text and no password reaches the file")

        // A new app instance, the same vault: the skill is there, and it runs against the real button of the new window.
        let counterAfter = ClickCounter()
        let restarted = makeFacade(vault: vault, hands: LocalWindowHands(controls: [button("Nova aba", counterAfter)]),
                                   world: FakeWorld(), clock: clock, said: SaidBox())
        #expect(await restarted.handle("quais habilidades você aprendeu?", pt: true) == "Habilidades ensinadas: Abrir aba.")
        let reply = await restarted.handle("usa a habilidade Abrir aba", pt: true)
        #expect(reply == "Pronto: “Abrir aba” feita, 2 passos.")
        #expect(counterAfter.count == 1, "the restarted run presses the one real button once")
    }

    @Test func aTeachingWithAccessibilityOffNeverStartsTheObserver() async {
        let clock = FakeClock(), source = TestTeachingSource()
        source.permitted = false
        let flux = makeFacade(vault: FileManager.default.temporaryDirectory, hands: LocalWindowHands(controls: []), world: FakeWorld(),
                              source: source, clock: clock, said: SaidBox())
        let reply = await flux.handle("vou te ensinar", pt: true)
        #expect(reply?.contains("permissão de Acessibilidade") == true)
        #expect(source.startCount == 0)
        #expect(!flux.isTeaching)
    }

    @Test func theLiveObserverStaysOffWhenAccessibilityIsNotGranted() {
        // Only meaningful where Accessibility is off: then starting must refuse, and no global monitor may be installed.
        guard !TeachingObserver.isTrusted else { return }
        let observer = TeachingObserver()
        #expect(observer.start { _ in } == false)
        #expect(observer.isRunning == false)
    }

    // MARK: - Execution against matched real controls

    @Test func aReplayPressesTheOneMatchingRealButtonAndNoOther() async throws {
        let vault = try tempFolder()
        let nova = ClickCounter(), fechar = ClickCounter()
        try saveSkill(vault, "Abrir aba", [focusStep, pressStep("Nova aba")])
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: [button("Nova aba", nova), button("Fechar", fechar)]),
                              world: FakeWorld(), clock: FakeClock(), said: SaidBox())
        #expect(await flux.handle("usa a habilidade Abrir aba", pt: true) == "Pronto: “Abrir aba” feita, 2 passos.")
        #expect(nova.count == 1)
        #expect(fechar.count == 0)
    }

    @Test func twoRealButtonsWithTheSameNameStopTheRunAndPressNeitherForTheRightReason() async throws {
        let vault = try tempFolder()
        let first = ClickCounter(), second = ClickCounter()
        try saveSkill(vault, "Ok", [focusStep, pressStep("OK")])
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: [button("OK", first), button("OK", second)]),
                              world: FakeWorld(), clock: FakeClock(), said: SaidBox())
        let reply = await flux.handle("usa a habilidade Ok", pt: true)
        #expect(reply?.contains("2 controles") == true)
        #expect(reply?.contains("frente") == false, "the stop is the ambiguity, not the front-app check")
        #expect(first.count == 0 && second.count == 0)
    }

    @Test func aSensitiveRealButtonWaitsAndAStaleYesPressesNothing() async throws {
        let vault = try tempFolder()
        let clock = FakeClock(), enviar = ClickCounter()
        try saveSkill(vault, "Mandar", [focusStep, pressStep("Enviar")])
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: [button("Enviar", enviar)]), world: FakeWorld(),
                              clock: clock, said: SaidBox())
        let asked = await flux.handle("usa a habilidade Mandar", pt: true)
        #expect(asked?.contains("confirmação") == true)
        #expect(enviar.count == 0)

        clock.advance(ReplayApproval.lifetime + 1)
        let stale = await flux.handle("pode", pt: true)
        #expect(stale?.contains("venceu") == true)
        #expect(enviar.count == 0, "a yes given after its time is not a yes")

        // A fresh request gets a fresh approval, and that one is used.
        _ = await flux.handle("usa a habilidade Mandar", pt: true)
        #expect(await flux.handle("pode", pt: true) == "Pronto: “Mandar” feita, 2 passos.")
        #expect(enviar.count == 1)
    }

    @Test func aStopAfterTheQuestionDropsTheApprovalForGood() async throws {
        let vault = try tempFolder()
        let enviar = ClickCounter()
        try saveSkill(vault, "Mandar", [focusStep, pressStep("Enviar")])
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: [button("Enviar", enviar)]), world: FakeWorld(),
                              clock: FakeClock(), said: SaidBox())
        _ = await flux.handle("usa a habilidade Mandar", pt: true)
        #expect(await flux.handle("para", pt: true) == "Certo, não apertei. Nada mais foi feito.")
        #expect(await flux.handle("pode", pt: true) == nil, "nothing is left to say yes to")
        #expect(enviar.count == 0)
    }

    // MARK: - Queue, cancellation and stop races

    @Test func cancellingTheTurnStopsTheRunBeforeTheNextRealPress() async throws {
        let vault = try tempFolder()
        let a = ClickCounter(), b = ClickCounter(), c = ClickCounter()
        try saveSkill(vault, "Abrir aba", [focusStep, pressStep("A"), pressStep("B"), pressStep("C")])
        let hands = LocalWindowHands(controls: [button("A", a), button("B", b), button("C", c)])
        let flux = makeFacade(vault: vault, hands: hands, world: FakeWorld(), clock: FakeClock(), said: SaidBox())
        var task: Task<String?, Never>?
        var queued: String?
        // While A is pressed, a second request arrives for the same skill and is queued behind the run; then the turn is cancelled.
        hands.afterPress = { row in
            guard row == 0 else { return }
            queued = await flux.handle("usa a habilidade Abrir aba", pt: true)
            task?.cancel()
        }
        task = Task { await flux.handle("usa a habilidade Abrir aba", pt: true) }
        let reply = await task?.value
        #expect(queued?.contains("Já estou executando") == true)
        #expect(reply == "Parei a habilidade.")
        #expect(a.count == 1 && b.count == 0 && c.count == 0, "no press after the cancellation")
        #expect(!flux.isReplaying)
    }

    @Test func aStopFromAnotherTurnStopsTheRunAndCancelsTheAutomations() async throws {
        let vault = try tempFolder()
        let folder = try tempFolder()
        let a = ClickCounter(), b = ClickCounter()
        try saveSkill(vault, "Abrir aba", [focusStep, pressStep("A"), pressStep("B")])
        let world = LiveJobWorld(downloads: folder, opener: { _ in true })
        let hands = LocalWindowHands(controls: [button("A", a), button("B", b)])
        let flux = makeFacade(vault: vault, hands: hands, world: world, clock: FakeClock(), said: SaidBox())
        _ = await flux.handle("quando o download terminar, me avisa", pt: true)
        var said = ""
        hands.afterPress = { row in
            guard row == 0 else { return }
            said = flux.stopEverything()
        }
        let reply = await flux.handle("usa a habilidade Abrir aba", pt: true)
        #expect(reply == "Parei a habilidade.")
        #expect(b.count == 0)
        #expect(said.contains("Parei a habilidade em andamento."))
        #expect(said.contains("Cancelei 1 automação(ões)."))
        #expect(flux.context(pt: true).contains("Automações pendentes") == false)
    }

    // MARK: - Live downloads in a temporary folder, with an opener that only records

    @Test func aNamedDownloadIsOpenedOnceWhenItFinishes() async throws {
        let vault = try tempFolder(), folder = try tempFolder()
        let opener = OpenRecorder(), said = SaidBox()
        let world = LiveJobWorld(downloads: folder, opener: { opener.open($0) })
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: []), world: world, clock: FakeClock(), said: said)
        let reply = await flux.handle("quando o download “relatorio” terminar, abre o arquivo", pt: true)
        #expect(reply?.contains("Automação 1 criada") == true)

        try drop("relatorio-maio.pdf", in: folder)
        flux.tick()
        #expect(opener.urls.isEmpty, "one reading is not a finished download")
        flux.tick()
        #expect(opener.urls.map(\.path) == [folder.appendingPathComponent("relatorio-maio.pdf").path])
        #expect(said.lines.contains { $0 == "Terminou o download: “relatorio-maio.pdf”. Abri o arquivo." })
    }

    /// Each negative case: a fresh folder, a job that names the file, the case set up, then two readings. Nothing may be opened.
    private func assertNothingOpened(_ setup: (URL, URL) throws -> Void, job: String = "quando o download “relatorio” terminar, abre o arquivo") async throws {
        let vault = try tempFolder(), folder = try tempFolder(), outside = try tempFolder()
        let opener = OpenRecorder(), said = SaidBox()
        let world = LiveJobWorld(downloads: folder, opener: { opener.open($0) })
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: []), world: world, clock: FakeClock(), said: said)
        _ = await flux.handle(job, pt: true)
        try setup(folder, outside)
        flux.tick()
        flux.tick()
        #expect(opener.urls.isEmpty, "a file that is not safe is never opened")
        #expect(!said.lines.contains { $0.hasPrefix("Abri o arquivo") })
    }

    @Test func aSymbolicLinkNamedLikeADocumentIsNotFollowed() async throws {
        try await assertNothingOpened { folder, outside in
            let target = outside.appendingPathComponent("real.pdf")
            try Data(repeating: 0x42, count: 64).write(to: target)
            try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("relatorio.pdf"), withDestinationURL: target)
        }
    }

    @Test func anExecutableNamedLikeADocumentIsNotOpened() async throws {
        try await assertNothingOpened { folder, _ in
            try drop("relatorio.pdf", in: folder)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent("relatorio.pdf").path)
        }
    }

    @Test func aBookmarkFileNamedLikeADocumentIsNotOpened() async throws {
        try await assertNothingOpened { folder, outside in
            let target = outside.appendingPathComponent("real.pdf")
            try Data(repeating: 0x42, count: 64).write(to: target)
            let bookmark = try target.bookmarkData(options: [.suitableForBookmarkFile], includingResourceValuesForKeys: nil, relativeTo: nil)
            try URL.writeBookmarkData(bookmark, to: folder.appendingPathComponent("relatorio.pdf"))
        }
    }

    @Test func aFolderNamedLikeADocumentIsNotAFile() async throws {
        try await assertNothingOpened { folder, _ in
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("relatorio.pdf"), withIntermediateDirectories: true)
        }
    }

    @Test func aPartialDownloadAndAHiddenFileAreIgnored() async throws {
        try await assertNothingOpened { folder, _ in
            try drop("relatorio.pdf.crdownload", in: folder)
            try drop(".relatorio.pdf", in: folder)
        }
    }

    @Test func aFileWithAnUnsafeTypeIsOfferedNotOpened() async throws {
        try await assertNothingOpened({ folder, _ in try drop("relatorio.pkg", in: folder) }, job: "quando o download “relatorio” terminar, abre o arquivo")
    }

    @Test func aHtmlFileIsNeverOpenedBecauseItRunsScripts() async throws {
        try await assertNothingOpened { folder, _ in try drop("relatorio.html", in: folder) }
    }

    @Test func twoMatchingDownloadsAtOnceOpenNothingAndSayHowMany() async throws {
        let vault = try tempFolder(), folder = try tempFolder()
        let opener = OpenRecorder(), said = SaidBox()
        let world = LiveJobWorld(downloads: folder, opener: { opener.open($0) })
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: []), world: world, clock: FakeClock(), said: said)
        _ = await flux.handle("quando o download “relatorio” terminar, abre o arquivo", pt: true)
        try drop("relatorio-a.pdf", in: folder)
        try drop("relatorio-b.pdf", in: folder)
        flux.tick()
        flux.tick()
        #expect(opener.urls.isEmpty)
        #expect(said.lines.contains { $0.contains("Terminaram 2 downloads") })
    }

    @Test func theWorldRefusesAFileWhoseSizeIsNotTheOneChecked() throws {
        let folder = try tempFolder()
        let opener = OpenRecorder()
        let world = LiveJobWorld(downloads: folder, opener: { opener.open($0) })
        try drop("relatorio.pdf", in: folder, bytes: 64)
        #expect(world.openDownload(named: "relatorio.pdf", size: 999) == false)
        #expect(opener.urls.isEmpty)
        #expect(world.openDownload(named: "relatorio.pdf", size: 64))
        #expect(opener.urls.count == 1)
    }

    @Test func aDownloadAutomationDoesNotRunAfterARestart() async throws {
        let vault = try tempFolder(), folder = try tempFolder()
        let clock = FakeClock()
        let firstOpener = OpenRecorder()
        let first = makeFacade(vault: vault, hands: LocalWindowHands(controls: []),
                               world: LiveJobWorld(downloads: folder, opener: { firstOpener.open($0) }), clock: clock, said: SaidBox())
        _ = await first.handle("quando o download “relatorio” terminar, abre o arquivo", pt: true)

        let secondOpener = OpenRecorder(), said = SaidBox()
        let second = makeFacade(vault: vault, hands: LocalWindowHands(controls: []),
                                world: LiveJobWorld(downloads: folder, opener: { secondOpener.open($0) }), clock: clock, said: said)
        try drop("relatorio.pdf", in: folder)
        second.tick()
        second.tick()
        #expect(secondOpener.urls.isEmpty, "a job waiting at the restart never runs by itself")
        #expect(said.lines.isEmpty)
        #expect(await second.handle("lista automações", pt: true)?.contains("interrompida") == true)
    }

    // MARK: - Natural commands, bilingual, without the word "automação"

    @Test func aNaturalDownloadRequestWithoutAPrefixCreatesTheAutomation() async throws {
        let vault = try tempFolder(), folder = try tempFolder()
        let said = SaidBox()
        let world = LiveJobWorld(downloads: folder, opener: { _ in true })
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: []), world: world, clock: FakeClock(), said: said)
        #expect(await flux.handle("quando o download terminar, me avisa", pt: true)?.contains("Automação 1 criada") == true)
        #expect(await flux.handle("me avisa quando o download terminar", pt: true)?.contains("Automação 2 criada") == true)
        #expect(await flux.handle("when the download finishes, let me know", pt: false)?.contains("Automation 3 created") == true)
        #expect(await flux.handle("let me know when the download finishes", pt: false)?.contains("Automation 4 created") == true)

        try drop("chegou.pdf", in: folder)
        flux.tick()
        flux.tick()
        // Each job speaks the language it was asked in: the two Portuguese requests in Portuguese, the two English ones in English.
        #expect(said.lines.filter { $0.hasPrefix("Terminou o download") }.count == 2, "said: \(said.lines)")
        #expect(said.lines.filter { $0.hasPrefix("Download finished") }.count == 2, "said: \(said.lines)")
    }

    @Test func anUnsupportedActionAfterADownloadIsRefusedNotPassedToTheWindowWatch() async throws {
        let vault = try tempFolder(), folder = try tempFolder()
        let world = LiveJobWorld(downloads: folder, opener: { _ in true })
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: []), world: world, clock: FakeClock(), said: SaidBox())
        let reply = await flux.handle("quando o download terminar, clica em Enviar", pt: true)
        #expect(reply?.contains("Não deixo uma ação livre para depois") == true)
        #expect(WatchRequest.order(in: "quando o download terminar, clica em Enviar") == nil, "no window watch takes a download request")
    }

    @Test func thingsThatAreNotDownloadsAreLeftToTheRest() async throws {
        let vault = try tempFolder(), folder = try tempFolder()
        let world = LiveJobWorld(downloads: folder, opener: { _ in true })
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: []), world: world, clock: FakeClock(), said: SaidBox())
        #expect(await flux.handle("quando o build terminar, me avisa", pt: true) == nil)
        #expect(await flux.handle("me avisa quando terminar", pt: true) == nil)
        #expect(await flux.handle("quando o download terminar", pt: true) == nil, "a statement with no request is not an order")
        #expect(await flux.handle("quando a janela terminar, me avisa", pt: true) == nil)
    }

    @Test func theWatchLeavesDownloadsToTheAutomationsAndKeepsWindowsForItself() {
        #expect(WatchRequest.order(in: "quando o download terminar, me avisa") == nil)
        #expect(WatchRequest.order(in: "me avisa quando o download terminar") == nil)
        #expect(WatchRequest.order(in: "let me know when the download finishes") == nil)
        #expect(WatchRequest.order(in: "me avisa quando terminar") == .start(WatchRequest(condition: .finished, isBare: true)))
        #expect(WatchRequest.order(in: "me avisa quando o build terminar") == .start(WatchRequest(condition: .finished)))
        #expect(WatchRequest.order(in: "para de vigiar") == .stop)
    }

    @Test func aNaturalNoticeForAnAppThatClosesIsAnAutomationToo() async throws {
        // A world that knows no app names: the request is refused by name, the same way whatever Mac runs the tests.
        let vault = try tempFolder()
        let flux = makeFacade(vault: vault, hands: LocalWindowHands(controls: []), world: FakeWorld(), clock: FakeClock(), said: SaidBox())
        let reply = await flux.handle("quando o Safari fechar, me avisa", pt: true)
        #expect(reply == "Não conheço o app “Safari”.")
        #expect(WatchRequest.order(in: "quando o Safari fechar, me avisa") == nil)
    }
    // MARK: - Teaching phrases, Portuguese and English, and the help

    @Test func aPortugueseTeachingStartIsRecognisedWhateverTheLeadIn() {
        #expect(AutomationOrders.read("vou te ensinar") == .teachStart(name: nil))
        #expect(AutomationOrders.read("Eu vou te ensinar uma tarefa") == .teachStart(name: "tarefa"))
        #expect(AutomationOrders.read("presta atenção que eu vou te ensinar a publicar no blog") == .teachStart(name: "publicar no blog"))
        #expect(AutomationOrders.read("Flux, presta atenção que eu vou te ensinar uma coisa") == .teachStart(name: "coisa"))
        #expect(AutomationOrders.read("presta atenção, eu vou te ensinar") == .teachStart(name: nil))
    }

    @Test func anEnglishTeachingStartIsRecognisedWhateverTheLeadIn() {
        #expect(AutomationOrders.read("I'm going to teach you a task") == .teachStart(name: "task"))
        #expect(AutomationOrders.read("I’m going to teach you a task") == .teachStart(name: "task"), "a curly apostrophe is the same contraction")
        #expect(AutomationOrders.read("Pay attention, I'm going to teach you how to publish") == .teachStart(name: "publish"))
        #expect(AutomationOrders.read("Flux, listen: I will teach you a routine") == .teachStart(name: "routine"))
    }

    @Test func aTeachingIsNotStartedFromTheMiddleOfTalk() {
        #expect(AutomationOrders.read("acho que eu vou te ensinar depois") == nil)
        #expect(AutomationOrders.read("minha mãe disse que vou te ensinar a cozinhar") == nil)
        #expect(AutomationOrders.read("nunca te ensinei nada") == nil)
        #expect(AutomationOrders.read("quero saber sobre ensinar") == nil)
        #expect(AutomationOrders.read("I think I will teach you later") == nil)
    }

    @Test func theEndOfATeachingIsRecognisedInBothLanguages() {
        #expect(AutomationOrders.read("terminei de ensinar") == .teachStop)
        #expect(AutomationOrders.read("Eu terminei de ensinar") == .teachStop)
        #expect(AutomationOrders.read("I'm done teaching") == .teachStop)
    }

    @Test func aQuestionAboutWhatCanBeTaughtIsAnsweredFromTheLocalHelp() async throws {
        for question in ["o que dá para ensinar?", "o que dá pra ensinar", "como eu te ensino?", "como funciona o ensino"] {
            #expect(AutomationOrders.read(question) == .teachHelp, "\(question)")
        }
        for question in ["what can I teach you?", "how do I teach you", "what can you learn?"] {
            #expect(AutomationOrders.read(question) == .teachHelp, "\(question)")
        }
        #expect(AutomationOrders.read("o que você aprendeu?") == .teachStatus, "a status question is not the help")

        let flux = makeFacade(vault: try tempFolder(), hands: LocalWindowHands(controls: []), world: FakeWorld(), clock: FakeClock(), said: SaidBox())
        let pt = await flux.handle("o que dá para ensinar?", pt: true) ?? ""
        #expect(pt.contains("Acessibilidade") && pt.contains("terminei de ensinar") && pt.contains("Não guardo o que você digita"))
        let en = await flux.handle("what can I teach you?", pt: false) ?? ""
        #expect(en.contains("Accessibility") && en.contains("done teaching") && en.contains("I don't keep what you type"))
    }

    @Test func aTeachingStartedWithAnyPortugueseOrEnglishLeadInRunsToItsSummary() async throws {
        let source = TestTeachingSource()
        let flux = makeFacade(vault: try tempFolder(), hands: LocalWindowHands(controls: []), world: FakeWorld(), source: source,
                              clock: FakeClock(), said: SaidBox())
        #expect(await flux.handle("Eu vou te ensinar uma tarefa", pt: true)?.contains("Ensinando agora") == true)
        #expect(flux.isTeaching)
        source.send(inProcessHit(button("Nova aba", ClickCounter())))
        #expect(await flux.handle("terminei de ensinar", pt: true)?.contains("Guardo “tarefa”") == true)
        #expect(source.stopCount >= 1)

        let english = makeFacade(vault: try tempFolder(), hands: LocalWindowHands(controls: []), world: FakeWorld(), source: TestTeachingSource(),
                                 clock: FakeClock(), said: SaidBox())
        #expect(await english.handle("Pay attention, I'm going to teach you how to publish", pt: false)?.contains("Teaching now") == true)
        #expect(english.isTeaching)
    }
}
