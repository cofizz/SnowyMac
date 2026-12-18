import Foundation
import simd

public enum ParticleKind: UInt8, Sendable {
    case flake = 0      // falling snowflake
    case clump = 1      // chunk of shed snow, carries volume
    case powder = 2     // short-lived puff when snow breaks apart
    case settled = 3    // a flake that just landed, fading into the pile
}

public struct Particle: Sendable {
    public var pos: SIMD2<Float>
    public var vel: SIMD2<Float>
    public var size: Float          // radius, pt
    public var depth: Float         // 0 far … 1 near
    public var phase: Float
    public var flutterFreq: Float
    public var flutterAmp: Float
    public var response: Float      // how quickly velocity follows the air (1/s)
    public var rot: Float
    public var spin: Float
    public var alpha: Float
    public var kind: ParticleKind
    public var age: Float
    public var life: Float
    public var mass: Float          // carried volume (clumps)
    public var surfaceUID: Int32    // settled: surface it sits on; clump: surface to ignore briefly
    public var anchorX: Float       // settled: x offset from surface minX
    public var seed: Float
    public var home: Int32          // index of display it belongs to (falling flakes)
    /// Flakes: random 0…1 roll deciding which window layers it can land on.
    /// Clumps: rank of the surface they fell from (they can land only on that layer or nearer).
    public var layer: Float = 0
}

public struct WindowSnapshot: Sendable {
    public var id: UInt32
    public var frame: Box
    public init(id: UInt32, frame: Box) { self.id = id; self.frame = frame }
}

public struct DisplayInfo: Sendable, Equatable {
    public var id: UInt32
    public var frame: Box
    /// Dock shelf on this display, if known (Accessibility).
    public var dock: Box?
    public init(id: UInt32, frame: Box, dock: Box? = nil) { self.id = id; self.frame = frame; self.dock = dock }
}

/// Something warm on the desktop (the fireplace). Melts piles and evaporates flakes nearby.
public struct HeatSource: Sendable {
    public var position: SIMD2<Float>   // centre of the heat, global points
    public var radius: Float
    public var power: Float             // extra melt in pt/s at the centre
    public init(position: SIMD2<Float>, radius: Float, power: Float) {
        self.position = position; self.radius = radius; self.power = power
    }
}

public struct SnowConfig: Sendable {
    public var snowing = true
    public var intensity: Float = 0.55          // 0…1
    public var wind: Float = 0.35               // 0…1 (steady + gusts)
    public var windDirection: Float = 1         // -1 left, +1 right
    public var flakeScale: Float = 1            // 0.6…1.6
    public var accumulationRate: Float = 0.5    // 0…1
    public var meltRate: Float = 0.3            // 0…1
    public var accumulateOnWindows = true
    public var accumulateOnGround = true
    public var accumulateOnDock = true
    public var shakeToClear = true
    public var quality: Float = 1               // 0.2…1 from the governor
    public var reduceMotion = false
    public init() {}
}

/// The snow simulation. Pure, deterministic for a given seed, independent of AppKit.
/// All positions are global Cocoa points (y up).
public final class SnowWorld {
    public var config = SnowConfig()
    public private(set) var particles: [Particle] = []
    public private(set) var surfaces: [SurfaceKey: SnowSurface] = [:]
    public private(set) var surfaceList: [SnowSurface] = []   // stable iteration order
    public private(set) var displays: [DisplayInfo] = []
    public private(set) var time: Double = 0
    public private(set) var windowOrder: [UInt32] = []        // front to back
    /// 0…1 envelope applied to falling flakes so starting/stopping never pops.
    public private(set) var fade: Float = 0
    public var wind = WindField()
    public var heatSources: [HeatSource] = []

    public static let gravity: Float = 1500          // pt/s², for clumps
    public static let maxParticles = 14_000

    var rng: SplitMix
    var nextUID = 1
    var fallingPerDisplay: [Int] = []
    var surfaceByUID: [Int: SnowSurface] = [:]
    var lastWindowIDs: Set<UInt32> = []

    // Statistics (debug HUD / tests)
    public private(set) var landedVolume: Float = 0
    public private(set) var shedEvents = 0

    public init(seed: UInt64 = 0xC0FFEE) {
        rng = SplitMix(seed: seed)
    }

