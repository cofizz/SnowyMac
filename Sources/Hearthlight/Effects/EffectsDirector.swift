import AppKit
import simd
import HearthlightCore

/// A sprite that falls and tumbles on its own (a hat knocked off, a present's lid flying away).
struct Prop {
    var sprite: Sprite
    var pos: SIMD2<Float>
    var vel: SIMD2<Float>
    var rot: Float
    var spin: Float
    var scale: Float
    var tint: SIMD4<Float> = SIMD4(1, 1, 1, 1)
    var age: Float = 0
    var life: Float
}

/// Runs every Milestone 3 effect on top of the snow simulation: input, schedules, events, sound.
final class EffectsDirector {
    let world: SnowWorld
    let prefs: Preferences
    let balls: SnowballSystem
    let plough = Plough()
    let santa = SantaSystem()
    let fx = FXSystem()
    let sound = SoundEngine()
    private(set) var frost: [UInt32: FrostLayer] = [:]
    private(set) var props: [Prop] = []

    // Fireplace
    private(set) var fireLevel: Float = 0          // 0 … 1 (ignition / dying down)
    private(set) var hearthAlpha: Float = 0
    private(set) var fireFlicker: Float = 1
    private var emberTimer: Float = 0
    private var smokeTimer: Float = 0
    private var popTimer: Float = 2

    // Golden flurry gift
    private(set) var golden: Float = 0
    private var goldenUntil: Double = 0

    // Pointer
    private(set) var pointer: PointerState?
    /// Scripted pointer for demos and recordings; overrides the real one while set.
    var scriptedPointer: PointerState?
    /// Time-based pointer script (demos); returning nil hands control back to the real pointer.
    var pointerScript: ((Double) -> PointerState?)?
    private var lastScrapePoint: SIMD2<Float>?
    private var scrapeLevel: Float = 0
    private var mouseMonitor: Any?

    // Click targets
    private var presentPanels: [Int: ClickTargetPanel] = [:]

    // Schedules
    private var nextPloughCheck: Double = 0
    private var lastPloughVisit: Double = -10_000
    private var pending: [(at: Double, run: () -> Void)] = []
    var windowFrames: () -> [Box] = { [] }
    var prefillOnNextWindows = false
    /// Set while quitting so the last frames are silent.
    var muted = false

