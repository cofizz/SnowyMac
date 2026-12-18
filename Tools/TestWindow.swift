// Test harness: opens a real window and moves it through scripted phases so window-snow physics
// can be verified repeatably. Usage: TestWindow <restSeconds>
import AppKit

final class Harness: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var t0 = CACurrentMediaTime()
    var timer: Timer?
    let rest = Double(CommandLine.arguments.dropFirst().first ?? "40") ?? 40
    var origin = NSPoint(x: 380, y: 300)
    var phase = ""

    func applicationDidFinishLaunching(_ n: Notification) {
        window = NSWindow(contentRect: NSRect(x: origin.x, y: origin.y, width: 700, height: 300),
                          styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Hearthlight physics test"
        let label = NSTextField(labelWithString: "Snow physics test window")
        label.font = .systemFont(ofSize: 22, weight: .medium)
        label.frame = NSRect(x: 40, y: 120, width: 600, height: 40)
        window.contentView?.addSubview(label)
        window.backgroundColor = NSColor(calibratedRed: 0.96, green: 0.95, blue: 0.93, alpha: 1)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.step() }
    }

    func say(_ p: String) {
        if p != phase { phase = p; print(String(format: "%.2f %@", CACurrentMediaTime() - t0, p)); fflush(stdout) }
    }

    func step() {
        let t = CACurrentMediaTime() - t0
        var o = origin
        if t < rest { say("rest") }
        else if t < rest + 4 {                     // gentle drift right 160 pt, eased
            say("drift"); let u = (t - rest) / 4; o.x += 160 * (u * u * (3 - 2 * u))
        } else if t < rest + 7 { say("settle"); o.x += 160 }
        else if t < rest + 7.25 {                  // jerk left 260 pt in 0.25 s
            say("jerk"); let u = (t - rest - 7) / 0.25; o.x += 160 - 260 * u * u
        } else if t < rest + 10 { say("after-jerk"); o.x -= 100 }
        else if t < rest + 11.2 {                  // shake ±40 pt at 4 Hz
            say("shake"); o.x += -100 + 40 * sin((t - rest - 10) * 2 * .pi * 4)
        } else if t < rest + 15 { say("after-shake"); o.x -= 100 }
        else { say("close"); window.close(); NSApp.terminate(nil) }
        window.setFrameOrigin(o)
    }
}
let app = NSApplication.shared
let h = Harness()
app.delegate = h
app.setActivationPolicy(.regular)
app.run()
