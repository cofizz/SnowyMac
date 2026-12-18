import Metal
import MetalKit
import simd
import HearthlightCore

struct FlakeInstance {
    var pos: SIMD2<Float>
    var size: Float
    var rot: Float
    var alpha: Float
    var depth: Float
    var kind: Float
    var seed: Float
    var color = SIMD4<Float>(0, 0, 0, 0)
}

struct SpriteInstance {
    var pivot: SIMD2<Float>
    var offset: SIMD2<Float>
    var size: SIMD2<Float>
    var rot: Float
    var alpha: Float
    var uv: SIMD4<Float>
    var tint: SIMD4<Float>
}

struct PileVertex {
    var pos: SIMD2<Float>
    var topY: Float
    var baseY: Float
    var u: Float
    var pad: Float = 0
}

struct Uniforms {
    var viewSize: SIMD2<Float>
    var origin: SIMD2<Float>
    var time: Float
    var alpha: Float
    var pxPerPt: Float
    var flakeFade: Float
    var firePos = SIMD2<Float>(0, 0)
    var fireRadius: Float = 1
    var fireIntensity: Float = 0
    var golden: Float = 0
    var pad0: Float = 0, pad1: Float = 0, pad2: Float = 0
}

struct FrostUniforms {
    var origin: SIMD2<Float>
    var size: SIMD2<Float>
    var growth: Float
    var thaw: Float
    var time: Float
    var alpha: Float
}

/// Device-wide Metal state shared by every display's renderer.
final class RenderContext {
    static let shared: RenderContext? = RenderContext()

    let device: MTLDevice
    let queue: MTLCommandQueue
    let flakePipeline: MTLRenderPipelineState
    let pilePipeline: MTLRenderPipelineState
    let spritePipeline: MTLRenderPipelineState
    let flamePipeline: MTLRenderPipelineState
    let frostPipeline: MTLRenderPipelineState
    let sampler: MTLSamplerState
    let atlas: SpriteAtlas

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let atlas = SpriteAtlas(device: device) else { return nil }
        self.device = device
        self.queue = queue
        self.atlas = atlas
        do {
            let lib = try device.makeLibrary(source: shaderSource, options: nil)
            func pipeline(_ v: String, _ f: String) throws -> MTLRenderPipelineState {
                let d = MTLRenderPipelineDescriptor()
                d.vertexFunction = lib.makeFunction(name: v)
                d.fragmentFunction = lib.makeFunction(name: f)
                let c = d.colorAttachments[0]!
                c.pixelFormat = .bgra8Unorm
                c.isBlendingEnabled = true
                c.rgbBlendOperation = .add
                c.alphaBlendOperation = .add
                c.sourceRGBBlendFactor = .one                    // premultiplied alpha
                c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
                c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                return try device.makeRenderPipelineState(descriptor: d)
            }
            flakePipeline = try pipeline("flakeVertex", "flakeFragment")
            pilePipeline = try pipeline("pileVertex", "pileFragment")
            spritePipeline = try pipeline("spriteVertex", "spriteFragment")
            flamePipeline = try pipeline("spriteVertex", "flameFragment")
            frostPipeline = try pipeline("frostVertex", "frostFragment")
        } catch {
            NSLog("Hearthlight: shader compilation failed: \(error)")
            return nil
        }
        let sd = MTLSamplerDescriptor()
        sd.minFilter = .linear; sd.magFilter = .linear; sd.mipFilter = .linear
        sd.sAddressMode = .clampToEdge; sd.tAddressMode = .clampToEdge
        guard let s = device.makeSamplerState(descriptor: sd) else { return nil }
        sampler = s
    }
}

/// A growable ring of per-frame buffers (triple buffering).
final class FrameBuffers {
    private let device: MTLDevice
    private var buffers: [MTLBuffer?] = [nil, nil, nil]
    private var index = 0
    init(device: MTLDevice) { self.device = device }

