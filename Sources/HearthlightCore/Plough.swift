import Foundation
import simd

public enum PloughEvent: Sendable {
    case started
    case honk(SIMD2<Float>)
    case turnedAround
    case landed(SIMD2<Float>, speed: Float)
    case dumped(SIMD2<Float>, volume: Float)
    case finished
}

/// A small snowplough that collects real snow into a berm in front of its blade. It stops for
/// snowmen, honks, turns round and leaves.
///
/// On the ground it drives in from the side of the display and out the other side. On a window it
/// drops in onto one end of the top edge, shoves the snow off the far end, drives off after it and
/// falls onto whatever is below, then carries on from there.
public final class Plough {
    public enum Phase: Sendable { case idle, driving, braking, waiting, turning, leaving }

    public private(set) var phase: Phase = .idle
    public private(set) var x: Float = 0                // body centre
    public private(set) var groundY: Float = 0
    public private(set) var dir: Float = 1               // +1 drives right
    public private(set) var speed: Float = 0
    public private(set) var wheelAngle: Float = 0
    public private(set) var lift: Float = 0              // suspension: body offset, pt
    public private(set) var pitch: Float = 0             // suspension: radians, + = nose up
    public private(set) var berm: Float = 0              // pt² of snow ahead of the blade
    public private(set) var turn: Float = 1              // 1 → -1 while turning round (horizontal scale)
    public private(set) var beacon: Float = 0
    public private(set) var displayIndex = 0
    public private(set) var cleared: Float = 0           // statistics: volume collected
    public private(set) var dumped: Float = 0            // statistics: volume shoved off window edges
    /// The surface the wheels are on (ground or a window's top edge), or -1 while in the air.
    public private(set) var surfaceUID = -1
    public private(set) var airborne = false
    private var vy: Float = 0
    private var airTime: Float = 0
    private var surfaceMinX: Float = 0
    private var dumpedHere = false
    public var events: [PloughEvent] = []

    public static let bladeReach: Float = 54             // centre → blade front
    public static let wheelBase: Float = 22               // centre → each axle
    public static let wheelRadius: Float = 9.5
    public static let bermCapacity: Float = 520
    public static let cruise: Float = 62
    static let residual: Float = 0.3

    private var liftVel: Float = 0
    private var pitchVel: Float = 0
    private var lastSpeed: Float = 0
    private var waitUntil: Double = 0
    private var exhaustTimer: Float = 0
    private var rng = SplitMix(seed: 0x9106)

    public init() {}

    public var isActive: Bool { phase != .idle }
    public var bladeX: Float { x + dir * Self.bladeReach }

    public func start(world: SnowWorld, display: Int, fromLeft: Bool) {
        guard world.displays.indices.contains(display) else { return }
        let f = world.displays[display].frame
        displayIndex = display
        dir = fromLeft ? 1 : -1
        x = fromLeft ? f.minX - 70 : f.maxX + 70
        groundY = f.minY
        reset()
        surfaceUID = world.surfaces[.ground(world.displays[display].id)]?.uid ?? -1
        surfaceMinX = world.surface(uid: surfaceUID)?.minX ?? 0
        phase = .driving
        events.append(.started)
    }

    /// Drops the plough onto one end of a window's top edge, facing along it.
    public func start(world: SnowWorld, onSurface s: SnowSurface, fromLeft: Bool) {
        guard let d = world.displays.firstIndex(where: { $0.frame.contains(s.minX + s.width * 0.5, s.baseY - 1) }) else { return }
        let f = world.displays[d].frame
        displayIndex = d
        dir = fromLeft ? 1 : -1
        x = fromLeft ? s.minX + 58 : s.maxX - 58
        reset()
        // Fall in from above, starting no higher than just under the menu bar.
        groundY = min(s.baseY + 240, f.maxY - 40)
        airborne = true
        surfaceUID = -1
        phase = .driving
        events.append(.started)
    }

