import CoreGraphics
import Foundation

// Original vector artwork, drawn with Core Graphics at launch. All coordinates are points,
// y up, origin at the sprite's bottom-left. Parts that need colour variants (gift boxes, bulbs)
// are drawn in neutral tones and tinted at render time.

enum Sprite: String, CaseIterable {
    case pixel
    case hat, scarfWrap, scarfTail, twig, carrot, coal
    case ploughBody, ploughBlade, wheel
    case hearthBack, hearthFront
    case sleigh, santaArm, reindeer, reindeerLeg
    case presentBox, presentRibbon, presentLid
    case bulb, bulbCap

    /// Size in points.
    var size: CGSize {
        switch self {
        case .pixel: CGSize(width: 2, height: 2)
        case .hat: CGSize(width: 28, height: 24)
        case .scarfWrap: CGSize(width: 32, height: 10)
        case .scarfTail: CGSize(width: 9, height: 22)
        case .twig: CGSize(width: 30, height: 14)
        case .carrot: CGSize(width: 14, height: 6)
        case .coal: CGSize(width: 6, height: 6)
        case .ploughBody: CGSize(width: 84, height: 60)
        case .ploughBlade: CGSize(width: 22, height: 28)
        case .wheel: CGSize(width: 19, height: 19)
        case .hearthBack, .hearthFront: CGSize(width: 132, height: 118)
        case .sleigh: CGSize(width: 78, height: 50)
        case .santaArm: CGSize(width: 16, height: 7)
        case .reindeer: CGSize(width: 50, height: 38)
        case .reindeerLeg: CGSize(width: 5, height: 15)
        case .presentBox: CGSize(width: 16, height: 14)
        case .presentRibbon: CGSize(width: 18, height: 21)
        case .presentLid: CGSize(width: 18, height: 6)
        case .bulb: CGSize(width: 7, height: 11)
        case .bulbCap: CGSize(width: 6, height: 5)
        }
    }
}

// MARK: - Drawing helpers

private func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

private struct Pen {
    let c: CGContext
    let space = CGColorSpace(name: CGColorSpace.sRGB)!

    func fill(_ p: CGPath, _ color: CGColor) {
        c.addPath(p); c.setFillColor(color); c.fillPath()
    }
    func stroke(_ p: CGPath, _ color: CGColor, _ w: CGFloat, cap: CGLineCap = .round) {
        c.addPath(p); c.setStrokeColor(color); c.setLineWidth(w); c.setLineCap(cap); c.setLineJoin(.round); c.strokePath()
    }
    func linear(_ p: CGPath, _ colors: [CGColor], _ from: CGPoint, _ to: CGPoint, _ locs: [CGFloat]? = nil) {
        c.saveGState(); c.addPath(p); c.clip()
        let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locs)!
        c.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        c.restoreGState()
    }
    func radial(_ p: CGPath, _ colors: [CGColor], _ center: CGPoint, _ radius: CGFloat, _ locs: [CGFloat]? = nil) {
        c.saveGState(); c.addPath(p); c.clip()
        let g = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: locs)!
        c.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius,
                             options: [.drawsAfterEndLocation])
        c.restoreGState()
    }
    func clipped(_ p: CGPath, _ body: () -> Void) {
        c.saveGState(); c.addPath(p); c.clip(); body(); c.restoreGState()
    }
}

private func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
    CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(r, w / 2), cornerHeight: min(r, h / 2), transform: nil)
}
private func ellipse(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGPath {
    CGPath(ellipseIn: CGRect(x: x, y: y, width: w, height: h), transform: nil)
}
private func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> CGPath { ellipse(cx - r, cy - r, 2 * r, 2 * r) }
private func poly(_ pts: [CGPoint], closed: Bool = true) -> CGPath {
    let p = CGMutablePath(); p.addLines(between: pts); if closed { p.closeSubpath() }; return p
}
private func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

/// Deterministic pseudo-random for stone layouts etc.
private struct Dice { var s: UInt64; mutating func next() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat(s >> 40) / CGFloat(1 << 24) } }

// MARK: - Artwork

enum Artwork {
    static func draw(_ sprite: Sprite, in c: CGContext) {
        let pen = Pen(c: c)
        switch sprite {
        case .pixel:
            pen.fill(CGPath(rect: CGRect(x: 0, y: 0, width: 2, height: 2), transform: nil), rgb(0xFFFFFF))
        case .hat: hat(pen)
        case .scarfWrap: scarfWrap(pen)
        case .scarfTail: scarfTail(pen)
        case .twig: twig(pen)
        case .carrot: carrot(pen)
        case .coal: coal(pen)
        case .ploughBody: ploughBody(pen)
        case .ploughBlade: ploughBlade(pen)
        case .wheel: wheel(pen)
        case .hearthBack: hearthBack(pen)
        case .hearthFront: hearthFront(pen)
        case .sleigh: sleigh(pen)
        case .santaArm: santaArm(pen)
        case .reindeer: reindeer(pen)
        case .reindeerLeg: reindeerLeg(pen)
        case .presentBox: presentBox(pen)
        case .presentRibbon: presentRibbon(pen)
        case .presentLid: presentLid(pen)
        case .bulb: bulb(pen)
        case .bulbCap: bulbCap(pen)
        }
    }