    // MARK: - Targets

    public var targetFlakeCount: Int {
        guard config.snowing else { return 0 }
        var area: Float = 0
        for d in displays { area += d.frame.width * d.frame.height }
        let i = clampf(config.intensity, 0, 1)
        let perMegaPoint = mixf(220, 2700, powf(i, 1.25))
        var n = perMegaPoint * area / 1_000_000 * clampf(config.quality, 0.15, 1)
        if config.reduceMotion { n *= 0.55 }
        return min(Int(n), Self.maxParticles - 1500)
    }

    // MARK: - Displays

    public func setDisplays(_ newDisplays: [DisplayInfo]) {
        guard newDisplays != displays else { return }
        displays = newDisplays
        fallingPerDisplay = Array(repeating: 0, count: displays.count)
        var keep: Set<SurfaceKey> = []
        for d in displays {
            let gk = SurfaceKey.ground(d.id)
            keep.insert(gk)
            upsertSurface(gk, minX: d.frame.minX, baseY: d.frame.minY, width: d.frame.width,
                          maxHeight: 24, corner: 0, spills: false)
            if let dock = d.dock {
                let dk = SurfaceKey.dock(d.id)
                keep.insert(dk)
                upsertSurface(dk, minX: dock.minX, baseY: dock.maxY, width: dock.width,
                              maxHeight: 9, corner: 8, spills: true)
            }
        }
        for (k, s) in surfaces {
            switch k {
            case .ground, .dock:
                if !keep.contains(k) { removeSurface(s) }
            case .window: break
            }
        }
        // Re-home falling particles whose display vanished.
        for i in particles.indices where Int(particles[i].home) >= displays.count {
            particles[i].home = 0
        }
        recountFalling()
    }

    private func upsertSurface(_ key: SurfaceKey, minX: Float, baseY: Float, width: Float,
                               maxHeight: Float, corner: Float, spills: Bool) {
        if let s = surfaces[key] {
            s.reposition(minX: minX, baseY: baseY, width: width)
            s.maxHeight = maxHeight
        } else {
            let s = SnowSurface(key: key, uid: nextUID, minX: minX, baseY: baseY, width: width,
                                maxHeight: maxHeight, cornerRadius: corner, spillsAtEnds: spills)
            nextUID += 1
            surfaces[key] = s
            surfaceByUID[s.uid] = s
            surfaceList.append(s)
        }
    }

    private func removeSurface(_ s: SnowSurface) {
        surfaces[s.key] = nil
        surfaceByUID[s.uid] = nil
        surfaceList.removeAll { $0 === s }
    }

    public func surface(uid: Int) -> SnowSurface? { surfaceByUID[uid] }

    // MARK: - Windows

    /// Feed the current on-screen windows, front to back. `sampleTime` is the wall-clock time of the snapshot.
    public func updateWindows(_ snapshots: [WindowSnapshot], sampleTime: Double) {
        let ids = Set(snapshots.map(\.id))
        windowOrder = snapshots.map(\.id)

        // Disappeared windows: a space switch / app hide takes many at once (keep their snow, hidden);
        // a single window closing or minimising drops its snow.
        let vanished = lastWindowIDs.subtracting(ids)
        let massVanish = vanished.count >= 2 && Float(vanished.count) >= 0.5 * Float(max(1, lastWindowIDs.count))
        for id in vanished {
            guard let s = surfaces[.window(id)], !s.hidden else { continue }
            if massVanish {
                s.hidden = true
                s.hiddenSince = sampleTime
            } else {
                if config.accumulateOnWindows { shed(s, fraction: 1, extraVelocity: .zero) }
                removeSurface(s)
            }
        }
        // Forget hidden piles after ten minutes.
        for s in surfaceList where s.hidden && sampleTime - s.hiddenSince > 600 { removeSurface(s) }

        for snap in snapshots {
            let f = snap.frame
            let key = SurfaceKey.window(snap.id)
            if let s = surfaces[key] {
                if s.hidden { s.hidden = false; s.lastPosition = nil }
                let oldWidth = s.width
                s.reposition(minX: f.minX, baseY: f.maxY, width: f.width)
                trackMotion(s, sampleTime: sampleTime, resized: abs(oldWidth - s.width) > 0.5)
            } else {
                upsertSurface(key, minX: f.minX, baseY: f.maxY, width: f.width,
                              maxHeight: windowPileHeight(width: f.width), corner: 11, spills: true)
                if let s = surfaces[key] { s.lastPosition = SIMD2(f.minX, f.maxY); s.lastSampleTime = sampleTime }
            }
        }
        lastWindowIDs = ids
        computeExposure(snapshots)
    }