    /// Windows-only target for `start(world:onSurface:)`: wide, in front, still, visible below the
    /// menu bar, and deep in snow. Returns the snowiest one, if any.
    public static func windowToClear(in world: SnowWorld, minFill: Float) -> SnowSurface? {
        var best: (SnowSurface, Float)?
        for s in world.surfaceList where !s.hidden {
            guard case .window = s.key, s.rank == 0, s.width >= 300,
                  let d = world.displays.first(where: { $0.frame.contains(s.minX + s.width * 0.5, s.baseY - 1) }),
                  s.baseY < d.frame.maxY - 110, s.baseY > d.frame.minY + 60,
                  simd_length(s.velocity) < 5 else { continue }
            let exposed = s.exposed.reduce(0) { $0 + ($1 ? 1 : 0) }
            guard Float(exposed) >= Float(s.cellCount) * 0.85 else { continue }
            let fill = s.totalVolume / (s.width * s.maxHeight)
            if fill >= minFill && (best == nil || fill > best!.1) { best = (s, fill) }
        }
        return best?.0
    }

    private func reset() {
        speed = 0; lastSpeed = 0; berm = 0; turn = 1; cleared = 0; dumped = 0
        airborne = false; vy = 0; airTime = 0; dumpedHere = false
        lift = 0; liftVel = 0; pitch = 0; pitchVel = 0
    }

    public func stop() { phase = .idle; berm = 0; airborne = false }

