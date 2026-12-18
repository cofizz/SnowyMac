import Foundation
import simd

public struct PointerState: Sendable {
    public var position: SIMD2<Float>
    /// The "gather" modifier (⌥) is held.
    public var gather: Bool
    public init(position: SIMD2<Float>, gather: Bool) { self.position = position; self.gather = gather }
}

public struct Snowball: Sendable {
    public enum Mode: Sendable { case rolling, carried, falling, resting, stacked }

    public let id: Int
    public var pos: SIMD2<Float>
    public var vel = SIMD2<Float>(0, 0)
    public var volume: Float
    public var roll: Float = 0
    public var mode: Mode
    public var surfaceUID = -1
    public var localX: Float = 0
    public var belowID = -1
    public var stackOffset: Float = 0
    public var stackOffsetVel: Float = 0
    public var squash: Float = 0            // + = flattened
    public var squashVel: Float = 0
    public var seed: Float
    public var visible = true
    public var age: Float = 0

    public var radius: Float { (volume / .pi).squareRoot() }
    /// How deep a ball sits into the snow / the ball below (fraction of radius).
    static let embed: Float = 0.82
    public var bottom: Float { pos.y - radius * Self.embed }
    public var top: Float { pos.y + radius * 0.9 }
}

public struct Snowman: Sendable {
    public let bottomID: Int, middleID: Int, topID: Int
    public let born: Double
    public var look: Float = 0              // -1 … 1, head turns toward the pointer
    public var nextBlink: Double
    public var blinkUntil: Double = 0
    public var wave: Float = 0              // 0 … 1, arm raised when the pointer is close
    public var hatOffset: Float = 0         // spring: hat hop
    public var hatVel: Float = 0
    public let palette: Int
}

public enum SnowballEvent: Sendable {
    case created(SIMD2<Float>)
    case landed(SIMD2<Float>, speed: Float, radius: Float)
    case stacked(SIMD2<Float>)
    case splat(SIMD2<Float>, radius: Float)
    case snowmanBuilt(SIMD2<Float>, height: Float)
    case snowmanBroken(SIMD2<Float>)
}

/// Snowballs and snowmen. Volume comes out of, and returns to, the snow piles of `SnowWorld`.
public final class SnowballSystem {
    unowned let world: SnowWorld
    public internal(set) var balls: [Snowball] = []
    public private(set) var snowmen: [Snowman] = []
    public private(set) var heldID: Int?
    public var enabled = true
    public var events: [SnowballEvent] = []

    public static let maxBalls = 15
    public static let maxRadius: Float = 26
    static let gravity: Float = 1500

    private var nextID = 1
    private var rng = SplitMix(seed: 0x5A0B)
    private var lastPointer: SIMD2<Float>?

    public init(world: SnowWorld) { self.world = world }

    public func ball(_ id: Int) -> Snowball? { balls.first { $0.id == id } }
    private func index(_ id: Int) -> Int? { balls.firstIndex { $0.id == id } }

    public var totalVolume: Float { balls.reduce(0) { $0 + $1.volume } }

    public func removeAll() { balls.removeAll(); snowmen.removeAll(); heldID = nil }

    // MARK: - Step

    public func step(dt: Float, pointer: PointerState?) {
        guard dt > 0 else { return }
        handlePointer(dt: dt, pointer: enabled ? pointer : nil)
        for i in balls.indices where balls[i].id != heldID { simulate(i, dt: dt) }
        for i in balls.indices { balls[i].age += dt; springSquash(i, dt: dt) }
        applyHeat(dt: dt)
        balls.removeAll { $0.volume <= 0 }
        updateSnowmen(dt: dt, pointer: pointer)
    }

    // MARK: Pointer

