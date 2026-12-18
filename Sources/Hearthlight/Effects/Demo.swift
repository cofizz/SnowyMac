import Foundation
import simd
import HearthlightCore

/// Scripted, repeatable runs of each effect for testing and recordings (`--demo <name>`).
/// They drive the same code paths as real use; the scripted pointer stands in for the mouse
/// so recordings never move the user's real cursor. Window-based demos expect the
/// `Tools/TestWindow` harness window at x 380…1080, top edge y = 632 (Cocoa points).
enum Demo {
    static func run(_ name: String, director d: EffectsDirector, prefs: Preferences) {
        d.prefillOnNextWindows = true
        // Recordings run over the full-screen capture stage (Tools/Stage.swift).
        if CommandLine.arguments.contains("--stage") { prefs.showOverFullScreenApps = true }
        switch name {
        case "snowman": snowman(d)
        case "plough": d.after(1) { d.sendPlough(fromLeft: true, onGround: true) }
        case "window-plough": d.after(2) { d.sendPlough(fromLeft: true) }
        case "fire": d.after(0.5) { prefs.fireplaceLit = true }
        case "frost": frost(d)
        case "lights": d.after(0.3) { prefs.lightsOn = true }
        case "santa": santa(d)
        case "santa-noopen": d.after(0.5) { d.callSanta() }
        case "toggles": toggles(d, prefs: prefs)
        case "plough-fire":
            d.after(0.3) { prefs.fireplaceLit = true }
            d.after(5) { d.sendPlough(fromLeft: true, onGround: true) }
        case "snowman-button":
            for k in 0..<6 { d.after(1 + Double(k) * 8) { d.balls.removeAll(); d.buildSnowman() } }
        case "soak": soak(d, prefs: prefs, cycle: 0)
        case "all":
            snowman(d)
            d.after(0.5) { prefs.fireplaceLit = true; prefs.lightsOn = true }
            d.after(16) { d.sendPlough(fromLeft: false, onGround: true) }
            d.after(22) { d.callSanta() }
        default: NSLog("Hearthlight: unknown demo \(name)")
        }
    }

    /// Linear interpolation along timed waypoints: (time, x, y, gather).
    static func path(_ pts: [(Double, Float, Float, Bool)]) -> (Double) -> PointerState? {
        return { now in
            guard let first = pts.first, let last = pts.last, now >= first.0, now <= last.0 else { return nil }
            for k in 1..<pts.count where now <= pts[k].0 {
                let a = pts[k - 1], b = pts[k]
                let u = Float((now - a.0) / max(b.0 - a.0, 0.0001))
                let s = u * u * (3 - 2 * u)
                return PointerState(position: SIMD2(a.1 + (b.1 - a.1) * s, a.2 + (b.2 - a.2) * s), gather: a.3)
            }
            return nil
        }
    }

    static func snowman(_ d: EffectsDirector) {
        let y: Float = 638
        let t0 = d.world.time + 1
        d.pointerScript = path([
            (t0 + 0.0, 400, y, true), (t0 + 4.0, 770, y, true),       // roll a big base
            (t0 + 4.6, 770, y, false),                                  // let go
            (t0 + 5.0, 1066, y, true), (t0 + 7.2, 905, y, true),       // roll the middle
            (t0 + 8.4, 770, 735, true), (t0 + 9.0, 770, 735, true),    // lift it over the base
            (t0 + 9.4, 770, 735, false),                               // drop
            (t0 + 9.8, 892, y, true), (t0 + 10.8, 842, y, true),       // roll the head
            (t0 + 12.0, 770, 815, true), (t0 + 12.6, 770, 815, true),
            (t0 + 13.0, 770, 815, false),
            (t0 + 16.0, 880, 720, false), (t0 + 19.0, 820, 700, false),   // come close: it looks and waves
            (t0 + 21.5, 620, 740, false), (t0 + 24.0, 620, 740, false),
        ])
    }

    static func frost(_ d: EffectsDirector) {
        d.after(0.3) { d.freeze() }
        let t0 = d.world.time + 30
        d.pointerScript = path([
            (t0, 200, 300, false), (t0 + 1, 420, 330, false), (t0 + 2, 230, 380, false),
            (t0 + 3, 450, 420, false), (t0 + 4, 260, 470, false), (t0 + 5, 470, 520, false), (t0 + 6, 300, 560, false),
        ])
        d.after(40) { d.thaw() }
    }

    /// Repeats every effect's full lifecycle so long runs exercise creation and clean-up (leak testing).
    static func soak(_ d: EffectsDirector, prefs: Preferences, cycle: Int) {
        prefs.fireplaceLit = true
        prefs.lightsOn = true
        d.sendPlough(fromLeft: cycle % 2 == 0, onGround: cycle % 2 == 0)
        d.callSanta()
        d.after(18) {
            for p in d.santa.presents where p.mode == .resting { d.openPresent(p.id) }
            d.buildSnowman()
        }
        d.after(24) { d.freeze() }
        d.after(34) { d.thaw() }
        if cycle % 3 == 2 { d.after(36) { d.balls.removeAll() } }
        d.after(40) { soak(d, prefs: prefs, cycle: cycle + 1) }
    }

    /// Turns effects off while they are on screen and reports what is left (settings QA).
    static func toggles(_ d: EffectsDirector, prefs: Preferences) {
        func report(_ label: String) {
            print("[toggles] \(label): balls \(d.balls.balls.count) snowmen \(d.balls.snowmen.count) "
                  + "frozen \(d.isFrozen) presents \(d.santa.presents.count) plough \(d.plough.isActive) fire \(d.fireLevel)")
            fflush(stdout)
        }
        d.after(0.5) { prefs.fireplaceLit = true; d.buildSnowman(); d.freeze(); d.callSanta() }
        d.after(19) { report("all on") }
        d.after(19.5) { prefs.snowmanEnabled = false; prefs.frostEnabled = false; prefs.santaVisits = false; prefs.fireplaceLit = false }
        d.after(26) { report("switched off") }
        d.after(27) { d.buildSnowman(); d.freeze(); d.callSanta() }
        d.after(29) { report("actions while off") }
        d.after(30) { prefs.snowmanEnabled = true; prefs.frostEnabled = true; prefs.santaVisits = true }
    }

    static func santa(_ d: EffectsDirector) {
        d.after(0.5) { d.callSanta() }
        d.after(17) {
            if let p = d.santa.presents.first(where: { $0.mode == .resting }) { d.openPresent(p.id) }
        }
    }
}
