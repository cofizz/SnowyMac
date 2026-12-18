import AVFoundation

/// Sound for every effect. Uses the bundled sound set (generated with ElevenLabs, mastered by
/// `Tools/master_sounds.sh`) and falls back to procedural synthesis if a file is missing.
/// The engine runs only while something is audible and pauses itself after a few silent seconds.
final class SoundEngine {
    enum Effect: CaseIterable { case chime, pop, crunch, thud, pat, splat, confetti, beep, crackle, freeze, thaw }

    /// Takes for each effect; one is picked at random per play.
    static let variants: [Effect: [String]] = [
        .chime: ["chime"], .pop: ["pop"], .confetti: ["confetti"], .beep: ["beep"],
        .crunch: ["crunch_1", "crunch_2", "crunch_3"], .thud: ["thud_1", "thud_2"], .pat: ["pat_1", "pat_2"],
        .splat: ["splat_1", "splat_2"], .crackle: ["crackle_1", "crackle_2"], .freeze: ["freeze"], .thaw: ["thaw"],
    ]
    private enum Layer: Int, CaseIterable { case fire, engine, bells, scrape
        var file: String { ["fire_loop", "plough_loop", "bells_loop", "scrape_loop"][rawValue] }
        /// Mix level at full intensity.
        var gain: Float { [0.9, 0.75, 0.55, 0.8][rawValue] }
    }

    // Continuous layers, 0…1, set every frame by the director.
    var fireLevel: Float = 0
    var engineLevel: Float = 0
    var bellsLevel: Float = 0
    var scrapeLevel: Float = 0
    var masterVolume: Float = 0.6 { didSet { if configured { engine.mainMixerNode.outputVolume = masterVolume } } }

    /// Created on first use, so a silent session never spins up audio threads.
    private lazy var engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private var players: [AVAudioPlayerNode] = []
    private var speeds: [AVAudioUnitVarispeed] = []
    private var nextPlayer = 0
    private var buffers: [Effect: AVAudioPCMBuffer] = [:]        // synthesised fallbacks
    private var samples: [String: AVAudioPCMBuffer] = [:]        // bundled recordings
    private var loopPlayers: [Layer: AVAudioPlayerNode] = [:]
    private var loopVolumes: [Layer: Float] = [:]
    private var loop: AVAudioSourceNode?
    private var lastAudible = Date.distantPast
    private var configured = false
    private(set) var usingRecordedSounds = false

    init() {}

    static var soundsDirectory: URL? {
        if let r = Bundle.main.resourceURL?.appendingPathComponent("Sounds"), FileManager.default.fileExists(atPath: r.path) { return r }
        return nil
    }

