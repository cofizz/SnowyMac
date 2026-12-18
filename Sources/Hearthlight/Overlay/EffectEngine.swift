import AppKit
import Combine
import MetalKit
import HearthlightCore

/// Live status shown in the menu panel (updated twice a second, not per frame).
final class EngineStatus: ObservableObject {
    @Published var fps: Double = 0
    @Published var particles = 0
    @Published var windowsTracked = 0
    @Published var frameCostMs: Double = 0
    @Published var qualityNote = ""
    @Published var dockAvailable = false
    @Published var running = false
}

/// Owns the simulation, the overlay windows (one per display) and their lifecycle.
final class EffectEngine {
    let world = SnowWorld(seed: UInt64(Date().timeIntervalSince1970))
    let status = EngineStatus()
    private(set) lazy var director: EffectsDirector = {
        let d = EffectsDirector(world: world, prefs: prefs)
        d.windowFrames = { [weak self] in self?.tracker.lastSnapshot.map(\.frame) ?? [] }
        return d
    }()
    private let prefs: Preferences
    private let tracker = WindowTracker()
    let dock = DockLocator()
    private lazy var governor = QualityGovernor(prefs: prefs)
    private var overlays: [OverlayWindow] = []
    private var renderers: [SnowRenderer] = []
    private var cancellables: Set<AnyCancellable> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []

    private var lastTick: CFTimeInterval = 0
    private var lastWindowPoll: CFTimeInterval = 0
    private var systemSuspended = false      // sleep, lock, screensaver, user switch
    private var governorPaused = false
    private var applyScheduled = false
    private var rebuildScheduled = false
    private var governorOutput: QualityGovernor.Output?

    /// Master fade for turning effects on/off (0…1).
    private var master: Float = 0
    private var masterTarget: Float = 0
    var overlayAlpha: Float { master * Float(prefs.overlayOpacity) }

    // Stats
    private var frameCount = 0
    private var costAccum: Double = 0
    private var statsSince: CFTimeInterval = CACurrentMediaTime()

    init(prefs: Preferences) {
        self.prefs = prefs
        prefs.objectWillChange
            .sink { [weak self] _ in self?.scheduleApply() }
            .store(in: &cancellables)
        governor.onChange = { [weak self] in self?.scheduleApply() }
        installSystemObservers()
    }

    // MARK: - Lifecycle

    func start() {
        rebuildOverlays()
        apply()
    }

    /// Fades every overlay out (about a third of a second), then calls `done`.
    func fadeOutForQuit(_ done: @escaping () -> Void) {
        director.muted = true
        director.sound.masterVolume = 0
        let visible = overlays.filter(\.isVisible)
        guard !visible.isEmpty else { done(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.35
            for w in visible { w.animator().alphaValue = 0 }
        }, completionHandler: done)
    }

    private func scheduleApply() {
        guard !applyScheduled else { return }
        applyScheduled = true
        // objectWillChange fires before the new value is stored; apply on the next turn of the run loop.
        DispatchQueue.main.async { [weak self] in
            self?.applyScheduled = false
            self?.apply()
        }
    }