    func windowPileHeight(width: Float) -> Float { clampf(7 + width / 220, 8, 14) }

    private func computeExposure(_ snapshots: [WindowSnapshot]) {
        let frames = snapshots.map(\.frame)
        var indexOf: [UInt32: Int] = [:]
        for (i, s) in snapshots.enumerated() { indexOf[s.id] = i }
        for s in surfaceList where !s.hidden {
            let frontCount: Int
            switch s.key {
            case .window(let id): frontCount = indexOf[id] ?? 0
            case .ground, .dock: frontCount = frames.count
            }
            if case .window = s.key {
                s.rank = frontCount
                s.catchThreshold = powf(0.55, Float(frontCount))
            } else {
                s.rank = 0
                s.catchThreshold = 1
            }
            if case .dock = s.key {
                // The Dock is drawn above every app window.
                for i in 0..<s.cellCount { s.exposed[i] = true }
                continue
            }
            // Sample just below the edge too, so a window in front with the same top edge hides this one.
            let y0 = s.baseY - 2, y1 = s.baseY + 1, y2 = s.baseY + 7
            for c in 0..<s.cellCount {
                let x = s.cellCenterX(c)
                var covered = false
                var j = 0
                while j < frontCount {
                    let fr = frames[j]
                    if fr.contains(x, y0) || fr.contains(x, y1) || fr.contains(x, y2) { covered = true; break }
                    j += 1
                }
                s.exposed[c] = !covered
            }
        }
    }

