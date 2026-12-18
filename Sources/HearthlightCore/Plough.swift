import Foundation
import simd

public enum PloughEvent: Sendable {
    case started
    case honk(SIMD2<Float>)
    case turnedAround
    case finished
}

/// A small snowplough that drives along the bottom of a display, collecting real snow from the ground
/// pile into a berm in front of its blade. It stops for snowmen, honks, turns round and leaves.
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
        speed = 0; berm = 0; turn = 1; cleared = 0
        phase = .driving
        events.append(.started)
    }

    public func stop() { phase = .idle; berm = 0 }

    public func step(dt: Float, world: SnowWorld, balls: SnowballSystem?, fx: FXSystem?) {
        guard phase != .idle, world.displays.indices.contains(displayIndex) else { return }
        let f = world.displays[displayIndex].frame
        groundY = f.minY
        let ground = world.surfaces[.ground(world.displays[displayIndex].id)]
        beacon += dt * 2 * .pi * 1.1

        // --- Speed control
        let load = clampf(berm / Self.bermCapacity, 0, 1)
        var target: Float = 0
        switch phase {
        case .driving, .leaving:
            target = Self.cruise * (1 - 0.4 * load)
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
            if let g = ground, berm > 0 {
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
        let dx = dir * speed * dt
        let oldBlade = bladeX
        x += dx
        wheelAngle -= dx / Self.wheelRadius

        // --- Blade: collect everything above a thin packed layer into the berm.
        if let g = ground, phase == .driving || phase == .leaving {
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
                // Overflow sprays up and away over the blade.
                let excess = berm - Self.bermCapacity
                berm = Self.bermCapacity
                world.spawnPowder(at: SIMD2(bladeX + dir * 6, groundY + 18), count: min(8, 1 + Int(excess / 3)), spread: 70)
            }
        }

        // --- Suspension: spring-damper on lift and pitch, driven by bumps, load and acceleration.
        let bumpF = 0.55 * valueNoise((x + dir * Self.wheelBase) * 0.09, 3.1)
        let bumpR = 0.55 * valueNoise((x - dir * Self.wheelBase) * 0.09, 3.1)
        let targetLift = (bumpF + bumpR) * 0.5
        let targetPitch = (bumpF - bumpR) / (2 * Self.wheelBase) * dir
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

        // --- Off the far edge: done.
        if (dir > 0 && x > f.maxX + 90) || (dir < 0 && x < f.minX - 90) {
            berm = 0
            phase = .idle
            events.append(.finished)
        }
    }

    /// Nearest snowman base on this plough's ground, ahead of the blade.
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
                if s.cellIndex(forX: newX) == nil { balls[i].volume = 0 }   // pushed off the screen
            }
        }
    }
}
