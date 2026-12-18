import Foundation
import simd

public enum GiftContents: CaseIterable, Sendable {
    case goldenFlurry   // the snow sparkles gold for a while
    case snowmanKit     // three snowballs tumble out, ready to stack
    case confetti       // a burst of festive confetti
}

public struct Present: Sendable {
    public enum Mode: Sendable { case falling, resting, opening, gone }
    public let id: Int
    public var pos: SIMD2<Float>
    public var vel: SIMD2<Float>
    public var rot: Float
    public var spin: Float
    public var mode: Mode = .falling
    public var surfaceUID = -1
    public var localX: Float = 0
    public var visible = true
    public var age: Float = 0
    public var openAge: Float = 0
    public let contents: GiftContents
    public let palette: Int
    public var squash: Float = 0
    public var squashVel: Float = 0
    public static let size: Float = 15     // box width, pt
}

public enum SantaEvent: Sendable {
    case flightStarted(fromLeft: Bool)
    case presentDropped(SIMD2<Float>)
    case presentLanded(SIMD2<Float>)
    case presentOpened(SIMD2<Float>, GiftContents)
    case flightEnded
}

/// The sleigh crosses a display on a gently undulating path and may drop a present.
public struct SleighFlight: Sendable {
    public let display: Int
    public let dir: Float
    public let start: Double
    public let duration: Double
    public let fromX: Float, toX: Float
    public let baseY: Float
    public let amplitude: Float
    public let phase: Float
    public let dropAt: Float          // 0…1 along the path, < 0 = no present
    public var dropped = false

    /// Position along the path at normalised time u (0…1).
    public func position(_ u: Float) -> SIMD2<Float> {
        let x = fromX + (toX - fromX) * u
        let y = baseY + amplitude * sinf(u * 2 * .pi * 1.6 + phase) + 30 * u
        return SIMD2(x, y)
    }

    public func velocity(_ u: Float) -> SIMD2<Float> {
        let e: Float = 0.002
        return (position(min(1, u + e)) - position(max(0, u - e))) / (2 * e) / Float(duration)
    }
}

public final class SantaSystem {
    public private(set) var flight: SleighFlight?
    public internal(set) var presents: [Present] = []
    public var events: [SantaEvent] = []
    public var enabled = true
    public var nextVisit: Double = .infinity
    /// Minutes between surprise visits (randomised within this range).
    public var interval: ClosedRange<Double> = 25...55

    private var nextID = 1
    private var rng = SplitMix(seed: 0x5A47A)
    public static let flightDuration: Double = 13.5
    public static let maxPresents = 3

    public init() {}

    public func scheduleNext(from now: Double) {
        nextVisit = now + 60 * Double(rng.range(Float(interval.lowerBound), Float(interval.upperBound)))
    }

    public func u(at time: Double) -> Float? {
        guard let f = flight else { return nil }
        return Float((time - f.start) / f.duration)
    }

    /// Start a flight now (menu action or the schedule).
    public func call(world: SnowWorld, display: Int = 0) {
        guard flight == nil, world.displays.indices.contains(display) else { return }
        let f = world.displays[display].frame
        let fromLeft = rng.unit() < 0.5
        let margin: Float = 340
        let drop: Float = presents.count < Self.maxPresents ? rng.range(0.38, 0.62) : -1
        flight = SleighFlight(display: display, dir: fromLeft ? 1 : -1, start: world.time,
                              duration: Self.flightDuration * Double(f.width / 1470).squareRoot(),
                              fromX: fromLeft ? f.minX - margin : f.maxX + margin,
                              toX: fromLeft ? f.maxX + margin : f.minX - margin,
                              baseY: f.maxY - f.height * rng.range(0.2, 0.3),
                              amplitude: rng.range(14, 26), phase: rng.unit() * 6.28, dropAt: drop)
        events.append(.flightStarted(fromLeft: fromLeft))
    }