    private func trackMotion(_ s: SnowSurface, sampleTime: Double, resized: Bool) {
        let p = SIMD2<Float>(s.minX, s.baseY)
        guard let last = s.lastPosition else {
            s.lastPosition = p; s.lastSampleTime = sampleTime
            s.history = [(sampleTime, p)]; s.lastVelocityTime = sampleTime
            return
        }
        let dt = Float(sampleTime - s.lastSampleTime)
        guard dt > 0.001 else { return }
        s.lastPosition = p
        s.lastSampleTime = sampleTime
        let jump = simd_length(p - last)
        if resized || jump > 220 || (dt > 0.3 && jump > 0) {
            // A resize, a teleport (zoom, tiling, moved to another display) or a long unobserved gap:
            // no meaningful acceleration. A big jump knocks snow loose, like a window snapping into place.
            if jump > 140 && !resized && config.accumulateOnWindows {
                shed(s, fraction: 0.85, extraVelocity: .zero)
            }
            s.velocity = .zero; s.acceleration = .zero; s.slideVelocity = 0
            s.history = [(sampleTime, p)]; s.lastVelocityTime = sampleTime
            return
        }
        // The window server publishes positions irregularly (every ~20–45 ms), so differentiating
        // consecutive samples is noisy. Fit a line through the last ~150 ms instead.
        s.history.append((sampleTime, p))
        while let first = s.history.first, sampleTime - first.t > 0.15, s.history.count > 2 { s.history.removeFirst() }
        var newVel = SIMD2<Float>(0, 0)
        if s.history.count >= 2 {
            let n = Float(s.history.count)
            var st: Float = 0, sp = SIMD2<Float>(0, 0)
            for h in s.history { st += Float(h.t - sampleTime); sp += h.p }
            let mt = st / n, mp = sp / n
            var num = SIMD2<Float>(0, 0), den: Float = 0
            for h in s.history {
                let dtt = Float(h.t - sampleTime) - mt
                num += dtt * (h.p - mp); den += dtt * dtt
            }
            if den > 1e-6 { newVel = num / den }
        }
        let vdt = max(Float(sampleTime - s.lastVelocityTime), 0.001)
        s.lastVelocityTime = sampleTime
        let rawAccel = (newVel - s.velocity) / vdt
        let smoothing = 1 - expf(-vdt / 0.05)
        s.acceleration += (rawAccel - s.acceleration) * smoothing
        s.velocity = newVel

        guard config.accumulateOnWindows else { return }
        let g = Self.gravity
        // Horizontal: the pile slides relative to the window when inertia beats static friction.
        let muS: Float = 0.55, muK: Float = 0.32
        let ax = s.acceleration.x
        if s.slideVelocity == 0 {
            if abs(ax) > muS * g { s.slideVelocity = -(ax - (ax > 0 ? muS * g : -muS * g)) * dt }
        } else {
            let before = s.slideVelocity
            s.slideVelocity += (-ax - (before > 0 ? muK * g : -muK * g)) * dt
            if (before > 0) != (s.slideVelocity > 0) && abs(ax) < muS * g { s.slideVelocity = 0 }
        }
        s.slide += s.slideVelocity * dt
        let k = Int((s.slide / SnowSurface.cellWidth).rounded(.towardZero))
        if k != 0 {
            s.slide -= Float(k) * SnowSurface.cellWidth
            let spilled = s.shift(cells: k)
            let v = SIMD2<Float>(s.velocity.x + s.slideVelocity, max(0, s.velocity.y))
            if spilled.left > 0.05 { emitSpill(from: s, atLeft: true, volume: spilled.left, velocity: v) }
            if spilled.right > 0.05 { emitSpill(from: s, atLeft: false, volume: spilled.right, velocity: v) }
        }

        // Vertical: yanking a window down faster than gravity leaves the snow behind.
        if s.acceleration.y < -1.1 * g {
            let frac = clampf((-s.acceleration.y - 1.1 * g) / (3 * g), 0.15, 0.9)
            shed(s, fraction: frac, extraVelocity: SIMD2(0, s.velocity.y * 0.4))
        }

        // Shake: several fast direction reversals in a short time.
        let speed = abs(s.velocity.x) > abs(s.velocity.y) ? s.velocity.x : s.velocity.y
        if abs(speed) > 260 {
            let dir: Float = speed > 0 ? 1 : -1
            if s.lastDirection != 0 && dir != s.lastDirection { s.reversals.append(sampleTime) }
            s.lastDirection = dir
        }
        s.reversals.removeAll { sampleTime - $0 > 0.9 }
        if config.shakeToClear && s.reversals.count >= 3 && sampleTime - s.lastShedTime > 0.4 {
            s.lastShedTime = sampleTime
            s.reversals.removeAll()
            shed(s, fraction: 0.92, extraVelocity: SIMD2(s.velocity.x * 0.5, 0))
        }
    }

    // MARK: - Shedding

    /// Break a fraction of a pile into tumbling clumps + powder.
    public func shed(_ s: SnowSurface, fraction: Float, extraVelocity: SIMD2<Float>) {
        guard !s.hidden else { return }
        let n = s.cellCount
        var i = 0
        var any = false
        while i < n {
            let chunk = 3 + Int(rng.unit() * 6)
            var vol: Float = 0
            var hSum: Float = 0
            var cells = 0
            let end = min(n, i + chunk)
            for c in i..<end where s.exposed[c] {
                let take = s.heights[c] * fraction
                s.heights[c] -= take
                vol += take * SnowSurface.cellWidth
                hSum += s.heights[c] + take
                cells += 1
            }
            if vol > 0.6 && cells > 0 {
                any = true
                let cx = s.minX + (Float(i) + Float(end - i) * 0.5) * SnowSurface.cellWidth
                let y = s.baseY + hSum / Float(cells) * 0.5
                let v = SIMD2<Float>(s.velocity.x * 0.6, max(0, s.velocity.y) * 0.3) + extraVelocity
                spawnClumps(volume: vol, at: SIMD2(cx, y), velocity: v, ignoreUID: s.uid)
            } else if vol > 0 {
                // Too little to see as a clump: becomes powder.
                spawnPowder(at: SIMD2(s.minX + Float(i) * SnowSurface.cellWidth, s.baseY + 1), count: 1, spread: 30)
            }
            i = end
        }
        if any { shedEvents += 1 }
    }

    /// Brush every pile off (menu action). Ground snow stays.
    public func shakeLooseAll() {
        for s in surfaceList {
            switch s.key {
            case .window, .dock: shed(s, fraction: 1, extraVelocity: .zero)
            case .ground: break
            }
        }
    }

