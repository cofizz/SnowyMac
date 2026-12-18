import Foundation
import Combine

enum Scene: String, CaseIterable, Identifiable {
    case snow, rain, storm, autumn, petals, fireflies, meteors, mist, clouds, clear
    var id: String { rawValue }

    var title: String {
        switch self {
        case .snow: "Snow"; case .rain: "Rain"; case .storm: "Storm"; case .autumn: "Autumn"
        case .petals: "Petals"; case .fireflies: "Fireflies"; case .meteors: "Meteors"
        case .mist: "Mist"; case .clouds: "Clouds"; case .clear: "Clear"
        }
    }

    var symbol: String {
        switch self {
        case .snow: "snowflake"; case .rain: "cloud.rain"; case .storm: "cloud.bolt.rain"
        case .autumn: "leaf"; case .petals: "camera.macro"; case .fireflies: "sparkles"
        case .meteors: "moon.stars"; case .mist: "cloud.fog"; case .clouds: "cloud"; case .clear: "sun.max"
        }
    }

    /// Scenes are only offered once they are actually implemented.
    var isAvailable: Bool { self == .snow }
    static var available: [Scene] { allCases.filter(\.isAvailable) }
}

enum OverlayPlacement: String, CaseIterable, Identifiable {
    case inFront, behindWindows
    var id: String { rawValue }
    var title: String { self == .inFront ? "In front of windows" : "Behind windows" }
}

enum DisplayChoice: String, CaseIterable, Identifiable {
    case all, main
    var id: String { rawValue }
    var title: String { self == .all ? "All displays" : "Main display only" }
}

enum Frequency: String, CaseIterable, Identifiable {
    case rarely, sometimes, often
    var id: String { rawValue }
    var title: String { self == .rarely ? "Rarely" : self == .sometimes ? "Sometimes" : "Often" }
    /// Minutes between Santa's surprise visits (the first one comes a few minutes after launch).
    var santaMinutes: ClosedRange<Double> {
        switch self {
        case .rarely: 25...45
        case .sometimes: 10...20
        case .often: 4...8
        }
    }
    /// Minutes between plough visits to the ground (window visits can come four times as often).
    var minutes: ClosedRange<Double> {
        switch self {
        case .rarely: 50...100
        case .sometimes: 20...45
        case .often: 6...14
        }
    }
}

enum Side: String, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
    var title: String { self == .left ? "Left" : "Right" }
}

enum LightsPalette: String, CaseIterable, Identifiable {
    case classic, warmWhite, candy, nordic
    var id: String { rawValue }
    var title: String {
        switch self { case .classic: "Classic"; case .warmWhite: "Warm white"; case .candy: "Candy cane"; case .nordic: "Nordic" }
    }
    var colors: [SIMD3<Float>] {
        switch self {
        case .classic: [SIMD3(1.0, 0.22, 0.18), SIMD3(0.18, 0.82, 0.36), SIMD3(1.0, 0.70, 0.18), SIMD3(0.24, 0.50, 1.0)]
        case .warmWhite: [SIMD3(1.0, 0.84, 0.58), SIMD3(1.0, 0.80, 0.52), SIMD3(1.0, 0.88, 0.66)]
        case .candy: [SIMD3(1.0, 0.20, 0.20), SIMD3(1.0, 0.95, 0.92)]
        case .nordic: [SIMD3(1.0, 0.68, 0.25), SIMD3(0.55, 0.82, 1.0), SIMD3(1.0, 0.92, 0.75)]
        }
    }
}

enum LightsMode: String, CaseIterable, Identifiable {
    case twinkle, glow, chase, steady
    var id: String { rawValue }
    var title: String {
        switch self { case .twinkle: "Twinkle"; case .glow: "Slow glow"; case .chase: "Chase"; case .steady: "Steady" }
    }
}

enum WindDirection: String, CaseIterable, Identifiable {
    case left, right
    var id: String { rawValue }
}

/// User preferences, persisted in UserDefaults. Every property here is wired to real behaviour.
final class Preferences: ObservableObject {
    static let shared = Preferences()
    /// Demo runs (`--demo`) read the user's settings but write to a scratch domain, so a scripted test
    /// never leaves the real preferences changed.
    private let d: UserDefaults = CommandLine.arguments.contains("--demo")
        ? (UserDefaults(suiteName: "app.hearthlight.desktop.demo") ?? .standard) : .standard

