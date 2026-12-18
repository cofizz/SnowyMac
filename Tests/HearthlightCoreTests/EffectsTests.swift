import XCTest
import simd
@testable import HearthlightCore

final class EffectsTests: XCTestCase {
    let display = DisplayInfo(id: 1, frame: Box(x: 0, y: 0, width: 1470, height: 956))

    func world(ground: Float = 12) -> SnowWorld {
        let w = SnowWorld(seed: 3)
        w.config.snowing = false
        w.config.meltRate = 0
        w.setDisplays([display])
        let g = w.surfaces[.ground(1)]!
        for i in 0..<g.cellCount { g.heights[i] = ground }
        return w
    }

    // MARK: Plough

    func testPloughCrossesScreenAndClearsGround() {
        let w = world()
        let p = Plough()
        let fx = FXSystem()
        p.start(world: w, display: 0, fromLeft: true)
        var t: Float = 0
        var maxSpeed: Float = 0, prevX = p.x, reversed = false
        while p.isActive && t < 60 {
            p.step(dt: 1.0 / 60, world: w, balls: nil, fx: fx); w.step(dt: 1.0 / 60); fx.step(dt: 1.0 / 60, time: w.time, wind: w.wind)
            maxSpeed = max(maxSpeed, p.speed)
            if p.x < prevX - 0.001 { reversed = true }
            prevX = p.x
            t += 1.0 / 60
        }
        XCTAssertFalse(p.isActive, "plough should finish within a minute")
        XCTAssertFalse(reversed, "no backwards jumps")
        XCTAssertLessThan(maxSpeed, Plough.cruise + 0.5)
        let g = w.surfaces[.ground(1)]!
        XCTAssertLessThan(g.heights[g.cellCount / 2], 1, "ground is cleared")
        XCTAssertGreaterThan(p.cleared, 12_000)
        XCTAssertTrue(fx.particles.isEmpty || fx.particles.allSatisfy { $0.kind == .smoke })
    }

    func testPloughShovesWindowSnowOffTheEndAndDrivesAway() {
        let w = world(ground: 0)
        w.updateWindows([WindowSnapshot(id: 7, frame: Box(x: 300, y: 200, width: 600, height: 300))], sampleTime: 0)
        let win = w.surfaceList.first { if case .window = $0.key { return true }; return false }!
        for i in 0..<win.cellCount { win.heights[i] = win.maxHeight * 0.7 }
        let start = win.totalVolume
        XCTAssertTrue(Plough.windowToClear(in: w, minFill: 0.5) === win, "a deep, still window qualifies")

        let p = Plough()
        p.start(world: w, onSurface: win, fromLeft: true)
        XCTAssertTrue(p.airborne, "drops in from above")
        var t: Float = 0
        var landings: [SIMD2<Float>] = []
        var sawOnWindow = false
        while p.isActive && t < 60 {
            p.step(dt: 1.0 / 60, world: w, balls: nil, fx: nil); w.step(dt: 1.0 / 60)
            for e in p.events { if case .landed(let at, _) = e { landings.append(at) } }
            p.events.removeAll { if case .landed = $0 { return true }; return false }
            if p.surfaceUID == win.uid { sawOnWindow = true }
            t += 1.0 / 60
        }
        XCTAssertTrue(sawOnWindow)
        XCTAssertEqual(landings.count, 2, "lands on the window, then on the ground after driving off it")
        XCTAssertEqual(landings.first?.y ?? 0, 500, accuracy: 30)
        XCTAssertEqual(landings.last?.y ?? 99, 0, accuracy: 25, "on the ground (on top of the snow it shoved there)")
        XCTAssertFalse(p.isActive, "drives away along the ground")
        XCTAssertLessThan(win.totalVolume, start * 0.1, "the window is cleared end to end")
        XCTAssertTrue(p.events.contains { if case .turnedAround = $0 { return true }; return false }, "two passes")
        XCTAssertGreaterThan(p.dumped, start * 0.5, "it went over the end")
        for _ in 0..<(60 * 4) { w.step(dt: 1.0 / 60) }   // let the clumps land
        let g = w.surfaces[.ground(1)]!
        XCTAssertGreaterThan(g.totalVolume, start * 0.5, "the shoved snow ends up on the ground")
    }

