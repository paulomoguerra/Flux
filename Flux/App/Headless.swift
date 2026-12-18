#if DEBUG
import AppKit

/// Debug builds only. Drives full turns without the interface or a microphone, so the loop can be checked from a terminal:
///   FLUX_ONLY_APP=<bundle id> Flux --headless --profile NAME --text "Abre a calculadora" [--audio command.wav] [--yes | --approve N] [--speak] [--fresh] [--learn] [--share] [--brain claude|codex|local] [--first] [--stop-after seconds]
/// A run has its own profile (`--profile NAME`, or `Headless` when none is named), so it never reads or writes the real preferences
/// or files. Inputs act only on the app named by FLUX_ONLY_APP, and never on the real desktop. `--fresh` clears only that profile.
enum Headless {
    static func run() -> Never {
        // Without a profile of its own, a run would use the real preferences and files, so it stops before touching either.
        guard let profile = Paths.profile, !profile.isEmpty, !profile.hasPrefix("-"),
              Paths.supportDirectory.lastPathComponent == "Flux-\(profile)" else {
            print("Headless: use --profile NAME (not a flag) or leave it out for the Headless profile. The real Flux profile is never used by a test run.")
            exit(2)
        }
        let arguments = Array(CommandLine.arguments.dropFirst())
        var inputs: [(kind: String, value: String)] = []
        var index = 0
        var confirm = false
        var approvals: Int?
        var speak = false
        var brain: OnDemandBrain?
        var recognizer = SpeechRecognizer.parakeet
        var roundTrips: [String] = []
        var stopAfter: Double?
        var meanwhile: String?
        while index < arguments.count {
            let flag = arguments[index]
            let value = index + 1 < arguments.count ? arguments[index + 1] : ""
            switch flag {
            case "--text": inputs.append(("text", value)); index += 1
            case "--audio": inputs.append(("audio", value)); index += 1
            case "--roundtrip": roundTrips.append(value); index += 1
            case "--yes": confirm = true
            case "--approve": approvals = Int(value); index += 1
            case "--speak": speak = true
            case "--recognizer":
                recognizer = ["whisper": .whisperTurbo, "apple": .apple, "cohere": .cohere, "nano": .cohereNano][value] ?? .parakeet
                index += 1
            case "--meanwhile": meanwhile = value; index += 1
            case "--stop-after": stopAfter = Double(value); index += 1
            case "--brain":
                brain = ["claude": .claudeCode, "codex": .codex, "local": .local][value]
                index += 1
            default: break
            }
            index += 1
        }

        // Inputs act only on the test app. Without FLUX_ONLY_APP there is nothing to act on, so the real desktop is never used.
        if !(inputs.isEmpty && roundTrips.isEmpty), ProcessInfo.processInfo.environment["FLUX_ONLY_APP"] == nil {
            print("Headless: inputs need FLUX_ONLY_APP=<bundle id of the test app>. A test never acts on the real desktop.")
            exit(2)
        }

        // Offline speaker evaluation never stores a profile or forwards a command.
        if let at = arguments.firstIndex(of: "--speaker-eval"), at + 1 < arguments.count {
            let folder = URL(fileURLWithPath: arguments[at + 1], isDirectory: true)
            Task {
                do {
                    let engine = SpeechEngine()
                    var refs: [[Float]] = []
                    for index in 0..<3 {
                        let audio = try Recorder.loadFile(folder.appendingPathComponent("user\(index).wav"))
                        refs.append(contentsOf: try await engine.speakerVectors(audio, enrolling: true))
                    }
                    let profile = try SpeakerProfile(refs)
                    let store = VoiceProfileStore(account: "synthetic-test-" + UUID().uuidString)
                    defer { try? store.delete() }
                    try store.save(profile)
                    guard try store.load() == profile else { throw SpeakerProfile.Problem.storage }
                    let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
                    for file in files.sorted(by: { $0.path < $1.path }) where file.pathExtension == "wav" {
                        let audio = try Recorder.loadFile(file)
                        let now = Date()
                        let vectors = (try? await engine.speakerVectors(audio)) ?? []
                        print(file.lastPathComponent, vectors.map { String(format: "%.3f", profile.score($0)) },
                              profile.accepts(vectors, strict: false), profile.accepts(vectors, strict: true),
                              Int(Date().timeIntervalSince(now) * 1000))
                        fflush(stdout)
                    }
                    exit(0)
                } catch { print("Speaker evaluation failed", error); exit(1) }
            }
            RunLoop.main.run()
        }

        if let at = arguments.firstIndex(of: "--eval"), at + 1 < arguments.count {
            Task {
                await RecognizerEval.run(folder: arguments[at + 1])
                exit(0)
            }
            RunLoop.main.run()
        }

        if let at = arguments.firstIndex(of: "--eval-make"), at + 1 < arguments.count {
            Task {
                await RecognizerEval.make(folder: arguments[at + 1])
                exit(0)
            }
            RunLoop.main.run()
        }

        if arguments.contains("--check-decisions") {
            Task {
                for prompt in ["Tira o vídeo do full screen.", "Rola para baixo", "Por que ele não consegue sair da tela cheia?", "Quanto é 4 vezes 8?", "Clica no botão Arquivo"] {
                    do {
                        print(try await DecisionsAPI.shared.choose(prompt))
                    } catch DecisionsAPI.Failure.status(let code) {
                        print("Decisions HTTP", code)
                        exit(1)
                    } catch {
                        print("Decisions check failed", type(of: error))
                        exit(1)
                    }
                }
                exit(0)
            }
            RunLoop.main.run()
        }

        if arguments.contains("--bench") {
            Task {
                await BrainBench.run(verbose: arguments.contains("-v"))
                exit(0)
            }
            RunLoop.main.run()
        }

        // `--system brightness 60`: one Mac control, to check it by itself.
        if let at = arguments.firstIndex(of: "--system"), at + 1 < arguments.count {
            let what = arguments[at + 1], how = at + 2 < arguments.count ? arguments[at + 2] : ""
            Task {
                print(await SystemControl.run(what, how) ?? "done")
                exit(0)
            }
            RunLoop.main.run()
        }

        Task { @MainActor in
            let settings = AppSettings.shared
            print("PROFILE \(profile) support=\(Paths.supportDirectory.path)")
            if let only = Toolbox.onlyApp {
                let running = !NSRunningApplication.runningApplications(withBundleIdentifier: only).isEmpty
                // With no fixture running, nothing can be acted on: the turns still run, and the harness checks that no action happened.
                print("FIXTURE \(only) running=\(running)")
            }
            // Test runs keep their own vault and never touch the real one.
            settings.vaultPath = Paths.supportDirectory.appendingPathComponent("HeadlessVault").path
            if arguments.contains("--fresh") {
                // Only this pinned test profile: its own vault, conversation, task and automation records. Nothing outside it.
                try? FileManager.default.removeItem(at: settings.vaultURL)
                for file in ["conversation.json", "trail.json", "tasks.json", "agent-session.json"] {
                    try? FileManager.default.removeItem(at: Paths.supportDirectory.appendingPathComponent(file))
                }
                try? FileManager.default.removeItem(at: Paths.supportDirectory.appendingPathComponent("Automations/jobs.json"))
            }
            settings.speakReplies = speak
            // Nothing from the real Mac is read: no Apple data, no activity tracking and no telemetry, unless a test names it.
            settings.appleData = arguments.contains("--apple-data")
            settings.shareTelemetry = false
            settings.keepWarm = false
            settings.askBeforeDelegating = true
            settings.recognizer = recognizer
            if let brain { settings.onDemand = brain }
            if let folder = ProcessInfo.processInfo.environment["FLUX_TEST_WORKSPACE"], Toolbox.onlyApp != nil {
                settings.workspacePath = folder
                settings.shareContext = arguments.contains("--share")
                settings.fastDecisions = arguments.contains("--fast-decisions")
                settings.rememberThings = arguments.contains("--remember")
                settings.trackActivity = false
                settings.keepJournal = arguments.contains("--remember")
                // Learning is off unless a demonstration asks for it.
                settings.learnSkills = arguments.contains("--learn")
                // Task memory is left as the profile has it, unless a run names it: --task-memory or --remember turn it on, --no-task-memory off.
                if arguments.contains("--no-task-memory") { settings.taskMemory = false }
                else if arguments.contains("--task-memory") || arguments.contains("--remember") { settings.taskMemory = true }
                print("MODE share=\(settings.shareContext) taskMemory=\(settings.taskMemory) keepJournal=\(settings.keepJournal) learn=\(settings.learnSkills) appleData=\(settings.appleData)")
                settings.userName = "Test"
                settings.modelEffort = .low
                // The one a person gets when they choose Claude, and not the cheapest.
                settings.claudeModel = arguments.firstIndex(of: "--claude-model").flatMap { ClaudeModel(rawValue: arguments[$0 + 1]) } ?? .sonnet
                settings.codexModel = arguments.contains("--luna") ? .luna : arguments.firstIndex(of: "--codex-model").flatMap { CodexModel(rawValue: arguments[$0 + 1]) } ?? .terra
            }
            settings.firstBrain = arguments.contains("--first") ? .onDemand : .fast

            let conductor = Conductor.shared
            conductor.autoConfirm = confirm
            conductor.autoApprovals = approvals
            conductor.start()

            for text in roundTrips {
                let started = Date()
                let heard = await conductor.speechRoundTrip(text)
                print(String(format: "ROUNDTRIP %.2fs (speak %.2fs)  said: %@  heard: %@",
                             Date().timeIntervalSince(started), conductor.lastSynthesisSeconds, text, heard))
            }

            var printed = 0
            @MainActor func flush() {
                while printed < conductor.transcript.count {
                    let entry = conductor.transcript[printed]
                    print("[\(entry.kind)] \(entry.text)")
                    printed += 1
                }
            }
            for input in inputs {
                let started = Date()
                if input.kind == "audio" {
                    guard let samples = try? Recorder.loadFile(URL(fileURLWithPath: input.value)), !samples.isEmpty else {
                        print("Could not read \(input.value)")
                        continue
                    }
                    conductor.hear(samples)
                } else {
                    Trace.start("text input")
                    conductor.submit(input.value)
                }
                if let words = meanwhile {
                    meanwhile = nil
                    while conductor.phase.isBusy, !conductor.takesAdditions { try? await Task.sleep(for: .milliseconds(20)) }
                    conductor.submit(words)
                }
                if let stopAfter {
                    try? await Task.sleep(for: .seconds(stopAfter))
                    conductor.stopEverything()
                    print("— stop pressed after \(stopAfter)s")
                }
                try? await Task.sleep(for: .milliseconds(300))
                while conductor.phase.isBusy || arguments.contains("--watch") && (conductor.isWatching || CodeThreads.shared.isFollowing) {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                flush()
                let first = conductor.lastResponseSeconds.map { String(format: "%.2f", $0) } ?? "–"
                print(String(format: "— turn %.1fs, first response %@s", Date().timeIntervalSince(started), first))
            }
            conductor.shutdownProviders()
            Diagnostics.finish()
            exit(0)
        }
        RunLoop.main.run()
        exit(0)
    }
}
#endif
