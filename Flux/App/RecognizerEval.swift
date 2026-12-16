#if DEBUG
import Foundation

/// Debug builds only. Compares recognizers on a folder of recordings:
///   Flux --headless --eval <folder>
/// The folder holds WAV files and a `manifest.tsv` with one `file<TAB>what was said` line each.
enum RecognizerEval {
    static func run(folder: String) async {
        let root = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
        guard let manifest = try? String(contentsOf: root.appendingPathComponent("manifest.tsv"), encoding: .utf8) else {
            print("No manifest.tsv in \(root.path)")
            return
        }
        let items: [(file: String, said: String, samples: [Float])] = manifest.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard parts.count == 2, let samples = try? Recorder.loadFile(root.appendingPathComponent(parts[0])) else { return nil }
            return (parts[0], parts[1], samples)
        }
        // FLUX_EVAL="repo|pt,repo|auto" picks other models; any repo mlx-audio-swift can load works.
        let configurations: [(repo: String, language: String?)] = ProcessInfo.processInfo.environment["FLUX_EVAL"].map { list in
            list.split(separator: ",").map { entry in
                let parts = entry.split(separator: "|").map(String.init)
                return (parts[0], parts.count > 1 && parts[1] != "auto" ? parts[1] : nil)
            }
        } ?? [
            (SpeechRecognizer.apple.rawValue, "pt"),
            (SpeechRecognizer.parakeet.rawValue, nil), (SpeechRecognizer.whisperTurbo.rawValue, nil),
            (SpeechRecognizer.whisperTurbo.rawValue, "pt")
        ]
        print("\(items.count) recordings")
        for (repo, language) in configurations {
            let engine = SpeechEngine()
            let apple = repo == SpeechRecognizer.apple.rawValue
            if apple { AppIndex.shared.refresh() }
            func hear(_ samples: [Float]) async -> String {
                if apple { return (try? await LiveEar.transcribe(samples, language: language, hints: AppIndex.shared.hints)) ?? "" }
                return (try? await engine.transcribe(samples, recognizerRepo: repo, language: language)) ?? ""
            }
            _ = await hear([Float](repeating: 0, count: 16_000))
            var errors = 0, wordCount = 0, seconds = 0.0, misses: [String] = []
            var groups: [String: (errors: Int, words: Int)] = [:]
            for item in items {
                let started = Date()
                let heard = await hear(item.samples)
                seconds += Date().timeIntervalSince(started)
                let expected = words(item.said)
                let distance = editDistance(expected, words(heard))
                errors += distance
                wordCount += expected.count
                if distance > 0 { misses.append("   \(item.file): \(heard.prefix(80))") }
                let group = item.file.split(separator: "-").dropFirst().joined(separator: "-").replacingOccurrences(of: ".wav", with: "")
                groups[group, default: (0, 0)].errors += distance
                groups[group, default: (0, 0)].words += expected.count
            }
            print(String(format: "%@ %@  WER %.1f%%  %.0f ms per clip", repo, language ?? "auto",
                         100 * Double(errors) / Double(max(wordCount, 1)), 1000 * seconds / Double(max(items.count, 1))))
            print("   " + groups.keys.sorted().map { key in
                String(format: "%@ %.0f%%", key, 100 * Double(groups[key]!.errors) / Double(max(groups[key]!.words, 1)))
            }.joined(separator: " · "))
            if ProcessInfo.processInfo.environment["FLUX_EVAL_MISSES"] != nil { misses.forEach { print($0) } }
            await engine.unload()
        }
    }

    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty }
    }

    static func editDistance(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty else { return b.count }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previous = row[0]
            row[0] = i
            for j in stride(from: 1, through: b.count, by: 1) {
                let current = row[j]
                row[j] = a[i - 1] == b[j - 1] ? previous : min(previous, row[j], row[j - 1]) + 1
                previous = current
            }
        }
        return row[b.count]
    }
}
#endif