    private func handlePointer(dt: Float, pointer: PointerState?) {
        guard let pointer, pointer.gather else {
            if let id = heldID, let i = index(id) {
                // Let go: the ball keeps its momentum (a gentle throw is possible).
                if balls[i].mode == .carried || balls[i].mode == .rolling {
                    // Released roughly above a stack: drop straight down instead of flinging past it.
                    let me = balls[i]
                    if balls.contains(where: { o in
                        o.id != me.id && (o.mode == .resting || o.mode == .stacked)
                            && abs(o.pos.x - me.pos.x) < (o.radius + me.radius) * 0.9 && o.pos.y < me.pos.y
                            && !balls.contains { $0.belowID == o.id }
                    }) {
                        balls[i].vel.x *= 0.15
                    }
                    balls[i].mode = .falling
                    let v = balls[i].vel
                    let speed = simd_length(v)
                    if speed > 900 { balls[i].vel = v / speed * 900 }
                    if balls[i].mode == .falling && balls[i].vel.y < 0 { balls[i].vel.y *= 0.5 }
                }
            }
            heldID = nil
            lastPointer = pointer?.position
            return
        }
        let p = pointer.position
        defer { lastPointer = p }

        if heldID == nil {
            // Pick up the top ball of a stack under the pointer…
            if let i = balls.indices.first(where: { j in
                let b = balls[j]
                return b.visible && simd_distance(b.pos, p) < b.radius + 6 && !balls.contains { $0.belowID == b.id }
            }) {
                heldID = balls[i].id
                balls[i].mode = .carried
                balls[i].belowID = -1
                balls[i].surfaceUID = -1
                return
            }
            // …or start a new one from snow under the pointer.
            guard balls.count < Self.maxBalls,
                  let (s, c, top) = world.surfaceHit(x: p.x, y: p.y, above: 16, below: 6),
                  s.heights[c] > 0.7 else { return }
            let scooped = scoop(s, aroundCell: c, maxVolume: 36)
            guard scooped >= 6 else { return }
            let r = (scooped / .pi).squareRoot()
            var b = Snowball(id: nextID, pos: SIMD2(p.x, top + r * Snowball.embed), volume: scooped,
                             mode: .rolling, seed: rng.unit())
            b.surfaceUID = s.uid
            b.localX = p.x - s.minX
            b.squash = -0.25   // pops into existence
            nextID += 1
            balls.append(b)
            heldID = b.id
            events.append(.created(b.pos))
            return
        }

        guard let id = heldID, let i = index(id) else { heldID = nil; return }
        var b = balls[i]
        let r = b.radius
        switch b.mode {
        case .rolling:
            guard let s = world.surface(uid: b.surfaceUID), !s.hidden else { b.mode = .carried; break }
            let surfTop = b.pos.y - r * Snowball.embed
            if p.y > surfTop + r * 2 + 30 { b.mode = .carried; break }
            let follow = (p.x - b.pos.x) * (1 - expf(-dt * 14))
            let dx = clampf(follow, -520 * dt, 520 * dt)
            let nx = b.pos.x + dx
            guard let c = s.cellIndex(forX: nx), s.exposed[c] else { b.mode = .carried; break }
            // Collect snow from under the ball; it leaves a groove behind it.
            if abs(dx) > 0.01 && b.radius < Self.maxRadius {
                let taken = collect(s, centreX: nx, halfWidth: max(r * 0.75, 3), distance: abs(dx),
                                    limit: .pi * Self.maxRadius * Self.maxRadius - b.volume)
                b.volume += taken
            }
            b.roll -= dx / max(r, 1)
            b.vel = SIMD2(dx / dt, 0)
            let nr = b.radius
            b.pos = SIMD2(nx, s.topY(cell: c) + nr * Snowball.embed)
            b.localX = nx - s.minX
        case .carried:
            let target = SIMD2<Float>(p.x, p.y - r * 0.3)
            let old = b.pos
            b.pos += (target - b.pos) * (1 - expf(-dt * 16))
            b.vel = (b.pos - old) / dt
            b.roll -= (b.pos.x - old.x) / max(r, 1) * 0.4
            // Lowered back onto snow: roll again.
            if let (s, c, top) = world.surfaceHit(x: b.pos.x, y: b.pos.y - r * Snowball.embed, above: 3, below: 4) {
                b.mode = .rolling
                b.surfaceUID = s.uid
                b.localX = b.pos.x - s.minX
                b.pos.y = top + r * Snowball.embed
                _ = c
            }
        default:
            b.mode = .carried
        }
        balls[i] = b
    }

    // MARK: Physics

