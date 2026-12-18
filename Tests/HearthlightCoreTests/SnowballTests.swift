import XCTest
@testable import HearthlightCore

final class SnowballTests: XCTestCase {
    let display = DisplayInfo(id: 1, frame: Box(x: 0, y: 0, width: 1470, height: 956))
    let win = WindowSnapshot(id: 10, frame: Box(x: 200, y: 300, width: 800, height: 400))   // top at 700

    func makeWorld() -> (SnowWorld, SnowballSystem) {
        let w = SnowWorld(seed: 7)
        w.config.snowing = false
        w.config.meltRate = 0
        w.setDisplays([display])
        w.updateWindows([win], sampleTime: 0)
        let s = w.surfaces[.window(10)]!
        for i in 0..<s.cellCount { s.heights[i] = 5.5 }   // below the edge-spill threshold
        let g = w.surfaces[.ground(1)]!
        for i in 0..<g.cellCount { g.heights[i] = 10 }
        return (w, SnowballSystem(world: w))
    }

    func total(_ w: SnowWorld, _ b: SnowballSystem) -> Float { w.totalSnowVolume() + b.totalVolume }

    /// Sweep the pointer with ⌥ held along a path, 60 Hz.
    func sweep(_ w: SnowWorld, _ b: SnowballSystem, from: SIMD2<Float>, to: SIMD2<Float>, seconds: Float, gather: Bool = true) {
        let n = Int(seconds * 60)
        for k in 0...n {
            let t = Float(k) / Float(n)
            b.step(dt: 1.0 / 60, pointer: PointerState(position: from + (to - from) * t, gather: gather))
            w.step(dt: 1.0 / 60)
        }
    }

    func release(_ w: SnowWorld, _ b: SnowballSystem, at p: SIMD2<Float>, seconds: Float = 1.5) {
        for _ in 0..<Int(seconds * 60) {
            b.step(dt: 1.0 / 60, pointer: PointerState(position: p, gather: false))
            w.step(dt: 1.0 / 60)
        }
    }

    func testRollingGrowsBallLeavesGrooveAndConservesVolume() {
        let (w, b) = makeWorld()
        let before = total(w, b)
        sweep(w, b, from: SIMD2(250, 706), to: SIMD2(900, 706), seconds: 3)
        XCTAssertEqual(b.balls.count, 1)
        let ball = b.balls[0]
        XCTAssertGreaterThan(ball.radius, 12, "rolling 650 pt through 8 pt of snow should grow a big ball")
        let s = w.surfaces[.window(10)]!
        let groove = s.heights[s.cellIndex(forX: 600)!]
        XCTAssertLessThan(groove, 3.5, "the ball's path should be visibly dug out")
        XCTAssertEqual(total(w, b), before, accuracy: before * 0.002, "snow moves into the ball, none is created or lost")
    }

    func testReleasedBallRestsOnSurfaceAndRidesTheWindow() {
        let (w, b) = makeWorld()
        sweep(w, b, from: SIMD2(300, 706), to: SIMD2(500, 706), seconds: 1)
        release(w, b, at: SIMD2(500, 706))
        XCTAssertEqual(b.balls.first?.mode, .resting)
        let x0 = b.balls[0].pos.x
        // Move window gently 40 pt to the right.
        var t = 0.1
        for k in 1...40 {
            t += 1.0 / 60
            w.updateWindows([WindowSnapshot(id: 10, frame: Box(x: 200 + Float(k), y: 300, width: 800, height: 400))], sampleTime: t)
            b.step(dt: 1.0 / 60, pointer: nil); w.step(dt: 1.0 / 60)
        }
        XCTAssertEqual(b.balls[0].pos.x, x0 + 40, accuracy: 0.5)
        XCTAssertEqual(b.balls[0].mode, .resting)
    }

    func testThreeDescendingBallsStackIntoASnowman() {
        let (w, b) = makeWorld()
        let big = b.spawnBall(at: SIMD2(600, 760), volume: .pi * 18 * 18)
        release(w, b, at: SIMD2(0, 0), seconds: 1)
        XCTAssertEqual(b.ball(big)?.mode, .resting)
        b.spawnBall(at: SIMD2(603, 820), volume: .pi * 13 * 13)
        release(w, b, at: SIMD2(0, 0), seconds: 1)
        b.spawnBall(at: SIMD2(598, 870), volume: .pi * 9 * 9)
        release(w, b, at: SIMD2(0, 0), seconds: 1.5)
        XCTAssertEqual(b.balls.filter { $0.mode == .stacked }.count, 2)
        XCTAssertEqual(b.snowmen.count, 1)
        XCTAssertTrue(b.events.contains { if case .snowmanBuilt = $0 { return true }; return false })
    }