    init(world: SnowWorld, prefs: Preferences) {
        self.world = world
        self.prefs = prefs
        balls = SnowballSystem(world: world)
        santa.interval = prefs.santaFrequency.santaMinutes
        // First surprise visit a few minutes after launch, then at the chosen frequency.
        santa.nextVisit = Double.random(in: 150...330)
        mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown]) { [weak self] e in
            if e.clickCount == 2 { self?.handleDoubleClick(at: NSEvent.mouseLocation) }
        }
    }

    deinit { if let m = mouseMonitor { NSEvent.removeMonitor(m) } }

    // MARK: - Displays

    func displaysChanged() {
        var next: [UInt32: FrostLayer] = [:]
        for d in world.displays {
            if let f = frost[d.id], f.frame == d.frame { next[d.id] = f } else { next[d.id] = FrostLayer(frame: d.frame) }
        }
        frost = next
    }

    var mainDisplay: DisplayInfo? { world.displays.first }

    /// Bottom-left of the hearth sprite in global points.
    var hearthOrigin: SIMD2<Float>? {
        guard let d = mainDisplay else { return nil }
        let w = Float(Sprite.hearthBack.size.width)
        let x = prefs.fireplaceSide == .left ? d.frame.minX + 36 : d.frame.maxX - 36 - w
        return SIMD2(x, d.frame.minY)
    }

    // MARK: - Actions

    func callSanta() {
        guard prefs.santaVisits else { return }
        santa.call(world: world)
    }
    /// Sends the plough: onto the snowiest window if one has a fair amount of snow, otherwise along the ground.
    func sendPlough(fromLeft: Bool = Bool.random(), onGround: Bool = false) {
        guard !plough.isActive else { return }
        if !onGround, let w = Plough.windowToClear(in: world, minFill: 0.2) {
            plough.start(world: world, onSurface: w, fromLeft: fromLeft)
        } else {
            plough.start(world: world, display: 0, fromLeft: fromLeft)
        }
        lastPloughVisit = world.time
    }
    /// Drops three balls of descending size so they stack into a snowman through the normal physics.
    /// Picks the front-most window with room on top, or the ground beside the fireplace side.
    func buildSnowman() {
        guard prefs.snowmanEnabled, balls.balls.count <= SnowballSystem.maxBalls - 3 else { return }
        // Somewhere different each time: a random spot on a window with room above it, or on the ground.
        let surfaces = world.surfaceList.filter { !$0.hidden }
        func clearAbove(_ s: SnowSurface, _ x: Float, _ y: Float) -> Bool {
            !surfaces.contains { o in o !== s && x >= o.minX && x <= o.maxX && o.baseY > y && o.baseY < y + 140 }
        }
        // Keep well away from the fire, which would melt it.
        let fireX: Float? = prefs.fireplaceLit ? hearthOrigin.map { $0.x + 66 } : nil
        func awayFromFire(_ x: Float, _ y: Float) -> Bool {
            guard let fx = fireX, let d = mainDisplay else { return true }
            return abs(x - fx) > 280 || y > d.frame.minY + 260
        }
        var candidates: [SIMD2<Float>] = []
        for s in surfaces where s.width > 120 {
            guard case .window = s.key, s.rank == 0, let d = mainDisplay, s.baseY < d.frame.maxY - 150 else { continue }
            for _ in 0..<6 {
                let x = Float.random(in: (s.minX + 40)...(s.maxX - 40))
                guard let c = s.cellIndex(forX: x), s.exposed[c] else { continue }
                let y = s.topY(cell: c)
                if clearAbove(s, x, y) && awayFromFire(x, y) { candidates.append(SIMD2(x, y)) }
            }
        }
        if let d = mainDisplay, let g = world.surfaces[.ground(d.id)] {
            for _ in 0..<8 {
                let x = Float.random(in: (d.frame.minX + 120)...(d.frame.maxX - 120))
                if awayFromFire(x, d.frame.minY), let c = g.cellIndex(forX: x) {
                    candidates.append(SIMD2(x, g.exposed[c] ? g.topY(cell: c) : d.frame.minY + 4))
                }
            }
        }
        let spot = candidates.randomElement()
        if logEvents { print("[snowman] \(candidates.count) candidates, chose \(spot.map { "\(Int($0.x)),\(Int($0.y))" } ?? "none")"); fflush(stdout) }
        guard let p = spot else { return }
        let sizes: [Float] = [19, 14, 9.5]
        let drops: [Float] = [40, 75, 100]      // just above where each ball will rest
        for (k, r) in sizes.enumerated() {
            after(Double(k) * 0.7) { [weak self] in
                self?.balls.spawnBall(at: p + SIMD2(0, drops[k]), volume: .pi * r * r)
            }
        }
    }

    var isFrozen: Bool { frost.values.contains { $0.state == .frozen } }
    func freeze() {
        guard prefs.frostEnabled else { return }
        for f in frost.values { f.freeze(at: world.time) }
        sound.play(.freeze)
    }
    func thaw() {
        guard isFrozen else { return }
        for f in frost.values { f.thaw(at: world.time) }
        sound.play(.thaw)
    }
    func toggleFreeze() { isFrozen ? thaw() : freeze() }

    func openPresent(_ id: Int) {
        guard let contents = santa.open(id: id), let p = santa.presents.first(where: { $0.id == id }) else { return }
        presentPanels[id]?.orderOut(nil)
        sound.play(.pop)
        // Lid flies off, sparkles burst.
        props.append(Prop(sprite: .presentLid, pos: p.pos + SIMD2(0, 8), vel: SIMD2(fx.random(-60, 60), 260),
                          rot: 0, spin: fx.random(-8, 8), scale: 1, tint: presentColors(p.palette).box, life: 1.6))
        sparkleBurst(at: p.pos + SIMD2(0, 6), count: 26, gold: true)
        switch contents {
        case .goldenFlurry:
            goldenUntil = world.time + 25
        case .confetti:
            sound.play(.confetti)
            confettiBurst(at: p.pos + SIMD2(0, 8))
        case .snowmanKit:
            let base = p.pos + SIMD2(0, 30)
            let sizes: [Float] = [17, 12.5, 8.5]
            for (k, r) in sizes.enumerated() {
                after(0.25 + Double(k) * 0.25) { [weak self] in
                    self?.balls.spawnBall(at: base + SIMD2(Float(k - 1) * 46, 10), volume: .pi * r * r)
                }
            }
        }
    }

    func presentColors(_ palette: Int) -> (box: SIMD4<Float>, ribbon: SIMD4<Float>) {
        switch palette % 4 {
        case 0: (SIMD4(0.70, 0.15, 0.18, 1), SIMD4(0.95, 0.76, 0.35, 1))
        case 1: (SIMD4(0.18, 0.42, 0.27, 1), SIMD4(0.97, 0.91, 0.79, 1))
        case 2: (SIMD4(0.17, 0.25, 0.45, 1), SIMD4(0.88, 0.90, 0.94, 1))
        default: (SIMD4(0.95, 0.90, 0.81, 1), SIMD4(0.75, 0.16, 0.19, 1))
        }
    }

    func after(_ seconds: Double, _ run: @escaping () -> Void) { pending.append((world.time + seconds, run)) }

    // MARK: - Tick (called once per frame by the engine, before `world.step`)

    func tick(dt: Float, effectsOn: Bool) {
        let now = world.time
        sound.masterVolume = prefs.soundEnabled && !muted ? Float(prefs.soundVolume) : 0

        // Due scripted actions
        let due = pending.filter { $0.at <= now }
        pending.removeAll { $0.at <= now }
        due.forEach { $0.run() }

        // Pointer
        if let f = pointerScript, let s = f(now) {
            pointer = s
        } else if let s = scriptedPointer {
            pointer = s
        } else {
            let m = NSEvent.mouseLocation
            let alt = CGEventSource.flagsState(.combinedSessionState).contains(.maskAlternate)
            pointer = PointerState(position: SIMD2(Float(m.x), Float(m.y)), gather: alt)
        }

        // Turning an effect off clears what it left behind, instead of leaving it frozen in place.
        clearDisabledEffects()

        // Snowballs & snowmen
        balls.enabled = prefs.snowmanEnabled && effectsOn
        balls.step(dt: dt, pointer: effectsOn ? pointer : nil)

        // Fireplace
        let fireOn = prefs.fireplaceLit && effectsOn
        hearthAlpha += ((fireOn || fireLevel > 0.02 ? 1 : 0) - hearthAlpha) * (1 - expf(-dt * 3))
        fireLevel += ((fireOn ? 1 : 0) - fireLevel) * (1 - expf(-dt * (fireOn ? 0.8 : 0.6)))
        let t = Float(now.truncatingRemainder(dividingBy: 1000))
        fireFlicker = 0.86 + 0.1 * valueNoise(t * 2.3, 1.7) + 0.05 * valueNoise(t * 9, 4.2)
        if let o = hearthOrigin, fireLevel > 0.02 {
            stepFire(dt: dt, origin: o)
            world.heatSources = prefs.fireMeltsSnow
                ? [HeatSource(position: o + SIMD2(66, 40), radius: 230, power: 0.55 * fireLevel)] : []
        } else {
            world.heatSources = []
        }
        sound.fireLevel = prefs.fireSound ? fireLevel * hearthAlpha : 0

        // Plough
        if effectsOn && prefs.ploughVisits && !plough.isActive && now >= nextPloughCheck {
            nextPloughCheck = now + 20
            let minGap = 60 * prefs.ploughFrequency.minutes.lowerBound
            // A window piled high gets cleared sooner than the ground.
            if now - lastPloughVisit > minGap / 4, let w = Plough.windowToClear(in: world, minFill: 0.5) {
                plough.start(world: world, onSurface: w, fromLeft: Bool.random())
                lastPloughVisit = now
            } else if now - lastPloughVisit > minGap, let g = mainDisplay.flatMap({ world.surfaces[.ground($0.id)] }),
               g.totalVolume / g.width > g.maxHeight * 0.35 {
                sendPlough(onGround: true)
            }
        }
        plough.step(dt: dt, world: world, balls: balls, fx: fx)
        sound.engineLevel = plough.isActive ? min(1, 0.35 + plough.speed / Plough.cruise * 0.65) : 0

        // Santa
        santa.enabled = prefs.santaVisits && effectsOn
        if santa.interval != prefs.santaFrequency.santaMinutes {
            santa.interval = prefs.santaFrequency.santaMinutes
            santa.scheduleNext(from: now)
        }
        santa.step(dt: dt, world: world, fx: fx)
        sound.bellsLevel = santa.flight != nil ? bellsEnvelope() : 0

        // Frost
        stepFrost(dt: dt)

        // Golden flurry envelope
        golden += ((now < goldenUntil ? 1 : 0) - golden) * (1 - expf(-dt * 1.2))

        fx.step(dt: dt, time: now, wind: world.wind)
        stepProps(dt: dt)
        handleEvents()
        updatePresentPanels()
        sound.update()

        if prefillOnNextWindows && !world.surfaceList.isEmpty {
            prefillOnNextWindows = false
            for s in world.surfaceList { for i in 0..<s.cellCount where s.exposed[i] { s.heights[i] = s.maxHeight * 0.62 } }
        }
    }

    private func clearDisabledEffects() {
        if !prefs.snowmanEnabled && !balls.balls.isEmpty {
            for b in balls.balls where b.visible {
                world.spawnPowder(at: b.pos, count: Int(min(24, b.radius)), spread: b.radius * 2.4)
            }
            for s in balls.snowmen {
                guard let head = balls.ball(s.topID), head.visible else { continue }
                props.append(Prop(sprite: .hat, pos: head.pos + SIMD2(0, head.radius + 6), vel: SIMD2(fx.random(-60, 60), 140),
                                  rot: 0, spin: fx.random(-6, 6), scale: 0.9, life: 1.6))
            }
            balls.removeAll()
        }
        if !prefs.frostEnabled && isFrozen { thaw() }
        if !prefs.santaVisits {
            for p in santa.presents where p.mode == .resting && p.visible { sparkleBurst(at: p.pos, count: 12, gold: true) }
            santa.clearPresents()
        }
    }

    private func bellsEnvelope() -> Float {
        guard let u = santa.u(at: world.time) else { return 0 }
        return smoothstepf(0, 0.15, u) * (1 - smoothstepf(0.85, 1, u))
    }

    // MARK: Fire

    private func stepFire(dt: Float, origin o: SIMD2<Float>) {
        let level = fireLevel
        // Embers rise from the logs, drift with the air and cool from yellow to deep red.
        emberTimer -= dt
        while emberTimer <= 0 {
            emberTimer += 0.06 / max(0.15, level)
            let p = o + SIMD2(fx.random(44, 90), fx.random(16, 30))
            fx.emit(FXParticle(pos: p, vel: SIMD2(fx.random(-12, 12), fx.random(25, 70)),
                               size: fx.random(0.7, 1.5), color: SIMD4(1.0, 0.82, 0.42, 1), endColor: SIMD4(0.9, 0.2, 0.05, 0),
                               life: fx.random(1.0, 2.6) * (0.6 + 0.4 * level), kind: .ember,
                               drag: 0.6, buoyancy: 32, windFactor: 0.35, seed: fx.random()))
        }
        // Occasional pop: a burst of sparks and a crackle.
        popTimer -= dt
        if popTimer <= 0 && level > 0.5 {
            popTimer = fx.random(1.2, 4.5)
            let p = o + SIMD2(fx.random(50, 84), fx.random(20, 30))
            for _ in 0..<Int(fx.random(5, 11)) {
                fx.emit(FXParticle(pos: p, vel: SIMD2(fx.random(-55, 55), fx.random(60, 150)),
                                   size: fx.random(0.6, 1.1), color: SIMD4(1.0, 0.9, 0.6, 1), endColor: SIMD4(1.0, 0.35, 0.08, 0),
                                   life: fx.random(0.5, 1.2), kind: .ember, drag: 1.2, buoyancy: -60, seed: fx.random()))
            }
            // The loop already crackles; these pops sit just under it and follow the Fire sound switch.
            if prefs.fireSound { sound.play(.crackle, volume: 0.55) }
        }
        // Thin smoke wisps above the mantel (the flue behind the chimney breast).
        smokeTimer -= dt
        if smokeTimer <= 0 {
            smokeTimer = 0.32 / max(0.2, level)
            fx.emit(FXParticle(pos: o + SIMD2(fx.random(56, 76), 112), vel: SIMD2(fx.random(-4, 4), fx.random(14, 22)),
                               size: fx.random(4, 6), growth: 6, rot: fx.random(0, 6.28), spin: fx.random(-0.5, 0.5),
                               color: SIMD4(0.62, 0.6, 0.6, 0.13 * level), endColor: SIMD4(0.75, 0.74, 0.76, 0),
                               life: fx.random(3, 5), kind: .smoke, drag: 0.3, buoyancy: 6, windFactor: 0.5, seed: fx.random()))
        }
    }

    // MARK: Frost

    private func stepFrost(dt: Float) {
        let now = world.time
        for f in frost.values { f.step(dt: dt, time: now) }
        guard isFrozen, let p = pointer?.position else { lastScrapePoint = nil; scrapeLevel *= 0.8; sound.scrapeLevel = scrapeLevel; return }
        if let last = lastScrapePoint, simd_distance(last, p) > 0.5 {
            var removed: Float = 0
            for f in frost.values where f.frame.insetBy(-30).contains(p.x, p.y) {
                removed += f.scrape(from: last, to: p, radius: 21, time: now)
            }
            // Ice shavings flick off the edge of the scrape.
            if removed > 30 {
                let dir = simd_normalize(p - last)
                for _ in 0..<min(6, Int(removed / 120) + 1) {
                    let side = SIMD2<Float>(-dir.y, dir.x) * fx.random(-1, 1) * 18
                    fx.emit(FXParticle(pos: p + side, vel: dir * fx.random(20, 90) + SIMD2(fx.random(-30, 30), fx.random(0, 50)),
                                       size: fx.random(0.6, 1.4), rot: fx.random(0, 6), spin: fx.random(-6, 6),
                                       color: SIMD4(0.9, 0.96, 1, 0.9), endColor: SIMD4(0.9, 0.96, 1, 0),
                                       life: fx.random(0.4, 0.9), kind: .shaving, drag: 2, buoyancy: -260, seed: fx.random()))
                }
            }
            scrapeLevel += (min(1, removed / 900) - scrapeLevel) * 0.5
        } else {
            scrapeLevel *= 0.85
        }
        sound.scrapeLevel = scrapeLevel
        lastScrapePoint = p
    }

    private func handleDoubleClick(at point: CGPoint) {
        guard isFrozen else { return }
        let p = SIMD2<Float>(Float(point.x), Float(point.y))
        // Only on the bare desktop: a double-click on a window belongs to that window.
        if windowFrames().contains(where: { $0.contains(p.x, p.y) }) { return }
        thaw()
    }

    // MARK: Props, sparkles, confetti

    private func stepProps(dt: Float) {
        for i in props.indices {
            props[i].age += dt
            props[i].vel.y -= 900 * dt
            props[i].vel *= (1 - 0.4 * dt)
            props[i].pos += props[i].vel * dt
            props[i].rot += props[i].spin * dt
        }
        props.removeAll { $0.age > $0.life }
    }

    func sparkleBurst(at p: SIMD2<Float>, count: Int, gold: Bool) {
        for _ in 0..<count {
            let a = fx.random(0, 6.283), s = fx.random(30, 130)
            let c: SIMD4<Float> = gold ? SIMD4(1, 0.88, 0.55, 1) : SIMD4(0.85, 0.93, 1, 1)
            fx.emit(FXParticle(pos: p, vel: SIMD2(cosf(a) * s, sinf(a) * s + 40), size: fx.random(1.4, 3.0),
                               rot: fx.random(0, 6.28), spin: fx.random(-4, 4), color: c, endColor: c * SIMD4(1, 0.8, 0.7, 0),
                               life: fx.random(0.7, 1.4), kind: .sparkle, drag: 2.2, buoyancy: -60, seed: fx.random()))
        }
    }

    private func confettiBurst(at p: SIMD2<Float>) {
        let colors: [SIMD4<Float>] = [SIMD4(0.93, 0.3, 0.3, 1), SIMD4(0.98, 0.78, 0.3, 1), SIMD4(0.3, 0.72, 0.45, 1),
                                      SIMD4(0.35, 0.55, 0.95, 1), SIMD4(0.97, 0.95, 0.9, 1)]
        for k in 0..<70 {
            let a = fx.random(0.25, 2.9), s = fx.random(120, 330)
            let c = colors[k % colors.count]
            fx.emit(FXParticle(pos: p, vel: SIMD2(cosf(a) * s, sinf(a) * s), size: fx.random(1.6, 2.6),
                               rot: fx.random(0, 6.28), spin: fx.random(-12, 12), color: c, endColor: c * SIMD4(1, 1, 1, 0.6),
                               life: fx.random(2.2, 3.6), kind: .confetti, drag: 1.8, buoyancy: -170, windFactor: 0.4, seed: fx.random()))
        }
    }

    // MARK: Events

    private let logEvents = ProcessInfo.processInfo.environment["HEARTHLIGHT_STATS"] != nil

    private func handleEvents() {
        if logEvents {
            for e in balls.events { print("[event] snowball \(e)") }
            for e in plough.events { print("[event] plough \(e)") }
            for e in santa.events { print("[event] santa \(e)") }
            fflush(stdout)
        }
        for e in balls.events {
            switch e {
            case .created: sound.play(.crunch)
            case .landed(_, let speed, _): if speed > 150 { sound.play(.thud) }
            case .stacked: sound.play(.pat)
            case .splat: sound.play(.splat)
            case .snowmanBuilt(let p, let h):
                after(1.35) { [weak self] in
                    self?.sound.play(.chime)
                    self?.sparkleBurst(at: p + SIMD2(0, h * 0.05 + 14), count: 18, gold: false)
                }
            case .snowmanBroken(let p):
                props.append(Prop(sprite: .hat, pos: p + SIMD2(0, 14), vel: SIMD2(fx.random(-80, 80), 160),
                                  rot: 0, spin: fx.random(-7, 7), scale: 0.9, life: 1.8))
            }
        }
        balls.events.removeAll()
        for e in plough.events {
            switch e {
            case .honk: sound.play(.beep)
            case .landed(_, let speed): sound.play(.thud, volume: min(1, 0.4 + speed / 600))
            case .dumped: sound.play(.splat)
            default: break
            }
        }
        plough.events.removeAll()
        for e in santa.events {
            switch e {
            case .presentLanded(let p): sound.play(.thud); world.spawnPowder(at: p - SIMD2(0, 6), count: 5, spread: 40)
            default: break
            }
        }
        santa.events.removeAll()
    }

    // MARK: Present click targets

    private func updatePresentPanels() {
        let live = Set(santa.presents.filter { $0.mode == .resting && $0.visible }.map(\.id))
        for (id, panel) in presentPanels where !live.contains(id) {
            panel.orderOut(nil); panel.close(); presentPanels[id] = nil
        }
        for p in santa.presents where live.contains(p.id) {
            let s = CGFloat(Present.size) + 8
            let frame = CGRect(x: CGFloat(p.pos.x) - s / 2, y: CGFloat(p.pos.y) - s / 2 - 1, width: s, height: s + 4)
            if let panel = presentPanels[p.id] {
                if panel.frame != frame { panel.setFrame(frame, display: false) }
            } else {
                let panel = ClickTargetPanel(frame: frame)
                panel.onClick = { [weak self] in self?.openPresent(p.id) }
                panel.orderFrontRegardless()
                presentPanels[p.id] = panel
            }
        }
    }

    func reset() {
        balls.removeAll()
        plough.stop()
        fx.clear()
        props.removeAll()
        for (_, p) in presentPanels { p.orderOut(nil); p.close() }
        presentPanels.removeAll()
    }
}