    // General
    @Published var effectsEnabled: Bool { didSet { d.set(effectsEnabled, forKey: "effectsEnabled") } }
    /// Transient: pausing freezes the scene and is not remembered across launches.
    @Published var paused = false
    @Published var scene: Scene { didSet { d.set(scene.rawValue, forKey: "scene") } }

    // Appearance
    @Published var placement: OverlayPlacement { didSet { d.set(placement.rawValue, forKey: "placement") } }
    @Published var overlayOpacity: Double { didSet { d.set(overlayOpacity, forKey: "overlayOpacity") } }
    @Published var showOverFullScreenApps: Bool { didSet { d.set(showOverFullScreenApps, forKey: "showOverFullScreenApps") } }

    // Snow & physics
    @Published var intensity: Double { didSet { d.set(intensity, forKey: "intensity") } }
    @Published var wind: Double { didSet { d.set(wind, forKey: "wind") } }
    @Published var windDirection: WindDirection { didSet { d.set(windDirection.rawValue, forKey: "windDirection") } }
    @Published var flakeSize: Double { didSet { d.set(flakeSize, forKey: "flakeSize") } }
    @Published var accumulateOnWindows: Bool { didSet { d.set(accumulateOnWindows, forKey: "accumulateOnWindows") } }
    @Published var accumulateOnGround: Bool { didSet { d.set(accumulateOnGround, forKey: "accumulateOnGround") } }
    @Published var accumulateOnDock: Bool { didSet { d.set(accumulateOnDock, forKey: "accumulateOnDock") } }
    @Published var accumulationRate: Double { didSet { d.set(accumulationRate, forKey: "accumulationRate") } }
    @Published var meltRate: Double { didSet { d.set(meltRate, forKey: "meltRate") } }
    @Published var shakeToClear: Bool { didSet { d.set(shakeToClear, forKey: "shakeToClear") } }

    // Performance
    @Published var lowPowerMode: Bool { didSet { d.set(lowPowerMode, forKey: "lowPowerMode") } }
    @Published var followSystemLowPower: Bool { didSet { d.set(followSystemLowPower, forKey: "followSystemLowPower") } }
    @Published var adaptiveQuality: Bool { didSet { d.set(adaptiveQuality, forKey: "adaptiveQuality") } }
    @Published var maxFrameRate: Int { didSet { d.set(maxFrameRate, forKey: "maxFrameRate") } }
    @Published var respectReduceMotion: Bool { didSet { d.set(respectReduceMotion, forKey: "respectReduceMotion") } }
    @Published var pauseWhenOnBattery: Bool { didSet { d.set(pauseWhenOnBattery, forKey: "pauseWhenOnBattery") } }

    // Special effects
    @Published var snowmanEnabled: Bool { didSet { d.set(snowmanEnabled, forKey: "snowmanEnabled") } }
    @Published var ploughVisits: Bool { didSet { d.set(ploughVisits, forKey: "ploughVisits") } }
    @Published var ploughFrequency: Frequency { didSet { d.set(ploughFrequency.rawValue, forKey: "ploughFrequency") } }
    @Published var fireplaceLit: Bool { didSet { d.set(fireplaceLit, forKey: "fireplaceLit") } }
    @Published var fireplaceSide: Side { didSet { d.set(fireplaceSide.rawValue, forKey: "fireplaceSide") } }
    @Published var fireMeltsSnow: Bool { didSet { d.set(fireMeltsSnow, forKey: "fireMeltsSnow") } }
    @Published var frostEnabled: Bool { didSet { d.set(frostEnabled, forKey: "frostEnabled") } }
    @Published var lightsOn: Bool { didSet { d.set(lightsOn, forKey: "lightsOn") } }
    @Published var lightsPalette: LightsPalette { didSet { d.set(lightsPalette.rawValue, forKey: "lightsPalette") } }
    @Published var lightsMode: LightsMode { didSet { d.set(lightsMode.rawValue, forKey: "lightsMode") } }
    @Published var lightsBrightness: Double { didSet { d.set(lightsBrightness, forKey: "lightsBrightness") } }
    @Published var santaVisits: Bool { didSet { d.set(santaVisits, forKey: "santaVisits") } }
    @Published var santaFrequency: Frequency { didSet { d.set(santaFrequency.rawValue, forKey: "santaFrequency") } }