    /// Remove all snow instantly (used when effects are turned off after fading).
    public func clearAll() {
        particles.removeAll(keepingCapacity: true)
        for s in surfaceList { for i in 0..<s.cellCount { s.heights[i] = 0 } }
        recountFalling()
    }

    private func emitSpill(from s: SnowSurface, atLeft: Bool, volume: Float, velocity: SIMD2<Float>) {
        let x = atLeft ? s.minX + 1 : s.maxX - 1
        let h = atLeft ? s.heights.first ?? 0 : s.heights.last ?? 0
        if volume > 1.5 {
            spawnClumps(volume: volume, at: SIMD2(x, s.baseY + h * 0.5), velocity: velocity, ignoreUID: s.uid)
        } else {
            // Small spills drift off as a trickle of powder that still carries its volume.
            spawnClumps(volume: volume, at: SIMD2(x, s.baseY + h * 0.5), velocity: velocity, ignoreUID: s.uid)
        }
    }

    /// Throws `volume` of snow off a surface as tumbling clumps that land (and deposit) elsewhere.
    public func dropSnow(volume: Float, at p: SIMD2<Float>, velocity: SIMD2<Float>, fromUID: Int) {
        var left = volume
        // Big loads go as several bursts so no single clump is enormous.
        while left > 0.5 {
            let part = min(left, 90)
            spawnClumps(volume: part, at: p + SIMD2(rng.signed() * 4, rng.unit() * 6), velocity: velocity, ignoreUID: fromUID)
            left -= part
        }
    }

    private func spawnClumps(volume: Float, at p: SIMD2<Float>, velocity: SIMD2<Float>, ignoreUID: Int) {
        guard particles.count < Self.maxParticles - 4 else { return }
        let pieces = volume > 60 ? 3 : (volume > 24 ? 2 : 1)
        let per = volume / Float(pieces)
        for k in 0..<pieces {
            let r = clampf(per.squareRoot() * 0.42, 0.9, 6.5)
            let jitter = SIMD2<Float>(rng.signed() * 3 + Float(k) * 2 - Float(pieces - 1), rng.unit() * 2)
            particles.append(Particle(
                pos: p + jitter,
                vel: velocity + SIMD2(rng.signed() * 35, rng.range(10, 70)),
                size: r, depth: 0.85, phase: rng.unit() * 6.28, flutterFreq: 0, flutterAmp: 0, response: 0.4,
                rot: rng.unit() * 6.28, spin: rng.signed() * 7, alpha: 1, kind: .clump, age: 0, life: 12,
                mass: per, surfaceUID: Int32(ignoreUID), anchorX: 0, seed: rng.unit(), home: -1,
                layer: Float(surfaceByUID[ignoreUID]?.rank ?? 0)))
        }
        spawnPowder(at: p, count: min(6, 1 + Int(volume / 6)), spread: 40)
    }

    public func spawnPowder(at p: SIMD2<Float>, count: Int, spread: Float) {
        for _ in 0..<count where particles.count < Self.maxParticles {
            particles.append(Particle(
                pos: p + SIMD2(rng.signed() * 3, rng.unit() * 2),
                vel: SIMD2(rng.signed() * spread, rng.range(spread * 0.4, spread * 1.6)),
                size: rng.range(0.6, 1.5), depth: 0.8, phase: 0, flutterFreq: 0, flutterAmp: 0, response: 3,
                rot: 0, spin: 0, alpha: rng.range(0.6, 0.95), kind: .powder, age: 0, life: rng.range(0.45, 1.0),
                mass: 0, surfaceUID: -1, anchorX: 0, seed: rng.unit(), home: -1))
        }
    }

    // MARK: - Flakes