    static func loadBuffer(_ url: URL) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url),
              let buf = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))
        else { return nil }
        do { try file.read(into: buf) } catch { return nil }
        return buf
    }

    private func configure() {
        guard !configured else { return }
        configured = true
        if let dir = Self.soundsDirectory {
            let names = Set(Self.variants.values.flatMap { $0 } + Layer.allCases.map(\.file))
            for n in names { if let b = Self.loadBuffer(dir.appendingPathComponent("\(n).wav")) { samples[n] = b } }
        }
        let stereo = samples.values.first?.format ?? format
        usingRecordedSounds = !samples.isEmpty
        // Continuous layers: looping recordings, or the synthesiser as a fallback.
        var needSynth = false
        for layer in Layer.allCases {
            if let buf = samples[layer.file] {
                let p = AVAudioPlayerNode()
                engine.attach(p)
                engine.connect(p, to: engine.mainMixerNode, format: buf.format)
                p.volume = 0
                p.scheduleBuffer(buf, at: nil, options: [.loops], completionHandler: nil)
                loopPlayers[layer] = p
                loopVolumes[layer] = 0
            } else { needSynth = true }
        }
        if needSynth {
            let state = LoopState(owner: self, skip: Set(loopPlayers.keys.map(\.rawValue)))
            let node = AVAudioSourceNode(format: format) { _, _, frameCount, abl -> OSStatus in
                let buf = UnsafeMutableAudioBufferListPointer(abl)
                state.render(buf[0].mData!.assumingMemoryBound(to: Float.self), Int(frameCount))
                return noErr
            }
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
            loop = node
        }
        // One-shots: a small pool of players, each through a varispeed for natural pitch variation.
        for _ in 0..<6 {
            let p = AVAudioPlayerNode(), v = AVAudioUnitVarispeed()
            engine.attach(p); engine.attach(v)
            engine.connect(p, to: v, format: stereo)
            engine.connect(v, to: engine.mainMixerNode, format: stereo)
            players.append(p); speeds.append(v)
        }
        for e in Effect.allCases where Self.variants[e]!.allSatisfy({ samples[$0] == nil }) {
            buffers[e] = Synth.make(e, format: stereo)
        }
        engine.mainMixerNode.outputVolume = masterVolume
        engine.prepare()
    }

    private var anyLoopAudible: Bool { masterVolume > 0 && (fireLevel > 0.01 || engineLevel > 0.01 || bellsLevel > 0.01 || scrapeLevel > 0.02) }

    /// Called once per frame: starts or pauses the engine as needed and follows the loop levels.
    func update() {
        if anyLoopAudible {
            lastAudible = Date()
            start()
        } else if configured && engine.isRunning && Date().timeIntervalSince(lastAudible) > 4 {
            engine.pause()
        }
        guard configured, engine.isRunning else { return }
        let targets: [Layer: Float] = [.fire: fireLevel, .engine: engineLevel, .bells: bellsLevel, .scrape: scrapeLevel]
        for (layer, p) in loopPlayers {
            // Gentle per-frame easing: fades in and out without zipper noise.
            let target = (targets[layer] ?? 0) * layer.gain
            let rate: Float = layer == .scrape ? 0.35 : 0.08
            let v = (loopVolumes[layer] ?? 0) + (target - (loopVolumes[layer] ?? 0)) * rate
            loopVolumes[layer] = v
            p.volume = v
        }
    }

    private func start() {
        configure()
        guard !engine.isRunning else { return }
        do {
            try engine.start()
            loopPlayers.values.forEach { $0.play() }
            players.forEach { $0.play() }
        } catch { NSLog("Hearthlight audio: \(error)") }
    }

    private var lastPlayed: [Effect: CFTimeInterval] = [:]

    func play(_ e: Effect, volume: Float = 1) {
        guard masterVolume > 0 else { return }
        // Several balls landing in the same instant should sound like one event, not a machine gun.
        let now = CACurrentMediaTime()
        if let last = lastPlayed[e], now - last < 0.09 { return }
        lastPlayed[e] = now
        start()
        guard engine.isRunning else { return }
        let names = Self.variants[e] ?? []
        let available = names.compactMap { samples[$0] }
        guard let b = available.randomElement() ?? buffers[e] else { return }
        lastAudible = Date()
        let i = nextPlayer
        nextPlayer = (nextPlayer + 1) % players.count
        let p = players[i]
        // Small random pitch and level changes: repeats never sound identical.
        speeds[i].rate = Float.random(in: 0.94...1.06)
        p.volume = volume * Float.random(in: 0.85...1.0)
        p.stop()
        p.scheduleBuffer(b, at: nil, options: [], completionHandler: nil)
        p.play()
    }

    var isRunning: Bool { configured && engine.isRunning }

    /// Self-test: synthesise every sound offline and report level, peak and validity.
    static func selfTest() -> [String] {
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
        var lines: [String] = []
        if let dir = soundsDirectory {
            let names = variants.values.flatMap { $0 } + ["fire_loop", "plough_loop", "bells_loop", "scrape_loop"]
            for n in names.sorted() {
                if let b = loadBuffer(dir.appendingPathComponent("\(n).wav")) {
                    lines.append(String(format: "recorded %@: %.2fs %d ch", n, Double(b.frameLength) / b.format.sampleRate, b.format.channelCount))
                } else { lines.append("recorded \(n): MISSING") }
            }
        } else { lines.append("no bundled Sounds folder: synthesised fallback only") }
        for e in Effect.allCases {
            guard let b = Synth.make(e, format: fmt) else { lines.append("\(e): FAILED"); continue }
            let n = Int(b.frameLength), d = b.floatChannelData![0]
            var sum: Float = 0, peak: Float = 0, bad = 0
            for i in 0..<n { let v = d[i]; if !v.isFinite { bad += 1; continue }; sum += v * v; peak = max(peak, abs(v)) }
            lines.append(String(format: "%@: %.2fs rms %.4f peak %.3f non-finite %d", "\(e)", Double(n) / 44_100, (sum / Float(n)).squareRoot(), peak, bad))
        }
        // Continuous layers at full level for one second each.
        let names = ["fire", "engine", "bells", "scrape"]
        for (k, name) in names.enumerated() {
            let owner = SoundEngine()
            owner.fireLevel = k == 0 ? 1 : 0; owner.engineLevel = k == 1 ? 1 : 0
            owner.bellsLevel = k == 2 ? 1 : 0; owner.scrapeLevel = k == 3 ? 1 : 0
            let st = LoopState(owner: owner)
            var buf = [Float](repeating: 0, count: 44_100 * 2)
            buf.withUnsafeMutableBufferPointer { st.render($0.baseAddress!, $0.count) }
            let tail = buf[44_100...]   // second half: after parameter smoothing settles
            let rms = (tail.reduce(0) { $0 + $1 * $1 } / Float(tail.count)).squareRoot()
            let peak = tail.map(abs).max() ?? 0
            lines.append(String(format: "loop %@: rms %.4f peak %.3f", name, rms, peak))
        }
        return lines
    }

    // MARK: - Continuous layers (audio thread)

    fileprivate final class LoopState {
        weak var owner: SoundEngine?
        let skip: Set<Int>
        var fire: Float = 0, eng: Float = 0, bells: Float = 0, scrape: Float = 0
        var brown: Float = 0, lp1: Float = 0, lp2: Float = 0, hp: Float = 0
        var crackleEnv: Float = 0, crackleAmp: Float = 0
        var enginePhase: Float = 0, engineMod: Float = 0
        var bellTimer: Float = 0
        var bellPhases: [Float] = [0, 0, 0, 0]
        var bellEnv: Float = 0
        var seed: UInt32 = 0x1234567
        let sr: Float = 44_100
        init(owner: SoundEngine, skip: Set<Int> = []) { self.owner = owner; self.skip = skip }

        @inline(__always) func noise() -> Float {
            seed = seed &* 1664525 &+ 1013904223
            return Float(seed >> 8) / Float(1 << 24) * 2 - 1
        }

        func render(_ out: UnsafeMutablePointer<Float>, _ n: Int) {
            let tf = skip.contains(0) ? 0 : owner?.fireLevel ?? 0, te = skip.contains(1) ? 0 : owner?.engineLevel ?? 0
            let tb = skip.contains(2) ? 0 : owner?.bellsLevel ?? 0, ts = skip.contains(3) ? 0 : owner?.scrapeLevel ?? 0
            let bellFreqs: [Float] = [2350, 3170, 4420, 5630]
            for i in 0..<n {
                // Smooth parameter changes (no zipper noise).
                fire += (tf - fire) * 0.0005; eng += (te - eng) * 0.0005
                bells += (tb - bells) * 0.0005; scrape += (ts - scrape) * 0.002
                var s: Float = 0
                let w = noise()
                if fire > 0.001 {
                    // Low roar: brown noise
                    brown = (brown + w * 0.02) * 0.998
                    s += brown * 0.5 * fire
                    // Crackles: random sharp bursts
                    if noise() > 0.99965 { crackleEnv = 1; crackleAmp = 0.15 + 0.35 * abs(noise()) }
                    crackleEnv *= 0.9965
                    s += w * crackleEnv * crackleAmp * fire
                }
                if eng > 0.001 {
                    enginePhase += (42 + 18 * eng) / sr
                    if enginePhase > 1 { enginePhase -= 1 }
                    engineMod += 13 / sr
                    if engineMod > 1 { engineMod -= 1 }
                    let thump = 0.6 + 0.4 * sinf(engineMod * 2 * .pi)
                    lp1 += (w - lp1) * 0.02
                    s += (sinf(enginePhase * 2 * .pi) * 0.5 + sinf(enginePhase * 4 * .pi) * 0.2 + lp1 * 1.4) * thump * 0.18 * eng
                }
                if bells > 0.001 {
                    bellTimer -= 1 / sr
                    if bellTimer <= 0 { bellTimer = 0.11 + 0.08 * abs(noise()); bellEnv = 0.6 + 0.4 * abs(noise()) }
                    bellEnv *= 0.99955
                    var b: Float = 0
                    for k in 0..<4 {
                        bellPhases[k] += bellFreqs[k] / sr
                        if bellPhases[k] > 1 { bellPhases[k] -= 1 }
                        b += sinf(bellPhases[k] * 2 * .pi) / Float(k + 1)
                    }
                    s += b * bellEnv * 0.07 * bells
                }
                if scrape > 0.001 {
                    lp2 += (w - lp2) * 0.35
                    hp = lp2 - hp * 0.6
                    s += hp * 0.12 * scrape * (0.7 + 0.3 * noise())
                }
                out[i] = s
            }
        }
    }
}