    func next(minLength: Int) -> MTLBuffer? {
        index = (index + 1) % buffers.count
        if let b = buffers[index], b.length >= minLength { return b }
        let len = max(4096, Int(Double(minLength) * 1.5))
        buffers[index] = device.makeBuffer(length: len, options: .storageModeShared)
        return buffers[index]
    }
}

/// Everything one display draws this frame, grouped by layer (back to front).
struct SceneLayers {
    var farFlakes: [FlakeInstance] = []
    var sky: [SpriteInstance] = []
    var hearthBack: [SpriteInstance] = []
    var flames: [SpriteInstance] = []
    var hearthFront: [SpriteInstance] = []
    var piles: [PileVertex] = []
    var lights: [SpriteInstance] = []
    var objectsBack: [SpriteInstance] = []
    var objectFlakes: [FlakeInstance] = []
    var objects: [SpriteInstance] = []
    var nearFlakes: [FlakeInstance] = []
    var glows: [FlakeInstance] = []

    mutating func reset() {
        farFlakes.removeAll(keepingCapacity: true); sky.removeAll(keepingCapacity: true)
        hearthBack.removeAll(keepingCapacity: true); flames.removeAll(keepingCapacity: true)
        hearthFront.removeAll(keepingCapacity: true); piles.removeAll(keepingCapacity: true)
        lights.removeAll(keepingCapacity: true); objectsBack.removeAll(keepingCapacity: true)
        objectFlakes.removeAll(keepingCapacity: true); objects.removeAll(keepingCapacity: true)
        nearFlakes.removeAll(keepingCapacity: true); glows.removeAll(keepingCapacity: true)
    }
}

/// Renders one display's slice of the shared world.
final class SnowRenderer: NSObject, MTKViewDelegate {
    weak var engine: EffectEngine?
    let displayID: UInt32
    let displayFrame: () -> CGRect
    private let ctx: RenderContext
    private let inflight = DispatchSemaphore(value: 3)
    private let flakeBuffers: FrameBuffers
    private let spriteBuffers: FrameBuffers
    private let pileBuffers: FrameBuffers
    private let uniformBuffers: FrameBuffers
    private var layers = SceneLayers()
    private var frostTexture: MTLTexture?