    public func step(dt: Float, world: SnowWorld, balls: SnowballSystem?, fx: FXSystem?) {
        guard phase != .idle, world.displays.indices.contains(displayIndex) else { return }
        let f = world.displays[displayIndex].frame
        beacon += dt * 2 * .pi * 1.1

        // --- Where are the wheels? Ride along with a moving window; fall if the support goes away.
        var ground: SnowSurface? = airborne ? nil : world.surface(uid: surfaceUID)
        if !airborne {
            if let s = ground, !s.hidden {
                if case .window = s.key, simd_length(s.acceleration) > 1300 {
                    takeOff(); ground = nil          // shaken or flung off
                } else {
                    x += s.minX - surfaceMinX
                    surfaceMinX = s.minX
                    groundY = s.baseY
                }
            } else if let s = ground, s.hidden {
                phase = .idle; berm = 0; events.append(.finished); return   // window gone to another space
            } else {
                takeOff(); ground = nil              // window closed under it
            }
        }
        let onWindow: Bool = { if let g = ground, case .window = g.key { return true }; return false }()

        // --- Speed control
        let load = clampf(berm / Self.bermCapacity, 0, 1)
        var target: Float = 0
        switch phase {
        case .driving, .leaving:
            target = Self.cruise * (1 - 0.4 * load) * (onWindow ? 0.75 : 1)
            // On a window, the first pass pulls up at the far edge (then turns back for the rest).
            if phase == .driving && onWindow, let g = ground {
                let gap = ((dir > 0 ? g.maxX : g.minX) - bladeX) * dir
                target = min(target, (2 * 45 * max(gap, 0)).squareRoot() + 4)
            }
            if phase == .driving, let obstacle = snowmanAhead(balls: balls, ground: ground) {
                let gap = abs(obstacle - bladeX) - 10
                // v = √(2·a·d): arrive at the gap with zero speed, braking at a gentle 45 pt/s².
                target = min(target, (2 * 45 * max(gap, 0)).squareRoot())
                if gap < 1.5 && speed < 4 {
                    phase = .waiting
                    waitUntil = world.time + 2.2
                    events.append(.honk(SIMD2(bladeX, groundY + 20)))
                }
            }
        case .braking, .waiting, .turning:
            target = 0
        case .idle:
            break
        }
        if phase == .waiting && world.time >= waitUntil {
            // Leave the berm where it is, as a heap of snow, then turn round.
            if let g = ground, berm > 0, !airborne {
                g.deposit(volume: berm, atX: bladeX + dir * 8, spreadCells: 8)
                berm = 0
            }
            phase = .turning
        }
        if phase == .turning {
            turn -= dt * 1.6
            if turn <= -1 {
                turn = 1
                dir = -dir
                dumpedHere = false
                phase = .leaving
                events.append(.turnedAround)
            }
        }
        if target >= speed {
            speed += (target - speed) * (1 - expf(-dt * 0.9))      // eases away gently
        } else {
            speed = max(target, speed - 80 * dt)                   // brakes along the stopping curve
        }
        let accel = (speed - lastSpeed) / dt
        lastSpeed = speed
        let dx = dir * speed * (airborne ? 0.8 : 1) * dt
        let oldBlade = bladeX
        x += dx
        if !airborne { wheelAngle -= dx / Self.wheelRadius }

        // --- In the air: gravity, then land on the first surface below (or the bottom of the display).
        if airborne {
            airTime += dt
            let oldY = groundY
            vy -= SnowWorld.gravity * 0.6 * dt
            groundY += vy * dt
            var landing = world.surfaceCrossing(x: x, fromY: oldY, toY: groundY).map { ($0.0, $0.2) }
            if landing == nil && groundY <= f.minY, let g = world.surfaces[.ground(world.displays[displayIndex].id)] {
                landing = (g, f.minY)
            }
            if let (s, top) = landing {
                airborne = false
                surfaceUID = s.uid
                surfaceMinX = s.minX
                groundY = s.baseY
                liftVel += vy * 0.12                       // the suspension takes the hit
                pitchVel += vy * 0.004
                events.append(.landed(SIMD2(x, top), speed: -vy))
                world.spawnPowder(at: SIMD2(x, top + 2), count: 10, spread: 60)
                vy = 0
                dumpedHere = false
                ground = s
            } else if airTime > 5 || groundY < f.minY - 200 {
                phase = .idle; airborne = false; berm = 0; events.append(.finished); return
            }
        }
        let onWindowNow: Bool = { if !airborne, let g = ground, case .window = g.key { return true }; return false }()

        // --- Blade: collect everything above a thin packed layer into the berm.
        if let g = ground, !airborne, phase == .driving || phase == .leaving {
            let a = min(oldBlade, bladeX), b = max(oldBlade, bladeX)
            if let c0 = g.cellIndex(forX: max(a, g.minX)), let c1 = g.cellIndex(forX: min(b, g.maxX - 0.01)), c0 <= c1 {
                for c in c0...c1 where g.heights[c] > Self.residual {
                    let take = g.heights[c] - Self.residual
                    g.heights[c] = Self.residual
                    berm += take * SnowSurface.cellWidth
                    cleared += take * SnowSurface.cellWidth
                }
            }
            balls?.pushBalls(onSurfaceUID: g.uid, bladeX: bladeX, dir: dir)
            if berm > Self.bermCapacity {
                let excess = berm - Self.bermCapacity
                berm = Self.bermCapacity
                if case .window = g.key {
                    // A full berm on a window spills over the front of it and tumbles down.
                    world.dropSnow(volume: excess, at: SIMD2(bladeX + dir * 6, groundY + 10), velocity: SIMD2(dir * 25, 15), fromUID: g.uid)
                    dumped += excess
                } else {
                    // Overflow sprays up and away over the blade.
                    world.spawnPowder(at: SIMD2(bladeX + dir * 6, groundY + 18), count: min(8, 1 + Int(excess / 3)), spread: 70)
                }
            }
        }

        // --- Window edge ahead: the berm goes over the side, then the plough follows it down.
        if onWindowNow, let g = ground {
            let edge = dir > 0 ? g.maxX : g.minX
            if !dumpedHere && (bladeX - edge) * dir > -2.5 {
                dumpedHere = true
                if berm > 0 {
                    world.dropSnow(volume: berm, at: SIMD2(edge + dir * 4, g.baseY + 8),
                                   velocity: SIMD2(dir * max(speed, 30) * 1.2, 30), fromUID: g.uid)
                    events.append(.dumped(SIMD2(edge, g.baseY), volume: berm))
                    dumped += berm
                    berm = 0
                }
                if phase == .driving {
                    // First pass done: a toot, then back the other way for the snow behind the start.
                    phase = .waiting
                    waitUntil = world.time + 0.9
                    events.append(.honk(SIMD2(bladeX, groundY + 20)))
                }
            }
            if phase == .leaving && (x - edge) * dir > 4 { takeOff() }   // front wheels past the edge: over it goes
        }

        // --- Suspension: spring-damper on lift and pitch, driven by bumps, load and acceleration.
        let bumpF = airborne ? 0 : 0.55 * valueNoise((x + dir * Self.wheelBase) * 0.09, 3.1)
        let bumpR = airborne ? 0 : 0.55 * valueNoise((x - dir * Self.wheelBase) * 0.09, 3.1)
        let targetLift = (bumpF + bumpR) * 0.5
        let targetPitch = airborne ? -0.22 :                  // nose dips while falling
            (bumpF - bumpR) / (2 * Self.wheelBase) * dir
            - load * 0.035                       // heavy berm pushes the nose down
            - clampf(accel, -80, 80) * 0.0007    // squat when pulling away, dive when braking
        liftVel += ((targetLift - lift) * 220 - liftVel * 15) * dt
        lift += liftVel * dt
        pitchVel += ((targetPitch - pitch) * 160 - pitchVel * 11) * dt
        pitch += pitchVel * dt

        // --- Exhaust
        exhaustTimer -= dt
        if exhaustTimer <= 0, let fx {
            let pipe = SIMD2<Float>(x - dir * turn * 36, groundY + 58 + lift)
            let effort = 0.4 + load * 0.6 + max(0, accel) * 0.02
            fx.emit(FXParticle(pos: pipe, vel: SIMD2(-dir * 12 + fx.random(-6, 6), 26 + fx.random(0, 14)),
                               size: 2.6, growth: 7, rot: fx.random(0, 6.28), spin: fx.random(-1, 1),
                               color: SIMD4(0.55, 0.56, 0.6, 0.30 * min(1, effort)),
                               endColor: SIMD4(0.75, 0.76, 0.8, 0), life: fx.random(1.1, 1.8),
                               kind: .smoke, drag: 0.8, buoyancy: 14, windFactor: 0.6, seed: fx.random()))
            exhaustTimer = 0.22 / max(0.4, effort)
        }

        // --- Off the side of the display: done.
        if !airborne && !onWindowNow && ((dir > 0 && x > f.maxX + 90) || (dir < 0 && x < f.minX - 90)) {
            berm = 0
            phase = .idle
            events.append(.finished)
        }
    }