    // MARK: Snowman accessories

    private static func hat(_ p: Pen) {
        // Brim
        let brim = ellipse(1, 1, 26, 6.5)
        p.linear(brim, [rgb(0x2B2B33), rgb(0x121216)], P(0, 7), P(0, 1))
        // Crown, slightly tapered with a soft top
        let crown = CGMutablePath()
        crown.move(to: P(6, 4)); crown.addLine(to: P(5.2, 20))
        crown.addQuadCurve(to: P(14, 23.4), control: P(5.6, 23.4))
        crown.addQuadCurve(to: P(22.8, 20), control: P(22.4, 23.4))
        crown.addLine(to: P(22, 4)); crown.closeSubpath()
        p.linear(crown, [rgb(0x18181D), rgb(0x34343E), rgb(0x1B1B21)], P(5, 0), P(23, 0), [0, 0.38, 1])
        // Felt sheen
        p.stroke(poly([P(9.5, 7), P(9, 20)], closed: false), rgb(0xFFFFFF, 0.08), 1.6)
        // Band
        let band = poly([P(5.8, 4.8), P(22.2, 4.8), P(22.05, 8.6), P(5.6, 8.6)])
        p.linear(band, [rgb(0xA32E2E), rgb(0x6E1D1F)], P(0, 8.6), P(0, 4.8))
        // Holly: two leaves + three berries
        let leaf1 = CGMutablePath()
        leaf1.move(to: P(17.5, 7)); leaf1.addQuadCurve(to: P(23.5, 9.5), control: P(20, 10.5)); leaf1.addQuadCurve(to: P(17.5, 7), control: P(21.5, 6.2))
        let leaf2 = CGMutablePath()
        leaf2.move(to: P(17.5, 7)); leaf2.addQuadCurve(to: P(20.5, 12.5), control: P(17, 11)); leaf2.addQuadCurve(to: P(17.5, 7), control: P(20.8, 9))
        p.linear(leaf1, [rgb(0x3E7D49), rgb(0x1F4D2B)], P(18, 9), P(23, 7))
        p.linear(leaf2, [rgb(0x4A8C55), rgb(0x24532F)], P(18, 12), P(19, 7))
        for (x, y) in [(16.6, 7.6), (18.1, 6.4), (16.2, 5.9)] as [(CGFloat, CGFloat)] {
            p.radial(circle(x, y, 1.15), [rgb(0xF0605A), rgb(0xB0181E)], P(x - 0.4, y + 0.4), 1.3)
        }
    }

    private static func knit(_ p: Pen, rect: CGRect, stripes: Int, vertical: Bool) {
        let red = rgb(0xB8322E), cream = rgb(0xF2E6D0)
        for i in 0..<stripes {
            let r: CGRect
            if vertical {
                let h = rect.height / CGFloat(stripes)
                r = CGRect(x: rect.minX, y: rect.minY + CGFloat(i) * h, width: rect.width, height: h + 0.05)
            } else {
                let w = rect.width / CGFloat(stripes)
                r = CGRect(x: rect.minX + CGFloat(i) * w, y: rect.minY, width: w + 0.05, height: rect.height)
            }
            p.fill(CGPath(rect: r, transform: nil), i % 2 == 0 ? red : cream)
        }
        // Knit ridges: small V stitches
        var y = rect.minY + 0.8
        while y < rect.maxY {
            var x = rect.minX + 0.6
            while x < rect.maxX {
                p.stroke(poly([P(x, y + 1.1), P(x + 0.6, y), P(x + 1.2, y + 1.1)], closed: false), rgb(0x000000, 0.13), 0.35)
                x += 1.5
            }
            y += 1.6
        }
    }

    private static func scarfWrap(_ p: Pen) {
        let shape = CGMutablePath()
        shape.move(to: P(1, 3)); shape.addQuadCurve(to: P(31, 3), control: P(16, -1.5))
        shape.addLine(to: P(31, 7.5)); shape.addQuadCurve(to: P(1, 7.5), control: P(16, 3.2)); shape.closeSubpath()
        p.clipped(shape) {
            knit(p, rect: CGRect(x: 0, y: 0, width: 32, height: 10), stripes: 8, vertical: false)
            p.linear(CGPath(rect: CGRect(x: 0, y: 0, width: 32, height: 10), transform: nil),
                     [rgb(0x000000, 0.0), rgb(0x000000, 0.25)], P(16, 8), P(16, 1))
        }
    }