    private func makeFlake(display di: Int, prewarm: Bool) -> Particle {
        let d = displays[di].frame
        let depth = powf(rng.unit(), 1.35)
        let sizeRand = rng.unit()
        let scale = config.flakeScale
        var size = mixf(0.75, 1.6, sizeRand) + depth * mixf(1.0, 3.4, sizeRand * sizeRand)
        size *= scale
        var alpha = mixf(0.28, 0.62, rng.unit()) + depth * 0.36
        // A few out-of-focus foreground flakes give real depth of field.
        if depth > 0.955 && rng.unit() < 0.5 { size *= 2.1; alpha *= 0.38 }
        let margin = d.width * 0.12 + abs(config.wind) * 220
        let x = rng.range(d.minX - margin, d.maxX + margin)
        let y = prewarm ? rng.range(d.minY, d.maxY + 20) : d.maxY + size + rng.range(0, 24)
        let sizeNorm = clampf((size / scale - 0.75) / 4.2, 0, 1)
        let fall = (19 + 34 * sizeNorm) * (0.5 + 0.62 * depth) * (config.reduceMotion ? 0.7 : 1)
        return Particle(
            pos: SIMD2(x, y), vel: SIMD2(0, -fall),
            size: size, depth: depth,
            phase: rng.unit() * 6.283,
            flutterFreq: rng.range(0.55, 1.7),
            flutterAmp: rng.range(5, 17) * (0.45 + 0.55 * (1 - sizeNorm)) * (config.reduceMotion ? 0.4 : 1),
            response: mixf(2.6, 1.0, sizeNorm),
            rot: rng.unit() * 6.283, spin: rng.signed() * rng.range(0.2, 1.4),
            alpha: min(alpha, 1), kind: .flake, age: 0, life: fall, // life stores terminal speed for flakes
            mass: 0, surfaceUID: -1, anchorX: 0, seed: rng.unit(), home: Int32(di), layer: rng.unit())
    }

    private func recountFalling() {
        fallingPerDisplay = Array(repeating: 0, count: displays.count)
        for p in particles where p.kind == .flake && p.home >= 0 && Int(p.home) < displays.count {
            fallingPerDisplay[Int(p.home)] += 1
        }
    }

    /// Fill the sky immediately (used on start so snow doesn't arrive as a curtain from the top).
    public func prewarm() {
        guard !displays.isEmpty else { return }
        let target = targetFlakeCount
        var areas: [Float] = displays.map { $0.frame.width * $0.frame.height }
        let total = areas.reduce(0, +)
        for i in areas.indices { areas[i] /= max(total, 1) }
        for (di, share) in areas.enumerated() {
            let n = Int(Float(target) * share) - fallingPerDisplay[di]
            if n > 0 { for _ in 0..<n { particles.append(makeFlake(display: di, prewarm: true)) } }
        }
        recountFalling()
    }

    // MARK: - Step

    public func step(dt rawDt: Float) {
        let dt = clampf(rawDt, 0, 1.0 / 20.0)   // never integrate a stall as one huge step
        guard dt > 0 else { return }
        time += Double(dt)

        // Envelope
        let targetFade: Float = config.snowing ? 1 : 0
        fade += (targetFade - fade) * (1 - expf(-dt * (config.snowing ? 1.6 : 0.45)))

        // Wind
        wind.base = config.windDirection * config.wind * 38 * (config.reduceMotion ? 0.5 : 1)
        wind.gustiness = config.reduceMotion ? 0 : config.wind
        wind.turbulence = config.reduceMotion ? 0.4 : 1
        wind.update(time: time, rng: &rng)

        spawnFlakes()
        integrate(dt: dt)
        updateSurfaces(dt: dt)
    }

    private func spawnFlakes() {
        guard config.snowing, !displays.isEmpty else { return }
        let target = targetFlakeCount
        var total: Float = 0
        for d in displays { total += d.frame.width * d.frame.height }
        for di in displays.indices {
            let share = displays[di].frame.width * displays[di].frame.height / max(total, 1)
            let want = Int(Float(target) * share)
            var have = fallingPerDisplay[di]
            // Spawn a limited number per frame: new flakes start above the screen so it is invisible anyway,
            // but this spreads them vertically so they don't arrive in a band.
            var budget = max(2, want / 90)
            while have < want && budget > 0 && particles.count < Self.maxParticles {
                particles.append(makeFlake(display: di, prewarm: false))
                have += 1; budget -= 1
            }
            fallingPerDisplay[di] = have
        }
    }

