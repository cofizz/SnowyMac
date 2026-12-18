import Foundation
import simd

public enum SurfaceKey: Hashable, Sendable {
    case window(UInt32)
    case ground(UInt32)   // per display
    case dock(UInt32)     // per display
}

/// A pile of snow resting on a horizontal edge, stored as a heightfield of fixed-width cells.
/// Heights are in points above `baseY`. Volume (height × cell width) is the conserved quantity.
public final class SnowSurface {
    public static let cellWidth: Float = 2

    public let key: SurfaceKey
    public let uid: Int
    public private(set) var minX: Float
    public private(set) var baseY: Float
    public private(set) var width: Float
    public var heights: [Float]
    /// Cell is visible (not covered by a window in front) and may collect snow.
    public var exposed: [Bool]
    public var maxHeight: Float
    /// Rounded window corners: snow at the ends sits lower, hugging the curve.
    public var cornerRadius: Float
    /// Ends that shed snow over the edge (false for screen-wide ground).
    public var spillsAtEnds: Bool
    public var hidden = false
    public var hiddenSince: Double = 0
    /// Z-order rank among windows (0 = frontmost). Ground and Dock are always 0.
    public internal(set) var rank: Int = 0
    /// Flakes whose layer roll is below this land here; others pass in front of the surface.
    public internal(set) var catchThreshold: Float = 1

    // Motion state (window surfaces)
    public internal(set) var velocity = SIMD2<Float>(0, 0)
    public internal(set) var acceleration = SIMD2<Float>(0, 0)
    var lastPosition: SIMD2<Float>?
    var lastSampleTime: Double = 0
    /// Recent position samples (time, position) for a least-squares velocity estimate.
    var history: [(t: Double, p: SIMD2<Float>)] = []
    var lastVelocityTime: Double = 0
    var slide: Float = 0
    var slideVelocity: Float = 0
    var reversals: [Double] = []
    var lastDirection: Float = 0
    var lastShedTime: Double = -10
    var spillLeft: Float = 0
    var spillRight: Float = 0

    public init(key: SurfaceKey, uid: Int, minX: Float, baseY: Float, width: Float,
                maxHeight: Float, cornerRadius: Float, spillsAtEnds: Bool) {
        self.key = key
        self.uid = uid
        self.minX = minX
        self.baseY = baseY
        self.width = max(width, Self.cellWidth)
        self.maxHeight = maxHeight
        self.cornerRadius = cornerRadius
        self.spillsAtEnds = spillsAtEnds
        let n = max(1, Int((self.width / Self.cellWidth).rounded(.up)))
        heights = Array(repeating: 0, count: n)
        exposed = Array(repeating: true, count: n)
    }

    public var cellCount: Int { heights.count }
    public var maxX: Float { minX + width }

    public var totalVolume: Float {
        var v: Float = 0
        for h in heights { v += h }
        return v * Self.cellWidth
    }

    @inline(__always) public func cellIndex(forX x: Float) -> Int? {
        let i = Int((x - minX) / Self.cellWidth)
        return (x >= minX && i >= 0 && i < heights.count) ? i : nil
    }

    @inline(__always) public func cellCenterX(_ i: Int) -> Float { minX + (Float(i) + 0.5) * Self.cellWidth }

    /// Drop of the supporting edge near rounded corners, in points (≤ 0).
    @inline(__always) public func cornerDrop(atCell i: Int) -> Float {
        guard cornerRadius > 0 else { return 0 }
        let x = (Float(i) + 0.5) * Self.cellWidth
        let d = min(x, width - x)
        guard d < cornerRadius else { return 0 }
        let r = cornerRadius, dx = r - d
        return -(r - (r * r - dx * dx).squareRoot())
    }

    /// Y of the snow top at a cell, global points.
    @inline(__always) public func topY(cell i: Int) -> Float { baseY + cornerDrop(atCell: i) + heights[i] }

    /// Move the surface; keeps the pile attached. Resizes the heightfield (resampling) if width changed.
    func reposition(minX: Float, baseY: Float, width: Float) {
        let w = max(width, Self.cellWidth)
        if abs(w - self.width) > 0.5 {
            let n = max(1, Int((w / Self.cellWidth).rounded(.up)))
            if n != heights.count {
                // Keep snow where it physically was relative to the left edge when growing/shrinking on the right,
                // which is the common resize direction; snow past the new right edge falls (handled by caller).
                var newH = Array(repeating: Float(0), count: n)
                for i in 0..<min(n, heights.count) { newH[i] = heights[i] }
                heights = newH
                exposed = Array(repeating: true, count: n)
            }
            self.width = w
        }
        self.minX = minX
        self.baseY = baseY
    }

