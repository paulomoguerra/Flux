import Foundation
import CoreGraphics
import ImageIO

/// A history shortcut can be delivered even when the browser has no previous page.
/// Compare only the document's own location or title, never clocks or changing content.
struct PageLocation {
    let window: Int
    private let title: Int?
    private let address: Int?

    init?(window: Int, title: String, address: String?) {
        func fingerprint(_ raw: String?) -> Int? {
            let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return text.isEmpty ? nil : text.hashValue
        }
        self.window = window
        self.title = fingerprint(title)
        self.address = fingerprint(address)
        if self.title == nil && self.address == nil { return nil }
    }

    func changed(to next: Self) -> Bool {
        guard window == next.window else { return false }
        if let address, let other = next.address { return address != other }
        guard let title, let other = next.title else { return false }
        return title != other
    }
}

/// A page is identified by the active window, its document metadata and its viewport.
/// Only transient content hashes and relative Y positions are needed for verification.
struct PageViewport {
    enum Movement: Equatable { case requested, opposite, stationary, changed, unknown }
    enum Feedback: Equatable {
        case moved(down: Bool), stationary(down: Bool), changed, unavailable, refused, uncertain

        var succeeded: Bool { if case .moved = self { true } else { false } }
        func message(pt: Bool) -> String {
            switch self {
            case .moved(let down):
                return pt ? "Rolei a página para \(down ? "baixo" : "cima")." : "Scrolled the page \(down ? "down" : "up")."
            case .stationary(let down):
                return pt ? "A página não se moveu. Talvez já esteja no \(down ? "fim" : "início")." : "The page didn't move. It may already be at the \(down ? "bottom" : "top")."
            case .changed: return pt ? "A janela ou a página mudou. Parei." : "The window or page changed. I stopped."
            case .unavailable: return pt ? "Não encontrei a área da página para rolar." : "I couldn't locate the page content."
            case .refused: return pt ? "O navegador recusou a rolagem dessa página." : "The browser refused to scroll this page."
            case .uncertain: return pt ? "Não consegui confirmar se a página se moveu." : "I couldn't verify that the page moved."
            }
        }
        var outcome: ToolOutcome {
            .init(text: (succeeded ? "" : "Could not scroll: ") + message(pt: false), pageScroll: self)
        }
    }

    let row: Int
    private let page: Int
    private let size: CGSize
    private let positions: [Int: [Int]]
    let editing: Bool

    init?(elements: [[String: Any]], title: String) {
        typealias Node = [String: Any]
        func index(_ node: Node, _ key: String = "element_index") -> Int? { (node[key] as? NSNumber)?.intValue }
        func frame(_ node: Node) -> CGRect? {
            guard let box = node["frame"] as? Node,
                  let x = box["x"] as? NSNumber, let y = box["y"] as? NSNumber,
                  let w = (box["w"] ?? box["width"]) as? NSNumber, let h = (box["h"] ?? box["height"]) as? NSNumber else { return nil }
            return CGRect(x: x.doubleValue, y: y.doubleValue, width: w.doubleValue, height: h.doubleValue)
        }
        guard !elements.contains(where: { ["AXMenu","AXSheet","AXDialog","AXSystemDialog"].contains($0["role"] as? String ?? "") }) else { return nil }
        let areas = elements.compactMap { node -> (Node, CGRect)? in
            guard node["role"] as? String == "AXWebArea", let rect = frame(node),
                  rect.width >= 160, rect.height >= 100, node["enabled"] as? Bool != false else { return nil }
            return (node, rect)
        }.sorted { $0.1.width * $0.1.height > $1.1.width * $1.1.height }
        guard let (document, viewport) = areas.first, let root = index(document) else { return nil }
        if areas.count > 1, areas[1].1.width * areas[1].1.height > viewport.width * viewport.height * 0.88,
           index(areas[1].0, "parent_index") != root { return nil }
        row = root
        size = viewport.size
        var identity = Hasher()
        for value in [title, document["url"] as? String ?? "", document["title"] as? String ?? ""] { identity.combine(value) }
        page = identity.finalize()
        editing = elements.contains { node in
            node["focused"] as? Bool == true &&
                ["AXTextArea","AXTextField","AXSearchField","AXComboBox","AXSecureTextField"].contains(node["role"] as? String ?? "")
        }
        var inside: Set<Int> = [root]
        var points: [Int:[Int]] = [:]
        for node in elements {
            guard let parent = index(node, "parent_index"), inside.contains(parent), let child = index(node) else { continue }
            inside.insert(child)
            guard let role = node["role"] as? String,
                  ["AXHeading","AXLink","AXStaticText","AXImage","AXButton","AXListItem","AXParagraph"].contains(role),
                  let bounds = frame(node), bounds.width > 0 else { continue }
            let strings = ["label","title","description","value"].compactMap { node[$0] as? String }
            guard let text = strings.first(where: { !$0.isEmpty }) else { continue }
            var mark = Hasher()
            mark.combine(role)
            mark.combine(text.prefix(240))
            // Chromium clips off-screen elements to 1 px. Keeping their boundary position
            // lets a whole page jump be measured even with no overlapping visible text.
            let y = min(viewport.height, max(0, bounds.midY - viewport.minY))
            points[mark.finalize(), default: []].append(Int(y.rounded()))
        }
        positions = points
    }