    private func integrate(dt: Float) {
        let t = time
        let gust = wind.gustLevel(time: t)
        let collideWindows = config.accumulateOnWindows
        let deposit = 0.48 * mixf(0.25, 2.2, config.accumulationRate)
        let surfaces = surfaceList
        let displayFrames = displays.map(\.frame)
        let heat = heatSources
        var i = 0
        while i < particles.count {
            var p = particles[i]
            var remove = false
            p.age += dt
            switch p.kind {
            case .flake:
                let w = wind.sample(x: p.pos.x, y: p.pos.y, time: t) * (0.3 + 0.7 * p.depth)
                let ph = p.phase + Float(t) * p.flutterFreq
                let flutter = sinf(ph) * p.flutterAmp * (1 + gust * 0.8)
                let lift = cosf(ph * 2) * p.flutterAmp * 0.22
                let target = SIMD2<Float>(w + flutter, -p.life + lift)
                let a = 1 - expf(-dt * p.response)
                p.vel += (target - p.vel) * a
                let prevY = p.pos.y
                p.pos += p.vel * dt
                p.rot += (p.spin + flutter * 0.02) * dt
                // Warm air rising from a heat source evaporates flakes before they land.
                for h in heat {
                    let d = p.pos - h.position
                    let r = h.radius * 0.75
                    if d.y > -10 && d.x * d.x + d.y * d.y * 0.5 < r * r {
                        let k = 1 - (d.x * d.x + d.y * d.y * 0.5).squareRoot() / r
                        p.alpha *= expf(-dt * 3.5 * k)
                        p.size *= expf(-dt * 1.2 * k)
                        p.vel.y += 25 * k * dt * 4      // updraft
                        if p.alpha < 0.03 {
                            if p.home >= 0 && Int(p.home) < fallingPerDisplay.count { fallingPerDisplay[Int(p.home)] -= 1 }
                            remove = true
                        }
                    }
                }
                if remove { break }

                // Collisions only for flakes in the near plane (the plane of the windows).
                if p.depth > 0.55 {
                    for s in surfaces where !s.hidden {
                        guard let c = s.cellIndex(forX: p.pos.x), s.exposed[c] else { continue }
                        let allowed: Bool
                        switch s.key {
                        case .window: allowed = collideWindows
                        case .ground: allowed = config.accumulateOnGround
                        case .dock: allowed = config.accumulateOnDock
                        }
                        guard allowed, p.layer < s.catchThreshold else { continue }
                        let top = s.topY(cell: c)
                        if prevY >= top - 0.75 && p.pos.y < top {
                            let vol = deposit * p.size * p.size
                            landedVolume += s.deposit(volume: vol, atX: p.pos.x, spreadCells: 4)
                            // Becomes a settled flake that melts into the pile.
                            p.kind = .settled
                            p.surfaceUID = Int32(s.uid)
                            p.anchorX = p.pos.x - s.minX
                            p.age = 0
                            p.life = mixf(0.9, 2.4, p.seed)
                            p.vel = .zero
                            p.pos.y = top
                            if p.home >= 0 && Int(p.home) < fallingPerDisplay.count { fallingPerDisplay[Int(p.home)] -= 1 }
                            p.home = -1
                            break
                        }
                    }
                }
                if p.kind == .flake {
                    // Once snowfall has faded out, retire what is still drifting in the sky.
                    if !config.snowing && fade < 0.02 { remove = true }
                    let h = Int(p.home)
                    if h >= 0 && h < displayFrames.count {
                        let f = displayFrames[h]
                        let marginX = f.width * 0.35 + 60
                        if remove {
                        } else if p.pos.y < f.minY - 30 {
                            // Continue into a display stacked below, otherwise recycle.
                            var inOther = false
                            for (k, o) in displayFrames.enumerated() where k != h && o.contains(p.pos.x, p.pos.y + 20) {
                                inOther = true; break
                            }
                            if !inOther { remove = true }
                        } else if p.pos.x < f.minX - marginX || p.pos.x > f.maxX + marginX || p.pos.y > f.maxY + 400 {
                            remove = true
                        }
                        if remove { fallingPerDisplay[h] -= 1 }
                    } else {
                        remove = true
                    }
                }

            case .clump:
                p.vel.y -= Self.gravity * dt
                p.vel.x += (wind.sample(x: p.pos.x, y: p.pos.y, time: t) - p.vel.x) * 0.15 * dt
                p.vel *= (1 - 0.35 * dt)
                if p.vel.y < -900 { p.vel.y = -900 }
                let prevY = p.pos.y
                p.pos += p.vel * dt
                p.rot += p.spin * dt
                for s in surfaces where !s.hidden {
                    if Int32(s.uid) == p.surfaceUID && p.age < 0.25 { continue }
                    if Float(s.rank) > p.layer { continue }   // behind the window it fell from
                    guard let c = s.cellIndex(forX: p.pos.x), s.exposed[c] else { continue }
                    let top = s.topY(cell: c)
                    if prevY >= top - 1 && p.pos.y < top {
                        let spread = max(1, Int(p.size / SnowSurface.cellWidth) + 1)
                        landedVolume += s.deposit(volume: p.mass, atX: p.pos.x, spreadCells: spread)
                        spawnPowder(at: SIMD2(p.pos.x, top), count: 2 + Int(p.size), spread: 22 + p.size * 8)
                        remove = true
                        break
                    }
                }
                if !remove {
                    var onAny = false
                    for f in displayFrames where p.pos.x >= f.minX - 50 && p.pos.x <= f.maxX + 50 && p.pos.y >= f.minY - 40 {
                        onAny = true; break
                    }
                    if !onAny || p.age > p.life { remove = true }
                }

            case .powder:
                p.vel.y -= 260 * dt
                p.vel *= (1 - 2.6 * dt)
                p.pos += p.vel * dt
                if p.age > p.life { remove = true }

            case .settled:
                if let s = surfaceByUID[Int(p.surfaceUID)], !s.hidden,
                   let c = s.cellIndex(forX: s.minX + p.anchorX), s.exposed[c] {
                    p.pos = SIMD2(s.minX + p.anchorX, s.topY(cell: c))
                    if p.age > p.life { remove = true }
                } else {
                    remove = true
                }
            }

            if remove {
                particles[i] = particles[particles.count - 1]
                particles.removeLast()
            } else {
                particles[i] = p
                i += 1
            }
        }
    }