    private func scheduleRebuild() {
        guard !rebuildScheduled else { return }
        rebuildScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.rebuildScheduled = false
            self?.rebuildOverlays()
            self?.apply()
        }
    }

    private var targetScreens: [NSScreen] {
        let screens = NSScreen.screens
        if prefs.displayChoice == .main, let first = screens.first { return [first] }
        return screens
    }

    /// Recreate one overlay per display. Called at launch and whenever the display configuration changes.
    func rebuildOverlays() {
        guard let ctx = RenderContext.shared else { return }
        let screens = targetScreens
        let wanted = Set(screens.map(\.displayID))
        // Keep windows for displays that still exist (just refit their frames); drop the others.
        var kept: [OverlayWindow] = []
        var keptRenderers: [SnowRenderer] = []
        for (w, r) in zip(overlays, renderers) {
            if wanted.contains(w.screenID), let screen = screens.first(where: { $0.displayID == w.screenID }) {
                w.setFrame(screen.frame, display: false)
                kept.append(w); keptRenderers.append(r)
            } else {
                w.mtkView.isPaused = true
                w.mtkView.delegate = nil
                w.orderOut(nil)
                w.close()
            }
        }
        overlays = kept
        renderers = keptRenderers
        for screen in screens where !overlays.contains(where: { $0.screenID == screen.displayID }) {
            let w = OverlayWindow(screen: screen, device: ctx.device)
            let id = screen.displayID
            let r = SnowRenderer(ctx: ctx, engine: self, displayID: id) {
                NSScreen.screens.first(where: { $0.displayID == id })?.frame ?? .zero
            }
            w.mtkView.delegate = r
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged(_:)),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: w)
            overlays.append(w)
            renderers.append(r)
        }
        tracker.excludedWindowNumbers = Set(overlays.map(\.windowNumber))
        updateWorldDisplays()
    }

    private func updateWorldDisplays() {
        let screens = targetScreens
        dock.update(now: CACurrentMediaTime(), interval: 0)
        let dockRect = (prefs.accumulateOnDock ? dock.dockFrame : nil)
        world.setDisplays(screens.map { s in
            let f = s.frame
            var dockBox: Box?
            if let d = dockRect, f.intersects(d) {
                dockBox = Box(x: Float(d.minX), y: Float(d.minY), width: Float(d.width), height: Float(d.height))
            }
            return DisplayInfo(id: s.displayID,
                               frame: Box(x: Float(f.minX), y: Float(f.minY), width: Float(f.width), height: Float(f.height)),
                               dock: dockBox)
        })
        status.dockAvailable = dock.dockFrame != nil
        director.displaysChanged()
    }

    /// Push preferences and system state into the simulation and the windows.
    func apply() {
        let maxFPS = NSScreen.screens.map(\.maximumFramesPerSecond).max() ?? 60
        let g = governor.current(displayMaxFPS: maxFPS)
        governorOutput = g
        governorPaused = g.shouldPause

        var c = world.config
        c.snowing = prefs.effectsEnabled && prefs.scene == .snow
        c.intensity = Float(prefs.intensity)
        c.wind = Float(prefs.wind)
        c.windDirection = prefs.windDirection == .right ? 1 : -1
        c.flakeScale = Float(0.6 + prefs.flakeSize * 0.5)
        c.accumulationRate = Float(prefs.accumulationRate)
        c.meltRate = Float(prefs.meltRate)
        c.accumulateOnWindows = prefs.accumulateOnWindows && prefs.placement == .inFront
        c.accumulateOnGround = prefs.accumulateOnGround
        c.accumulateOnDock = prefs.accumulateOnDock
        c.shakeToClear = prefs.shakeToClear
        c.quality = g.quality
        c.reduceMotion = g.reduceMotion
        world.config = c

        let wasOff = masterTarget == 0
        masterTarget = prefs.effectsEnabled ? 1 : 0
        if prefs.effectsEnabled && wasOff {
            if world.fallingFlakeCount == 0 { world.prewarm() }
        }

        if Set(overlays.map(\.screenID)) != Set(targetScreens.map(\.displayID)) {
            rebuildOverlays()
        }
        let dockNow = world.displays.contains { $0.dock != nil }
        if dockNow != (prefs.accumulateOnDock && dock.dockFrame != nil) { updateWorldDisplays() }

        for w in overlays {
            w.apply(placement: prefs.placement, overFullScreen: prefs.showOverFullScreenApps)
            w.mtkView.preferredFramesPerSecond = g.frameRate
        }
        status.qualityNote = g.reason
        updateRunning()
    }

    /// Show/hide windows and start/stop the render loops according to state.
    private func updateRunning() {
        let visible = masterTarget > 0 || master > 0.001
        let run = visible && !prefs.paused && !systemSuspended && !governorPaused
        for w in overlays {
            if visible {
                if !w.isVisible { w.orderFrontRegardless() }
            } else if w.isVisible {
                w.orderOut(nil)
            }
            let occluded = !w.occlusionState.contains(.visible) && w.isVisible && frameCount > 30
            w.mtkView.isPaused = !run || occluded
        }
        if !run { lastTick = 0 }
        status.running = run
    }

    // MARK: - Per frame

    /// Advance the shared simulation once per display refresh (whichever overlay draws first).
    func tick(now: CFTimeInterval) {
        let fps = Double(governorOutput?.frameRate ?? 60)
        if lastTick != 0 && now - lastTick < 0.5 / fps { return }
        let dt = lastTick == 0 ? 1.0 / fps : now - lastTick
        lastTick = now

        // Master on/off envelope.
        let rate: Float = masterTarget > master ? 2.4 : 1.6
        master += (masterTarget - master) * (1 - expf(-Float(dt) * rate))
        if masterTarget == 0 && master < 0.004 {
            master = 0
            world.clearAll()
            director.reset()
            DispatchQueue.main.async { [weak self] in self?.updateRunning() }
            return
        }

        // Window tracking: every frame while a mouse button is held or a window moved recently, otherwise ~8 Hz.
        let dragging = NSEvent.pressedMouseButtons != 0 || now < fastPollUntil
        if dragging || now - lastWindowPoll > 0.12 {
            lastWindowPoll = now
            let windows = prefs.placement == .inFront ? tracker.refresh(now: now) : []
            let frames = windows.map { [$0.frame.minX, $0.frame.maxY, $0.frame.width] }
            if frames != lastFrames { fastPollUntil = now + 1.2; framesChangedCount += 1 }
            refreshCount += 1
            lastFrames = frames
            world.updateWindows(windows, sampleTime: now)
            status.windowsTracked = windows.count
            if now - dockPoll > 2 {
                dockPoll = now
                let before = dock.dockFrame
                dock.update(now: now)
                if before != dock.dockFrame { updateWorldDisplays() }
            }
        }
        let t0 = CACurrentMediaTime()
        director.tick(dt: Float(min(dt, 1.0 / 20)), effectsOn: masterTarget > 0)
        let t1 = CACurrentMediaTime()
        world.step(dt: Float(dt))
        tickSplit.0 += t1 - t0; tickSplit.1 += CACurrentMediaTime() - t1; tickSplit.2 += 1
    }
    private var dockPoll: CFTimeInterval = 0
    private var fastPollUntil: CFTimeInterval = 0
    private var refreshCount = 0
    private var framesChangedCount = 0
    private var lastFrames: [[Float]] = []

    private var stageAccum = [Double](repeating: 0, count: 4)
    private var tickSplit: (Double, Double, Int) = (0, 0, 0)
    private var stageFrames = 0
    func recordStages(tick: Double, build: Double, pack: Double, encode: Double) {
        stageAccum[0] += tick; stageAccum[1] += build; stageAccum[2] += pack; stageAccum[3] += encode
        stageFrames += 1
    }

    func recordFrame(cost: Double, drawnInstances: Int) {
        frameCount += 1
        costAccum += cost
        let now = CACurrentMediaTime()
        let fps = Double(governorOutput?.frameRate ?? 60)
        governor.record(frameCost: cost, now: now, frameBudget: 1 / fps)
        if now - statsSince >= 0.5 {
            let elapsed = now - statsSince
            // Overlays draw independently; report the per-display frame rate.
            let perDisplay = Double(frameCount) / Double(max(1, overlays.count)) / elapsed
            status.fps = perDisplay
            status.frameCostMs = costAccum / Double(max(frameCount, 1)) * 1000
            status.particles = world.particles.count
            if ProcessInfo.processInfo.environment["HEARTHLIGHT_STATS"] != nil {
                print(String(format: "[stats] fps %.1f  cpu/frame %.2f ms  particles %d  falling %d  windows %d  quality %.2f  audio %@  %@",
                             perDisplay, status.frameCostMs, world.particles.count, world.fallingFlakeCount,
                             status.windowsTracked, world.config.quality, director.sound.isRunning ? "on" : "off", status.qualityNote))
                if stageFrames > 0 {
                    let k = 1000 / Double(stageFrames)
                    print(String(format: "   stages ms: tick %.3f  build %.3f  pack %.3f  encode %.3f",
                                 stageAccum[0] * k, stageAccum[1] * k, stageAccum[2] * k, stageAccum[3] * k))
                    print("   window polls: \(refreshCount) in 0.5 s, frame changes: \(framesChangedCount)")
                    refreshCount = 0; framesChangedCount = 0
                    if tickSplit.2 > 0 {
                        print(String(format: "   tick split ms: director %.3f  world.step %.3f", tickSplit.0 * 1000 / Double(tickSplit.2), tickSplit.1 * 1000 / Double(tickSplit.2)))
                        tickSplit = (0, 0, 0)
                    }
                    stageAccum = [0, 0, 0, 0]; stageFrames = 0
                }
                if ProcessInfo.processInfo.environment["HEARTHLIGHT_DEBUG"] != nil {
                    for sf in world.surfaceList {
                        let exp = sf.exposed.filter { $0 }.count
                        print("   surface \(sf.key) x \(Int(sf.minX))…\(Int(sf.maxX)) y \(Int(sf.baseY)) vol \(Int(sf.totalVolume)) exposed \(exp)/\(sf.cellCount) hidden \(sf.hidden)")
                    }
                }
                fflush(stdout)
            }
            frameCount = 0; costAccum = 0; statsSince = now
        }
    }

    // MARK: - Actions

    func brushOffSnow() { world.shakeLooseAll() }

    // MARK: - System events

    @objc private func occlusionChanged(_ note: Notification) { updateRunning() }

    private func installSystemObservers() {
        let ws = NSWorkspace.shared.notificationCenter
        let nc = NotificationCenter.default
        let dnc = DistributedNotificationCenter.default()
        func on(_ center: NotificationCenter, _ name: Notification.Name, _ block: @escaping () -> Void) {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { _ in block() }
            observers.append((center, token))
        }
        let suspend = { [weak self] in self?.systemSuspended = true; self?.updateRunning() }
        let resume = { [weak self] in
            guard let self else { return }
            self.systemSuspended = false
            self.lastTick = 0          // restart timing: no catch-up jump after sleep
            self.updateRunning()
        }
        on(ws, NSWorkspace.willSleepNotification, suspend)
        on(ws, NSWorkspace.screensDidSleepNotification, suspend)
        on(ws, NSWorkspace.sessionDidResignActiveNotification, suspend)
        on(ws, NSWorkspace.didWakeNotification, resume)
        on(ws, NSWorkspace.screensDidWakeNotification, resume)
        on(ws, NSWorkspace.sessionDidBecomeActiveNotification, resume)
        on(dnc, Notification.Name("com.apple.screenIsLocked"), suspend)
        on(dnc, Notification.Name("com.apple.screenIsUnlocked"), resume)
        on(dnc, Notification.Name("com.apple.screensaver.didstart"), suspend)
        on(dnc, Notification.Name("com.apple.screensaver.didstop"), resume)
        on(nc, NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.scheduleRebuild() }
        on(ws, NSWorkspace.activeSpaceDidChangeNotification) { [weak self] in self?.lastWindowPoll = 0 }
    }
}
