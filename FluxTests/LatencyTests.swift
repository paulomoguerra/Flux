import Foundation
import Testing
@testable import Flux

/// Run this suite on its own for comparative timings. Never assert absolute timings on a shared machine.
@Suite(.serialized) struct LatencyTests {
    private func measure(_ name: String, _ body: () -> Int) {
        let expected = body()
        var times = [Double]()
        for _ in 0..<15 {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = body()
            times.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6)
            #expect(result == expected)
        }
        times.sort()
        print(String(format: "FLUX_PERF %@ median %.3f ms p90 %.3f ms", name, times[7], times[13]))
    }

    @Test func localWork() {
        let skills = SkillLibrary.fitting(SkillLibrary.builtIn, app: "Brave Browser", title: "Aula - YouTube - Brave")
        let requests = ["muda a qualidade para 720p", "ativa as legendas", "aumenta o brilho", "vai em favoritos"]
        #expect(requests.compactMap { Skill.find($0, in: skills) }.count == 3)
        measure("four-skill-lookups") { requests.compactMap { Skill.find($0, in: skills) }.count }

        let labels = (1...300).map { "Aula de piano número \($0) com exercícios, \($0 + 1) minutos" }
        let tree = labels.enumerated().map { "- [\($0.offset)] AXLink \"\($0.element)\" [actions=[press]]" }.joined(separator: "\n")
        let elements: [[String: Any]] = labels.enumerated().map {
            ["element_index": $0.offset, "role": "AXLink", "title": $0.element, "actions": ["AXPress"]]
        }
        #expect(TreeParser.parse(tree, elements: elements).controls.count == 300)
        measure("read-300-links") { TreeParser.parse(tree, elements: elements).controls.count }

        let controls = labels.enumerated().map {
            Screen.Control(row: $0.offset, role: "Link", label: $0.element, frame: CGRect(x: 20, y: $0.offset * 60, width: 400, height: 50))
        }
        let screen = Screen(app: "Brave Browser", title: "Aula - YouTube - Brave", controls: controls)
        #expect(Pointing.target(in: "clica no segundo vídeo", on: screen)?.row == 1)
        measure("second-video") { Pointing.target(in: "clica no segundo vídeo", on: screen)?.row ?? -1 }
    }
}
