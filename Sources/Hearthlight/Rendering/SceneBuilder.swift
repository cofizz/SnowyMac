import simd
import HearthlightCore

/// Turns the simulation state into draw instances for one display. All animation that is purely
/// visual (blinks, gallops, twinkles, wheel spin) is derived here from simulation time.
struct SceneBuilder {
    let engine: EffectEngine
    let view: Box
    let atlas: SpriteAtlas
    let world: SnowWorld
    let director: EffectsDirector
    let t: Float

    init(engine: EffectEngine, view: Box, atlas: SpriteAtlas) {
        self.engine = engine
        self.view = view
        self.atlas = atlas
        world = engine.world
        director = engine.director
        t = Float(world.time.truncatingRemainder(dividingBy: 3600))
    }

    // MARK: - Helpers

    private func sprite(_ s: Sprite, at pivot: SIMD2<Float>, offset: SIMD2<Float> = .zero, scale: SIMD2<Float> = SIMD2(1, 1),
                        rot: Float = 0, alpha: Float = 1, tint: SIMD4<Float> = SIMD4(1, 1, 1, 1)) -> SpriteInstance {
        let sz = SIMD2<Float>(Float(s.size.width), Float(s.size.height)) * scale
        return SpriteInstance(pivot: pivot, offset: offset * scale, size: sz, rot: rot, alpha: alpha,
                              uv: atlas.uv[s] ?? .zero, tint: tint)
    }

    private func glow(_ p: SIMD2<Float>, radius: Float, color: SIMD3<Float>, intensity: Float) -> FlakeInstance {
        FlakeInstance(pos: p, size: radius / 1.5, rot: 0, alpha: 1, depth: 0, kind: 6, seed: 0,
                      color: SIMD4(color, intensity))
    }