    private func takeOff() {
        airborne = true
        surfaceUID = -1
        vy = 20
        airTime = 0
    }

    /// Nearest snowman base on this plough's surface, ahead of the blade.
    private func snowmanAhead(balls: SnowballSystem?, ground: SnowSurface?) -> Float? {
        guard let balls, let ground else { return nil }
        var best: Float?
        for sm in balls.snowmen {
            guard let b = balls.ball(sm.bottomID), b.mode == .resting, b.surfaceUID == ground.uid else { continue }
            let near = b.pos.x - dir * b.radius
            let ahead = (near - bladeX) * dir
            if ahead > -2 && ahead < 400 {
                if best == nil || abs(near - bladeX) < abs(best! - bladeX) { best = near }
            }
        }
        return best
    }
}

extension SnowballSystem {
    /// Single balls on the ground get shoved along by the plough blade.
    public func pushBalls(onSurfaceUID uid: Int, bladeX: Float, dir: Float) {
        let inSnowman = Set(snowmen.flatMap { [$0.bottomID, $0.middleID, $0.topID] })
        for i in balls.indices where balls[i].mode == .resting && balls[i].surfaceUID == uid && !inSnowman.contains(balls[i].id) {
            guard let s = world.surface(uid: uid) else { continue }
            let r = balls[i].radius
            let near = balls[i].pos.x - dir * r
            if (bladeX - near) * dir > 0 && (bladeX - near) * dir < r * 2 {
                let newX = bladeX + dir * r
                let dx = newX - balls[i].pos.x
                balls[i].localX = newX - s.minX
                balls[i].roll -= dx / max(r, 1)
                if s.cellIndex(forX: newX) == nil {
                    if case .window = s.key {
                        // Shoved off the end of a window: it tumbles down like the snow.
                        balls[i].mode = .falling
                        balls[i].vel = SIMD2(dir * 70, 40)
                    } else {
                        balls[i].volume = 0                                  // pushed off the screen
                    }
                }
            }
        }
    }
}