    private func simulate(_ i: Int, dt: Float) {
        var b = balls[i]
        let r = b.radius
        switch b.mode {
        case .falling, .carried, .rolling:
            b.mode = .falling
            let prevBottom = b.bottom
            b.vel.y -= Self.gravity * dt
            b.vel *= (1 - 0.25 * dt)
            b.pos += b.vel * dt
            b.roll -= b.vel.x * dt / max(r, 1)
            let bottom = b.bottom
            let speed = simd_length(b.vel)

            // Onto the top of another ball?
            var landed = false
            for j in balls.indices where j != i {
                let o = balls[j]
                guard o.mode == .resting || o.mode == .stacked, o.visible,
                      !balls.contains(where: { $0.belowID == o.id && $0.id != b.id }) else { continue }
                let dx = b.pos.x - o.pos.x
                let reach = (r + o.radius) * 0.55
                let oTop = o.pos.y + o.radius * 0.86
                if abs(dx) < reach && prevBottom >= oTop - 3 && bottom < oTop {
                    if speed > 1100 { splatOnto(o.pos, volume: b.volume, radius: r); b.volume = 0; balls[i] = b; return }
                    b.mode = .stacked
                    b.belowID = o.id
                    b.stackOffset = dx
                    b.stackOffsetVel = b.vel.x * 0.1
                    b.squash = min(0.35, speed / 2200)
                    b.vel = .zero
                    events.append(.stacked(b.pos))
                    landed = true
                    break
                } else if abs(dx) < r + o.radius * 0.95 && bottom < oTop && b.pos.y > o.pos.y {
                    // Glancing blow: slide off the side.
                    b.vel.x += (dx >= 0 ? 1 : -1) * 900 * dt
                }
            }
            if landed { break }
            // Onto a snow surface?
            if let (s, c, top) = world.surfaceCrossing(x: b.pos.x, fromY: prevBottom, toY: bottom) {
                if speed > 1000 {
                    // A hard landing bursts the ball back into snow.
                    s.deposit(volume: b.volume, atX: b.pos.x, spreadCells: max(2, Int(r / SnowSurface.cellWidth)))
                    world.spawnPowder(at: SIMD2(b.pos.x, top), count: 8, spread: 90)
                    events.append(.splat(SIMD2(b.pos.x, top), radius: r))
                    b.volume = 0
                    break
                }
                b.mode = .resting
                b.surfaceUID = s.uid
                b.localX = b.pos.x - s.minX
                b.pos.y = top + r * Snowball.embed
                b.squash = min(0.35, speed / 2000)
                b.vel = .zero
                events.append(.landed(b.pos, speed: speed, radius: r))
                _ = c
            }
            // Fell off every display.
            if !world.displays.contains(where: { $0.frame.insetBy(-80).contains(b.pos.x, b.pos.y) }) { b.volume = 0 }

        case .resting:
            guard let s = world.surface(uid: b.surfaceUID), !s.hidden || b.visible else { b.mode = .falling; break }
            if s.hidden { b.visible = false; break }
            let x = s.minX + b.localX
            guard let c = s.cellIndex(forX: x) else { b.mode = .falling; break }
            b.visible = s.exposed[c]
            // Knocked off by a sharp jerk or a shake.
            if case .window = s.key, simd_length(s.acceleration) > 1300 || simd_length(s.velocity) > 1500 {
                b.mode = .falling
                b.vel = s.velocity * 0.7 + SIMD2(0, 60)
                break
            }
            b.pos = SIMD2(x, s.topY(cell: c) + r * Snowball.embed)
            b.vel = s.velocity

        case .stacked:
            guard let j = index(b.belowID), balls[j].mode == .resting || balls[j].mode == .stacked else {
                b.mode = .falling
                b.vel = SIMD2(rng.signed() * 80, 60)
                b.belowID = -1
                break
            }
            let o = balls[j]
            // Balanced near the centre, a ball settles; too far off it rolls off.
            let limit = o.radius * 0.38
            if abs(b.stackOffset) < limit {
                b.stackOffsetVel += (-b.stackOffset * 60 - b.stackOffsetVel * 9) * dt
            } else {
                b.stackOffsetVel += (b.stackOffset > 0 ? 1 : -1) * 500 * dt
            }
            b.stackOffset += b.stackOffsetVel * dt
            b.roll -= b.stackOffsetVel * dt / max(r, 1)
            if abs(b.stackOffset) > (r + o.radius) * 0.6 {
                b.mode = .falling
                b.vel = SIMD2(b.stackOffsetVel, 0)
                b.belowID = -1
                break
            }
            b.visible = o.visible
            b.pos = SIMD2(o.pos.x + b.stackOffset, o.pos.y + o.radius * 0.86 + r * 0.86)
            b.vel = o.vel
        }
        balls[i] = b
    }

