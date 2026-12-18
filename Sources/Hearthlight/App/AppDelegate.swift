import AppKit
import SwiftUI
import Metal

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let prefs = Preferences.shared
    private var engine: EffectEngine!
    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--audio-selftest") {
            SoundEngine.selfTest().forEach { print($0) }
            exit(0)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--export-atlas"), i + 1 < CommandLine.arguments.count,
           let device = MTLCreateSystemDefaultDevice(), let atlas = SpriteAtlas(device: device) {
            atlas.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]))
            exit(0)
        }
        guard RenderContext.shared != nil else {
            let alert = NSAlert()
            alert.messageText = "Hearthlight can't start"
            alert.informativeText = "This Mac's graphics hardware couldn't be initialised (Metal unavailable)."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        engine = EffectEngine(prefs: prefs)
        setUpMainMenu()
        setUpStatusItem()
        engine.start()
        if CommandLine.arguments.contains("--prefill") { engine.director.prefillOnNextWindows = true }
        if let i = CommandLine.arguments.firstIndex(of: "--demo"), i + 1 < CommandLine.arguments.count {
            Demo.run(CommandLine.arguments[i + 1], director: engine.director, prefs: prefs)
        }
        if let i = CommandLine.arguments.firstIndex(of: "--settings-section"), i + 1 < CommandLine.arguments.count,
           let sec = SettingsSection(rawValue: CommandLine.arguments[i + 1]) {
            SettingsView.initialSection = sec
        }
        if CommandLine.arguments.contains("--open-settings") { openSettings() }
        if CommandLine.arguments.contains("--open-panel") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.togglePopover() }
        }
        // First launch: a menu bar app has no window, so show where it lives once.
        let isDemo = CommandLine.arguments.contains("--demo")
        if !isDemo && !UserDefaults.standard.bool(forKey: "didShowWelcome") {
            UserDefaults.standard.set(true, forKey: "didShowWelcome")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                if !self.popover.isShown { self.togglePopover() }
            }
        }
    }

    /// Quit gently: fade the overlays out instead of letting the snow vanish in one frame.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let engine, !quitting else { return .terminateNow }
        quitting = true
        popover.performClose(nil)
        engine.fadeOutForQuit { NSApp.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
    private var quitting = false

    /// Accessory apps still need a main menu so standard shortcuts work in the Settings window.
    private func setUpMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettingsAction), keyEquivalent: ",").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quit Hearthlight", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.mainMenu = main
    }

    @objc private func openSettingsAction() { openSettings() }

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let img = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Hearthlight")
            img?.isTemplate = true
            button.image = img
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: MenuPanelView(
            prefs: prefs, status: engine.status,
            onBrushOff: { [weak self] in self?.engine.brushOffSnow() },
            actions: MomentActions(
                toggleFreeze: { [weak self] in self?.engine.director.toggleFreeze() },
                isFrozen: { [weak self] in self?.engine.director.isFrozen ?? false },
                sendPlough: { [weak self] in self?.engine.director.sendPlough() },
                ploughBusy: { [weak self] in self?.engine.director.plough.isActive ?? false },
                callSanta: { [weak self] in self?.engine.director.callSanta() },
                santaBusy: { [weak self] in self?.engine.director.santa.flight != nil },
                buildSnowman: { [weak self] in self?.engine.director.buildSnowman() }),
            onOpenSettings: { [weak self] in self?.popover.performClose(nil); self?.openSettings() },
            onQuit: { NSApp.terminate(nil) }))
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        if NSApp.currentEvent?.type == .rightMouseUp {
            // Right click: quick toggle without opening the panel.
            prefs.effectsEnabled.toggle()
            return
        }
        togglePopover()
    }

    private func togglePopover() {
        guard let button = statusItem.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func openSettings() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(prefs: prefs, status: engine.status, engine: engine))
            let w = NSWindow(contentViewController: host)
            w.title = "Hearthlight Settings"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.toolbarStyle = .unified
            w.setContentSize(NSSize(width: 720, height: 520))
            w.isReleasedWhenClosed = false
            w.center()
            w.setFrameAutosaveName("HearthlightSettings")
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }
}