/// One-shot sound synthesis.
private enum Synth {
    static func make(_ requested: SoundEngine.Effect, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        // The synthesiser has no dedicated splat/confetti; use the nearest relatives.
        let e: SoundEngine.Effect = requested == .splat ? .crunch : (requested == .confetti ? .pop : requested)
        let sr = Float(format.sampleRate)
        let dur: Float
        switch e {
        case .chime: dur = 1.9
        case .freeze: dur = 1.4
        case .thaw: dur = 1.2
        case .pop: dur = 0.45
        case .beep: dur = 0.36
        default: dur = 0.25
        }
        let n = Int(dur * sr)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { return nil }
        buf.frameLength = AVAudioFrameCount(n)
        let channels = Int(format.channelCount)
        let out = buf.floatChannelData![0]
        var seed: UInt32 = 99
        func noise() -> Float { seed = seed &* 1664525 &+ 1013904223; return Float(seed >> 8) / Float(1 << 24) * 2 - 1 }
        func bell(_ t: Float, _ f: Float, _ decay: Float) -> Float {
            let env = min(1, t * 400) * expf(-t / decay)
            return env * (sinf(2 * .pi * f * t) + 0.45 * sinf(2 * .pi * f * 2.76 * t) * expf(-t * 3) + 0.2 * sinf(2 * .pi * f * 5.4 * t) * expf(-t * 6))
        }
        var lp: Float = 0
        for i in 0..<n {
            let t = Float(i) / sr
            var s: Float = 0
            switch e {
            case .chime:
                // A small rising arpeggio of bell tones.
                let notes: [(Float, Float)] = [(0, 1318.5), (0.11, 1661.2), (0.22, 1975.5), (0.36, 2637.0)]
                for (start, f) in notes where t >= start { s += bell(t - start, f, 0.55) * 0.16 }
            case .pop:
                let body = sinf(2 * .pi * (220 - 160 * min(1, t * 12)) * t) * expf(-t * 28) * 0.45
                lp += (noise() - lp) * 0.3
                s = body + lp * expf(-t * 60) * 0.35 + bell(max(0, t - 0.04), 2093, 0.18) * 0.08 * (t > 0.04 ? 1 : 0)
            case .crunch:
                // Packed snow: a cluster of short gritty grains.
                lp += (noise() - lp) * 0.45
                let grain = (sinf(t * 2 * .pi * 37) > 0.2 ? 1 : 0.3) as Float
                s = lp * grain * expf(-t * 18) * 0.35
            case .thud:
                lp += (noise() - lp) * 0.08
                s = sinf(2 * .pi * (95 - 40 * t * 4) * t) * expf(-t * 22) * 0.5 + lp * expf(-t * 35) * 0.4
            case .pat:
                lp += (noise() - lp) * 0.12
                s = sinf(2 * .pi * 140 * t) * expf(-t * 40) * 0.3 + lp * expf(-t * 50) * 0.3
            case .beep:
                // "Toot-toot": two soft rounded tones.
                for start: Float in [0, 0.17] where t >= start && t < start + 0.12 {
                    let tt = t - start
                    let env = min(1, tt * 120) * min(1, (0.12 - tt) * 80)
                    s += (sinf(2 * .pi * 660 * tt) + 0.25 * sinf(2 * .pi * 1320 * tt)) * env * 0.22
                }
            case .crackle:
                for k in 0..<4 {
                    let st = Float(k) * 0.021 + Float(k * k) * 0.004
                    if t >= st { s += noise() * expf(-(t - st) * 220) * 0.4 }
                }
            case .freeze:
                // Glassy shimmer that rises as the ice forms.
                for k in 0..<7 {
                    let f = 1800 + Float(k) * 430 + 900 * t
                    let st = Float(k) * 0.12
                    if t >= st { s += sinf(2 * .pi * f * (t - st)) * min(1, (t - st) * 30) * expf(-(t - st) * 2.6) * 0.045 }
                }
            case .splat, .confetti:
                break   // mapped to crunch / pop above
            case .thaw:
                // Soft descending melt.
                lp += (noise() - lp) * (0.25 - 0.18 * t / dur)
                s = lp * sinf(.pi * t / dur) * 0.25 + sinf(2 * .pi * (900 - 500 * t) * t) * expf(-t * 4) * 0.03
            }
            // Gentle fade at the very end: never clicks.
            let tail = min(1, (dur - t) * 40)
            out[i] = s * tail
            for c in 1..<max(1, channels) { buf.floatChannelData![c][i] = s * tail }
        }
        return buf
    }
}
