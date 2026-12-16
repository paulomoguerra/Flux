import CoreGraphics
import Foundation
import ImageIO

/// Whether the place about to be clicked still looks the same in two pictures of one window.
/// Only the pixels around the click count. Anything doubtful is a no: looking again is cheaper than a click on the wrong thing.
enum ClickStability {
    /// The vision model returns fractions of the window. The driver clicks in screenshot
    /// pixels, while Accessibility and the overlay use absolute desktop points.
    struct Location {
        let pixel: CGPoint
        let screen: CGPoint

        init?(normalized p: CGPoint, pixels: CGSize, window: CGRect) {
            guard (0..<1).contains(p.x), (0..<1).contains(p.y), pixels.width > 0, pixels.height > 0,
                  window.width > 0, window.height > 0 else { return nil }
            pixel = CGPoint(x: p.x * pixels.width, y: p.y * pixels.height)
            screen = CGPoint(x: window.minX + p.x * window.width, y: window.minY + p.y * window.height)
        }
    }

    /// The part that must not change, in pixels of the picture, centred on the click.
    private static let target = CGSize(width: 96, height: 56)
    /// Read around the target so that a pointer lying across its edge is seen whole.
    private static let margin: CGFloat = 64
    /// How far a colour channel (0 to 255) may drift before the pixel counts as changed.
    private static let drift = 32
    /// Changed pixels that touch form a mark. Smaller marks are specks, ignored up to a total.
    private static let speck = 4, specksAllowed = 24

    /// `point` is in pixels of the picture, from its top left corner.
    static func matches(before: Data, after: Data, point: CGPoint) -> Bool {
        guard point.x.isFinite, point.y.isFinite,
              let old = image(before), let new = image(after),
              old.width == new.width, old.height == new.height else { return false }
        let bounds = CGRect(x: 0, y: 0, width: old.width, height: old.height)
        guard bounds.contains(point) else { return false }

        let watched = CGRect(x: point.x.rounded(.down) - target.width / 2, y: point.y.rounded(.down) - target.height / 2,
                             width: target.width, height: target.height).intersection(bounds)
        let area = watched.insetBy(dx: -margin, dy: -margin).intersection(bounds)
        guard let first = Pixels(old, area), let second = Pixels(new, area) else { return false }
        let inner = watched.offsetBy(dx: -area.minX, dy: -area.minY)

        var specks = 0
        for mark in marks(first, second) {
            let touching = mark.count { inner.contains(CGPoint(x: $0.x, y: $0.y)) }
            guard touching > 0 else { continue }
            if mark.count < speck {
                specks += touching
                if specks > specksAllowed { return false }
            } else if !isCaret(mark), !isPointer(mark, first, second) {
                return false
            }
        }
        return true
    }

    // MARK: - Reading

    private static let opening = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    private static let ending = Data([0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82])

