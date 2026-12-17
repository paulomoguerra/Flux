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
        /// The wheel went out and the Mac was too slow, or the user too quick, to watch it arrive.
        case unseen(down: Bool)

        var succeeded: Bool { switch self { case .moved, .unseen: true; default: false } }
        func message(pt: Bool) -> String {
            switch self {
            case .moved(let down):
                return pt ? "Rolei a página para \(down ? "baixo" : "cima")." : "Scrolled the page \(down ? "down" : "up")."
            case .unseen(let down): return ViewScroll.unseen(down: down).message(pt: pt)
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
    private let address: Int
    private let size: CGSize
    private let positions: [Int: [Int]]
    let editing: Bool
    /// Shorts, Reels and the like show one video at a time: scrolling goes to the next one, which is another address.
    let isOneAtATime: Bool
    /// Wheel notches of 80 points that move most of a screen and keep the last lines in sight, so nothing is skipped.
    var oneScreen: Int { Self.notches(height: size.height) }
    static func notches(height: CGFloat) -> Int { min(14, max(4, Int(height * 0.8 / 80))) }

    /// Too little text to tell by it whether the page moved, as in a wall of pictures.
    var isMostlyPictures: Bool { positions.filter { $0.value.count == 1 }.count < 3 }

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
        address = (document["url"] as? String ?? "").hashValue
        let path = URL(string: document["url"] as? String ?? "").map { "\($0.host ?? "")\($0.path)" } ?? ""
        isOneAtATime = path.range(of: #"youtube\.com/shorts/|instagram\.com/reels?/|tiktok\.com/(?:@[^/]+/video/|foryou|$)|facebook\.com/reel/"#, options: .regularExpression) != nil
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
        guard size == next.size else { return .changed }
        // The title alone changes with a new notification; another video has another address.
        if page != next.page, !(isOneAtATime && next.isOneAtATime && address == next.address) { return isOneAtATime && next.isOneAtATime ? .requested : .changed }
        var same = 0, forward = 0, backward = 0, gone = 0
        for (key, old) in positions where old.count == 1 {
            guard let new = next.positions[key], new.count == 1 else { gone += 1; continue }
            let delta = (old[0] - new[0]) * (down ? 1 : -1)
            if delta > 3 { forward += 1 }
            else if delta < -3 { backward += 1 }
            else if old[0] > 2 && old[0] < Int(size.height) - 2 { same += 1 }
        }
        if forward >= 2 && forward > 2 * backward { return .requested }
        if backward >= 2 && backward > 2 * forward { return .opposite }
        // The clock of a video or a new notification changes one or two texts on a page that is standing still. More than that may be a
        // list that moved on beside a menu that did not, and then nobody knows.
        if same >= 2 && forward == 0 && backward == 0 && gone <= 2 { return .stationary }
        return .unknown
    }
}

/// Where the texts of a window are, to tell whether a scroll in any app really moved something.
struct TextPositions {
    private let places: [Int: [Int]]

    init(elements: [[String: Any]]) {
        var places: [Int: [Int]] = [:]
        for node in elements {
            guard let role = node["role"] as? String, !["AXWindow", "AXMenuBar", "AXMenuBarItem", "AXMenuItem", "AXScrollBar", "AXScrollArea", "AXTextArea", "AXWebArea"].contains(role),
                  let box = node["frame"] as? [String: Any], let y = (box["y"] as? NSNumber)?.doubleValue,
                  let height = ((box["h"] ?? box["height"]) as? NSNumber)?.doubleValue, height > 2,
                  let text = ["value", "label", "title", "description"].compactMap({ node[$0] as? String }).first(where: { !$0.isEmpty }) else { continue }
            var mark = Hasher()
            mark.combine(role)
            mark.combine(text.prefix(240))
            places[mark.finalize(), default: []].append(Int((y + height / 2).rounded()))
        }
        self.places = places
    }

    /// At least four lines left and as many came.
    func isReplaced(by next: Self) -> Bool {
        let old = Set(places.keys), new = Set(next.places.keys)
        return old.subtracting(new).count >= 4 && new.subtracting(old).count >= 4
    }

    func movement(to next: Self, down: Bool) -> PageViewport.Movement {
        var forward = 0, backward = 0, same = 0, gone = 0
        for (key, old) in places where old.count == 1 {
            guard let new = next.places[key], new.count == 1 else { gone += 1; continue }
            let shift = (old[0] - new[0]) * (down ? 1 : -1)
            if shift > 3 { forward += 1 } else if shift < -3 { backward += 1 } else { same += 1 }
        }
        if forward >= 2, forward > 2 * backward { return .requested }
        if backward >= 2, backward > 2 * forward { return .opposite }
        // A long jump replaces every line of the list and leaves the toolbar where it was.
        if gone >= 4, gone > same { return .unknown }
        return same >= 2 && forward == 0 && backward == 0 && gone <= 1 ? .stationary : .unknown
    }
}

/// What came of a scroll outside of a browser.
enum ViewScroll: Equatable {
    case moved(down: Bool), stationary(down: Bool), uncertain
    /// As in `PageViewport.Feedback`.
    case unseen(down: Bool)

    var succeeded: Bool { switch self { case .moved, .unseen: true; default: false } }
    func message(pt: Bool) -> String {
        switch self {
        case .moved(let down): pt ? "Rolei para \(down ? "baixo" : "cima")." : "Scrolled \(down ? "down" : "up")."
        case .unseen(let down): pt ? "Mandei rolar para \(down ? "baixo" : "cima"), sem esperar para conferir." : "Sent the scroll \(down ? "down" : "up") without waiting to check."
        case .stationary(let down): pt ? "Nada se moveu. Talvez já esteja no \(down ? "fim" : "início")." : "Nothing moved. It may already be at the \(down ? "bottom" : "top")."
        case .uncertain: pt ? "Não consegui confirmar se a janela rolou." : "I couldn't verify that the window scrolled."
        }
    }
}

/// Some Chromium history transitions leave only the tab and address bar in AX.
/// Compare the inner page locally, away from browser chrome. Never emit image data.
struct PageMotion: Equatable {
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

    /// A good part of the rows changed. Lines of text in the place of other lines change few dots each.
    func differs(from next: Self) -> Bool {
        let changed = zip(rows, next.rows).filter { old, new in zip(old, new).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } > 50 }.count
        return changed * 100 >= rows.count * 15
    }

    /// Nearly every row is another: a jump longer than the window, which leaves nothing to follow.
    func isReplaced(by next: Self) -> Bool {
        let changed = zip(rows, next.rows).filter { old, new in zip(old, new).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } > 160 }.count
        return changed * 10 >= rows.count * 6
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