    init(ctx: RenderContext, engine: EffectEngine, displayID: UInt32, displayFrame: @escaping () -> CGRect) {
        self.ctx = ctx
        self.engine = engine
        self.displayID = displayID
        self.displayFrame = displayFrame
        flakeBuffers = FrameBuffers(device: ctx.device)
        spriteBuffers = FrameBuffers(device: ctx.device)
        pileBuffers = FrameBuffers(device: ctx.device)
        uniformBuffers = FrameBuffers(device: ctx.device)
        super.init()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let engine else { return }
        let tickStart = CACurrentMediaTime()
        engine.tick(now: tickStart)
        let tickCost = CACurrentMediaTime() - tickStart
        guard let rpd = view.currentRenderPassDescriptor else { return }
        inflight.wait()
        let start = CACurrentMediaTime()

        let frame = displayFrame()
        let origin = SIMD2<Float>(Float(frame.minX), Float(frame.minY))
        let size = SIMD2<Float>(Float(frame.width), Float(frame.height))
        let view2 = Box(minX: origin.x, minY: origin.y, maxX: origin.x + size.x, maxY: origin.y + size.y)
        let world = engine.world
        let director = engine.director

        layers.reset()
        var builder = SceneBuilder(engine: engine, view: view2, atlas: ctx.atlas)
        builder.build(into: &layers)
        let tBuilt = CACurrentMediaTime()

        var uniforms = Uniforms(viewSize: size, origin: origin, time: Float(world.time.truncatingRemainder(dividingBy: 3600)),
                                alpha: engine.overlayAlpha, pxPerPt: Float(view.window?.backingScaleFactor ?? 2),
                                flakeFade: world.fade)
        if let o = director.hearthOrigin, director.fireLevel > 0.01 {
            uniforms.firePos = o + SIMD2(66, 40)
            uniforms.fireRadius = 300
            uniforms.fireIntensity = director.fireLevel * director.fireFlicker * director.hearthAlpha
        }
        uniforms.golden = director.golden

        // --- Pack. Flake buffer layout: [snow block: far ↑ … near ↓][objects][near FX][glows]
        let snowCap = world.particles.count
        let smallFlakes = layers.objectFlakes.count + layers.nearFlakes.count + layers.glows.count
        let flakeCount = snowCap + smallFlakes
        let spriteLayers = [layers.sky, layers.hearthBack, layers.flames, layers.hearthFront, layers.lights, layers.objectsBack, layers.objects]
        let spriteCount = spriteLayers.reduce(0) { $0 + $1.count }
        let flakeBuf = flakeBuffers.next(minLength: max(1, flakeCount) * MemoryLayout<FlakeInstance>.stride)
        let spriteBuf = spriteBuffers.next(minLength: max(1, spriteCount) * MemoryLayout<SpriteInstance>.stride)
        let pileBuf = pileBuffers.next(minLength: max(1, layers.piles.count) * MemoryLayout<PileVertex>.stride)
        let uniBuf = uniformBuffers.next(minLength: MemoryLayout<Uniforms>.stride)
        guard let flakeBuf, let spriteBuf, let pileBuf, let uniBuf else { inflight.signal(); return }
        let flakePtr = flakeBuf.contents().bindMemory(to: FlakeInstance.self, capacity: max(1, flakeCount))
        let snow = builder.writeSnow(into: flakePtr, capacity: snowCap)
        var cursor = snowCap
        var flakeRanges: [Range<Int>] = [0..<snow.far]
        for l in [layers.objectFlakes, layers.nearFlakes, layers.glows] {
            l.withUnsafeBytes { src in
                if src.count > 0 { (flakeBuf.contents() + cursor * MemoryLayout<FlakeInstance>.stride).copyMemory(from: src.baseAddress!, byteCount: src.count) }
            }
            flakeRanges.append(cursor..<(cursor + l.count)); cursor += l.count
        }
        let nearSnow = (snowCap - snow.near)..<snowCap
        var spriteRanges: [Range<Int>] = []
        cursor = 0
        for l in spriteLayers {
            l.withUnsafeBytes { src in
                if src.count > 0 { (spriteBuf.contents() + cursor * MemoryLayout<SpriteInstance>.stride).copyMemory(from: src.baseAddress!, byteCount: src.count) }
            }
            spriteRanges.append(cursor..<(cursor + l.count)); cursor += l.count
        }
        layers.piles.withUnsafeBytes { src in
            if src.count > 0 { pileBuf.contents().copyMemory(from: src.baseAddress!, byteCount: src.count) }
        }
        memcpy(uniBuf.contents(), &uniforms, MemoryLayout<Uniforms>.stride)
        let tPacked = CACurrentMediaTime()

        rpd.colorAttachments[0].loadAction = .clear
        rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        guard let cmd = ctx.queue.makeCommandBuffer(), let enc = cmd.makeRenderCommandEncoder(descriptor: rpd)
        else { inflight.signal(); return }

        func flakes(_ r: Range<Int>) {
            guard !r.isEmpty else { return }
            enc.setRenderPipelineState(ctx.flakePipeline)
            enc.setVertexBuffer(flakeBuf, offset: 0, index: 0)
            enc.setVertexBuffer(uniBuf, offset: 0, index: 1)
            enc.setFragmentBuffer(uniBuf, offset: 0, index: 1)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: r.count, baseInstance: r.lowerBound)
        }
        func sprites(_ r: Range<Int>, flame: Bool = false) {
            guard !r.isEmpty else { return }
            enc.setRenderPipelineState(flame ? ctx.flamePipeline : ctx.spritePipeline)
            enc.setVertexBuffer(spriteBuf, offset: 0, index: 0)
            enc.setVertexBuffer(uniBuf, offset: 0, index: 1)
            enc.setFragmentBuffer(uniBuf, offset: 0, index: 1)
            enc.setFragmentTexture(ctx.atlas.texture, index: 0)
            enc.setFragmentSamplerState(ctx.sampler, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: r.count, baseInstance: r.lowerBound)
        }

