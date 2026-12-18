import Foundation

/// A gusting wind field. Gusts are travelling waves: they sweep across the screen at a finite
/// speed, so neighbouring flakes respond in sequence instead of all twitching at once.
public struct WindField: Sendable {
    public struct Gust: Sendable {
        var start: Double      // time the gust front passes x = 0
        var duration: Float
        var peak: Float        // signed pt/s
    }

    /// Steady wind, pt/s (signed: + blows right).
    public var base: Float = 0
    /// 0…1 scales how strong and how frequent gusts are.
    public var gustiness: Float = 0.5
    public var turbulence: Float = 1
    public var enabled = true

    var gusts: [Gust] = []
    var nextGustAt: Double = 4
    let frontSpeed: Float = 650   // pt/s
    var drift: Float = 1

    public init() {}

    public mutating func update(time: Double, rng: inout SplitMix) {
        drift = 0.7 + 0.3 * valueNoise(Float(time * 0.031), 7.3)
        gusts.removeAll { time - $0.start > Double($0.duration) + 6 }   // + travel time across wide setups
        guard enabled, gustiness > 0.01 else { return }
        if time >= nextGustAt {
            let dir: Float = base == 0 ? (rng.unit() < 0.5 ? -1 : 1) : (rng.unit() < 0.85 ? (base > 0 ? 1 : -1) : (base > 0 ? -1 : 1))
            gusts.append(Gust(start: time, duration: rng.range(2.5, 6.5),
                              peak: dir * rng.range(25, 85) * gustiness))
            nextGustAt = time + Double(rng.range(5, 16) / max(0.25, gustiness))
        }
    }

    /// Horizontal wind velocity at a point (global points), pt/s.
    @inline(__always) public func sample(x: Float, y: Float, time: Double) -> Float {
        var w = base * drift
        for g in gusts {
            let local = Float(time - g.start) - x / frontSpeed
            if local > 0 && local < g.duration {
                let s = sinf(Float.pi * local / g.duration)
                w += g.peak * s * s
            }
        }
        let t = Float(time.truncatingRemainder(dividingBy: 10_000))
        w += turbulence * 9 * valueNoise(x * 0.0035 + t * 0.21, y * 0.0045 - t * 0.05)
        return w
    }

    /// Current overall gust strength, 0…1 — used by flakes to modulate tumble.
    public func gustLevel(time: Double) -> Float {
        var level: Float = 0
        for g in gusts {
            let local = Float(time - g.start)
            if local > 0 && local < g.duration {
                let s = sinf(Float.pi * local / g.duration)
                level = max(level, abs(g.peak) / 85 * s * s)
            }
        }
        return level
    }
}
