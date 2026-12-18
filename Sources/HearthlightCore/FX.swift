import Foundation
import simd

/// Short-lived decorative particles shared by every effect: embers, smoke, sparkles, confetti,
/// ice shavings, exhaust. Snow itself lives in `SnowWorld` because it carries volume.
public enum FXKind: UInt8, Sendable {
    case ember = 4      // glowing dot, additive
    case smoke = 5      // soft expanding puff
    case sparkle = 9    // four-point twinkle, additive
    case confetti = 7   // small tumbling rectangle
    case shaving = 2    // ice/snow powder (rendered like powder)
}

public struct FXParticle: Sendable {
    public var pos: SIMD2<Float>
    public var vel: SIMD2<Float>
    public var size: Float
    public var growth: Float        // size change per second
    public var rot: Float
    public var spin: Float
    public var color: SIMD4<Float>  // straight (non-premultiplied) colour
    public var endColor: SIMD4<Float>
    public var age: Float = 0
    public var life: Float
    public var kind: FXKind
    public var drag: Float          // 1/s
    public var buoyancy: Float      // pt/s² upward (negative = gravity)
    public var windFactor: Float
    public var seed: Float

    public init(pos: SIMD2<Float>, vel: SIMD2<Float>, size: Float, growth: Float = 0, rot: Float = 0, spin: Float = 0,
                color: SIMD4<Float>, endColor: SIMD4<Float>? = nil, life: Float, kind: FXKind,
                drag: Float = 1, buoyancy: Float = 0, windFactor: Float = 0, seed: Float = 0) {
        self.pos = pos; self.vel = vel; self.size = size; self.growth = growth; self.rot = rot; self.spin = spin
        self.color = color; self.endColor = endColor ?? color; self.life = life; self.kind = kind
        self.drag = drag; self.buoyancy = buoyancy; self.windFactor = windFactor; self.seed = seed
    }

    /// Current colour, interpolated and faded in/out over the lifetime.
    @inline(__always) public var currentColor: SIMD4<Float> {
        let t = clampf(age / max(life, 0.001), 0, 1)
        var c = color + (endColor - color) * t
        let fadeIn = smoothstepf(0, 0.12, t)
        let fadeOut = 1 - smoothstepf(0.6, 1, t)
        c.w *= fadeIn * fadeOut
        return c
    }
}

public final class FXSystem {
    public private(set) var particles: [FXParticle] = []
    public static let maxParticles = 4000
    var rng = SplitMix(seed: 0xF1A3E)

    public init() {}

    public func emit(_ p: FXParticle) {
        guard particles.count < Self.maxParticles else { return }
        particles.append(p)
    }

    public func random() -> Float { rng.unit() }
    public func random(_ a: Float, _ b: Float) -> Float { rng.range(a, b) }

    public func step(dt: Float, time: Double, wind: WindField) {
        var i = 0
        while i < particles.count {
            var p = particles[i]
            p.age += dt
            if p.age >= p.life {
                particles[i] = particles[particles.count - 1]
                particles.removeLast()
                continue
            }
            if p.windFactor != 0 {
                let w = wind.sample(x: p.pos.x, y: p.pos.y, time: time) * p.windFactor
                p.vel.x += (w - p.vel.x) * min(1, dt * 1.5)
            }
            // Gentle curl turbulence so smoke and embers never move in straight lines.
            let t = Float(time.truncatingRemainder(dividingBy: 1000))
            let curl = valueNoise(p.pos.x * 0.02 + p.seed * 13, p.pos.y * 0.02 - t * 0.6)
            p.vel.x += curl * 30 * dt * (p.kind == .smoke || p.kind == .ember ? 1 : 0.2)
            p.vel.y += p.buoyancy * dt
            p.vel *= max(0, 1 - p.drag * dt)
            p.pos += p.vel * dt
            p.rot += p.spin * dt
            p.size = max(0.05, p.size + p.growth * dt)
            particles[i] = p
            i += 1
        }
    }

    public func clear() { particles.removeAll(keepingCapacity: true) }
}