    func testShallowOrMovingWindowsAreLeftAlone() {
        let w = world(ground: 0)
        w.updateWindows([WindowSnapshot(id: 7, frame: Box(x: 300, y: 200, width: 600, height: 300))], sampleTime: 0)
        let win = w.surfaceList.first { if case .window = $0.key { return true }; return false }!
        for i in 0..<win.cellCount { win.heights[i] = win.maxHeight * 0.1 }
        XCTAssertNil(Plough.windowToClear(in: w, minFill: 0.5))
        w.updateWindows([WindowSnapshot(id: 7, frame: Box(x: 300, y: 200, width: 200, height: 300))], sampleTime: 0.1)
        for i in 0..<win.cellCount { win.heights[i] = win.maxHeight }
        XCTAssertNil(Plough.windowToClear(in: w, minFill: 0.5), "too narrow for the plough")
    }

    func testPloughAcceleratesSmoothly() {
        let w = world()
        let p = Plough()
        p.start(world: w, display: 0, fromLeft: true)
        var speeds: [Float] = []
        for _ in 0..<240 { p.step(dt: 1.0 / 60, world: w, balls: nil, fx: nil); speeds.append(p.speed) }
        for k in 1..<speeds.count { XCTAssertLessThan(abs(speeds[k] - speeds[k - 1]), 1.5, "no speed jumps between frames") }
    }

    func testPloughStopsForSnowmanHonksAndLeaves() {
        let w = world(ground: 6)
        let balls = SnowballSystem(world: w)
        balls.spawnBall(at: SIMD2(700, 40), volume: .pi * 18 * 18)
        for _ in 0..<60 { balls.step(dt: 1.0 / 60, pointer: nil); w.step(dt: 1.0 / 60) }
        balls.spawnBall(at: SIMD2(700, 90), volume: .pi * 13 * 13)
        for _ in 0..<60 { balls.step(dt: 1.0 / 60, pointer: nil); w.step(dt: 1.0 / 60) }
        balls.spawnBall(at: SIMD2(700, 130), volume: .pi * 9 * 9)
        for _ in 0..<90 { balls.step(dt: 1.0 / 60, pointer: nil); w.step(dt: 1.0 / 60) }
        XCTAssertEqual(balls.snowmen.count, 1)

        let p = Plough()
        p.start(world: w, display: 0, fromLeft: true)
        var minGap: Float = .infinity
        var t: Float = 0
        while p.isActive && t < 90 {
            p.step(dt: 1.0 / 60, world: w, balls: balls, fx: nil)
            balls.step(dt: 1.0 / 60, pointer: nil); w.step(dt: 1.0 / 60)
            if p.dir > 0 { minGap = min(minGap, (700 - 18) - p.bladeX) }
            t += 1.0 / 60
        }
        XCTAssertTrue(p.events.contains { if case .honk = $0 { return true }; return false })
        XCTAssertTrue(p.events.contains { if case .turnedAround = $0 { return true }; return false })
        XCTAssertGreaterThan(minGap, 0, "never touches the snowman")
        XCTAssertLessThan(minGap, 25, "pulls up close")
        XCTAssertEqual(balls.snowmen.count, 1, "snowman survives")
        XCTAssertFalse(p.isActive)
    }

    // MARK: Heat

    func testHeatMeltsNearbySnowOnly() {
        let w = world()
        w.heatSources = [HeatSource(position: SIMD2(200, 40), radius: 200, power: 0.8)]
        for _ in 0..<(60 * 35) { w.step(dt: 1.0 / 60) }
        let g = w.surfaces[.ground(1)]!
        XCTAssertLessThan(g.heights[g.cellIndex(forX: 200)!], 1, "snow beside the fire melts")
        XCTAssertGreaterThan(g.heights[g.cellIndex(forX: 900)!], 11.5, "far away snow is untouched")
    }

    func testFlakesEvaporateAboveTheFire() {
        let w = SnowWorld(seed: 3)
        w.config.intensity = 1
        w.setDisplays([display])
        w.heatSources = [HeatSource(position: SIMD2(200, 40), radius: 220, power: 0.8)]
        w.prewarm()
        for _ in 0..<(60 * 30) { w.step(dt: 1.0 / 60) }
        let g = w.surfaces[.ground(1)]!
        XCTAssertLessThan(g.heights[g.cellIndex(forX: 200)!], 0.5)
        XCTAssertGreaterThan(g.heights[g.cellIndex(forX: 1000)!], 0.5)
    }

