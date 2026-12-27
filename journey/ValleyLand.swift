// The valley under the balloon (shaders/81_valley.metal): land painted once, by bearing and distance from the middle of the
// balloon's drift, and a mesh over it, drawn tile by tile where it is in view. The shadows of its ridges are worked out again
// little by little as the sun moves on, and each new picture of them melts into the last.
import Metal
import simd

/// The view and the light of the sky (struct CloudsU in shaders/80_clouds.metal).
struct CloudsU { var right = V4(), up = V4(), fwd = V4(), eye = V4(), light = V4(), lightCol = V4(), amb = V4(), hor = V4() }

struct ValleyU {
    var viewProj = matrix_identity_float4x4
    var eye = V4()         // where we are (m), w seconds
    var grid = V4()        // columns and rows of the mesh, texels a step, w how far the newer shadow picture has taken over
    var sun = V4()         // toward the sun or the moon, w how much of the evening there is
    var sunCol = V4()      // its colour, w night 0…1
    var season = V4()      // autumn, snow, blossom, dryness
    var weather = V4()     // wet, snow in the air, morning mist, breeze
    var bloom = V4()       // the blossom's colour, w lushness
    var day = V4()         // how far the sun is down for the valley, morning mist, the rainbow, how much of the clouds there is
    var balloon = V4()     // the balloon, w how dark its shadow is
    var whale = V4()       // the whale's middle, w its length
    var whaleWay = V4()    // the way it swims, w 1 while it is there
}

extension GPU {
    /// For what is laid over the land: src over what is there times `dst`.
    func valleyOver(_ v: String, _ f: String, src: MTLBlendFactor = .one, dst: MTLBlendFactor = .oneMinusSourceAlpha) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = lib.makeFunction(name: v); d.fragmentFunction = lib.makeFunction(name: f)
        d.rasterSampleCount = GPU.samples; d.depthAttachmentPixelFormat = GPU.depthFmt
        let c = d.colorAttachments[0]!
        c.pixelFormat = GPU.hdr; c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = src; c.destinationRGBBlendFactor = dst; c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        return try device.makeRenderPipelineState(descriptor: d)
    }
}

final class ValleyLand {
    private let gpu: GPU
    /// how high it is; what grows where; which way it faces; the valley floor; patterns that repeat; slow noise
    let height, cover, facing, ground, tiles, noise: MTLTexture
    /// where the sun reaches: the last picture and the one before
    private let sunlit: [MTLTexture]
    private var newer = 0
    /// the light of the sky and the colour of the distance (ValleyAir in the shaders)
    let air: MTLBuffer
    private let drawPSO: MTLRenderPipelineState, sunPSO, airPSO: MTLComputePipelineState
    private let ib: MTLBuffer, cols: Int, rows: Int
    private static let step = 4, across = 32, deep = 18, broad = 13

    /// A piece of the mesh: its triangles, and a ball round it.
    private struct Tile { var first: Int, count: Int, mid: V3, reach: Float }
    private var tiles3D: [Tile] = []

    static let r0: Float = 560, r1: Float = 36000, half: Float = 0.98
    /// how far the balloon flies up the valley, and how near the nearest ground is that it sees (m): valley_far in the shaders
    static let way: Float = 5200, close: Float = 1300
    static func far(_ v: Float) -> Float {
        let near = (way + close - r0) / close, rate = near + logf((r1 - way) / close)
        return v < near / rate ? r0 + close * rate * v : way + close * expf(rate * v - near)
    }
    static func place(_ u: Float, _ v: Float) -> V2 {
        let s = u * 2 - 1, b = half * (s + s * s * s)
        return V2(sinf(b), -cosf(b)) * far(v)
    }
    /// The river's middle: how far to the right it runs, `d` metres up the valley (valley_river in the shaders).
    static func river(_ d: Float) -> Float { bends(d) + 60 * sinf(0.0049 * d + 1) }
    /// its great bends only: the way the valley runs
    static func bends(_ d: Float) -> Float { d * 0.09 + (210 + 0.052 * d) * sinf(0.00150 * d - 0.53) }