    // Audio
    @Published var soundEnabled: Bool { didSet { d.set(soundEnabled, forKey: "soundEnabled") } }
    @Published var soundVolume: Double { didSet { d.set(soundVolume, forKey: "soundVolume") } }
    @Published var fireSound: Bool { didSet { d.set(fireSound, forKey: "fireSound") } }

    // Displays
    @Published var displayChoice: DisplayChoice { didSet { d.set(displayChoice.rawValue, forKey: "displayChoice") } }

    // Diagnostics
    @Published var showStats: Bool { didSet { d.set(showStats, forKey: "showStats") } }

    private init() {
        let d = UserDefaults.standard
        let b = { (k: String, def: Bool) -> Bool in d.object(forKey: k) as? Bool ?? def }
        let n = { (k: String, def: Double) -> Double in d.object(forKey: k) as? Double ?? def }
        effectsEnabled = b("effectsEnabled", true)
        scene = Scene(rawValue: d.string(forKey: "scene") ?? "") ?? .snow
        placement = OverlayPlacement(rawValue: d.string(forKey: "placement") ?? "") ?? .inFront
        overlayOpacity = n("overlayOpacity", 1)
        showOverFullScreenApps = b("showOverFullScreenApps", false)
        intensity = n("intensity", 0.5)
        wind = n("wind", 0.35)
        windDirection = WindDirection(rawValue: d.string(forKey: "windDirection") ?? "") ?? .right
        flakeSize = n("flakeSize", 1)
        accumulateOnWindows = b("accumulateOnWindows", true)
        accumulateOnGround = b("accumulateOnGround", true)
        accumulateOnDock = b("accumulateOnDock", true)
        accumulationRate = n("accumulationRate", 0.5)
        meltRate = n("meltRate", 0.3)
        shakeToClear = b("shakeToClear", true)
        lowPowerMode = b("lowPowerMode", false)
        followSystemLowPower = b("followSystemLowPower", true)
        adaptiveQuality = b("adaptiveQuality", true)
        maxFrameRate = d.object(forKey: "maxFrameRate") as? Int ?? 60
        respectReduceMotion = b("respectReduceMotion", true)
        pauseWhenOnBattery = b("pauseWhenOnBattery", false)
        displayChoice = DisplayChoice(rawValue: d.string(forKey: "displayChoice") ?? "") ?? .all
        showStats = b("showStats", false)
        snowmanEnabled = b("snowmanEnabled", true)
        ploughVisits = b("ploughVisits", true)
        ploughFrequency = Frequency(rawValue: d.string(forKey: "ploughFrequency") ?? "") ?? .sometimes
        fireplaceLit = b("fireplaceLit", false)
        fireplaceSide = Side(rawValue: d.string(forKey: "fireplaceSide") ?? "") ?? .left
        fireMeltsSnow = b("fireMeltsSnow", true)
        frostEnabled = b("frostEnabled", true)
        lightsOn = b("lightsOn", false)
        lightsPalette = LightsPalette(rawValue: d.string(forKey: "lightsPalette") ?? "") ?? .classic
        lightsMode = LightsMode(rawValue: d.string(forKey: "lightsMode") ?? "") ?? .twinkle
        lightsBrightness = n("lightsBrightness", 0.8)
        santaVisits = b("santaVisits", true)
        santaFrequency = Frequency(rawValue: d.string(forKey: "santaFrequency") ?? "") ?? .sometimes
        soundEnabled = b("soundEnabled", true)
        soundVolume = n("soundVolume", 0.6)
        fireSound = b("fireSound", true)
    }

    func resetSnowDefaults() {
        intensity = 0.5; wind = 0.35; windDirection = .right; flakeSize = 1
        accumulationRate = 0.5; meltRate = 0.3
        accumulateOnWindows = true; accumulateOnGround = true; accumulateOnDock = true; shakeToClear = true
    }

    var intensityDescription: String {
        switch intensity {
        case ..<0.2: "Flurries"
        case ..<0.45: "Light snow"
        case ..<0.7: "Steady snowfall"
        case ..<0.9: "Heavy snow"
        default: "Blizzard"
        }
    }
}