    private func springSquash(_ i: Int, dt: Float) {
        var b = balls[i]
        b.squashVel += (-b.squash * 320 - b.squashVel * 14) * dt
        b.squash += b.squashVel * dt
        balls[i] = b
    }

    private func applyHeat(dt: Float) {
        guard !world.heatSources.isEmpty else { return }
        for i in balls.indices {
            for h in world.heatSources {
                let d = simd_distance(balls[i].pos, h.position)
                guard d < h.radius else { continue }
                let k = 1 - d / h.radius
                // Melting removes volume in proportion to exposed surface (∝ radius).
                balls[i].volume = max(0, balls[i].volume - h.power * k * k * dt * balls[i].radius * 6)
                if balls[i].radius < 2.2 { balls[i].volume = 0 }
            }
        }
    }

    private func splatOnto(_ p: SIMD2<Float>, volume: Float, radius: Float) {
        world.spawnPowder(at: p, count: 8, spread: 90)
        events.append(.splat(p, radius: radius))
        if let (s, _, _) = world.surfaceHit(x: p.x, y: p.y, above: 400, below: 2000) {
            s.deposit(volume: volume, atX: p.x, spreadCells: max(2, Int(radius / SnowSurface.cellWidth)))
        }
    }

    // MARK: Snow transfer

    private func scoop(_ s: SnowSurface, aroundCell c: Int, maxVolume: Float) -> Float {
        var v: Float = 0
        for o in -5...5 {
            let j = c + o
            guard j >= 0, j < s.cellCount, s.exposed[j] else { continue }
            let take = min(s.heights[j] * 0.8, (maxVolume - v) / SnowSurface.cellWidth)
            guard take > 0 else { continue }
            s.heights[j] -= take
            v += take * SnowSurface.cellWidth
        }
        return v
    }

    /// Collect snow from under a ball that rolled `distance` points: it gathers roughly the full depth
    /// of snow along its path (area = average height × distance), taken from the cells under it.
    private func collect(_ s: SnowSurface, centreX: Float, halfWidth: Float, distance: Float, limit: Float) -> Float {
        guard limit > 0, distance > 0 else { return 0 }
        let first = max(0, Int((centreX - halfWidth - s.minX) / SnowSurface.cellWidth))
        let last = min(s.cellCount - 1, Int((centreX + halfWidth - s.minX) / SnowSurface.cellWidth))
        guard first <= last else { return 0 }
        var weighted: Float = 0, weights: Float = 0
        for c in first...last where s.exposed[c] {
            let d = abs(s.cellCenterX(c) - centreX) / max(halfWidth, 1)
            let w = max(0, 1 - d * d)
            weighted += s.heights[c] * w * s.heights[c]
            weights += s.heights[c] * w
        }
        guard weights > 0 else { return 0 }
        let avgH = weighted / weights
        let want = min(avgH * distance * 0.95, limit)
        // Take it in proportion to how much snow each cell holds (deep snow gives more).
        var taken: Float = 0
        for c in first...last where s.exposed[c] {
            let d = abs(s.cellCenterX(c) - centreX) / max(halfWidth, 1)
            let w = max(0, 1 - d * d)
            let share = s.heights[c] * w / weights
            let take = min(s.heights[c], want * share / SnowSurface.cellWidth)
            s.heights[c] -= take
            taken += take * SnowSurface.cellWidth
        }
        return taken
    }

    // MARK: Snowmen

