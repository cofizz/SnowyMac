import XCTest
@testable import HearthlightCore

final class SnowWorldTests: XCTestCase {
    let display = DisplayInfo(id: 1, frame: Box(x: 0, y: 0, width: 1470, height: 956))
    let winA = WindowSnapshot(id: 10, frame: Box(x: 200, y: 300, width: 800, height: 400))   // top at 700
    let winB = WindowSnapshot(id: 11, frame: Box(x: 600, y: 100, width: 600, height: 650))   // top at 750, in front

    func makeWorld(intensity: Float = 0.8) -> SnowWorld {
        let w = SnowWorld(seed: 42)
        w.config.intensity = intensity
        w.config.accumulationRate = 1
        w.setDisplays([display])
        return w
    }

    func run(_ w: SnowWorld, seconds: Float, windows: [WindowSnapshot]? = nil, t0: inout Double) {
        let dt: Float = 1.0 / 60
        for _ in 0..<Int(seconds * 60) {
            t0 += Double(dt)
            if let windows { w.updateWindows(windows, sampleTime: t0) }
            w.step(dt: dt)
        }
    }

    func assertSane(_ w: SnowWorld, file: StaticString = #filePath, line: UInt = #line) {
        for p in w.particles {
            XCTAssertTrue(p.pos.x.isFinite && p.pos.y.isFinite && p.vel.x.isFinite && p.vel.y.isFinite, "non-finite particle", file: file, line: line)
        }
        for s in w.surfaceList {
            for h in s.heights {
                XCTAssertTrue(h.isFinite && h >= 0 && h <= s.maxHeight + 0.001, "height out of range \(h)", file: file, line: line)
            }
        }
    }

    func testFlakeCountReachesTargetAndStaysBounded() {
        let w = makeWorld()
        w.prewarm()
        var t = 0.0
        run(w, seconds: 30, windows: [winB, winA], t0: &t)
        let target = w.targetFlakeCount
        XCTAssertGreaterThan(target, 1500, "intensity 0.8 should give thousands of flakes")
        XCTAssertEqual(Double(w.fallingFlakeCount), Double(target), accuracy: Double(target) * 0.1)
        XCTAssertLessThan(w.particles.count, SnowWorld.maxParticles)
        assertSane(w)
    }

    func testSnowAccumulatesOnWindowTopsAndGround() {
        let w = makeWorld()
        w.prewarm()
        var t = 0.0
        run(w, seconds: 90, windows: [winB, winA], t0: &t)
        let a = w.surfaces[.window(10)]!, g = w.surfaces[.ground(1)]!
        XCTAssertGreaterThan(a.totalVolume, 200, "window A should collect snow")
        XCTAssertGreaterThan(g.totalVolume, 200, "ground should collect snow")
        assertSane(w)
    }

    func testCoveredCellsAreNotExposed() {
        let w = makeWorld()
        w.updateWindows([winB, winA], sampleTime: 0)
        let a = w.surfaces[.window(10)]!
        // Window B (in front) spans x 600…1200 and covers A's top edge (y 700).
        XCTAssertFalse(a.exposed[a.cellIndex(forX: 800)!])
        XCTAssertTrue(a.exposed[a.cellIndex(forX: 300)!])
        let b = w.surfaces[.window(11)]!
        XCTAssertTrue(b.exposed.allSatisfy { $0 }, "front window is fully exposed")
    }