    func movement(to next: Self, down: Bool) -> Movement {
        guard page == next.page, size == next.size else { return .changed }
        var same = 0, forward = 0, backward = 0
        for (key, old) in positions where old.count == 1 {
            guard let new = next.positions[key], new.count == 1 else { continue }
            let delta = (old[0] - new[0]) * (down ? 1 : -1)
            if delta > 3 { forward += 1 }
            else if delta < -3 { backward += 1 }
            else if old[0] > 2 && old[0] < Int(size.height) - 2 { same += 1 }
        }
        if forward >= 2 && forward > 2 * backward { return .requested }
        if backward >= 2 && backward > 2 * forward { return .opposite }
        if same >= 2 && forward == 0 && backward == 0 && positions == next.positions { return .stationary }
        return .unknown
    }
}

/// Some Chromium history transitions leave only the tab and address bar in AX.
/// Compare the inner page locally, away from browser chrome. Never emit image data.
struct PageMotion {
    private static let width = 80, height = 144
    private let rows: [[UInt8]]

    init?(png: Data) {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let crop = image.cropping(to: CGRect(x: CGFloat(image.width) * 0.10, y: CGFloat(image.height) * 0.25,
                                                   width: CGFloat(image.width) * 0.80, height: CGFloat(image.height) * 0.70)) else { return nil }
        let w = Self.width, h = Self.height
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let ptr = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        rows = (0..<h).map { Array(UnsafeBufferPointer(start: ptr + $0*w, count: w)) }
    }

    func moved(to next: Self, down: Bool) -> Bool {
        // Enough textured rows must move together; a flashing caret or moving cursor cannot qualify.
        let h = Self.height, w = Self.width
        var votes = Array(repeating: 0, count: h)
        for y in stride(from: 2, to: h - 2, by: 2) {
            let row = rows[y]
            func error(_ other: [UInt8]) -> Int {
                var distance = 0
                for x in stride(from: 0, to: w, by: 2) {
                    distance += abs(Int(row[x]) - Int(other[x]))
                }
                return distance
            }
            let baseline = error(next.rows[y])
            guard baseline > 98, Int(row.max() ?? 0) - Int(row.min() ?? 0) > 10 else { continue }
            let last = min(h * 3 / 4, down ? y : h - y - 1)
            guard last >= 2 else { continue }
            var best = baseline, match = 0
            for shift in 2...last {
                let delta = error(next.rows[y + (down ? -shift : shift)])
                if delta < best { best = delta; match = shift }
            }
            if match > 0 && best * 2 < baseline {
                for candidate in (match-1)...(match+1) { votes[candidate] += 1 }
            }
        }
        return (votes.max() ?? 0) >= 3
    }
}