    private static func scarfTail(_ p: Pen) {
        let body = CGMutablePath()
        body.move(to: P(1.2, 22)); body.addLine(to: P(7.8, 22)); body.addLine(to: P(8.3, 4.5)); body.addLine(to: P(0.8, 4.5)); body.closeSubpath()
        p.clipped(body) {
            knit(p, rect: CGRect(x: 0, y: 4, width: 9, height: 18), stripes: 6, vertical: true)
            p.linear(CGPath(rect: CGRect(x: 0, y: 0, width: 9, height: 22), transform: nil),
                     [rgb(0x000000, 0.22), rgb(0x000000, 0), rgb(0x000000, 0.12)], P(0, 0), P(9, 0))
        }
        // Fringe
        for i in 0..<6 {
            let x = 1.3 + CGFloat(i) * 1.3
            p.stroke(poly([P(x, 4.8), P(x + 0.15 * CGFloat(i % 2 == 0 ? 1 : -1), 0.8)], closed: false), rgb(0xE9DCC3), 0.7)
        }
    }

    private static func twig(_ p: Pen) {
        let bark = rgb(0x5B3A24), dark = rgb(0x3D2615)
        // Main branch with a gentle bend
        let main = CGMutablePath()
        main.move(to: P(1, 6)); main.addCurve(to: P(28, 9), control1: P(9, 7.5), control2: P(19, 6))
        p.stroke(main, dark, 2.2)
        p.stroke(main, bark, 1.5)
        // Side twigs
        p.stroke(poly([P(13, 6.8), P(17, 11.5)], closed: false), bark, 1.0)
        p.stroke(poly([P(20, 7.0), P(23, 2.5)], closed: false), bark, 0.9)
        // Fingers
        p.stroke(poly([P(27, 8.8), P(29.5, 12.5)], closed: false), bark, 0.8)
        p.stroke(poly([P(27, 8.8), P(29.6, 7.0)], closed: false), bark, 0.8)
        p.stroke(poly([P(4, 6.4), P(6, 7.1)], closed: false), rgb(0x8A6446, 0.6), 0.5)
    }

    private static func carrot(_ p: Pen) {
        let body = CGMutablePath()
        body.move(to: P(0.5, 0.8)); body.addQuadCurve(to: P(13.5, 3.1), control: P(7, 1.4))
        body.addQuadCurve(to: P(0.5, 5.2), control: P(7, 4.6)); body.closeSubpath()
        p.linear(body, [rgb(0xF59A3C), rgb(0xD9631B)], P(0, 5), P(0, 0.8))
        for x in [3.0, 6.0, 9.0] as [CGFloat] {
            p.stroke(poly([P(x, 1.4 + x * 0.06), P(x + 0.5, 4.5 - x * 0.08)], closed: false), rgb(0xA8480F, 0.55), 0.35)
        }
        p.stroke(poly([P(1, 4.2), P(8, 3.6)], closed: false), rgb(0xFFFFFF, 0.25), 0.5)
    }

    private static func coal(_ p: Pen) {
        let lump = poly([P(1, 2), P(2.2, 0.7), P(4.3, 0.8), P(5.4, 2.4), P(5, 4.6), P(3, 5.4), P(1.1, 4.4)])
        p.radial(lump, [rgb(0x45454C), rgb(0x131316)], P(2.4, 3.9), 3.6)
        p.fill(circle(2.3, 3.9, 0.55), rgb(0xFFFFFF, 0.35))
    }

    // MARK: Plough (faces right; ground at y = 0 in the body's local frame is y = 2 here)

