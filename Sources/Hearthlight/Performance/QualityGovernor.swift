import AppKit
import IOKit.ps

/// Decides how much work the renderer is allowed to do, from user settings, system power and
/// thermal state, Reduce Motion, and the measured cost of recent frames.
final class QualityGovernor {
    struct Output: Equatable {
        var quality: Float          // 0.2…1 particle budget multiplier
        var frameRate: Int
        var reduceMotion: Bool
        var shouldPause: Bool       // e.g. on battery when the user asked for that
        var reason: String
    }

    private let prefs: Preferences
    private(set) var adaptiveScale: Float = 1
    private var costSamples: [Double] = []
    private var lastAdjust: CFTimeInterval = 0
    var onChange: (() -> Void)?
    private var observers: [NSObjectProtocol] = []

    init(prefs: Preferences) {
        self.prefs = prefs
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in self?.onChange?() })
        observers.append(nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.onChange?() })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in self?.onChange?() })
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0); NSWorkspace.shared.notificationCenter.removeObserver($0) } }

    var systemLowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    var systemReduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var onBattery: Bool {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(blob)?.takeUnretainedValue() as String?
        else { return false }
        return type == kIOPSBatteryPowerValue
    }

    func current(displayMaxFPS: Int) -> Output {
        var q: Float = 1
        var fps = min(prefs.maxFrameRate, max(30, displayMaxFPS))
        var reasons: [String] = []
        let lowPower = prefs.lowPowerMode || (prefs.followSystemLowPower && systemLowPower)
        if lowPower { q *= 0.5; fps = min(fps, 30); reasons.append("Low Power") }
        switch ProcessInfo.processInfo.thermalState {
        case .serious: q *= 0.6; fps = min(fps, 30); reasons.append("Warm")
        case .critical: q *= 0.3; fps = min(fps, 24); reasons.append("Hot")
        default: break
        }
        if prefs.adaptiveQuality { q *= adaptiveScale }
        let rm = prefs.respectReduceMotion && systemReduceMotion
        if rm { reasons.append("Reduce Motion") }
        let pause = prefs.pauseWhenOnBattery && onBattery
        return Output(quality: max(0.2, q), frameRate: fps, reduceMotion: rm, shouldPause: pause,
                      reason: reasons.joined(separator: " · "))
    }

    /// Feed the CPU time spent simulating + encoding a frame. Adapts slowly (hysteresis) to avoid oscillation.
    func record(frameCost: Double, now: CFTimeInterval, frameBudget: Double) {
        costSamples.append(frameCost)
        if costSamples.count > 120 { costSamples.removeFirst(costSamples.count - 120) }
        guard prefs.adaptiveQuality, now - lastAdjust > 3, costSamples.count >= 60 else { return }
        let sorted = costSamples.sorted()
        let p90 = sorted[Int(Double(sorted.count) * 0.9)]
        let old = adaptiveScale
        if p90 > frameBudget * 0.35 { adaptiveScale = max(0.35, adaptiveScale * 0.85) }
        else if p90 < frameBudget * 0.12 && adaptiveScale < 1 { adaptiveScale = min(1, adaptiveScale * 1.08) }
        lastAdjust = now
        if old != adaptiveScale { onChange?() }
    }
}