    public func step(dt: Float, world: SnowWorld, fx: FXSystem?) {
        let now = world.time
        if enabled, flight == nil, now >= nextVisit, !world.displays.isEmpty {
            call(world: world)
            scheduleNext(from: now)
        }
        if var f = flight {
            let u = Float((now - f.start) / f.duration)
            if f.dropAt >= 0 && !f.dropped && u >= f.dropAt {
                f.dropped = true
                let p = f.position(u) + SIMD2(-f.dir * 70, -6)    // from the sleigh, behind the team
                presents.append(Present(id: nextID, pos: p, vel: f.velocity(u) * 0.55 + SIMD2(0, 40),
                                        rot: 0, spin: rng.signed() * 3, contents: GiftContents.allCases[Int(rng.unit() * 3) % 3],
                                        palette: Int(rng.unit() * 4)))
                nextID += 1
                events.append(.presentDropped(p))
            }
            // Golden sparkle trail from the runners.
            if let fx, u > 0, u < 1 {
                let p = f.position(u)
                for _ in 0..<2 {
                    fx.emit(FXParticle(pos: p + SIMD2(-f.dir * fx.random(10, 30), fx.random(-6, 2)),
                                       vel: SIMD2(-f.dir * fx.random(10, 40), fx.random(-30, -5)),
                                       size: fx.random(1.2, 2.6), rot: fx.random(0, 6.28), spin: fx.random(-3, 3),
                                       color: SIMD4(1.0, 0.86, 0.5, 0.9), endColor: SIMD4(1.0, 0.6, 0.35, 0),
                                       life: fx.random(0.9, 1.6), kind: .sparkle, drag: 1.2, buoyancy: -20, seed: fx.random()))
                }
            }
            flight = f
            if u >= 1 { flight = nil; events.append(.flightEnded) }
        }
        stepPresents(dt: dt, world: world)
    }

    private func stepPresents(dt: Float, world: SnowWorld) {
        for i in presents.indices {
            var p = presents[i]
            p.age += dt
            p.squashVel += (-p.squash * 300 - p.squashVel * 12) * dt
            p.squash += p.squashVel * dt
            switch p.mode {
            case .falling:
                let prevBottom = p.pos.y - Present.size * 0.5
                p.vel.y -= 900 * dt                 // lighter than snow: it flutters a little
                p.vel *= (1 - 0.6 * dt)
                p.pos += p.vel * dt
                p.rot += p.spin * dt
                p.spin *= (1 - 1.5 * dt)
                let bottom = p.pos.y - Present.size * 0.5
                // Edges tucked under the menu bar can't be seen or clicked: fall past them.
                if let (s, _, top) = world.surfaceCrossing(x: p.pos.x, fromY: prevBottom, toY: bottom),
                   !world.displays.contains(where: { $0.frame.contains(p.pos.x, top) && top > $0.frame.maxY - 44 }) {
                    p.mode = .resting
                    p.surfaceUID = s.uid
                    p.localX = p.pos.x - s.minX
                    p.pos.y = top + Present.size * 0.5 - 2
                    p.squash = min(0.3, abs(p.vel.y) / 1500)
                    p.vel = .zero
                    events.append(.presentLanded(p.pos))
                }
                if !world.displays.contains(where: { $0.frame.insetBy(-400).contains(p.pos.x, p.pos.y) }) { p.mode = .gone }
            case .resting:
                // Settle upright.
                p.rot += (0 - p.rot) * (1 - expf(-dt * 8))
                guard let s = world.surface(uid: p.surfaceUID), let c = s.cellIndex(forX: s.minX + p.localX) else {
                    p.mode = .falling; break
                }
                if s.hidden { p.visible = false; break }
                p.visible = s.exposed[c]
                if case .window = s.key, simd_length(s.acceleration) > 1300 || simd_length(s.velocity) > 1500 {
                    p.mode = .falling
                    p.vel = s.velocity * 0.7 + SIMD2(0, 80)
                    p.spin = rng.signed() * 6
                    break
                }
                p.pos = SIMD2(s.minX + p.localX, s.topY(cell: c) + Present.size * 0.5 - 2)
                if p.age > 900 { p.mode = .gone }   // unopened presents fade after 15 minutes
            case .opening:
                p.openAge += dt
                if let s = world.surface(uid: p.surfaceUID), let c = s.cellIndex(forX: s.minX + p.localX) {
                    p.pos = SIMD2(s.minX + p.localX, s.topY(cell: c) + Present.size * 0.5 - 2)
                }
                if p.openAge > 2.4 { p.mode = .gone }
            case .gone:
                break
            }
            presents[i] = p
        }
        presents.removeAll { $0.mode == .gone }
    }

    /// Removes every present that hasn't been opened yet (used when Santa visits are turned off).
    public func clearPresents() { presents.removeAll { $0.mode != .opening } }

    /// Open a resting present. Returns its contents so the caller can play them out.
    @discardableResult
    public func open(id: Int) -> GiftContents? {
        guard let i = presents.firstIndex(where: { $0.id == id }), presents[i].mode == .resting else { return nil }
        presents[i].mode = .opening
        presents[i].openAge = 0
        presents[i].squash = -0.25
        events.append(.presentOpened(presents[i].pos, presents[i].contents))
        return presents[i].contents
    }
}