    private static func ploughBody(_ p: Pen) {
        let ember = rgb(0xD9612E), emberDark = rgb(0xA8431D), emberLight = rgb(0xEF8350)
        let charcoal = rgb(0x2B2E33), steel = rgb(0x5D646C)
        // Hydraulic arms to the blade (drawn first, sit behind the hood)
        p.stroke(poly([P(66, 16), P(82, 14)], closed: false), steel, 2.6)
        p.stroke(poly([P(66, 16), P(82, 14)], closed: false), rgb(0xA9B0B8), 0.8)
        p.stroke(poly([P(62, 26), P(81, 20)], closed: false), charcoal, 2.0)
        // Exhaust stack
        p.linear(rr(6, 30, 3.6, 26, 1.2), [rgb(0x3A3F45), rgb(0x8C939B), rgb(0x3A3F45)], P(6, 0), P(9.6, 0))
        p.fill(rr(5.2, 54.5, 5.2, 2.2, 0.8), charcoal)
        // Chassis
        p.linear(rr(4, 8, 70, 13, 4), [rgb(0x3A3E44), charcoal], P(0, 21), P(0, 8))
        // Wheel arches
        p.fill(ellipse(9, 7, 28, 18), rgb(0x1C1E22))
        p.fill(ellipse(53, 7, 28, 18), rgb(0x1C1E22))
        // Hood / engine
        let hood = CGMutablePath()
        hood.move(to: P(44, 18)); hood.addLine(to: P(44, 36)); hood.addLine(to: P(66, 36))
        hood.addQuadCurve(to: P(73, 29), control: P(73, 36)); hood.addLine(to: P(73, 18)); hood.closeSubpath()
        p.linear(hood, [emberLight, ember, emberDark], P(0, 36), P(0, 18), [0, 0.35, 1])
        // Grille
        p.fill(rr(69.5, 19.5, 3, 11, 1), rgb(0x23262A))
        for y in stride(from: 21.0, to: 30, by: 2.2) { p.stroke(poly([P(69.8, y), P(72.2, y)], closed: false), rgb(0x6A7076), 0.6) }
        // Headlight
        p.radial(circle(67.5, 32, 2.6), [rgb(0xFFF6DA), rgb(0xF2C46C), rgb(0x9A6E2A)], P(67, 32.6), 2.8, [0, 0.6, 1])
        // Cab
        let cab = rr(12, 18, 34, 38, 8)
        p.linear(cab, [emberLight, ember, emberDark], P(0, 56), P(0, 18), [0, 0.3, 1])
        p.stroke(cab, rgb(0x000000, 0.18), 0.6)
        // Window with a tiny driver
        let glass = rr(18, 33, 24, 17, 4.5)
        p.linear(glass, [rgb(0xCFE3EE), rgb(0x8DB0C4), rgb(0x5E7F93)], P(0, 50), P(0, 33))
        p.clipped(glass) {
            // Driver: shoulders, head, knitted beanie with pompom
            p.fill(ellipse(22, 27, 16, 12), rgb(0x2F5560))
            p.fill(circle(30, 41.5, 3.6), rgb(0xF0C7A0))
            let beanie = CGMutablePath()
            beanie.move(to: P(26.2, 42.6)); beanie.addQuadCurve(to: P(33.8, 42.6), control: P(30, 49.5)); beanie.closeSubpath()
            p.fill(beanie, rgb(0x2E7D76))
            p.fill(rr(26, 42, 8, 1.8, 0.8), rgb(0xF2E6D0))
            p.fill(circle(30, 47.2, 1.4), rgb(0xF2E6D0))
            p.fill(circle(31.6, 41.3, 0.45), rgb(0x2A1C14))
            // Reflection streak
            p.stroke(poly([P(20, 36), P(28, 49)], closed: false), rgb(0xFFFFFF, 0.35), 2.2)
            p.stroke(poly([P(24, 35), P(30, 44)], closed: false), rgb(0xFFFFFF, 0.18), 1.0)
        }
        p.stroke(glass, rgb(0x5E2A14, 0.7), 0.8)
        // Door line, handle, snowflake decal
        p.stroke(poly([P(15, 20), P(15, 31)], closed: false), rgb(0x000000, 0.2), 0.5)
        p.fill(rr(36, 28, 5, 1.4, 0.7), rgb(0x2B2E33, 0.8))
        let cx: CGFloat = 25, cy: CGFloat = 25
        for k in 0..<3 {
            let a = CGFloat(k) * .pi / 3
            p.stroke(poly([P(cx - 2.6 * cos(a), cy - 2.6 * sin(a)), P(cx + 2.6 * cos(a), cy + 2.6 * sin(a))], closed: false), rgb(0xFFFFFF, 0.85), 0.6)
        }
        // Roof beacon base
        p.fill(rr(24, 55.5, 10, 2.4, 1), charcoal)
        let dome = CGMutablePath()
        dome.move(to: P(25.5, 57.6)); dome.addQuadCurve(to: P(32.5, 57.6), control: P(29, 63)); dome.closeSubpath()
        p.linear(dome, [rgb(0xFFD38A), rgb(0xE08A1E)], P(0, 60), P(0, 57.6))
    }

    private static func ploughBlade(_ p: Pen) {
        // Curved moldboard: concave face toward the right
        let face = CGMutablePath()
        face.move(to: P(4, 2)); face.addLine(to: P(16, 2))
        face.addQuadCurve(to: P(19, 26), control: P(11, 12))
        face.addLine(to: P(14, 26)); face.addQuadCurve(to: P(4, 2), control: P(5, 12)); face.closeSubpath()
        p.linear(face, [rgb(0xF2C14E), rgb(0xD9A12E), rgb(0x9C6D17)], P(4, 0), P(19, 0), [0, 0.55, 1])
        // Hazard stripes along the top
        p.clipped(face) {
            for i in 0..<5 {
                let y = CGFloat(18 + i * 3)
                p.fill(poly([P(0, y), P(22, y + 3), P(22, y + 4.5), P(0, y + 1.5)]), rgb(0x23262A, 0.85))
            }
        }
        // Cutting edge
        p.linear(rr(3, 0.5, 14, 2.6, 1), [rgb(0xB8BEC5), rgb(0x60666D)], P(0, 3), P(0, 0.5))
        p.stroke(face, rgb(0x5A3D0C, 0.6), 0.6)
    }

    private static func wheel(_ p: Pen) {
        let c = P(9.5, 9.5)
        p.radial(circle(9.5, 9.5, 9.2), [rgb(0x3B3E43), rgb(0x1A1B1E)], P(8.5, 10.5), 9.2)
        // Tread blocks
        for k in 0..<14 {
            let a = CGFloat(k) / 14 * 2 * .pi
            let r1: CGFloat = 7.6, r2: CGFloat = 9.2
            p.stroke(poly([P(c.x + r1 * cos(a), c.y + r1 * sin(a)), P(c.x + r2 * cos(a), c.y + r2 * sin(a))], closed: false), rgb(0x0E0F11), 1.4, cap: .butt)
        }
        // Rim and hub
        p.radial(circle(9.5, 9.5, 5.2), [rgb(0xE3E6EA), rgb(0x9AA1A8)], P(8.5, 10.5), 5.4)
        for k in 0..<5 {
            let a = CGFloat(k) / 5 * 2 * .pi
            p.fill(circle(c.x + 3.3 * cos(a), c.y + 3.3 * sin(a), 0.7), rgb(0x5D646C))
        }
        p.fill(circle(9.5, 9.5, 1.6), rgb(0xD9612E))
    }

