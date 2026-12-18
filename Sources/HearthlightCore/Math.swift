import Foundation
import simd

/// Axis-aligned box in global Cocoa points (origin bottom-left, y up).
public struct Box: Equatable, Sendable {
    public var minX: Float, minY: Float, maxX: Float, maxY: Float
    public init(minX: Float, minY: Float, maxX: Float, maxY: Float) {
        self.minX = minX; self.minY = minY; self.maxX = maxX; self.maxY = maxY
    }
    public init(x: Float, y: Float, width: Float, height: Float) {
        self.init(minX: x, minY: y, maxX: x + width, maxY: y + height)
    }
    public var width: Float { maxX - minX }
    public var height: Float { maxY - minY }
    @inline(__always) public func contains(_ x: Float, _ y: Float) -> Bool {
        x >= minX && x < maxX && y >= minY && y < maxY
    }
    public func insetBy(_ d: Float) -> Box { Box(minX: minX + d, minY: minY + d, maxX: maxX - d, maxY: maxY - d) }
}

/// Small, fast, deterministic PRNG (SplitMix64). Deterministic so tests are reproducible.
public struct SplitMix: Sendable {
    private var state: UInt64
    public init(seed: UInt64) { state = seed }
    @inline(__always) public mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    /// Uniform in [0, 1).
    @inline(__always) public mutating func unit() -> Float {
        Float(next() >> 40) * (1.0 / Float(1 << 24))
    }
    @inline(__always) public mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * unit() }
    @inline(__always) public mutating func signed() -> Float { unit() * 2 - 1 }
}

@inline(__always) func hash2(_ x: Int32, _ y: Int32) -> Float {
    var h = UInt32(bitPattern: x) &* 0x8DA6B343 ^ UInt32(bitPattern: y) &* 0xD8163841
    h = (h ^ (h >> 13)) &* 0x85EBCA6B
    h ^= h >> 16
    return Float(h & 0xFFFFFF) * (1.0 / Float(0xFFFFFF))
}

/// Smooth 2-D value noise in [-1, 1]. Cheap enough to evaluate per particle per frame.
@inline(__always) public func valueNoise(_ x: Float, _ y: Float) -> Float {
    let xf = x.rounded(.down), yf = y.rounded(.down)
    let xi = Int32(truncatingIfNeeded: Int(xf)), yi = Int32(truncatingIfNeeded: Int(yf))
    let tx = x - xf, ty = y - yf
    let sx = tx * tx * (3 - 2 * tx), sy = ty * ty * (3 - 2 * ty)
    let a = hash2(xi, yi), b = hash2(xi &+ 1, yi)
    let c = hash2(xi, yi &+ 1), d = hash2(xi &+ 1, yi &+ 1)
    let ab = a + (b - a) * sx, cd = c + (d - c) * sx
    return (ab + (cd - ab) * sy) * 2 - 1
}

@inline(__always) public func clampf(_ v: Float, _ lo: Float, _ hi: Float) -> Float { min(max(v, lo), hi) }
@inline(__always) public func mixf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
@inline(__always) public func smoothstepf(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = clampf((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)
}
