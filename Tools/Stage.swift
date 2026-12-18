// Capture stage for README screenshots and recordings.
// Covers the main display with a plain evening backdrop and opens one neutral window where the
// `--demo` scripts expect it, so captures show Hearthlight and nothing from the real desktop.
// Usage: swiftc -O Tools/Stage.swift -o build/Stage && build/Stage, then
//        build/Hearthlight.app/Contents/MacOS/Hearthlight --demo <name> --stage   (quit the stage with kill)
import AppKit

final class Backdrop: NSView {
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let b = bounds
        let space = CGColorSpaceCreateDeviceRGB()
        // Evening sky: deep blue overhead, a little dusk warmth near the horizon.
        let sky = CGGradient(colorsSpace: space, colors: [
            CGColor(red: 0.05, green: 0.08, blue: 0.16, alpha: 1),
            CGColor(red: 0.11, green: 0.16, blue: 0.29, alpha: 1),
            CGColor(red: 0.27, green: 0.27, blue: 0.40, alpha: 1),
        ] as CFArray, locations: [0, 0.62, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: b.maxY), end: CGPoint(x: 0, y: 0), options: [])
        // Soft moon glow, upper right.
        let moon = CGPoint(x: b.maxX * 0.82, y: b.maxY * 0.8)
        let glow = CGGradient(colorsSpace: space, colors: [
            CGColor(red: 0.95, green: 0.93, blue: 0.85, alpha: 0.22), CGColor(red: 0.95, green: 0.93, blue: 0.85, alpha: 0),
        ] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: moon, startRadius: 0, endCenter: moon, endRadius: 160, options: [])
        ctx.setFillColor(CGColor(red: 0.96, green: 0.95, blue: 0.88, alpha: 0.9))
        ctx.fillEllipse(in: CGRect(x: moon.x - 26, y: moon.y - 26, width: 52, height: 52))
        // Two layers of distant hills.
        func hills(_ base: CGFloat, _ amp: CGFloat, _ freq: CGFloat, _ phase: CGFloat, _ color: CGColor) {
            let path = CGMutablePath()
            path.move(to: CGPoint(x: 0, y: 0))
            var x: CGFloat = 0
            while x <= b.maxX + 8 {
                let y = base + amp * sin(x / b.maxX * .pi * freq + phase) + amp * 0.35 * sin(x / b.maxX * .pi * freq * 2.7 + phase * 1.9)
                path.addLine(to: CGPoint(x: x, y: y))
                x += 8
            }
            path.addLine(to: CGPoint(x: b.maxX, y: 0))
            path.closeSubpath()
            ctx.addPath(path)
            ctx.setFillColor(color)
            ctx.fillPath()
        }
        hills(b.maxY * 0.30, 34, 2.2, 0.6, CGColor(red: 0.17, green: 0.20, blue: 0.32, alpha: 1))
        hills(b.maxY * 0.20, 26, 3.1, 2.1, CGColor(red: 0.11, green: 0.13, blue: 0.22, alpha: 1))
    }
}

final class NoteView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedRed: 0.98, green: 0.97, blue: 0.94, alpha: 1).setFill()
        bounds.fill()
        let title: [NSAttributedString.Key: Any] = [.font: NSFont(name: "New York", size: 26) ?? NSFont.systemFont(ofSize: 26, weight: .semibold),
                                                    .foregroundColor: NSColor(calibratedWhite: 0.15, alpha: 1)]
        let body: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15),
                                                   .foregroundColor: NSColor(calibratedWhite: 0.32, alpha: 1)]
        ("A quiet winter evening" as NSString).draw(at: NSPoint(x: 40, y: bounds.maxY - 70), withAttributes: title)
        let lines = ["Light the fire", "Put the kettle on", "Build a snowman before the plough comes by", "Leave a window open for Santa"]
        for (i, line) in lines.enumerated() {
            ("◦  " + line as NSString).draw(at: NSPoint(x: 44, y: bounds.maxY - 120 - CGFloat(i) * 30), withAttributes: body)
        }
    }
}

final class Stage: NSObject, NSApplicationDelegate {
    var back: NSWindow!
    var note: NSWindow!

    func applicationDidFinishLaunching(_ n: Notification) {
        guard let screen = NSScreen.screens.first else { return }
        // The backdrop goes native full screen, in a Space of its own: the Dock, the menu bar and
        // every other app's windows are out of the picture. Hearthlight ignores full-screen windows
        // (no top edge to snow on), so the ground and the note window behave as on a bare desktop.
        // Run Hearthlight with "Show over full-screen apps" on (the demos switch it on).
        back = NSWindow(contentRect: screen.frame, styleMask: [.titled, .resizable, .fullSizeContentView],
                        backing: .buffered, defer: false)
        back.titlebarAppearsTransparent = true
        back.titleVisibility = .hidden
        back.contentView = Backdrop()
        back.collectionBehavior = [.fullScreenPrimary]
        // Same frame as Tools/TestWindow, which the --demo scripts are laid out for.
        note = NSWindow(contentRect: NSRect(x: 380, y: 300, width: 700, height: 300),
                        styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        note.title = "Notes"
        note.contentView = NoteView()
        NotificationCenter.default.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: back, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.back.addChildWindow(self.note, ordered: .above)
            self.note.setFrame(self.note.frameRect(forContentRect: NSRect(x: 380, y: 300, width: 700, height: 300)), display: true)
            print("stage ready"); fflush(stdout)
        }
        back.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.back.toggleFullScreen(nil) }
    }
}

let app = NSApplication.shared
let delegate = Stage()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
