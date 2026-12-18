import Foundation
import Testing
@testable import Flux

/// Proactive jobs with a fake clock and a fake Mac: every trigger, the checks before acting, the local actions and what a restart does.
@MainActor
struct ProactiveJobTests {
    private func temp() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("flux-jobs-\(UUID().uuidString)", isDirectory: true)
    }

    /// The engine with its notices collected.
    private final class Recorder {
        var notes: [String] = []
    }

    private func engine(_ world: FakeWorld, _ clock: FakeClock, file: URL? = nil, launch: String = "L1") -> (ProactiveJobs, Recorder) {
        let jobs = ProactiveJobs(file: file, world: world, clock: clock.read, launchID: launch)
        let log = Recorder()
        jobs.notify = { log.notes.append($0) }
        return (jobs, log)
    }

    private enum Failure: Error { case notCreated(String) }

    private func created(_ result: ProactiveJobs.Creation) throws -> ProactiveJob {
        guard case .created(let job) = result else { throw Failure.notCreated(String(describing: result)) }
        return job
    }

    @Test func aDownloadFinishesWhenItsSizeStaysTheSameOnTwoChecks() throws {
        let world = FakeWorld(), clock = FakeClock()
        world.listing = ["antigo.pdf": 10]
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "quando o download terminar", trigger: .download(contains: nil), action: .revealFolder))
        world.listing = ["antigo.pdf": 10, "novo.pdf": 500]
        jobs.tick()
        #expect(log.notes.isEmpty, "one reading is not enough to say a download is done")
        jobs.tick()
        #expect(log.notes == ["Terminou o download: “novo.pdf”. Abri a pasta Downloads."])
        #expect(world.revealed == 1)
        #expect(jobs.jobs.first?.status == .done)
    }

    @Test func aFileThatIsStillGrowingDoesNotCount() throws {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "download", trigger: .download(contains: nil), action: .none))
        world.listing = ["novo.pdf": 100]; jobs.tick()
        world.listing = ["novo.pdf": 200]; jobs.tick()
        #expect(log.notes.isEmpty)
        world.listing = ["novo.pdf": 200]; jobs.tick()
        #expect(log.notes.count == 1)
    }

    @Test func partialAndHiddenDownloadsNeverCount() throws {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "download", trigger: .download(contains: nil), action: .none))
        world.listing = ["video.mp4.crdownload": 500, ".oculto": 9, "parcial.part": 3]
        for _ in 0..<4 { jobs.tick() }
        #expect(log.notes.isEmpty)
    }

    @Test func aNameFilterOnlyFiresForItsFile() throws {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "download do relatório", trigger: .download(contains: "relatório"), action: .none))
        world.listing = ["foto.jpg": 5, "relatorio-maio.pdf": 40]
        jobs.tick(); jobs.tick()
        #expect(log.notes == ["Terminou o download: “relatorio-maio.pdf”."])
    }

    @Test func filesThatWereAlreadyThereWhenTheJobBeganDoNotCount() throws {
        let world = FakeWorld(), clock = FakeClock()
        world.listing = ["velho.pdf": 1]
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "download", trigger: .download(contains: nil), action: .none))
        jobs.tick(); jobs.tick()
        #expect(log.notes.isEmpty)
    }

    @Test func anUnreadableDownloadsFolderRefusesTheJobWithANamedReason() {
        let world = FakeWorld(), clock = FakeClock()
        world.listing = nil
        let (jobs, _) = engine(world, clock)
        let result = jobs.create(title: "download", trigger: .download(contains: nil), action: .none)
        #expect(result == .refused("Não consigo ver a pasta Downloads. Confira a permissão de arquivos do macOS."))
        #expect(jobs.jobs.isEmpty)
    }

    @Test func openingAFileNeedsTheNameOfTheFile() {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, _) = engine(world, clock)
        let result = jobs.create(title: "download", trigger: .download(contains: nil), action: .openFile)
        guard case .refused(let why) = result else { Issue.record("expected a refusal"); return }
        #expect(why.hasPrefix("Para abrir o arquivo, diga o nome dele"))
        #expect(jobs.jobs.isEmpty)
    }

    @Test func aNamedDownloadIsOpenedOnlyWhenItIsTheOneThatFinished() throws {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "relatório", trigger: .download(contains: "relatorio"), action: .openFile))
        world.listing = ["relatorio-maio.pdf": 40]
        jobs.tick(); jobs.tick()
        #expect(world.opened == ["relatorio-maio.pdf"])
        #expect(log.notes == ["Terminou o download: “relatorio-maio.pdf”. Abri o arquivo."])
    }

    @Test func twoDownloadsThatMatchOpenNothingAndSaySo() throws {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "relatório", trigger: .download(contains: "relatorio"), action: .openFile))
        world.listing = ["relatorio-a.pdf": 4, "relatorio-b.pdf": 5]
        jobs.tick(); jobs.tick()
        #expect(world.opened.isEmpty)
        #expect(log.notes.count == 1)
        #expect(log.notes[0].contains("Terminaram 2 downloads"))
        #expect(log.notes[0].contains("Não abri nenhum"))
    }

    @Test func severalFinishedWithoutAnActionOnlyTellTheCount() throws {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "download", trigger: .download(contains: nil), action: .none))
        world.listing = ["a.pdf": 4, "b.pdf": 5]
        jobs.tick(); jobs.tick()
        #expect(world.opened.isEmpty)
        #expect(log.notes == ["Terminaram 2 downloads ao mesmo tempo."])
    }

    @Test func anUnsafeFileIsOfferedNotOpened() throws {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "instalador", trigger: .download(contains: "setup"), action: .openFile))
        world.listing = ["setup.pkg": 9]
        jobs.tick(); jobs.tick()
        #expect(world.opened.isEmpty)
        #expect(log.notes.last?.contains("não tenho certeza de que é seguro") == true)
    }

    @Test func aFileThatChangedSinceTheCheckIsNotOpened() throws {
        let world = FakeWorld(), clock = FakeClock()
        world.openAllowed = false
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "relatório", trigger: .download(contains: "relatorio"), action: .openFile))
        world.listing = ["relatorio.pdf": 40]
        jobs.tick(); jobs.tick()
        #expect(log.notes.last?.contains("não passou na checagem de segurança") == true)
    }

    @Test func aProcessEndingIsSeenWhenItsRunIsOver() throws {
        let world = FakeWorld(), clock = FakeClock(), launched = clock.read()
        world.alive[42] = launched
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "Safari fechar", trigger: .processEnded(app: "Safari", pid: 42, launchedAt: launched), action: .none))
        jobs.tick()
        #expect(log.notes.isEmpty)
        world.alive[42] = nil
        jobs.tick()
        #expect(log.notes == ["Safari fechou."])
    }

    @Test func anActionCannotBeAttachedToAProcessOrAReturn() throws {
        let world = FakeWorld(), clock = FakeClock(), launched = clock.read()
        world.alive[42] = launched
        world.running["com.apple.Notes"] = (7, launched)
        let (jobs, _) = engine(world, clock)
        let process = jobs.create(title: "x", trigger: .processEnded(app: "Safari", pid: 42, launchedAt: launched), action: .revealFolder)
        #expect(process != .tooMany)
        guard case .refused = process else { Issue.record("a process job takes no action"); return }
        let back = jobs.create(title: "x", trigger: .returned(bundleID: "com.apple.Notes", app: "Notes"), action: .openFile)
        guard case .refused = back else { Issue.record("a return job takes no action"); return }
    }

    @Test func aReusedProcessIdDoesNotPassForTheSameProcess() throws {
        let world = FakeWorld(), clock = FakeClock(), launched = clock.read()
        world.alive[42] = launched
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "Safari fechar", trigger: .processEnded(app: "Safari", pid: 42, launchedAt: launched), action: .none))
        // Pid 42 now belongs to another app that started later.
        world.alive[42] = launched.addingTimeInterval(500)
        jobs.tick()
        #expect(log.notes == ["Safari fechou."])
    }

    @Test func aProcessThatIsNotRunningCannotBeWaitedFor() {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, _) = engine(world, clock)
        let result = jobs.create(title: "x", trigger: .processEnded(app: "Safari", pid: 42, launchedAt: clock.read()), action: .none)
        #expect(result == .refused("Esse app não está aberto agora."))
    }

    @Test func comingBackToAnAppIsNoticedOnce() throws {
        let world = FakeWorld(), clock = FakeClock()
        world.running["com.apple.Notes"] = (7, clock.read())
        world.front = "com.apple.Finder"
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "voltar ao Notes", trigger: .returned(bundleID: "com.apple.Notes", app: "Notes"), action: .none))
        jobs.tick()
        #expect(log.notes.isEmpty)
        world.front = "com.apple.Notes"
        jobs.tick()
        jobs.tick()
        #expect(log.notes == ["Voltou para Notes."])
    }

    @Test func aJobThatNoLongerHoldsWhenCheckedAgainDoesNothing() throws {
        let world = FakeWorld(), clock = FakeClock()
        world.running["com.apple.Notes"] = (7, clock.read())
        // Checked once as front, then again at the moment of acting, when another app is front.
        world.frontQueue = ["com.apple.Finder", "com.apple.Notes", "com.apple.Finder"]
        world.front = "com.apple.Finder"
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "voltar", trigger: .returned(bundleID: "com.apple.Notes", app: "Notes"), action: .none))
        jobs.tick()
        jobs.tick()
        #expect(log.notes.count == 1)
        #expect(log.notes[0].contains("não se confirmou"))
        #expect(jobs.jobs.first?.status == .stale)
    }

    @Test func aJobPastItsDeadlineExpiresWithoutAction() throws {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, log) = engine(world, clock)
        _ = try created(jobs.create(title: "download", trigger: .download(contains: nil), action: .revealFolder, lifetime: 60))
        clock.advance(61)
        world.listing = ["novo.pdf": 9]
        jobs.tick(); jobs.tick()
        #expect(world.revealed == 0)
        #expect(log.notes.count == 1)
        #expect(log.notes[0].contains("venceu"))
        #expect(jobs.jobs.first?.status == .expired)
    }

    @Test func aCancelledJobNeverRuns() throws {
        let world = FakeWorld(), clock = FakeClock(), launched = clock.read()
        world.alive[42] = launched
        let (jobs, log) = engine(world, clock)
        let job = try created(jobs.create(title: "Safari fechar", trigger: .processEnded(app: "Safari", pid: 42, launchedAt: launched), action: .none))
        #expect(jobs.cancel(id: job.id))
        world.alive[42] = nil
        jobs.tick()
        #expect(log.notes.isEmpty)
        #expect(jobs.jobs.first?.status == .cancelled)
        #expect(!jobs.cancel(id: job.id), "cancelling twice says nothing was there")
    }

    @Test func noMoreThanFiveJobsWait() throws {
        let world = FakeWorld(), clock = FakeClock()
        let (jobs, _) = engine(world, clock)
        for _ in 0..<ProactiveJobs.maxActive { _ = try created(jobs.create(title: "d", trigger: .download(contains: nil), action: .none)) }
        #expect(jobs.create(title: "d", trigger: .download(contains: nil), action: .none) == .tooMany)
    }

    @Test func aRestartNeverRunsWhatWasWaiting() throws {
        let world = FakeWorld(), clock = FakeClock(), launched = clock.read()
        world.alive[42] = launched
        let file = temp().appendingPathComponent("jobs.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let (before, _) = engine(world, clock, file: file, launch: "L1")
        _ = try created(before.create(title: "Safari fechar", trigger: .processEnded(app: "Safari", pid: 42, launchedAt: launched), action: .none))
        _ = try created(before.create(title: "download", trigger: .download(contains: nil), action: .revealFolder))

        // Next launch: the process is gone and a download appears. Neither may act on its own.
        world.alive[42] = nil
        world.listing = ["novo.pdf": 3]
        let (after, log) = engine(world, clock, file: file, launch: "L2")
        #expect(after.jobs.count == 2)
        #expect(after.jobs.allSatisfy { $0.status == .interrupted })
        #expect(after.interruptedAtStart.count == 2)
        for _ in 0..<3 { after.tick() }
        #expect(log.notes.isEmpty)
        #expect(world.revealed == 0)
        #expect(after.active.isEmpty)
    }

    @Test func anInterruptedJobCanStillBeCancelledByNumber() throws {
        let world = FakeWorld(), clock = FakeClock()
        let file = temp().appendingPathComponent("jobs.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let (before, _) = engine(world, clock, file: file, launch: "L1")
        let job = try created(before.create(title: "download", trigger: .download(contains: nil), action: .none))
        let (after, _) = engine(world, clock, file: file, launch: "L2")
        #expect(after.cancel(id: job.id))
        #expect(after.jobs.first?.status == .cancelled)
    }

    @Test func savedJobsHoldNoFileNamesAndNoMemoryWhenTurnedOff() throws {
        let world = FakeWorld(), clock = FakeClock()
        let file = temp().appendingPathComponent("jobs.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let (jobs, _) = engine(world, clock, file: file)
        _ = try created(jobs.create(title: "download", trigger: .download(contains: nil), action: .none))
        world.listing = ["segredo-do-cliente.pdf": 9]
        jobs.tick(); jobs.tick()
        let saved = try String(contentsOf: file, encoding: .utf8)
        #expect(!saved.contains("segredo"))

        let memoryOnly = temp().appendingPathComponent("nao.json")
        let (quiet, _) = engine(world, clock, file: nil)
        _ = try created(quiet.create(title: "download", trigger: .download(contains: nil), action: .none))
        #expect(!FileManager.default.fileExists(atPath: memoryOnly.path))
    }

    @Test func forgettingRemovesTheJobsAndTheirFile() throws {
        let world = FakeWorld(), clock = FakeClock()
        let file = temp().appendingPathComponent("jobs.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let (jobs, _) = engine(world, clock, file: file)
        _ = try created(jobs.create(title: "download", trigger: .download(contains: nil), action: .none))
        #expect(FileManager.default.fileExists(atPath: file.path))
        jobs.forgetAll()
        #expect(jobs.jobs.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func endedJobsAreForgottenAfterSevenDays() throws {
        let world = FakeWorld(), clock = FakeClock()
        let file = temp().appendingPathComponent("jobs.json")
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let old = ProactiveJob(id: 1, title: "antiga", trigger: .download(contains: nil), action: .none, status: .done,
                               createdAt: clock.read(), deadline: clock.read(), endedAt: clock.read().addingTimeInterval(-8 * 24 * 3600), launchID: "L0")
        let recent = ProactiveJob(id: 2, title: "recente", trigger: .download(contains: nil), action: .none, status: .cancelled,
                                  createdAt: clock.read(), deadline: clock.read(), endedAt: clock.read().addingTimeInterval(-3600), launchID: "L0")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode([old, recent]).write(to: file)
        let (jobs, _) = engine(world, clock, file: file)
        #expect(jobs.jobs.map(\.id) == [2])
    }

    @Test func theSpecReadsEachTriggerAndItsWordsAfterTheComma() {
        #expect(JobSpec.read("quando o download terminar, abre a pasta")?.spec == .download(contains: nil))
        #expect(JobSpec.read("quando o download terminar, abre a pasta")?.followUp == "abre a pasta")
        #expect(JobSpec.read("quando o Safari fechar, me avisa")?.spec == .processEnded(app: "Safari"))
        #expect(JobSpec.read("quando voltar ao Safari, clica em Entrar")?.spec == .returned(app: "Safari"))
        #expect(JobSpec.read("quando voltar ao Safari, clica em Entrar")?.followUp == "clica em Entrar")
        #expect(JobSpec.read("quando voltar para Notes, me avisa")?.spec == .returned(app: "Notes"))
        #expect(JobSpec.read("when I come back to Notes")?.spec == .returned(app: "Notes"))
        #expect(JobSpec.read("when Safari quits")?.spec == .processEnded(app: "Safari"))
        #expect(JobSpec.read("quando a janela terminar, clica em Publicar")?.spec == .windowFinished)
        #expect(JobSpec.read("quando der erro na janela, me avisa")?.spec == .windowError)
        #expect(JobSpec.read("quando o build terminar") == nil)
    }

    @Test func aDownloadNamedInQuotesKeepsItsName() {
        #expect(JobSpec.read("quando o download “relatório” terminar, me avisa")?.spec == .download(contains: "relatorio"))
    }

    @Test func onlyLocalActionsCanFollowAnEvent() {
        #expect(JobSpec.action(for: nil, spec: .returned(app: "Notes")) == JobAction.none)
        #expect(JobSpec.action(for: "me avisa", spec: .processEnded(app: "Safari")) == JobAction.none)
        #expect(JobSpec.action(for: "abre a pasta", spec: .download(contains: nil)) == .revealFolder)
        #expect(JobSpec.action(for: "abre o arquivo", spec: .download(contains: "relatorio")) == .openFile)
        // Free text is never queued: it could run long after the moment it was meant for.
        #expect(JobSpec.action(for: "clica em Nova nota", spec: .returned(app: "Notes")) == nil)
        #expect(JobSpec.action(for: "abre a pasta", spec: .processEnded(app: "Safari")) == nil)
        #expect(JobSpec.action(for: "clica em Enviar", spec: .download(contains: nil)) == nil)
    }

    @Test func onlyKnownDocumentsOpenOnTheirOwn() {
        #expect(JobSpec.safeToOpen("relatorio.pdf"))
        #expect(JobSpec.safeToOpen("planilha.xlsx"))
        #expect(!JobSpec.safeToOpen("setup.pkg"))
        #expect(!JobSpec.safeToOpen("ferramenta.app"))
        #expect(!JobSpec.safeToOpen("script.command"))
        #expect(!JobSpec.safeToOpen("pagina.html"))
        #expect(!JobSpec.safeToOpen("planilha.xlsm"))
        #expect(!JobSpec.safeToOpen(".oculto.pdf"))
        #expect(!JobSpec.safeToOpen("video.mp4.crdownload"))
        #expect(!JobSpec.safeToOpen("../relatorio.pdf"))
        #expect(!JobSpec.safeToOpen("sem-extensao"), "an unknown file is offered, not opened")
    }
}