    func testOffCentreBallRollsOffInsteadOfStacking() {
        let (w, b) = makeWorld()
        b.spawnBall(at: SIMD2(600, 760), volume: .pi * 16 * 16)
        release(w, b, at: .zero, seconds: 1)
        let top = b.spawnBall(at: SIMD2(618, 830), volume: .pi * 12 * 12)   // offset 18 of max ~15.4
        release(w, b, at: .zero, seconds: 2)
        XCTAssertNotEqual(b.ball(top)?.mode, .stacked)
    }

    func testShakingTheWindowKnocksTheSnowmanDown() {
        let (w, b) = makeWorld()
        b.spawnBall(at: SIMD2(600, 760), volume: .pi * 16 * 16); release(w, b, at: .zero, seconds: 1)
        b.spawnBall(at: SIMD2(600, 810), volume: .pi * 12 * 12); release(w, b, at: .zero, seconds: 1)
        b.spawnBall(at: SIMD2(600, 850), volume: .pi * 8 * 8); release(w, b, at: .zero, seconds: 1)
        XCTAssertEqual(b.snowmen.count, 1)
        var t = 1.0, x: Float = 200
        for k in 0..<36 {
            t += 1.0 / 60
            x += (k / 6) % 2 == 0 ? 25 : -25
            w.updateWindows([WindowSnapshot(id: 10, frame: Box(x: x, y: 300, width: 800, height: 400))], sampleTime: t)
            b.step(dt: 1.0 / 60, pointer: nil); w.step(dt: 1.0 / 60)
        }
        XCTAssertEqual(b.snowmen.count, 0)
        XCTAssertTrue(b.events.contains { if case .snowmanBroken = $0 { return true }; return false })
    }

    func testCarryAndDropOntoAnotherBall() {
        let (w, b) = makeWorld()
        b.spawnBall(at: SIMD2(700, 760), volume: .pi * 16 * 16); release(w, b, at: .zero, seconds: 1)
        // Roll a small ball elsewhere, lift it over the big one, let go.
        sweep(w, b, from: SIMD2(300, 706), to: SIMD2(380, 706), seconds: 0.8)
        sweep(w, b, from: SIMD2(380, 706), to: SIMD2(700, 820), seconds: 1)
        sweep(w, b, from: SIMD2(700, 820), to: SIMD2(700, 820), seconds: 0.4)
        release(w, b, at: SIMD2(700, 820), seconds: 1.5)
        XCTAssertEqual(b.balls.filter { $0.mode == .stacked }.count, 1)
    }

    func testHeatMeltsBalls() {
        let (w, b) = makeWorld()
        let id = b.spawnBall(at: SIMD2(600, 760), volume: .pi * 10 * 10)
        release(w, b, at: .zero, seconds: 1)
        w.heatSources = [HeatSource(position: SIMD2(600, 700), radius: 200, power: 0.6)]
        release(w, b, at: .zero, seconds: 20)
        XCTAssertNil(b.ball(id), "a small ball next to the fire melts away")
    }

    func testDisabledSnowballsIgnoreTheGesture() {
        let (w, b) = makeWorld()
        b.enabled = false
        // Even with ⌥ held and the pointer sweeping through snow, nothing may be created.
        sweep(w, b, from: SIMD2(300, 706), to: SIMD2(500, 706), seconds: 0.5)
        XCTAssertTrue(b.balls.isEmpty)
    }

    func testHardFallSplatsBackIntoSnow() {
        let (w, b) = makeWorld()
        let before = total(w, b)
        b.spawnBall(at: SIMD2(100, 900), volume: .pi * 8 * 8)   // falls ~900 pt to the ground
        release(w, b, at: .zero, seconds: 2)
        XCTAssertTrue(b.balls.isEmpty)
        XCTAssertEqual(total(w, b), before + .pi * 64, accuracy: 3, "splat returns the ball's snow to the ground")
    }
}
