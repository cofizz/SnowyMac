// Draws the app icon (a snowflake over an ember glow) and writes Resources/AppIcon.icns.
// Usage: swift Tools/MakeIcon.swift   (needs iconutil and sips, both part of macOS)
import AppKit

let size: CGFloat = 1024
let space = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { fatalError() }

// macOS icon grid: 824 pt body centred in 1024, continuous-corner rounded rect.
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Drop shadow under the body.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: CGColor(gray: 0, alpha: 0.35))
ctx.addPath(shape)
ctx.setFillColor(CGColor(red: 0.2, green: 0.1, blue: 0.08, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(shape)
ctx.clip()
// Night above, ember below.
let bg = CGGradient(colorsSpace: space, colors: [
    CGColor(red: 0.10, green: 0.12, blue: 0.24, alpha: 1),
    CGColor(red: 0.30, green: 0.16, blue: 0.20, alpha: 1),
    CGColor(red: 0.86, green: 0.42, blue: 0.18, alpha: 1),
] as CFArray, locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
// Hearth glow rising from the bottom edge.
let glow = CGGradient(colorsSpace: space, colors: [
    CGColor(red: 1.0, green: 0.72, blue: 0.35, alpha: 0.75), CGColor(red: 1.0, green: 0.55, blue: 0.2, alpha: 0),
] as CFArray, locations: [0, 1])!
let gc = CGPoint(x: body.midX, y: body.minY - 40)
ctx.drawRadialGradient(glow, startCenter: gc, startRadius: 0, endCenter: gc, endRadius: 520, options: [])
// Snow drift along the bottom.
let drift = CGMutablePath()
drift.move(to: CGPoint(x: body.minX, y: body.minY))
drift.addLine(to: CGPoint(x: body.minX, y: body.minY + 120))
drift.addCurve(to: CGPoint(x: body.midX + 40, y: body.minY + 150),
               control1: CGPoint(x: body.minX + 200, y: body.minY + 190), control2: CGPoint(x: body.midX - 120, y: body.minY + 110))
drift.addCurve(to: CGPoint(x: body.maxX, y: body.minY + 95),
               control1: CGPoint(x: body.midX + 220, y: body.minY + 190), control2: CGPoint(x: body.maxX - 120, y: body.minY + 120))
drift.addLine(to: CGPoint(x: body.maxX, y: body.minY))
drift.closeSubpath()
ctx.addPath(drift)
ctx.setFillColor(CGColor(red: 0.97, green: 0.96, blue: 1.0, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// Snowflake: six arms with two pairs of branches each.
let c = CGPoint(x: body.midX, y: body.midY + 60)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.setLineCap(.round)
ctx.setShadow(offset: .zero, blur: 30, color: CGColor(red: 0.75, green: 0.85, blue: 1, alpha: 0.8))
for k in 0..<6 {
    let a = CGFloat(k) * .pi / 3 + .pi / 2
    let dir = CGPoint(x: cos(a), y: sin(a))
    func pt(_ r: CGFloat, _ side: CGFloat = 0) -> CGPoint {
        CGPoint(x: c.x + dir.x * r - dir.y * side, y: c.y + dir.y * r + dir.x * side)
    }
    ctx.setLineWidth(34)
    ctx.move(to: pt(30)); ctx.addLine(to: pt(250)); ctx.strokePath()
    ctx.setLineWidth(26)
    for (r, len) in [(120.0, 70.0), (185.0, 52.0)] as [(CGFloat, CGFloat)] {
        for s: CGFloat in [-1, 1] {
            ctx.move(to: pt(r)); ctx.addLine(to: pt(r + len * 0.8, s * len)); ctx.strokePath()
        }
    }
}
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.fillEllipse(in: CGRect(x: c.x - 40, y: c.y - 40, width: 80, height: 80))

guard let image = ctx.makeImage() else { fatalError() }
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Hearthlight.iconset")
try? FileManager.default.removeItem(at: tmp)
try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
let master = tmp.appendingPathComponent("master.png")
let rep = NSBitmapImageRep(cgImage: image)
try rep.representation(using: .png, properties: [:])!.write(to: master)

func run(_ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    try! p.run(); p.waitUntilExit()
}
for s in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = scale == 1 ? "icon_\(s)x\(s).png" : "icon_\(s)x\(s)@2x.png"
        run(["sips", "-z", "\(s * scale)", "\(s * scale)", master.path, "--out", tmp.appendingPathComponent(name).path])
    }
}
run(["sips", "-z", "256", "256", master.path, "--out", root.appendingPathComponent("docs/images/icon.png").path])
try FileManager.default.removeItem(at: master)
run(["iconutil", "-c", "icns", tmp.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path])
print("Wrote Resources/AppIcon.icns and docs/images/icon.png")