    /// ImageIO can hand back half a picture from a file that was cut short, so the end of the PNG is checked too.
    private static func image(_ data: Data) -> CGImage? {
        guard data.starts(with: opening), data.suffix(ending.count).elementsEqual(ending),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// A piece of a picture as plain RGBA, whatever the PNG's own format, with the first row at the top.
    private struct Pixels {
        let width: Int, height: Int
        private let bytes: [UInt8]

        init?(_ image: CGImage, _ area: CGRect) {
            guard let crop = image.cropping(to: area), let space = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8, bytesPerRow: crop.width * 4,
                                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.interpolationQuality = .none
            context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
            guard let memory = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            width = crop.width
            height = crop.height
            bytes = Array(UnsafeBufferPointer(start: memory, count: crop.width * crop.height * 4))
        }

        func differs(from other: Self, at pixel: Int) -> Bool {
            (pixel * 4..<pixel * 4 + 4).contains { abs(Int(bytes[$0]) - Int(other.bytes[$0])) > ClickStability.drift }
        }

        func isDark(_ spot: Spot) -> Bool {
            let start = (spot.y * width + spot.x) * 4
            return bytes[start..<start + 3].allSatisfy { $0 < 72 } && bytes[start + 3] > 200
        }
    }

    // MARK: - Marks

    private struct Spot: Hashable { let x: Int, y: Int }

    /// Groups of changed pixels that touch, corners included.
    private static func marks(_ old: Pixels, _ new: Pixels) -> [[Spot]] {
        guard old.width == new.width, old.height == new.height else { return [] }
        let width = old.width, height = old.height
        var changed = (0..<width * height).map { old.differs(from: new, at: $0) }
        var found: [[Spot]] = []
        for start in changed.indices where changed[start] {
            changed[start] = false
            var mark = [Spot(x: start % width, y: start / width)], next = 0
            while next < mark.count {
                let spot = mark[next]
                next += 1
                for y in max(0, spot.y - 1)...min(height - 1, spot.y + 1) {
                    for x in max(0, spot.x - 1)...min(width - 1, spot.x + 1) where changed[y * width + x] {
                        changed[y * width + x] = false
                        mark.append(Spot(x: x, y: y))
                    }
                }
            }
            found.append(mark)
        }
        return found
    }

    private static func box(_ mark: [Spot]) -> (x: Int, y: Int, width: Int, height: Int) {
        let xs = mark.map(\.x), ys = mark.map(\.y)
        let left = xs.min() ?? 0, top = ys.min() ?? 0
        return (left, top, (xs.max() ?? 0) - left + 1, (ys.max() ?? 0) - top + 1)
    }

    /// The blinking text cursor: a solid bar, far thinner than the stem of a letter of the same height.
    private static func isCaret(_ mark: [Spot]) -> Bool {
        let box = box(mark)
        return (14...80).contains(box.height) && box.height >= box.width * 12 && mark.count == box.width * box.height
    }

    /// The outline of the arrow pointer, in a box of 1 by 1.
    private static let arrow: [(x: Double, y: Double)] = [(0, 0), (0, 0.82), (0.3, 0.66), (0.62, 1), (0.95, 1), (0.62, 0.62), (1, 0.56)]

    /// The dark arrow of the Mac, and nothing else of that size: an icon that turned into another one must not pass for it.
    private static func isPointer(_ mark: [Spot], _ old: Pixels, _ new: Pixels) -> Bool {
        let box = box(mark)
        guard (14...64).contains(box.height), (0.5...0.75).contains(Double(box.width) / Double(box.height)) else { return false }
        let shape = filled(mark, box)
        var shared = 0, drawn = 0
        for y in 0..<box.height {
            for x in 0..<box.width where inArrow((Double(x) + 0.5) / Double(box.width), (Double(y) + 0.5) / Double(box.height)) {
                drawn += 1
                if shape.contains(Spot(x: x + box.x, y: y + box.y)) { shared += 1 }
            }
        }
        // A play triangle fills the bottom left corner, where the arrow has nothing.
        let corner = shape.contains { Double($0.x - box.x) + 0.5 < 0.3 * Double(box.width) && Double($0.y - box.y) + 0.5 > 0.9 * Double(box.height) }
        guard !corner, Double(shared) >= 0.73 * Double(shape.count + drawn - shared) else { return false }
        return [old, new].contains { picture in Double(shape.count { picture.isDark($0) }) >= 0.45 * Double(shape.count) }
    }

    /// Over something dark only the pale rim of the pointer changes, so what the mark encloses belongs to it.
    private static func filled(_ mark: [Spot], _ box: (x: Int, y: Int, width: Int, height: Int)) -> Set<Spot> {
        let rim = Set(mark)
        let columns = box.x - 1...box.x + box.width, rows = box.y - 1...box.y + box.height
        var outside: Set<Spot> = [Spot(x: columns.lowerBound, y: rows.lowerBound)], queue = Array(outside)
        while let spot = queue.popLast() {
            for near in [Spot(x: spot.x - 1, y: spot.y), Spot(x: spot.x + 1, y: spot.y), Spot(x: spot.x, y: spot.y - 1), Spot(x: spot.x, y: spot.y + 1)]
            where columns.contains(near.x) && rows.contains(near.y) && !rim.contains(near) && outside.insert(near).inserted {
                queue.append(near)
            }
        }
        var shape: Set<Spot> = []
        for y in box.y..<box.y + box.height {
            for x in box.x..<box.x + box.width where !outside.contains(Spot(x: x, y: y)) { shape.insert(Spot(x: x, y: y)) }
        }
        return shape
    }

    private static func inArrow(_ x: Double, _ y: Double) -> Bool {
        var inside = false
        var last = arrow[arrow.count - 1]
        for corner in arrow {
            if (corner.y > y) != (last.y > y), x < (last.x - corner.x) * (y - corner.y) / (last.y - corner.y) + corner.x { inside.toggle() }
            last = corner
        }
        return inside
    }
}