    // MARK: Hearth

    private static func hearthBack(_ p: Pen) {
        var dice = Dice(s: 42)
        // Hearth slab
        p.linear(rr(2, 0, 128, 9, 2.5), [rgb(0x8C8580), rgb(0x5F5955)], P(0, 9), P(0, 0))
        p.stroke(poly([P(4, 8.2), P(128, 8.2)], closed: false), rgb(0xFFFFFF, 0.12), 0.6)
        // Stone surround
        let surround = rr(10, 8, 112, 92, 6)
        p.fill(surround, rgb(0x4A4440))
        p.clipped(surround) {
            var y: CGFloat = 8
            var row = 0
            while y < 100 {
                let h = 9 + dice.next() * 5
                var x: CGFloat = 10 - (row % 2 == 0 ? 0 : 8)
                while x < 122 {
                    let w = 13 + dice.next() * 12
                    let tone = 0.55 + dice.next() * 0.25
                    let warm = dice.next() * 0.08
                    let base = CGColor(red: tone + warm, green: tone - 0.02, blue: tone - 0.05 - warm, alpha: 1)
                    let dark = CGColor(red: (tone + warm) * 0.72, green: (tone - 0.02) * 0.72, blue: (tone - 0.05 - warm) * 0.72, alpha: 1)
                    let stone = rr(x + 0.8, y + 0.8, w - 1.6, h - 1.6, 3)
                    p.linear(stone, [base, dark], P(0, y + h), P(0, y))
                    p.stroke(poly([P(x + 2, y + h - 1.6), P(x + w - 3, y + h - 1.6)], closed: false), rgb(0xFFFFFF, 0.13), 0.6)
                    x += w
                }
                y += h
                row += 1
            }
        }
        // Firebox opening: rectangle with an elliptical arch
        let box = firebox()
        p.linear(box, [rgb(0x2A1A14), rgb(0x120B09)], P(0, 78), P(0, 10))
        // Soot and back-wall bricks
        p.clipped(box) {
            for r in 0..<7 {
                let yy = 12 + CGFloat(r) * 9
                p.stroke(poly([P(30, yy), P(102, yy)], closed: false), rgb(0x000000, 0.35), 0.7)
                var xx: CGFloat = 30 + (r % 2 == 0 ? 0 : 9)
                while xx < 102 { p.stroke(poly([P(xx, yy), P(xx, yy + 9)], closed: false), rgb(0x000000, 0.3), 0.6); xx += 18 }
            }
            p.radial(rr(20, 8, 92, 72, 0), [rgb(0xFF8A3A, 0.22), rgb(0xFF8A3A, 0)], P(66, 16), 50)
        }
        // Arch keystone trim
        p.stroke(box, rgb(0x2A2421), 2.2)
        // Mantel beam
        let mantel = rr(4, 98, 124, 10, 2.5)
        p.linear(mantel, [rgb(0x7A4E31), rgb(0x5A3620), rgb(0x3E2414)], P(0, 108), P(0, 98))
        p.stroke(poly([P(6, 106.5), P(126, 106.5)], closed: false), rgb(0xFFFFFF, 0.14), 0.7)
        for x in stride(from: 14.0, to: 122, by: 17) {
            p.stroke(poly([P(x, 100), P(x + 6, 104)], closed: false), rgb(0x2A160A, 0.35), 0.5)
        }
        // Garland of pine with berries along the mantel
        var gx: CGFloat = 8
        while gx < 124 {
            let gy = 108 + sin(gx * 0.18) * 1.2
            for k in 0..<5 {
                let a = CGFloat(k) / 5 * .pi + 0.3
                let needle = poly([P(gx, gy), P(gx + 5 * cos(a), gy + 4.2 * sin(a))], closed: false)
                p.stroke(needle, k % 2 == 0 ? rgb(0x2F6B3E) : rgb(0x3E8550), 1.4)
            }
            if Int(gx) % 3 == 0 { p.fill(circle(gx + 1, gy + 1.5, 1.1), rgb(0xC9282E)) }
            gx += 3.2
        }
        // Two little stockings
        stocking(p, x: 34, red: true)
        stocking(p, x: 88, red: false)
    }

