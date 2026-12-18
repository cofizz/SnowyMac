import Foundation
import simd

/// Frost on one display's "glass". The pattern itself is procedural (shader); this holds the parts that
/// must persist: when it started, where it has been scraped clear, and the thaw.
public final class FrostLayer {
    public enum State: Sendable { case off, frozen, thawing }

    public static let cellSize: Float = 4
    public let frame: Box
    public let cols: Int, rows: Int
    /// 0 = untouched frost, 255 = scraped completely clear.
    public private(set) var cleared: [UInt8]
    public private(set) var state: State = .off
    public private(set) var freezeStart: Double = 0
    public private(set) var thawStart: Double = 0
    public private(set) var dirty = true
    /// Seconds the frost takes to creep from the edges across the whole display.
    public static let growTime: Double = 28
    public static let thawTime: Double = 3.2
    public static let refreezeSeconds: Float = 75

    private var refreezeAccum: Float = 0

    public init(frame: Box) {
        self.frame = frame
        cols = max(1, Int((frame.width / Self.cellSize).rounded(.up)))
        rows = max(1, Int((frame.height / Self.cellSize).rounded(.up)))
        cleared = Array(repeating: 0, count: cols * rows)
    }

    public func freeze(at time: Double) {
        guard state != .frozen else { return }
        if state == .off { for i in cleared.indices { cleared[i] = 0 } }
        state = .frozen
        freezeStart = time
        dirty = true
    }

    public func thaw(at time: Double) {
        guard state == .frozen else { return }
        state = .thawing
        thawStart = time
    }

    public func markClean() { dirty = false }

    /// 0…1 how far the frost has grown in from the edges.
    public func growth(at time: Double) -> Float {
        guard state != .off else { return 0 }
        return clampf(Float((time - freezeStart) / Self.growTime), 0, 1)
    }

    public func thawProgress(at time: Double) -> Float {
        guard state == .thawing else { return 0 }
        return clampf(Float((time - thawStart) / Self.thawTime), 0, 1)
    }

    /// Approximate frost cover at a point (matches the shader's growth front without its noise).
    public func coverage(at p: SIMD2<Float>, time: Double) -> Float {
        let g = growth(at: time)
        guard g > 0 else { return 0 }
        let edge = min(min(p.x - frame.minX, frame.maxX - p.x), min(p.y - frame.minY, frame.maxY - p.y))
        let maxEdge = min(frame.width, frame.height) * 0.5
        let front = g * (maxEdge + 140)
        return 1 - smoothstepf(front - 90, front, edge)
    }

    /// Scrape along a pointer segment. Returns how much frost was actually removed (for shavings and sound).
    @discardableResult
    public func scrape(from a: SIMD2<Float>, to b: SIMD2<Float>, radius: Float, time: Double) -> Float {
        guard state == .frozen else { return 0 }
        let len = simd_distance(a, b)
        let steps = max(1, Int(len / (radius * 0.35)))
        var removed: Float = 0
        let rCells = Int((radius / Self.cellSize).rounded(.up))
        for s in 0...steps {
            let p = a + (b - a) * (Float(s) / Float(steps))
            let cx = Int((p.x - frame.minX) / Self.cellSize), cy = Int((p.y - frame.minY) / Self.cellSize)
            for y in max(0, cy - rCells)...min(rows - 1, cy + rCells) {
                for x in max(0, cx - rCells)...min(cols - 1, cx + rCells) {
                    let dx = (Float(x) + 0.5) * Self.cellSize + frame.minX - p.x
                    let dy = (Float(y) + 0.5) * Self.cellSize + frame.minY - p.y
                    let d = (dx * dx + dy * dy).squareRoot() / radius
                    guard d < 1 else { continue }
                    // Soft brush: the edge only scrapes partially, so strokes build up naturally.
                    let strength = (1 - d * d) * 0.55
                    let i = y * cols + x
                    let old = Float(cleared[i]) / 255
                    let new = min(1, old + (1 - old) * strength)
                    if new > old {
                        let cover = coverage(at: SIMD2(dx + p.x, dy + p.y), time: time)
                        removed += (new - old) * cover
                        cleared[i] = UInt8(new * 255)
                    }
                }
            }
        }
        if removed > 0 { dirty = true }
        return removed * Self.cellSize * Self.cellSize
    }

    public func step(dt: Float, time: Double) {
        switch state {
        case .frozen:
            // Scraped glass slowly frosts over again.
            refreezeAccum += dt * 255 / Self.refreezeSeconds
            if refreezeAccum >= 1 {
                let k = UInt8(min(255, refreezeAccum))
                refreezeAccum -= Float(k)
                for i in cleared.indices where cleared[i] > 0 {
                    cleared[i] = cleared[i] > k ? cleared[i] - k : 0
                }
                dirty = true
            }
        case .thawing:
            if thawProgress(at: time) >= 1 {
                state = .off
                for i in cleared.indices { cleared[i] = 0 }
                dirty = true
            }
        case .off:
            break
        }
    }

    public func clearedFraction() -> Float {
        var s: Float = 0
        for c in cleared { s += Float(c) }
        return s / Float(cleared.count * 255)
    }
}