    init(gpu: GPU, town: MTLBuffer) throws {
        self.gpu = gpu
        func kernel(_ n: String) throws -> MTLComputePipelineState {
            guard let f = gpu.lib.makeFunction(name: n) else { throw JourneyError(description: "missing \(n)") }
            return try gpu.device.makeComputePipelineState(function: f)
        }
        func picture(_ w: Int, _ h: Int, _ f: MTLPixelFormat, mips: Bool, layers: Int = 1) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: mips)
            if layers > 1 { d.textureType = .type2DArray; d.arrayLength = layers }
            d.usage = [.shaderRead, .shaderWrite]; d.storageMode = gpu.storage(.private)
            return gpu.device.makeTexture(descriptor: d)!
        }
        let w = 4096, h = 2304
        height = picture(w, h, .r32Float, mips: false)
        // (what covers the land is painted at full size and kept at half: its edges are broken up by the patterns anyway)
        let wide = picture(w, h, .rgba8Unorm, mips: true)
        cover = picture(w / 2, h / 2, .rgba8Unorm, mips: true); facing = picture(w, h, .rgba8Unorm, mips: true)
        ground = picture(4096, 4096, .rgba8Unorm, mips: true)
        tiles = picture(1024, 1024, .rgba8Unorm, mips: true, layers: 4); noise = picture(512, 512, .rgba8Unorm, mips: true)
        sunlit = (0..<2).map { _ in picture(w / 2, h / 2, .r8Unorm, mips: false) }
        air = gpu.device.makeBuffer(length: 67 * 16, options: .storageModePrivate)!
        drawPSO = try gpu.pso("valley_vs", "valley_fs"); sunPSO = try kernel("valley_sun_cs"); airPSO = try kernel("valley_air_cs")

        // the mesh, tile by tile
        cols = w / ValleyLand.step; rows = h / ValleyLand.step
        var idx: [UInt32] = []; idx.reserveCapacity(cols * rows * 6)
        let r = UInt32(cols + 1), tw = cols / ValleyLand.across, th = rows / ValleyLand.deep
        for tj in 0..<ValleyLand.deep { for ti in 0..<ValleyLand.across {
            let first = idx.count
            // (near us the ground is smooth and has trees on it: twice as coarse there, or most pixels would lie on an edge and be painted
            // twice; the first fine row takes only every second point of the edge they share, so no gap opens)
            let s = UInt32(tj < ValleyLand.broad ? 2 : 1)
            func at(_ i: UInt32, _ j: UInt32) -> UInt32 { j * r + (Int(j) == ValleyLand.broad * th ? i & ~1 : i) }
            for j in stride(from: UInt32(tj * th), to: UInt32((tj + 1) * th), by: Int(s)) { for i in stride(from: UInt32(ti * tw), to: UInt32((ti + 1) * tw), by: Int(s)) {
                idx += [at(i, j), at(i + s, j), at(i, j + s), at(i + s, j), at(i + s, j + s), at(i, j + s)]
            } }
            let u = [Float(ti), Float(ti + 1)].map { $0 / Float(ValleyLand.across) }, v = [Float(tj), Float(tj + 1)].map { $0 / Float(ValleyLand.deep) }
            var lo = V2(repeating: .infinity), hi = V2(repeating: -.infinity)
            for a in u + [(u[0] + u[1]) / 2] { for b in v { let q = ValleyLand.place(a, b); lo = simd_min(lo, q); hi = simd_max(hi, q) } }
            let far = simd_length((lo + hi) / 2), top: Float = far > 8000 ? 4600 : 600 + min(2300, far * 0.75), mid = V3((lo.x + hi.x) / 2, (590 + top) / 2, (lo.y + hi.y) / 2)
            tiles3D.append(Tile(first: first, count: idx.count - first, mid: mid, reach: simd_length(V3((hi.x - lo.x) / 2, (top - 590) / 2, (hi.y - lo.y) / 2)) * 1.02))
        } }
        ib = gpu.buf(idx)

        // painting it: one strip after another (as many as divide its width without a rest, or a gap stays between them)
        func paint(_ name: String, _ kernelName: String, _ pictures: [MTLTexture], pieces n: Int) throws {
            let p = try kernel(kernelName), t = pictures[pictures.count - 1]
            gpu.once(name, pieces: n) { cmd, k in
                guard let c = cmd.makeComputeCommandEncoder() else { return }
                c.setComputePipelineState(p)
                for (i, t) in pictures.enumerated() { c.setTexture(t, index: i) }
                c.setBuffer(town, offset: 0, index: 0)
                let layers = t.arrayLength, across = n / layers
                GPU.slice(c, from: SIMD3(UInt32(k % across * t.width / across), 0, UInt32(k / across)), MTLSize(width: t.width / across, height: t.height, depth: 1))
                c.endEncoding()
            }
        }
        try paint("valley shape", "valley_shape_cs", [height], pieces: 32)
        try paint("valley paint", "valley_paint_cs", [height, wide, facing], pieces: 32)
        try paint("valley floor", "valley_floor_cs", [height, ground], pieces: 128)
        try paint("valley patterns", "valley_tile_cs", [tiles], pieces: 16)
        try paint("valley noise", "valley_noise_cs", [noise], pieces: 1)
        let all = [wide, facing, ground, tiles, noise], cover = self.cover
        gpu.once("valley, smaller", pieces: all.count) { cmd, i in
            guard let b = cmd.makeBlitCommandEncoder() else { return }
            b.generateMipmaps(for: all[i])
            if i == 0 { b.copy(from: wide, sourceSlice: 0, sourceLevel: 1, to: cover, destinationSlice: 0, destinationLevel: 0, sliceCount: 1, levelCount: cover.mipmapLevelCount) }
            b.endEncoding()
        }
        if let to = knobs["HEIGHTS"] { dump(height, to) }
    }
    /// (testing: the heights as a file of floats, to try the ways of whatever flies against them)
    private func dump(_ t: MTLTexture, _ path: String) {
        guard let b = gpu.device.makeBuffer(length: t.width * t.height * 4, options: .storageModeShared), let cmd = gpu.queue.makeCommandBuffer(), let e = cmd.makeBlitCommandEncoder() else { return }
        e.copy(from: t, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: t.width, height: t.height, depth: 1), to: b, destinationOffset: 0, destinationBytesPerRow: t.width * 4, destinationBytesPerImage: b.length)
        e.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        try? Data(bytes: b.contents(), count: b.length).write(to: URL(fileURLWithPath: path))
    }

    // ---- the shadows of the ridges ------------------------------------------------------------------
    private static let slices = 48
    private var litFrom = V3(), coming = V3(), sliced = -1, taken: Float = 1, last: Float = 0
    /// A new light altogether (another hour, the moon for the sun): everything at once, on the way here if possible.
    func relight(_ dir: V3) {
        sliced = -1; taken = 1; litFrom = dir
        gpu.once("valley sun", pieces: 6) { cmd, k in shade(cmd, sunlit[newer], dir, k, of: 6) }
    }
    private func shade(_ cmd: MTLCommandBuffer, _ t: MTLTexture, _ dir: V3, _ k: Int, of n: Int) {
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        var L = V4(dir, 0)
        c.setComputePipelineState(sunPSO); c.setBytes(&L, length: 16, index: 0)
        c.setTexture(height, index: 0); c.setTexture(t, index: 1)
        let x0 = k * t.width / n, x1 = (k + 1) * t.width / n
        GPU.slice(c, from: SIMD3(UInt32(x0), 0, 0), MTLSize(width: x1 - x0, height: t.height, depth: 1))
        c.endEncoding()
    }
    /// Keeps the shadows with the light; returns how far the newer picture has taken over.
    private func follow(_ cmd: MTLCommandBuffer, _ dir: V3, t: Float) -> Float {
        let dt = max(0, min(t - last, 0.1)); last = t
        if simd_dot(dir, litFrom) < 0.9994 {                       // (2 degrees: nobody saw it move there)
            shade(cmd, sunlit[newer], dir, 0, of: 1)
            litFrom = dir; sliced = -1; taken = 1
        }
        if taken < 1 { taken = min(1, taken + dt / 24) }
        else if sliced < 0, simd_dot(dir, litFrom) < 0.999997 { sliced = 0; coming = dir }
        if sliced >= 0, dt > 0 {
            shade(cmd, sunlit[1 - newer], coming, sliced, of: ValleyLand.slices)
            sliced += 1
            if sliced == ValleyLand.slices { sliced = -1; newer = 1 - newer; litFrom = coming; taken = 0 }
        }
        return smooth(0, 1, taken)
    }

    /// Before the scene: the shadows,
    func follow(_ cmd: MTLCommandBuffer, _ u: inout ValleyU) {
        let took = follow(cmd, V3(u.sun.x, u.sun.y, u.sun.z), t: u.eye.w)
        u.grid = V4(Float(cols), Float(rows), Float(ValleyLand.step), took)
    }
    /// and the light of the sky, the colour of the distance.
    func prepare(_ c: MTLComputeCommandEncoder, _ u: inout ValleyU, sky: inout CloudsU, atmos: Atmosphere) {
        c.setComputePipelineState(airPSO)
        c.setBuffer(air, offset: 0, index: 0)
        c.setBytes(&sky, length: MemoryLayout<CloudsU>.stride, index: 2); c.setBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 3)
        atmos.bind(c)
        c.dispatchThreads(MTLSize(width: 64, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
    }
    /// The two pictures of the shadows, the older one first.
    var shadows: [MTLTexture] { [sunlit[1 - newer], sunlit[newer]] }

    func draw(_ e: MTLRenderCommandEncoder, _ u: inout ValleyU, cam: inout Cam, sky: inout CloudsU, atmos: Atmosphere) {
        e.setRenderPipelineState(drawPSO)
        e.setDepthStencilState(gpu.depthWrite); e.setCullMode(.none)
        e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 0); e.setVertexBuffer(air, offset: 0, index: 1)
        e.setVertexTexture(height, index: 0)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&sky, length: MemoryLayout<CloudsU>.stride, index: 2)
        e.setFragmentBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 3); e.setFragmentBuffer(air, offset: 0, index: 4)
        atmos.bind(e)
        for (i, t) in ([cover, facing] + shadows + [ground, noise, tiles, height]).enumerated() { e.setFragmentTexture(t, index: i) }
        let m = u.viewProj.transpose, planes = [m.columns.3 + m.columns.0, m.columns.3 - m.columns.0, m.columns.3 + m.columns.1, m.columns.3 - m.columns.1].map { $0 / simd_length(V3($0.x, $0.y, $0.z)) }
        for t in tiles3D where planes.allSatisfy({ simd_dot($0, V4(t.mid, 1)) > -t.reach }) {
            e.drawIndexedPrimitives(type: .triangle, indexCount: t.count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: t.first * 4)
        }
    }
}