    private static func stocking(_ p: Pen, x: CGFloat, red: Bool) {
        let s = CGMutablePath()
        s.move(to: P(x, 98)); s.addLine(to: P(x, 86)); s.addQuadCurve(to: P(x + 9, 82), control: P(x, 81))
        s.addQuadCurve(to: P(x + 9, 87), control: P(x + 12, 84.5)); s.addLine(to: P(x + 6, 87.5)); s.addLine(to: P(x + 6, 98)); s.closeSubpath()
        p.linear(s, red ? [rgb(0xC0393A), rgb(0x8C2224)] : [rgb(0x3E7D58), rgb(0x245A3B)], P(x, 0), P(x + 9, 0))
        p.fill(rr(x - 0.6, 93.5, 7.2, 4.5, 1.8), rgb(0xF4EEE4))
        p.fill(circle(x + 3, 99, 0.9), rgb(0xC9A14A))
    }

    static func firebox() -> CGPath {
        let b = CGMutablePath()
        b.move(to: P(28, 9)); b.addLine(to: P(28, 58))
        b.addQuadCurve(to: P(66, 80), control: P(28, 80))
        b.addQuadCurve(to: P(104, 58), control: P(104, 80))
        b.addLine(to: P(104, 9)); b.closeSubpath()
        return b
    }

    private static func hearthFront(_ p: Pen) {
        // Andirons and grate
        let iron = rgb(0x1E1C1B), ironHi = rgb(0x4A4542)
        p.fill(rr(36, 9, 60, 3, 1.2), iron)
        for x in [40.0, 90.0] as [CGFloat] {
            p.fill(rr(x - 1.6, 9, 3.2, 14, 1), iron)
            p.fill(circle(x, 24, 2.6), iron)
            p.fill(circle(x - 0.6, 24.8, 0.9), ironHi)
        }
        // Logs
        func log(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ angle: CGFloat) {
            p.c.saveGState()
            p.c.translateBy(x: x, y: y); p.c.rotate(by: angle)
            let body = rr(-w / 2, -4.6, w, 9.2, 4.6)
            p.linear(body, [rgb(0x6B4128), rgb(0x4A2B19), rgb(0x2B170C)], P(0, 4.6), P(0, -4.6))
            for i in 0..<5 {
                let xx = -w / 2 + 5 + CGFloat(i) * (w - 10) / 4
                p.stroke(poly([P(xx, -3.6), P(xx + 4, 3.4)], closed: false), rgb(0x1E0F07, 0.5), 0.5)
            }
            // Glowing underside
            p.stroke(poly([P(-w / 2 + 4, -4.2), P(w / 2 - 4, -4.2)], closed: false), rgb(0xFF7A2A, 0.75), 1.1)
            // End grain
            p.radial(ellipse(w / 2 - 3.2, -4.6, 6.4, 9.2), [rgb(0xC9935F), rgb(0x8A5A34), rgb(0x5A3620)], P(w / 2, 0), 4.6)
            p.stroke(ellipse(w / 2 - 1.8, -2.6, 3.6, 5.2), rgb(0x5A3620, 0.7), 0.4)
            p.c.restoreGState()
        }
        log(60, 15, 44, 0.12)
        log(74, 17, 40, -0.16)
        log(66, 24, 34, 0.04)
        // Embers bed
        for (i, x) in stride(from: 44.0, to: 92, by: 3.1).enumerated() {
            p.fill(circle(x, 11.5 + CGFloat(i % 3) * 0.6, 1.3), i % 2 == 0 ? rgb(0xFF8A35, 0.9) : rgb(0xC9421A, 0.9))
        }
    }

    // MARK: Sleigh & reindeer (face right)