    func testGentleMoveCarriesSnowAndJerkSpillsIt() {
        let w = makeWorld()
        var t = 0.0
        w.updateWindows([winA], sampleTime: t)
        let s = w.surfaces[.window(10)]!
        for i in 0..<s.cellCount { s.heights[i] = 5 }
        let before = s.totalVolume
        // Gentle drag: 60 pt/s to the right for 1 s.
        for k in 1...60 {
            t += 1.0 / 60
            var f = winA.frame; f.minX += Float(k); f.maxX += Float(k)
            w.updateWindows([WindowSnapshot(id: 10, frame: f)], sampleTime: t)
        }
        XCTAssertEqual(s.totalVolume, before, accuracy: before * 0.01, "gentle move must not lose snow")

        // Hard jerk: accelerate to ~2400 pt/s within two frames.
        let start = s.minX
        var x = start
        var v: Float = 0
        for _ in 0..<6 {
            t += 1.0 / 60
            v += 800
            x += v / 60
            w.updateWindows([WindowSnapshot(id: 10, frame: Box(x: x, y: 300, width: 800, height: 400))], sampleTime: t)
        }
        XCTAssertLessThan(s.totalVolume, before * 0.97, "a jerk should make snow slide off the end")
        XCTAssertTrue(w.particles.contains { $0.kind == .clump }, "spilled snow becomes clumps")
    }

    func testShakeBreaksPileIntoClumpsAndVolumeIsConserved() {
        let w = makeWorld()
        w.config.snowing = false
        var t = 0.0
        w.updateWindows([winA], sampleTime: t)
        let s = w.surfaces[.window(10)]!
        for i in 0..<s.cellCount { s.heights[i] = 6 }
        let before = w.totalSnowVolume()
        // Shake left/right at high speed.
        var x: Float = 200
        for k in 0..<36 {
            t += 1.0 / 60
            x += (k / 6) % 2 == 0 ? 25 : -25
            w.updateWindows([WindowSnapshot(id: 10, frame: Box(x: x, y: 300, width: 800, height: 400))], sampleTime: t)
        }
        XCTAssertGreaterThan(w.shedEvents, 0)
        XCTAssertLessThan(s.totalVolume, before * 0.3, "most snow should be shaken off")
        let after = w.totalSnowVolume()
        XCTAssertEqual(after, before, accuracy: before * 0.03, "shedding must conserve volume (±3% for powder)")
    }

    func testClumpsLandOnSurfacesBelow() {
        let w = makeWorld()
        w.config.snowing = false
        w.config.meltRate = 0
        var t = 0.0
        w.updateWindows([winA], sampleTime: t)
        let s = w.surfaces[.window(10)]!
        for i in 0..<s.cellCount { s.heights[i] = 6 }
        w.shed(s, fraction: 1, extraVelocity: .zero)
        run(w, seconds: 3, windows: [winA], t0: &t)
        XCTAssertFalse(w.particles.contains { $0.kind == .clump }, "all clumps should have landed")
        XCTAssertGreaterThan(w.surfaces[.ground(1)]!.totalVolume, 600, "shed snow lands on the ground")
        assertSane(w)
    }

    func testSpaceSwitchHidesPilesAndRestoresThem() {
        let w = makeWorld()
        var t = 0.0
        w.updateWindows([winB, winA], sampleTime: t)
        w.surfaces[.window(10)]!.heights[5] = 4
        t += 0.1
        w.updateWindows([], sampleTime: t)   // both vanish at once → space switch
        XCTAssertTrue(w.surfaces[.window(10)]!.hidden)
        t += 0.1
        w.updateWindows([winB, winA], sampleTime: t)
        XCTAssertFalse(w.surfaces[.window(10)]!.hidden)
        XCTAssertEqual(w.surfaces[.window(10)]!.heights[5], 4)
    }

    func testClosingOneWindowDropsItsSnow() {
        let w = makeWorld()
        var t = 0.0
        w.updateWindows([winB, winA], sampleTime: t)
        let s = w.surfaces[.window(11)]!
        for i in 0..<s.cellCount { s.heights[i] = 5 }
        t += 0.1
        w.updateWindows([winA], sampleTime: t)
        XCTAssertNil(w.surfaces[.window(11)])
        XCTAssertTrue(w.particles.contains { $0.kind == .clump })
    }