    private func updateSnowmen(dt: Float, pointer: PointerState?) {
        var found: [(Int, Int, Int)] = []
        for b in balls where b.mode == .resting && b.visible {
            guard let m = balls.first(where: { $0.belowID == b.id && $0.mode == .stacked }),
                  let t = balls.first(where: { $0.belowID == m.id && $0.mode == .stacked }),
                  !balls.contains(where: { $0.belowID == t.id }) else { continue }
            let rb = b.radius, rm = m.radius, rt = t.radius
            if rb >= rm * 0.75 && rm >= rt * 0.9 && rt >= 4.5 && abs(m.stackOffset) < rb * 0.3 && abs(t.stackOffset) < rm * 0.3 {
                found.append((b.id, m.id, t.id))
            }
        }
        let now = world.time
        // Broken snowmen
        for sm in snowmen where !found.contains(where: { $0 == (sm.bottomID, sm.middleID, sm.topID) }) {
            if let t = ball(sm.topID) { events.append(.snowmanBroken(t.pos)) }
        }
        snowmen.removeAll { sm in !found.contains(where: { $0 == (sm.bottomID, sm.middleID, sm.topID) }) }
        // New snowmen
        for f in found where !snowmen.contains(where: { ($0.bottomID, $0.middleID, $0.topID) == f }) {
            snowmen.append(Snowman(bottomID: f.0, middleID: f.1, topID: f.2, born: now,
                                   nextBlink: now + Double(rng.range(2, 4)), palette: Int(rng.unit() * 3)))
            if let t = ball(f.2), let b = ball(f.0) {
                events.append(.snowmanBuilt(t.pos, height: t.top - b.bottom))
            }
        }
        // Idle behaviour
        for k in snowmen.indices {
            var sm = snowmen[k]
            guard let head = ball(sm.topID) else { continue }
            if now >= sm.nextBlink {
                sm.blinkUntil = now + 0.13
                sm.nextBlink = now + Double(rng.range(2.5, 6.5))
                if rng.unit() < 0.2 { sm.nextBlink = now + 0.3 }   // occasional double blink
            }
            var targetLook: Float = 0, targetWave: Float = 0
            if let p = pointer?.position {
                let d = p - head.pos
                let dist = simd_length(d)
                if dist < 320 { targetLook = clampf(d.x / 160, -1, 1) }
                if dist < 110 { targetWave = 1 }
            }
            sm.look += (targetLook - sm.look) * (1 - expf(-dt * 4))
            sm.wave += (targetWave - sm.wave) * (1 - expf(-dt * (targetWave > sm.wave ? 5 : 2)))
            sm.hatVel += (-sm.hatOffset * 260 - sm.hatVel * 9) * dt
            sm.hatOffset += sm.hatVel * dt
            snowmen[k] = sm
        }
    }

    /// Give the hat a little hop (e.g. when the snowman is poked by a passing ball or the pointer arrives).
    public func hopHat(_ index: Int) {
        guard snowmen.indices.contains(index) else { return }
        snowmen[index].hatVel += 60
    }

    // MARK: Testing / scripting

    /// Create a ball directly (used by tests and the snowman kit from a present).
    @discardableResult
    public func spawnBall(at p: SIMD2<Float>, volume: Float) -> Int {
        var b = Snowball(id: nextID, pos: p, volume: volume, mode: .falling, seed: rng.unit())
        b.vel = .zero
        nextID += 1
        balls.append(b)
        return b.id
    }
}

extension SnowWorld {
    /// The exposed snow surface whose top at x lies in [y - above, y + below] (the point may hover up to
    /// `above` points over the snow, or sit `below` points inside it). The highest match wins.
    public func surfaceHit(x: Float, y: Float, above: Float, below: Float) -> (SnowSurface, Int, Float)? {
        var best: (SnowSurface, Int, Float)?
        for s in surfaceList where !s.hidden {
            guard let c = s.cellIndex(forX: x), s.exposed[c] else { continue }
            let top = s.topY(cell: c)
            if top <= y + below && top >= y - above {
                if best == nil || top > best!.2 { best = (s, c, top) }
            }
        }
        return best
    }

    /// The exposed surface (if any) whose top lies between two heights at x — for things falling through it.
    public func surfaceCrossing(x: Float, fromY: Float, toY: Float) -> (SnowSurface, Int, Float)? {
        var best: (SnowSurface, Int, Float)?
        for s in surfaceList where !s.hidden {
            guard let c = s.cellIndex(forX: x), s.exposed[c] else { continue }
            let top = s.topY(cell: c)
            if fromY >= top - 1 && toY < top {
                if best == nil || top > best!.2 { best = (s, c, top) }
            }
        }
        return best
    }
}