    private func updateSurfaces(dt: Float) {
        let melt = mixf(0, 0.06, config.meltRate) * (config.snowing ? 1 : 7)
        for s in surfaceList where !s.hidden {
            if case .window = s.key, !config.accumulateOnWindows {
                s.melt(dt: dt, rate: 1.2)    // fade quickly if accumulation was switched off
            } else {
                s.melt(dt: dt, rate: melt)
            }
            if !heatSources.isEmpty { applyHeat(s, dt: dt) }
            let talus: Float = 0.55
            let spill = s.relax(talus: talus, endHold: min(s.maxHeight * 0.55, 6))
            if spill.left > 0 { s.spillLeft += spill.left }
            if spill.right > 0 { s.spillRight += spill.right }
            if s.spillLeft > 3 { emitSpill(from: s, atLeft: true, volume: s.spillLeft, velocity: SIMD2(-12, 0)); s.spillLeft = 0 }
            if s.spillRight > 3 { emitSpill(from: s, atLeft: false, volume: s.spillRight, velocity: SIMD2(12, 0)); s.spillRight = 0 }
        }
    }

    private func applyHeat(_ s: SnowSurface, dt: Float) {
        for h in heatSources {
            let r = h.radius
            if s.maxX < h.position.x - r || s.minX > h.position.x + r { continue }
            let dy = s.baseY - h.position.y
            if abs(dy) > r { continue }
            let first = max(0, Int((h.position.x - r - s.minX) / SnowSurface.cellWidth))
            let last = min(s.cellCount - 1, Int((h.position.x + r - s.minX) / SnowSurface.cellWidth))
            guard first <= last else { continue }
            for c in first...last where s.heights[c] > 0 {
                let dx = s.cellCenterX(c) - h.position.x
                let d = (dx * dx + dy * dy).squareRoot()
                guard d < r else { continue }
                let k = 1 - d / r
                s.heights[c] = max(0, s.heights[c] - h.power * k * k * dt)
            }
        }
    }

    // MARK: - Testing helpers

    public var fallingFlakeCount: Int { fallingPerDisplay.reduce(0, +) }

    public func totalSnowVolume() -> Float {
        var v: Float = 0
        for s in surfaceList { v += s.totalVolume + s.spillLeft + s.spillRight }
        for p in particles where p.kind == .clump { v += p.mass }
        return v
    }
}