        flakes(flakeRanges[0])                  // far flakes
        sprites(spriteRanges[0])                // sky: the sleigh
        if !layers.piles.isEmpty {
            enc.setRenderPipelineState(ctx.pilePipeline)
            enc.setVertexBuffer(pileBuf, offset: 0, index: 0)
            enc.setVertexBuffer(uniBuf, offset: 0, index: 1)
            enc.setFragmentBuffer(uniBuf, offset: 0, index: 1)
            enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: layers.piles.count)
        }
        sprites(spriteRanges[1])                // hearth (stands in front of the snow)
        sprites(spriteRanges[2], flame: true)   // flames
        sprites(spriteRanges[3])                // logs and grate
        sprites(spriteRanges[4])                // window lights
        sprites(spriteRanges[5])                // things behind snowballs (arms)
        flakes(flakeRanges[1])                  // shadows, snowballs
        sprites(spriteRanges[6])                // accessories, presents, plough, props
        flakes(nearSnow)                        // near flakes
        flakes(flakeRanges[2])                  // effects (embers, smoke, sparkles…)
        flakes(flakeRanges[3])                  // light
        encodeFrost(enc, origin: origin, size: size)

        enc.endEncoding()
        if let drawable = view.currentDrawable { cmd.present(drawable) }
        let sem = inflight
        cmd.addCompletedHandler { _ in sem.signal() }
        cmd.commit()
        let end = CACurrentMediaTime()
        engine.recordStages(tick: tickCost, build: tBuilt - start, pack: tPacked - tBuilt, encode: end - tPacked)
        engine.recordFrame(cost: tickCost + (end - start), drawnInstances: flakeCount + spriteCount)
    }

    private func encodeFrost(_ enc: MTLRenderCommandEncoder, origin: SIMD2<Float>, size: SIMD2<Float>) {
        guard let engine, let layer = engine.director.frost[displayID], layer.state != .off else { return }
        var fresh = false
        if frostTexture == nil || frostTexture!.width != layer.cols || frostTexture!.height != layer.rows {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: layer.cols, height: layer.rows, mipmapped: false)
            d.usage = .shaderRead
            frostTexture = ctx.device.makeTexture(descriptor: d)
            fresh = true
        }
        guard let tex = frostTexture else { return }
        if layer.dirty || fresh {
            layer.markClean()
            // Rows are stored bottom-up (y = 0 at the bottom); texture row 0 is the top, so flip on upload.
            layer.cleared.withUnsafeBufferPointer { src in
                var flipped = [UInt8](repeating: 0, count: src.count)
                for r in 0..<layer.rows {
                    let from = r * layer.cols, to = (layer.rows - 1 - r) * layer.cols
                    for c in 0..<layer.cols { flipped[to + c] = src[from + c] }
                }
                flipped.withUnsafeBytes { b in
                    tex.replace(region: MTLRegionMake2D(0, 0, layer.cols, layer.rows), mipmapLevel: 0, withBytes: b.baseAddress!, bytesPerRow: layer.cols)
                }
            }
        }
        let now = engine.world.time
        var u = FrostUniforms(origin: origin, size: size, growth: layer.growth(at: now), thaw: layer.thawProgress(at: now),
                              time: Float(now.truncatingRemainder(dividingBy: 3600)), alpha: engine.overlayAlpha)
        enc.setRenderPipelineState(ctx.frostPipeline)
        enc.setVertexBytes(&u, length: MemoryLayout<FrostUniforms>.stride, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<FrostUniforms>.stride, index: 0)
        enc.setFragmentTexture(tex, index: 0)
        enc.setFragmentSamplerState(ctx.sampler, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
}
