// Posts real system mouse and ⌥ events (needs Accessibility for the process that runs it).
// Usage: RealInput gather x0 y0 x1 y1 seconds   (CG coordinates, top-left origin)
//        RealInput click x y
import CoreGraphics
import Foundation

let a = CommandLine.arguments
let src = CGEventSource(stateID: .hidSystemState)
let start = CGEvent(source: nil)?.location ?? .zero
func move(_ p: CGPoint, flags: CGEventFlags) {
    let e = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)
    e?.flags = flags
    e?.post(tap: .cghidEventTap)
}
func option(_ down: Bool) {
    let e = CGEvent(keyboardEventSource: src, virtualKey: 58, keyDown: down)
    e?.flags = down ? .maskAlternate : []
    e?.post(tap: .cghidEventTap)
}
if a.count >= 7 && a[1] == "gather" {
    let p0 = CGPoint(x: Double(a[2])!, y: Double(a[3])!), p1 = CGPoint(x: Double(a[4])!, y: Double(a[5])!)
    let secs = Double(a[6])!
    move(p0, flags: []); usleep(200_000)
    option(true); usleep(100_000)
    let n = Int(secs * 60)
    for k in 0...n {
        let t = Double(k) / Double(n)
        move(CGPoint(x: p0.x + (p1.x - p0.x) * t, y: p0.y + (p1.y - p0.y) * t), flags: .maskAlternate)
        usleep(16_667)
    }
    // Lift straight up, wait, release.
    for k in 0...30 { move(CGPoint(x: p1.x, y: p1.y - Double(k) * 2.5), flags: .maskAlternate); usleep(16_667) }
    usleep(500_000)
    option(false)
    usleep(1_500_000)
} else if a.count >= 4 && a[1] == "click" {
    let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
    move(p, flags: []); usleep(150_000)
    CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(60_000)
    CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(800_000)
}
move(start, flags: [])   // put the cursor back