    private static func sleigh(_ p: Pen) {
        let red = rgb(0xA8232B), redDark = rgb(0x6E1419), gold = rgb(0xE2B04A), goldDark = rgb(0xA97B23)
        // Sack behind Santa with gifts poking out
        p.fill(rr(4, 22, 18, 9, 2), rgb(0x2F6B45))
        p.fill(rr(9, 25, 10, 10, 1.5), rgb(0x2B3F73))
        p.fill(rr(13.5, 25, 1.4, 10, 0), rgb(0xE8C468))
        let sack = CGMutablePath()
        sack.move(to: P(2, 16)); sack.addQuadCurve(to: P(6, 33), control: P(-1, 28))
        sack.addQuadCurve(to: P(24, 31), control: P(14, 38)); sack.addQuadCurve(to: P(26, 16), control: P(28, 24)); sack.closeSubpath()
        p.linear(sack, [rgb(0xA98258), rgb(0x6F4F30)], P(0, 34), P(0, 16))
        p.stroke(poly([P(7, 29), P(22, 28)], closed: false), rgb(0x4A3420, 0.6), 0.8)
        // Santa: body, belt, fur trim
        let coat = rr(24, 17, 22, 20, 8)
        p.linear(coat, [rgb(0xD23A3A), rgb(0x9C1E24)], P(0, 37), P(0, 17))
        p.fill(rr(24, 22, 22, 3.2, 1), rgb(0x1E1A18))
        p.fill(rr(33, 21.6, 4.2, 4, 0.8), gold)
        p.fill(rr(33.9, 22.5, 2.4, 2.2, 0.4), rgb(0x1E1A18))
        // Head: face, beard, hat
        p.fill(circle(38, 40.5, 5.6), rgb(0xF2C9A4))
        p.fill(circle(40.6, 39.3, 1.6), rgb(0xE88F86, 0.75))       // rosy cheek
        p.fill(circle(39.8, 41.8, 0.6), rgb(0x2A1C14))             // eye
        let beard = CGMutablePath()
        beard.move(to: P(32.5, 40)); beard.addQuadCurve(to: P(36, 29), control: P(31, 32))
        beard.addQuadCurve(to: P(43.8, 36.5), control: P(43, 29.5)); beard.addQuadCurve(to: P(43.2, 39.5), control: P(44.6, 38)); beard.closeSubpath()
        p.linear(beard, [rgb(0xFFFFFF), rgb(0xD9DEE6)], P(0, 40), P(0, 29))
        p.fill(ellipse(38.5, 37.2, 5.4, 2.4), rgb(0xFFFFFF))        // moustache
        let hatShape = CGMutablePath()
        hatShape.move(to: P(32, 43.5)); hatShape.addQuadCurve(to: P(28, 48), control: P(34, 50))
        hatShape.addQuadCurve(to: P(44, 44.5), control: P(40, 52)); hatShape.closeSubpath()
        p.linear(hatShape, [rgb(0xD23A3A), rgb(0x9C1E24)], P(0, 50), P(0, 43))
        p.fill(rr(31.4, 42.3, 13.4, 3.2, 1.6), rgb(0xF4EEE4))
        p.fill(circle(27.6, 47.4, 2.1), rgb(0xF4EEE4))
        // Sleigh body: curved tub with gold scrollwork
        let tub = CGMutablePath()
        tub.move(to: P(4, 10)); tub.addLine(to: P(56, 10))
        tub.addQuadCurve(to: P(70, 30), control: P(70, 12))
        tub.addQuadCurve(to: P(62, 27), control: P(65, 33))
        tub.addQuadCurve(to: P(50, 24), control: P(58, 22))
        tub.addLine(to: P(8, 26)); tub.addQuadCurve(to: P(4, 10), control: P(2, 20)); tub.closeSubpath()
        p.linear(tub, [rgb(0xC5303A), red, redDark], P(0, 30), P(0, 10), [0, 0.45, 1])
        p.stroke(tub, goldDark, 0.9)
        let scroll = CGMutablePath()
        scroll.move(to: P(10, 15)); scroll.addCurve(to: P(48, 16), control1: P(22, 22), control2: P(34, 10))
        scroll.addQuadCurve(to: P(60, 22), control: P(56, 15))
        p.stroke(scroll, gold, 0.9)
        p.stroke(poly([P(8, 24.6), P(50, 22.8)], closed: false), gold, 1.2)
        // Runners with front curl
        let runner = CGMutablePath()
        runner.move(to: P(0, 4)); runner.addLine(to: P(62, 4))
        runner.addCurve(to: P(76, 14), control1: P(72, 4), control2: P(78, 8))
        runner.addCurve(to: P(70, 15), control1: P(75, 18), control2: P(70, 18))
        p.stroke(runner, goldDark, 2.2)
        p.stroke(runner, gold, 1.2)
        for x in [12.0, 30.0, 48.0] as [CGFloat] {
            p.stroke(poly([P(x, 4), P(x + 2, 10)], closed: false), goldDark, 1.4)
        }
    }

    private static func santaArm(_ p: Pen) {
        p.linear(rr(0, 1, 12, 5, 2.5), [rgb(0xD23A3A), rgb(0x9C1E24)], P(0, 6), P(0, 1))
        p.fill(rr(9.5, 0.6, 2.8, 5.8, 1.2), rgb(0xF4EEE4))
        p.fill(ellipse(11.6, 0.8, 4.4, 5.4), rgb(0x2F6B45))
    }