    // MARK: Frost

    func testFrostScrapeAndRefreezeAndThaw() {
        let f = FrostLayer(frame: display.frame)
        f.freeze(at: 0)
        let removed = f.scrape(from: SIMD2(100, 100), to: SIMD2(400, 100), radius: 22, time: 40)
        XCTAssertGreaterThan(removed, 1000)
        let afterScrape = f.clearedFraction()
        XCTAssertGreaterThan(afterScrape, 0)
        for k in 0..<(60 * 30) { f.step(dt: 1.0 / 60, time: 40 + Double(k) / 60) }
        XCTAssertLessThan(f.clearedFraction(), afterScrape, "scraped glass frosts over again")
        f.thaw(at: 80)
        XCTAssertEqual(f.state, .thawing)
        for k in 0..<(60 * 4) { f.step(dt: 1.0 / 60, time: 80 + Double(k) / 60) }
        XCTAssertEqual(f.state, .off)
    }

    func testScrapingBeforeFrostGrowsRemovesNothing() {
        let f = FrostLayer(frame: display.frame)
        f.freeze(at: 0)
        // At t = 0.5 s the frost has barely started at the edges; the centre is still clear.
        XCTAssertEqual(f.scrape(from: SIMD2(700, 480), to: SIMD2(760, 480), radius: 22, time: 0.5), 0, accuracy: 1)
    }

    // MARK: Santa

    func testSantaFlightDropsAPresentThatLandsAndOpens() {
        let w = world(ground: 4)
        let santa = SantaSystem()
        santa.call(world: w)
        XCTAssertNotNil(santa.flight)
        var t: Float = 0
        while (santa.flight != nil || santa.presents.contains { $0.mode == .falling }) && t < 30 {
            santa.step(dt: 1.0 / 60, world: w, fx: nil); w.step(dt: 1.0 / 60)
            t += 1.0 / 60
        }
        XCTAssertNil(santa.flight)
        XCTAssertEqual(santa.presents.count, 1)
        XCTAssertEqual(santa.presents[0].mode, .resting)
        XCTAssertNotNil(santa.open(id: santa.presents[0].id))
        for _ in 0..<(60 * 3) { santa.step(dt: 1.0 / 60, world: w, fx: nil); w.step(dt: 1.0 / 60) }
        XCTAssertTrue(santa.presents.isEmpty)
    }

    func testClearingPresentsRemovesUnopenedOnes() {
        let w = world(ground: 4)
        let santa = SantaSystem()
        santa.call(world: w)
        var t: Float = 0
        while (santa.flight != nil || santa.presents.contains { $0.mode == .falling }) && t < 30 {
            santa.step(dt: 1.0 / 60, world: w, fx: nil); w.step(dt: 1.0 / 60)
            t += 1.0 / 60
        }
        XCTAssertEqual(santa.presents.count, 1)
        santa.clearPresents()
        XCTAssertTrue(santa.presents.isEmpty, "turning Santa off leaves no present behind")
    }

    func testSleighPathIsSmooth() {
        let w = world()
        let santa = SantaSystem()
        santa.call(world: w)
        let f = santa.flight!
        var prev = f.position(0)
        for k in 1...1000 {
            let p = f.position(Float(k) / 1000)
            XCTAssertLessThan(simd_distance(p, prev), 3.5, "no jumps along the path")
            prev = p
        }
    }

    func testScheduledVisitHappensOnlyWhenDue() {
        let w = world()
        let santa = SantaSystem()
        santa.interval = 1...1
        santa.scheduleNext(from: 0)
        for _ in 0..<(60 * 50) { santa.step(dt: 1.0 / 60, world: w, fx: nil); w.step(dt: 1.0 / 60) }
        XCTAssertNil(santa.flight, "not before a minute has passed")
        for _ in 0..<(60 * 15) { santa.step(dt: 1.0 / 60, world: w, fx: nil); w.step(dt: 1.0 / 60) }
        XCTAssertTrue(santa.events.contains { if case .flightStarted = $0 { return true }; return false })
    }
}