    func testStoppingSnowLetsFlakesFallOutAndPilesMelt() {
        let w = makeWorld()
        w.prewarm()
        var t = 0.0
        run(w, seconds: 20, windows: [winA], t0: &t)
        w.config.snowing = false
        run(w, seconds: 120, windows: [winA], t0: &t)
        XCTAssertEqual(w.fallingFlakeCount, 0)
        XCTAssertLessThan(w.surfaces[.window(10)]!.totalVolume, 50)
        assertSane(w)
    }

    func testFrontWindowBelowABackWindowStillGetsSnow() {
        // Wide back window high up, small front window lower down, fully beneath it.
        let back = WindowSnapshot(id: 20, frame: Box(x: 30, y: 90, width: 1400, height: 830))
        let front = WindowSnapshot(id: 21, frame: Box(x: 380, y: 300, width: 700, height: 330))
        let w = makeWorld()
        w.prewarm()
        var t = 0.0
        run(w, seconds: 60, windows: [front, back], t0: &t)
        let fv = w.surfaces[.window(21)]!.totalVolume / 700
        let bv = w.surfaces[.window(20)]!.totalVolume / 1400
        XCTAssertGreaterThan(fv, bv * 0.5, "front window must not be starved by the window behind it (front \(fv), back \(bv))")
    }

    func testWindowHiddenBehindSameTopEdgeIsNotExposed() {
        let a = WindowSnapshot(id: 30, frame: Box(x: 29, y: 90, width: 1324, height: 833))
        let b = WindowSnapshot(id: 31, frame: Box(x: 30, y: 90, width: 1440, height: 833))
        let w = makeWorld()
        w.updateWindows([a, b], sampleTime: 0)
        let back = w.surfaces[.window(31)]!
        XCTAssertFalse(back.exposed[back.cellIndex(forX: 600)!])
        XCTAssertTrue(back.exposed[back.cellIndex(forX: 1400)!], "part sticking out to the right stays exposed")
    }

    /// Mirrors what CGWindowList really delivers: integer positions, published every 20–45 ms,
    /// polled at 60 Hz (so the same value is often read twice). A gentle drift must keep its snow.
    func testGentleDriftWithIrregularWindowServerSamplingKeepsSnow() {
        let w = makeWorld()
        w.config.snowing = false
        var rng = SplitMix(seed: 9)
        var t = 0.0
        w.updateWindows([winA], sampleTime: t)
        let s = w.surfaces[.window(10)]!
        for i in 0..<s.cellCount { s.heights[i] = 6 }
        let before = s.totalVolume
        var published: Float = 200
        var nextPublish = 0.0
        for _ in 0..<(60 * 5) {
            t += 1.0 / 60
            if t >= nextPublish {
                let u = Float(min(t / 4, 1))
                published = (200 + 160 * u * u * (3 - 2 * u)).rounded()
                nextPublish = t + Double(rng.range(0.02, 0.045))
            }
            w.updateWindows([WindowSnapshot(id: 10, frame: Box(x: published, y: 300, width: 800, height: 400))], sampleTime: t)
        }
        XCTAssertEqual(s.totalVolume, before, accuracy: before * 0.02, "jittery sampling must not shake snow off a gentle drift")
        XCTAssertEqual(w.shedEvents, 0)
    }

    func testDeterministic() {
        func runOnce() -> Float {
            let w = makeWorld()
            w.prewarm()
            var t = 0.0
            run(w, seconds: 10, windows: [winB, winA], t0: &t)
            return w.totalSnowVolume() + Float(w.particles.count)
        }
        XCTAssertEqual(runOnce(), runOnce())
    }

    func testPerformanceOfStepAtHighIntensity() {
        let w = makeWorld(intensity: 1)
        w.prewarm()
        var t = 0.0
        run(w, seconds: 5, windows: [winB, winA], t0: &t)
        measure {
            for _ in 0..<60 { w.step(dt: 1.0 / 60) }
        }
    }
}