    /// Adds volume (pt²) centred at x with a small smoothing kernel. Returns volume actually added.
    @discardableResult
    public func deposit(volume: Float, atX x: Float, spreadCells: Int = 1) -> Float {
        guard let c = cellIndex(forX: x), exposed[c] else { return 0 }
        let per = volume / Self.cellWidth
        if spreadCells <= 1 {
            // 1-2-1 kernel
            var added: Float = 0
            let w: [(Int, Float)] = [(-1, 0.25), (0, 0.5), (1, 0.25)]
            for (o, k) in w {
                let j = c + o
                let jj = (j >= 0 && j < heights.count && exposed[j]) ? j : c
                let add = min(per * k, max(0, maxHeight - heights[jj]))
                heights[jj] += add
                added += add
            }
            return added * Self.cellWidth
        } else {
            var added: Float = 0
            let span = spreadCells
            // Triangular kernel; its total is (span + 1) in closed form, so no array is needed.
            let total = Float(span + 1)
            for o in -span...span {
                let j = c + o
                guard j >= 0, j < heights.count, exposed[j] else { continue }
                let w = 1 - abs(Float(o)) / Float(span + 1)
                let add = min(per * w / total, max(0, maxHeight - heights[j]))
                heights[j] += add
                added += add
            }
            // Whatever didn't fit (full cells, edges) spreads outwards instead of vanishing.
            var leftover = per - added
            var reach = span + 1
            while leftover > 0.0005 && reach < span + 60 {
                for j in [c - reach, c + reach] where j >= 0 && j < heights.count && exposed[j] {
                    let add = min(leftover * 0.5, max(0, maxHeight - heights[j]))
                    heights[j] += add
                    added += add
                    leftover -= add
                }
                reach += 1
            }
            return added * Self.cellWidth
        }
    }

    /// Angle-of-repose relaxation. Moves material from steep cells to neighbours; mass-conserving.
    /// Returns volume that spilled over the left / right ends (only when `spillsAtEnds`).
    func relax(talus: Float, endHold: Float, diffusion: Float = 0.06) -> (left: Float, right: Float) {
        let n = heights.count
        guard n > 1 else { return (0, 0) }
        for _ in 0..<2 {
            var i = 0
            while i < n - 1 {
                if exposed[i] && exposed[i + 1] {
                    let d = heights[i] - heights[i + 1]
                    if d > talus {
                        let m = (d - talus) * 0.25
                        heights[i] -= m; heights[i + 1] += m
                    } else if d < -talus {
                        let m = (-d - talus) * 0.25
                        heights[i] += m; heights[i + 1] -= m
                    }
                }
                i += 1
            }
        }
        // Gentle diffusion rounds drifts off like wind-settled snow. Flux form keeps volume exact.
        // Flux form keeps the total exact; computed in place (no per-frame allocation).
        heights.withUnsafeMutableBufferPointer { h in
            exposed.withUnsafeBufferPointer { e in
                var prevFlux: Float = 0
                var prevOld = h[0]
                for i in 0..<(n - 1) {
                    let cur = h[i]
                    let next = h[i + 1]
                    let f = (e[i] && e[i + 1]) ? (cur - next) * diffusion : 0
                    // h[i] receives the previous flux (already computed from the old values) and loses f.
                    h[i] = cur + prevFlux - f
                    prevFlux = f
                    prevOld = next
                }
                h[n - 1] = prevOld + prevFlux
            }
        }
        var left: Float = 0, right: Float = 0
        if spillsAtEnds {
            if exposed[0] && heights[0] > endHold {
                let e = (heights[0] - endHold) * 0.5
                heights[0] -= e; left = e * Self.cellWidth
            }
            if exposed[n - 1] && heights[n - 1] > endHold {
                let e = (heights[n - 1] - endHold) * 0.5
                heights[n - 1] -= e; right = e * Self.cellWidth
            }
        }
        return (left, right)
    }

    /// Shift the pile by whole cells (positive = right). Returns volume pushed off each end.
    func shift(cells k: Int) -> (left: Float, right: Float) {
        guard k != 0 else { return (0, 0) }
        let n = heights.count
        var off: Float = 0
        var newH = Array(repeating: Float(0), count: n)
        for i in 0..<n {
            let j = i + k
            if j >= 0 && j < n { newH[j] = heights[i] } else { off += heights[i] }
        }
        heights = newH
        let v = off * Self.cellWidth
        return k > 0 ? (0, v) : (v, 0)
    }

    func melt(dt: Float, rate: Float) {
        guard rate > 0 else { return }
        let inv = 1 / maxHeight
        for i in 0..<heights.count where heights[i] > 0 {
            let h = heights[i]
            let m = rate * dt * (0.25 + 0.75 * h * inv)
            heights[i] = h > m ? h - m : 0
        }
    }
}
