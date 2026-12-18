import CoreGraphics
import ImageIO
import Metal
import UniformTypeIdentifiers

/// Draws every `Sprite` with Core Graphics into one premultiplied RGBA texture.
final class SpriteAtlas {
    static let scale: CGFloat = 3          // pixels per point: crisp on Retina even when scaled up a little
    static let padding = 4                 // pixels between sprites (no bleeding with linear filtering)

    let texture: MTLTexture
    private(set) var uv: [Sprite: SIMD4<Float>] = [:]   // (u0, v0, u1, v1), v0 = top row in texture space
    let image: CGImage

    init?(device: MTLDevice) {
        let side = 1024
        // Shelf packing, tallest first.
        var placements: [Sprite: CGRect] = [:]
        var x = Self.padding, y = Self.padding, shelf = 0
        for s in Sprite.allCases.sorted(by: { $0.size.height > $1.size.height }) {
            let w = Int((s.size.width * Self.scale).rounded(.up)), h = Int((s.size.height * Self.scale).rounded(.up))
            if x + w + Self.padding > side { x = Self.padding; y += shelf + Self.padding; shelf = 0 }
            guard y + h + Self.padding <= side else { return nil }
            placements[s] = CGRect(x: x, y: y, width: w, height: h)
            x += w + Self.padding
            shelf = max(shelf, h)
        }
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setShouldAntialias(true)
        ctx.interpolationQuality = .high
        for (s, r) in placements {
            ctx.saveGState()
            // CG bitmap origin is bottom-left; rows are stored top-down in memory.
            ctx.translateBy(x: r.minX, y: CGFloat(side) - r.maxY)
            ctx.scaleBy(x: Self.scale, y: Self.scale)
            ctx.clip(to: CGRect(origin: .zero, size: s.size))
            Artwork.draw(s, in: ctx)
            ctx.restoreGState()
            let f = Float(side)
            uv[s] = SIMD4(Float(r.minX) / f, Float(r.minY) / f, Float(r.maxX) / f, Float(r.maxY) / f)
        }
        guard let img = ctx.makeImage(), let data = ctx.data else { return nil }
        image = img
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: true)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0, withBytes: data, bytesPerRow: side * 4)
        // Mipmaps keep small, distant sprites (the far reindeer) from shimmering.
        if let q = device.makeCommandQueue(), let cb = q.makeCommandBuffer(), let blit = cb.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cb.commit()
            cb.waitUntilCompleted()
        }
        texture = tex
    }

    func write(to url: URL) {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
}