    private static func reindeer(_ p: Pen) {
        let coat = rgb(0x8A5A3B), coatDark = rgb(0x5E3B25), belly = rgb(0xCDA883), antler = rgb(0xC8A77A)
        // Body
        let body = CGMutablePath()
        body.move(to: P(6, 16)); body.addQuadCurve(to: P(10, 26), control: P(4, 24))
        body.addQuadCurve(to: P(34, 27), control: P(22, 30))
        body.addQuadCurve(to: P(38, 15), control: P(40, 20))
        body.addQuadCurve(to: P(6, 16), control: P(22, 10)); body.closeSubpath()
        p.linear(body, [coat, coatDark], P(0, 29), P(0, 12))
        // Belly highlight
        p.clipped(body) { p.fill(ellipse(10, 9, 26, 9), belly) }
        // Tail tuft
        p.fill(ellipse(3, 22, 5, 4), rgb(0xF4EEE4))
        // Neck and head
        let neck = CGMutablePath()
        neck.move(to: P(31, 26)); neck.addQuadCurve(to: P(40, 34), control: P(33, 33))
        neck.addLine(to: P(44, 31)); neck.addQuadCurve(to: P(37, 20), control: P(40, 24)); neck.closeSubpath()
        p.linear(neck, [coat, coatDark], P(0, 34), P(0, 20))
        let head = CGMutablePath()
        head.move(to: P(38, 31)); head.addQuadCurve(to: P(49, 29.5), control: P(45, 36))
        head.addQuadCurve(to: P(47.5, 26.5), control: P(50.5, 27)); head.addQuadCurve(to: P(38, 31), control: P(41, 26)); head.closeSubpath()
        p.linear(head, [coat, coatDark], P(0, 34), P(0, 26))
        p.fill(circle(48.4, 28.4, 1.1), rgb(0x2A1C14))             // nose
        p.fill(circle(43.6, 31.6, 0.7), rgb(0x1A120C))             // eye
        p.fill(ellipse(38.2, 32.2, 3.6, 2), coatDark)               // ear
        // Antlers
        let a = CGMutablePath()
        a.move(to: P(41, 33.5)); a.addQuadCurve(to: P(38, 37.5), control: P(41, 36.5))
        a.move(to: P(39.6, 35.8)); a.addLine(to: P(36, 37.2))
        a.move(to: P(42.6, 33.4)); a.addQuadCurve(to: P(44, 37.6), control: P(42, 36.6))
        a.move(to: P(43.2, 35.6)); a.addLine(to: P(46.2, 36.6))
        p.stroke(a, antler, 1.0)
        // Harness with a bell
        p.stroke(poly([P(30, 25), P(35, 15)], closed: false), rgb(0xB0262C), 1.6)
        p.stroke(poly([P(10, 24.5), P(31, 24.5)], closed: false), rgb(0xB0262C), 1.2)
        p.radial(circle(34, 16.5, 1.4), [rgb(0xFFE6A0), rgb(0xC99A2E)], P(33.6, 17), 1.6)
    }

    private static func reindeerLeg(_ p: Pen) {
        let leg = CGMutablePath()
        leg.move(to: P(0.4, 15)); leg.addLine(to: P(4.6, 15)); leg.addLine(to: P(3.6, 3)); leg.addLine(to: P(1.4, 3)); leg.closeSubpath()
        p.linear(leg, [rgb(0x7A4E31), rgb(0x5E3B25)], P(0, 15), P(0, 3))
        p.fill(rr(0.8, 0, 3.6, 3.2, 1), rgb(0x2E211A))
    }

    // MARK: Presents (neutral; tinted at render)

    private static func presentBox(_ p: Pen) {
        let box = rr(0.5, 0, 15, 13.5, 1.2)
        p.linear(box, [rgb(0xF4F4F4), rgb(0xC8C8C8)], P(0, 13.5), P(0, 0))
        p.linear(rr(10, 0, 5.5, 13.5, 1), [rgb(0x000000, 0), rgb(0x000000, 0.12)], P(10, 0), P(15.5, 0))
        p.stroke(box, rgb(0x000000, 0.18), 0.5)
    }

    private static func presentRibbon(_ p: Pen) {
        // Vertical band (aligned to the box) and a bow on top
        p.linear(rr(7, 0, 4, 14, 0), [rgb(0xFFFFFF), rgb(0xCFCFCF)], P(7, 0), P(11, 0))
        let left = CGMutablePath()
        left.move(to: P(9, 15.5)); left.addCurve(to: P(9, 15.5), control1: P(1, 22), control2: P(1, 13))
        let right = CGMutablePath()
        right.move(to: P(9, 15.5)); right.addCurve(to: P(9, 15.5), control1: P(17, 22), control2: P(17, 13))
        p.stroke(left, rgb(0xE6E6E6), 1.6)
        p.stroke(right, rgb(0xE6E6E6), 1.6)
        p.fill(circle(9, 15.5, 1.5), rgb(0xFFFFFF))
    }

    private static func presentLid(_ p: Pen) {
        let lid = rr(0, 0, 18, 4.5, 1.2)
        p.linear(lid, [rgb(0xFFFFFF), rgb(0xD6D6D6)], P(0, 4.5), P(0, 0))
        p.stroke(lid, rgb(0x000000, 0.18), 0.5)
    }

    // MARK: Light bulbs (neutral glass; tinted at render)

    private static func bulb(_ p: Pen) {
        let glass = CGMutablePath()
        glass.move(to: P(2, 2)); glass.addQuadCurve(to: P(3.5, 10.6), control: P(-1.2, 7.8))
        glass.addQuadCurve(to: P(5, 2), control: P(8.2, 7.8)); glass.closeSubpath()
        p.radial(glass, [rgb(0xFFFFFF), rgb(0xE4E4E4), rgb(0xA8A8A8)], P(2.8, 7.6), 6, [0, 0.45, 1])
        p.stroke(poly([P(2.4, 8.6), P(2.2, 5.4)], closed: false), rgb(0xFFFFFF, 0.9), 0.7)
    }

    private static func bulbCap(_ p: Pen) {
        p.linear(rr(0.5, 0, 5, 4.6, 1), [rgb(0x2F5A3A), rgb(0x173322)], P(0.5, 0), P(5.5, 0))
        p.stroke(poly([P(1, 1.6), P(5, 1.6)], closed: false), rgb(0x000000, 0.3), 0.4)
        p.stroke(poly([P(1, 3.0), P(5, 3.0)], closed: false), rgb(0x000000, 0.3), 0.4)
    }
}