    /// A thin straight segment drawn with the pixel sprite.
    private func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>, width: Float, tint: SIMD4<Float>) -> SpriteInstance {
        let d = b - a
        return SpriteInstance(pivot: (a + b) * 0.5, offset: .zero, size: SIMD2(simd_length(d) + width * 0.5, width),
                              rot: atan2f(d.y, d.x), alpha: 1, uv: atlas.uv[.pixel] ?? .zero, tint: tint)
    }

    private func visible(_ p: SIMD2<Float>, margin: Float) -> Bool {
        p.x > view.minX - margin && p.x < view.maxX + margin && p.y > view.minY - margin && p.y < view.maxY + margin
    }

    private func ease(_ a: Float, _ b: Float, _ x: Float) -> Float { smoothstepf(a, b, x) }

    /// Overshooting ease for little pops (back-out).
    private func pop(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let u = clampf((x - a) / (b - a), 0, 1)
        let c: Float = 1.9
        return 1 + (c + 1) * powf(u - 1, 3) + c * powf(u - 1, 2)
    }

    private func bounceOut(_ u: Float) -> Float {
        let n: Float = 7.5625, d: Float = 2.75
        var x = u
        if x < 1 / d { return n * x * x }
        if x < 2 / d { x -= 1.5 / d; return n * x * x + 0.75 }
        if x < 2.5 / d { x -= 2.25 / d; return n * x * x + 0.9375 }
        x -= 2.625 / d; return n * x * x + 0.984375
    }

    // MARK: - Build

    /// Builds every layer except the snow particles, which the renderer writes straight into the GPU buffer.
    mutating func build(into L: inout SceneLayers) {
        buildPiles(&L)
        buildFireplace(&L)
        buildSleigh(&L)
        buildLights(&L)
        buildSnowballs(&L)
        buildPresents(&L)
        buildPlough(&L)
        buildProps(&L)
        buildFX(&L)
    }

    /// Writes visible snow particles directly into `out`: far flakes ascending from the front,
    /// near ones descending from the back. Returns the two counts.
    func writeSnow(into out: UnsafeMutablePointer<FlakeInstance>, capacity: Int) -> (far: Int, near: Int) {
        let minX = view.minX - 20, maxX = view.maxX + 20, minY = view.minY - 20, maxY = view.maxY + 20
        var far = 0, near = 0
        world.particles.withUnsafeBufferPointer { ps in
            for p in ps {
                let x = p.pos.x, y = p.pos.y
                if x < minX || x > maxX || y < minY || y > maxY { continue }
                var a = p.alpha
                switch p.kind {
                case .settled: a *= max(0, 1 - p.age / p.life) * 0.9
                case .powder: a *= max(0, 1 - p.age / p.life)
                default: break
                }
                if a < 0.003 { continue }
                let inst = FlakeInstance(pos: p.pos, size: p.size, rot: p.rot, alpha: a, depth: p.depth,
                                         kind: Float(p.kind == .settled ? 0 : p.kind.rawValue), seed: p.seed)
                if p.kind == .flake && p.depth <= 0.55 { out[far] = inst; far += 1 }
                else { near += 1; out[capacity - near] = inst }
            }
        }
        return (far, near)
    }

    private func buildPiles(_ L: inout SceneLayers) {
        let vMinX = view.minX - 4, vMaxX = view.maxX + 4
        for s in world.surfaceList where !s.hidden {
            if s.maxX < vMinX || s.minX > vMaxX { continue }
            if s.baseY < view.minY - 30 || s.baseY > view.maxY + 2 { continue }
            let n = s.cellCount
            let cw = SnowSurface.cellWidth
            let h = s.heights, exposed = s.exposed
            let first = max(0, Int((vMinX - s.minX) / cw)), last = min(n - 1, Int((vMaxX - s.minX) / cw) + 1)
            guard first <= last else { continue }
            for i in first...last where exposed[i] && h[i] > 0.12 {
                let leftOpen = i > 0 && exposed[i - 1], rightOpen = i < n - 1 && exposed[i + 1]
                let hl: Float = i == 0 ? h[i] * 0.55 : (leftOpen ? (h[i - 1] + h[i]) * 0.5 : h[i])
                let hr: Float = i == n - 1 ? h[i] * 0.55 : (rightOpen ? (h[i + 1] + h[i]) * 0.5 : h[i])
                let x0 = s.minX + Float(i) * cw, x1 = x0 + cw
                let drop = s.cornerDrop(atCell: i)
                appendQuad(&L, x0: x0, x1: x1, base: s.baseY + drop - 1, t0: s.baseY + drop + hl, t1: s.baseY + drop + hr, u0: Float(i) * cw)
            }
        }
        // The plough's berm: a mound pushed ahead of the blade, sitting on top of the snow there.
        let p = director.plough
        if p.isActive && p.berm > 4, let g = world.displays.indices.contains(p.displayIndex) ? world.surfaces[.ground(world.displays[p.displayIndex].id)] : nil {
            let flip = p.dir * p.turn
            let front = p.x + flip * (Plough.bladeReach - 2)
            let w = 10 + p.berm.squareRoot() * 1.25
            let hMax = min(19, p.berm.squareRoot() * 0.8)
            // One smooth profile on a single base: the snow just ahead of the blade.
            let ahead = g.cellIndex(forX: front + flip * 3).map { g.topY(cell: $0) } ?? g.baseY
            func prof(_ v: Float) -> Float {
                let u = clampf(v / w, 0, 1)
                return hMax * (1 - u * u) * (0.55 + 0.45 * sqrtf(max(0, 1 - u))) * smoothstepf(-4, 2, v)
            }
            var x: Float = -2
            while x < w {
                let a = x, b = min(w, x + 2)
                let wx0 = front + flip * a, wx1 = front + flip * b
                appendQuad(&L, x0: min(wx0, wx1), x1: max(wx0, wx1), base: g.baseY - 1,
                           t0: ahead + (flip > 0 ? prof(a) : prof(b)), t1: ahead + (flip > 0 ? prof(b) : prof(a)), u0: min(wx0, wx1))
                x += 2
            }
        }
    }

    private func appendQuad(_ L: inout SceneLayers, x0: Float, x1: Float, base: Float, t0: Float, t1: Float, u0: Float) {
        let bl = PileVertex(pos: SIMD2(x0, base), topY: t0, baseY: base + 1, u: u0)
        let br = PileVertex(pos: SIMD2(x1, base), topY: t1, baseY: base + 1, u: u0 + (x1 - x0))
        let tl = PileVertex(pos: SIMD2(x0, t0 + 1), topY: t0, baseY: base + 1, u: u0)
        let tr = PileVertex(pos: SIMD2(x1, t1 + 1), topY: t1, baseY: base + 1, u: u0 + (x1 - x0))
        L.piles.append(bl); L.piles.append(br); L.piles.append(tl)
        L.piles.append(tl); L.piles.append(br); L.piles.append(tr)
    }

    // MARK: Fireplace

    private func buildFireplace(_ L: inout SceneLayers) {
        guard director.hearthAlpha > 0.01, let o = director.hearthOrigin, visible(o + SIMD2(66, 59), margin: 140) else { return }
        let a = director.hearthAlpha
        let level = director.fireLevel * director.fireFlicker
        let centre = o + SIMD2(66, 59)
        // Contact shadow on the ground.
        L.objectFlakes.append(FlakeInstance(pos: o + SIMD2(66, 1), size: 44, rot: 0, alpha: 1, depth: 0, kind: 10, seed: 0,
                                            color: SIMD4(0, 0, 0, 0.5 * a)))
        L.hearthBack.append(sprite(.hearthBack, at: centre, alpha: a))
        L.flames.append(SpriteInstance(pivot: o + SIMD2(66, 44), offset: .zero, size: SIMD2(72, 68), rot: 0, alpha: a,
                                       uv: .zero, tint: SIMD4(level, 0.3, 0, 1)))
        L.hearthFront.append(sprite(.hearthFront, at: centre, alpha: a))
        guard level > 0.01 else { return }
        L.glows.append(glow(o + SIMD2(66, 30), radius: 52, color: SIMD3(1, 0.45, 0.12), intensity: 0.55 * level * a))
        L.glows.append(glow(o + SIMD2(66, 8), radius: 60, color: SIMD3(1, 0.5, 0.18), intensity: 0.28 * level * a))
        L.glows.append(glow(o + SIMD2(66, 60), radius: 240, color: SIMD3(1, 0.55, 0.25), intensity: 0.10 * level * a))
    }

    // MARK: Sleigh

    private func buildSleigh(_ L: inout SceneLayers) {
        let santa = director.santa
        guard let f = santa.flight, let u = santa.u(at: world.time), u >= 0, u <= 1 else { return }
        let S = f.position(u)
        guard visible(S, margin: 260) else { return }
        let v = f.velocity(u)
        let dir = f.dir
        let tilt = dir * atan2f(v.y, abs(v.x)) * 0.6
        let cs = cosf(tilt), sn = sinf(tilt)
        func W(_ l: SIMD2<Float>) -> SIMD2<Float> {
            let x = l.x * dir
            return S + SIMD2(x * cs - l.y * sn, x * sn + l.y * cs)
        }
        let flipScale = SIMD2<Float>(dir, 1)
        // Reindeer: two pairs, the far deer of each pair smaller and darker.
        let deer: [(SIMD2<Float>, Float, Float, Bool)] = [
            (SIMD2(140, 22), 0.86, 2.1, true), (SIMD2(132, 14), 1, 1.5, false),
            (SIMD2(90, 16), 0.86, 0.9, true), (SIMD2(82, 8), 1, 0.2, false),
        ]
        var harnessPoints: [SIMD2<Float>] = []
        for (pos, scale, phaseOffset, far) in deer {
            let ph = t * 2 * .pi * 1.7 + phaseOffset
            let bob = sinf(2 * ph) * 1.4
            let centre = pos + SIMD2(0, bob)
            let shade: Float = far ? 0.68 : 1
            let tint = SIMD4<Float>(shade, shade, shade, 1)
            let legTint = SIMD4<Float>(shade * 0.8, shade * 0.8, shade * 0.8, 1)
            let legs: [(SIMD2<Float>, Float, Bool)] = [
                (SIMD2(10, -4), 0.6 * sinf(ph + 0.9), false), (SIMD2(-12, -4), 0.55 * sinf(ph + .pi + 0.9), false),
                (SIMD2(12, -4), 0.6 * sinf(ph), true), (SIMD2(-10, -4), 0.55 * sinf(ph + .pi), true),
            ]
            for (lp, ang, near) in legs where !near {
                L.sky.append(sprite(.reindeerLeg, at: W(centre + lp * scale), offset: SIMD2(0, -7.5),
                                    scale: SIMD2(dir, 1) * scale, rot: tilt + dir * ang, tint: legTint))
            }
            L.sky.append(sprite(.reindeer, at: W(centre), scale: flipScale * scale, rot: tilt, tint: tint))
            for (lp, ang, near) in legs where near {
                L.sky.append(sprite(.reindeerLeg, at: W(centre + lp * scale), offset: SIMD2(0, -7.5),
                                    scale: SIMD2(dir, 1) * scale, rot: tilt + dir * ang, tint: tint))
            }
            harnessPoints.append(centre + SIMD2(9, -4) * scale)
        }
        // Reins from the sleigh to each deer, with a little sag.
        let anchor = SIMD2<Float>(34, 2)
        for hp in harnessPoints {
            var prev = W(anchor)
            for k in 1...6 {
                let s = Float(k) / 6
                let l = anchor + (hp - anchor) * s - SIMD2(0, 3.5 * sinf(.pi * s))
                let p = W(l)
                L.sky.append(line(prev, p, width: 0.7, tint: SIMD4(0.42, 0.12, 0.1, 0.9)))
                prev = p
            }
        }
        // Sleigh with Santa, and his waving arm.
        L.sky.append(sprite(.sleigh, at: S, scale: flipScale, rot: tilt))
        let wave = 1.05 + 0.45 * sinf(t * 5.5)
        L.sky.append(sprite(.santaArm, at: W(SIMD2(3, 9)), offset: SIMD2(7, 0), scale: flipScale, rot: tilt + dir * wave))
        // Warm lantern glow at the front of the sleigh.
        L.glows.append(glow(W(SIMD2(36, 14)), radius: 26, color: SIMD3(1, 0.78, 0.4), intensity: 0.35))
    }

    // MARK: Lights

    private func lightBrightness(_ mode: LightsMode, k: Int, phase: Float) -> Float {
        switch mode {
        case .steady: return 1
        case .glow: return 0.55 + 0.45 * sinf(t * 0.7 - Float(k) * 0.35)
        case .chase: return 0.22 + 0.78 * powf(0.5 + 0.5 * sinf(t * 4.5 - Float(k) * 1.1), 4)
        case .twinkle:
            let base = 0.8 + 0.2 * sinf(t * 1.1 + phase * 6.28)
            // About one bulb in six is a "flasher" that fades off and on like a warm filament.
            if phase < 0.17 {
                let on = smoothstepf(-0.25, 0.25, sinf(t * (0.5 + phase * 3) + phase * 40))
                return mixf(0.06, base, on)
            }
            return min(1, base + 0.25 * powf(max(0, sinf(t * 3.1 + phase * 40)), 30))
        }
    }

    private func buildLights(_ L: inout SceneLayers) {
        let prefs = director.prefs
        guard prefs.lightsOn, prefs.effectsEnabled else { return }
        let palette = prefs.lightsPalette.colors
        let bright = Float(prefs.lightsBrightness)
        let spacing: Float = 17
        // Glows are drawn after objects (they are light), so a bulb hidden behind a snowball or a
        // present must not shine through it.
        var blockers: [(c: SIMD2<Float>, r: Float)] = director.balls.balls.filter(\.visible).map { ($0.pos, $0.radius + 2) }
        blockers += director.santa.presents.filter { $0.visible && $0.mode != .falling }.map { ($0.pos, Present.size * 0.6) }
        for s in world.surfaceList where !s.hidden {
            guard case .window(let wid) = s.key, s.maxX > view.minX, s.minX < view.maxX,
                  s.baseY > view.minY, s.baseY < view.maxY + 4 else { continue }
            let count = Int((s.width - 14) / spacing)
            guard count >= 1 else { continue }
            var prevWire: SIMD2<Float>?
            for k in 0...count {
                let x = s.minX + 7 + Float(k) * spacing + (s.width - 14 - Float(count) * spacing) * 0.5
                guard let c = s.cellIndex(forX: x), s.exposed[c] else { prevWire = nil; continue }
                let h = s.heights[c]
                let y = s.baseY + s.cornerDrop(atCell: c) + 1.2 + min(h, 5) * 0.75
                let wirePoint = SIMD2<Float>(x, y)
                let wireAlpha = 1 - smoothstepf(2.5, 4.5, h)
                if let pw = prevWire, wireAlpha > 0.02 {
                    let mid = (pw + wirePoint) * 0.5 + SIMD2(0, 1.6)
                    L.lights.append(line(pw, mid, width: 0.8, tint: SIMD4(0.10, 0.20, 0.12, 0.95 * wireAlpha)))
                    L.lights.append(line(mid, wirePoint, width: 0.8, tint: SIMD4(0.10, 0.20, 0.12, 0.95 * wireAlpha)))
                }
                prevWire = wirePoint
                let phase = Float((wid &* 2654435761 &+ UInt32(k) &* 40503) % 1000) / 1000
                let colour = palette[(k + Int(wid % 7)) % palette.count]
                let b = lightBrightness(prefs.lightsMode, k: k, phase: phase) * bright
                let tilt = (k % 2 == 0 ? 0.26 : -0.22) + 0.04 * sinf(t * 0.8 + Float(k))
                let dimGlass = colour * 0.32
                let litGlass = colour + (SIMD3<Float>(1, 1, 1) - colour) * 0.42
                let glass = dimGlass + (litGlass - dimGlass) * min(1, b)
                L.lights.append(sprite(.bulbCap, at: wirePoint, offset: SIMD2(0, 2.3), rot: tilt))
                L.lights.append(sprite(.bulb, at: wirePoint, offset: SIMD2(0, 4.2 + 5.5), rot: tilt, tint: SIMD4(glass, 1)))
                let centre = wirePoint + SIMD2(-sinf(tilt), cosf(tilt)) * 9
                if blockers.contains(where: { simd_distance($0.c, centre) < $0.r }) { continue }
                L.glows.append(glow(centre, radius: 8 + 6 * b, color: colour, intensity: 0.85 * b))
                L.glows.append(glow(centre, radius: 3, color: SIMD3(1, 1, 1), intensity: 0.35 * b))
            }
        }
    }

    // MARK: Snowballs & snowmen

    private func buildSnowballs(_ L: inout SceneLayers) {
        let balls = director.balls
        guard !balls.balls.isEmpty else { return }
        var breathing: [Int: Float] = [:]
        for sm in balls.snowmen {
            let b = sinf(t * 1.3 + Float(sm.bottomID)) * 0.012
            breathing[sm.bottomID] = b; breathing[sm.middleID] = b; breathing[sm.topID] = b
        }
        // Arms go behind the body, so draw them first.
        for sm in balls.snowmen { buildSnowman(sm, &L, back: true) }
        for b in balls.balls where b.visible && visible(b.pos, margin: 40) {
            let r = b.radius
            if b.mode == .resting {
                L.objectFlakes.append(FlakeInstance(pos: SIMD2(b.pos.x, b.bottom + 0.6), size: r * 0.9, rot: 0, alpha: 1, depth: 0,
                                                    kind: 10, seed: 0, color: SIMD4(0, 0, 0, 0.32)))
            }
            let squash = b.squash + (breathing[b.id] ?? 0)
            L.objectFlakes.append(FlakeInstance(pos: b.pos, size: r, rot: b.roll, alpha: 1, depth: squash, kind: 8, seed: b.seed))
        }
        for sm in balls.snowmen { buildSnowman(sm, &L, back: false) }
    }

    private func buildSnowman(_ sm: Snowman, _ L: inout SceneLayers, back: Bool) {
        let balls = director.balls
        guard let m = balls.ball(sm.middleID), let h = balls.ball(sm.topID), m.visible, h.visible,
              visible(h.pos, margin: 60) else { return }
        let age = Float(world.time - sm.born)
        let rm = m.radius, rt = h.radius
        let look = sm.look
        let M = m.pos, H = h.pos
        let sway = sinf(t * 0.9 + Float(sm.topID)) * 0.04

        if back {
            // Twig arms, growing out of the middle ball.
            let grow = ease(0.5, 0.85, age)
            guard grow > 0.01 else { return }
            let len = rm * 1.3 / 30 * grow
            let waveAngle = sm.wave * (0.65 + 0.35 * sinf(t * 10))
            L.objectsBack.append(sprite(.twig, at: M + SIMD2(rm * 0.6, rm * 0.2), offset: SIMD2(15, -1),
                                        scale: SIMD2(len, len), rot: 0.4 + sway + waveAngle))
            L.objectsBack.append(sprite(.twig, at: M + SIMD2(-rm * 0.6, rm * 0.2), offset: SIMD2(15, -1),
                                        scale: SIMD2(-len, len), rot: -0.38 - sway))
            return
        }

        // Buttons
        for (i, fy) in [Float(0.42), 0.05, -0.32].enumerated() {
            let s = pop(0.4 + Float(i) * 0.06, 0.55 + Float(i) * 0.06, age)
            guard s > 0.01 else { continue }
            let sc = rm * 0.17 / 6 * s
            L.objects.append(sprite(.coal, at: M + SIMD2(look * rm * 0.14, rm * fy), scale: SIMD2(sc, sc), rot: Float(i)))
        }
        // Scarf: wrap at the neck and a tail that swings in the wind.
        let scarf = ease(0.68, 0.95, age)
        if scarf > 0.01 {
            let neck = SIMD2<Float>(H.x, H.y - rt * 0.82)
            let ws = rt * 2.05 / 32
            let wind = world.wind.sample(x: neck.x, y: neck.y, time: world.time)
            let tailSide: Float = look >= 0 ? -1 : 1
            let tailRot = clampf(wind * 0.006, -0.6, 0.6) + 0.08 * sinf(t * 1.8 + Float(sm.topID)) + tailSide * 0.12
            L.objects.append(sprite(.scarfTail, at: neck + SIMD2(tailSide * rt * 0.42, -rt * 0.05), offset: SIMD2(0, -10),
                                    scale: SIMD2(rt * 0.6 / 9, rt * 0.6 / 9) * SIMD2(1, scarf), rot: tailRot))
            L.objects.append(sprite(.scarfWrap, at: neck, scale: SIMD2(ws * scarf, ws)))
        }
        // Face
        let eyes = pop(0.0, 0.18, age)
        if eyes > 0.01 {
            let blink: Float = world.time < sm.blinkUntil ? 0.12 : 1
            let sc = rt * 0.19 / 6 * eyes
            for side: Float in [-1, 1] {
                L.objects.append(sprite(.coal, at: H + SIMD2(side * rt * 0.3 + look * rt * 0.26, rt * 0.2),
                                        scale: SIMD2(sc, sc * blink)))
            }
        }
        let mouth = ease(0.3, 0.45, age)
        if mouth > 0.01 {
            for k in 0..<5 {
                let a = -0.55 - Float(k) * 0.52
                let p = H + SIMD2(look * rt * 0.24 + cosf(a) * rt * 0.36 + rt * 0.0, -rt * 0.02 + sinf(a) * rt * 0.36 * 0.8)
                let sc = rt * 0.085 / 6 * mouth
                L.objects.append(sprite(.coal, at: p, scale: SIMD2(sc, sc), rot: Float(k)))
            }
        }
        let nose = pop(0.15, 0.35, age)
        if nose > 0.01 {
            let facing: Float = look >= 0 ? 1 : -1
            let foreshorten = 0.42 + 0.58 * min(1, abs(look) * 1.4)
            let sc = rt * 0.85 / 14 * nose
            L.objects.append(sprite(.carrot, at: H + SIMD2(look * rt * 0.3, rt * 0.0), offset: SIMD2(6.5, 0),
                                    scale: SIMD2(sc * facing * foreshorten, sc), rot: -0.06 * facing))
        }
        // Hat drops in last and bounces into place.
        let hatT = clampf((age - 0.9) / 0.55, 0, 1)
        if age > 0.9 {
            let drop = (1 - bounceOut(hatT)) * 70
            let sc = rt * 1.55 / 28
            L.objects.append(sprite(.hat, at: H + SIMD2(look * rt * 0.12, rt * 0.72 + sm.hatOffset + drop), offset: SIMD2(0, 12),
                                    scale: SIMD2(sc, sc), rot: -0.1 + look * 0.08 + 0.03 * sinf(t * 0.7), alpha: ease(0.9, 1.0, age)))
        }
    }

    // MARK: Presents

    private func buildPresents(_ L: inout SceneLayers) {
        for p in director.santa.presents where p.visible && visible(p.pos, margin: 30) {
            let colors = director.presentColors(p.palette)
            let fade = p.mode == .opening ? 1 - smoothstepf(1.2, 2.2, p.openAge) : 1
            let sq = SIMD2<Float>(1 + p.squash * 0.5, 1 - p.squash)
            if p.mode == .resting || p.mode == .opening {
                L.objectFlakes.append(FlakeInstance(pos: p.pos - SIMD2(0, 6.5), size: 8, rot: 0, alpha: 1, depth: 0, kind: 10, seed: 0,
                                                    color: SIMD4(0, 0, 0, 0.35 * fade)))
            }
            if p.mode == .resting {
                // A soft golden shimmer invites a click.
                let pulse = 0.5 + 0.5 * sinf(t * 2.2 + Float(p.id))
                L.glows.append(glow(p.pos + SIMD2(0, 2), radius: 22, color: SIMD3(1, 0.85, 0.5), intensity: 0.18 + 0.12 * pulse))
            }
            let base = p.pos - SIMD2(0, 7)
            L.objects.append(sprite(.presentBox, at: base, offset: SIMD2(0, 7), scale: sq, rot: p.rot, alpha: fade, tint: colors.box))
            if p.mode != .opening {
                L.objects.append(sprite(.presentLid, at: base, offset: SIMD2(0, 15), scale: sq, rot: p.rot, tint: colors.box))
            }
            L.objects.append(sprite(.presentRibbon, at: base, offset: SIMD2(0, 9.5), scale: sq, rot: p.rot,
                                    alpha: fade * (p.mode == .opening ? 1 - smoothstepf(0, 0.3, p.openAge) : 1), tint: colors.ribbon))
        }
    }

    // MARK: Plough

    private func buildPlough(_ L: inout SceneLayers) {
        let p = director.plough
        guard p.isActive else { return }
        let flip = p.dir * p.turn
        let gy = p.groundY
        guard visible(SIMD2(p.x, gy), margin: 120) else { return }
        func W(_ lx: Float, _ ly: Float) -> SIMD2<Float> { SIMD2(p.x + lx * flip, gy + ly) }
        let vib = sinf(t * 55) * 0.18
        let lift = p.lift + vib
        let rot = p.pitch * (p.dir >= 0 ? 1 : -1)
        let pivot = W(0, 10 + lift)
        L.objectFlakes.append(FlakeInstance(pos: W(0, 0.5), size: 34, rot: 0, alpha: 1, depth: 0, kind: 10, seed: 0,
                                            color: SIMD4(0, 0, 0, 0.45)))
        L.objects.append(sprite(.ploughBody, at: pivot, offset: SIMD2(-2, 21), scale: SIMD2(flip, 1), rot: rot))
        let bump: (Float) -> Float = { x in 0.55 * valueNoise(x * 0.09, 3.1) }
        for lx: Float in [-21, 23] {
            let wx = p.x + lx * flip
            L.objects.append(sprite(.wheel, at: SIMD2(wx, gy + 9.5 + bump(wx)), scale: SIMD2(abs(flip) * (flip >= 0 ? 1 : -1), 1),
                                    rot: p.wheelAngle))
        }
        L.objects.append(sprite(.ploughBlade, at: pivot, offset: SIMD2(47, 4 + 0.3 * sinf(t * 7)), scale: SIMD2(flip, 1), rot: rot))
        // Rotating amber beacon and a warm headlight.
        let beacon = powf(max(0, cosf(p.beacon)), 3)
        L.glows.append(glow(W(-15, 62 + lift), radius: 18, color: SIMD3(1, 0.62, 0.15), intensity: 0.15 + 0.85 * beacon))
        L.glows.append(glow(W(-15, 62 + lift), radius: 5, color: SIMD3(1, 0.9, 0.6), intensity: 0.4 + 0.6 * beacon))
        L.glows.append(glow(W(25, 32 + lift), radius: 16, color: SIMD3(1, 0.9, 0.7), intensity: 0.55))
    }

    // MARK: Props & FX

    private func buildProps(_ L: inout SceneLayers) {
        for pr in director.props where visible(pr.pos, margin: 40) {
            let a = 1 - smoothstepf(pr.life - 0.5, pr.life, pr.age)
            L.objects.append(sprite(pr.sprite, at: pr.pos, scale: SIMD2(pr.scale, pr.scale), rot: pr.rot, alpha: a, tint: pr.tint))
        }
    }

    private func buildFX(_ L: inout SceneLayers) {
        let minX = view.minX - 30, maxX = view.maxX + 30, minY = view.minY - 30, maxY = view.maxY + 30
        for p in director.fx.particles {
            if p.pos.x < minX || p.pos.x > maxX || p.pos.y < minY || p.pos.y > maxY { continue }
            let c = p.currentColor
            if c.w < 0.003 { continue }
            L.nearFlakes.append(FlakeInstance(pos: p.pos, size: p.size, rot: p.rot, alpha: 1, depth: 0.8,
                                              kind: Float(p.kind.rawValue), seed: p.seed, color: c))
        }
    }
}
