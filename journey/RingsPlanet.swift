// Clawper — the planet of the rings, its clouds painted once for a visit, and the lanes of the rings: how closely packed and what colour at every
// distance from the planet. Shaders: 34_rings.metal.
import Metal
import simd

/// struct RingsPaint in the shaders.
private struct RingsPaint { var seed = V4(), belt = (V4(), V4(), V4(), V4()), storm = (V4(), V4(), V4(), V4(), V4(), V4()), look = V4(1, 0, 0, 0) }

final class RingsPlanet {
    private let gpu: GPU
    private let bakePSO: MTLRenderPipelineState
    let clouds, lanes: MTLTexture
    private static let steps = 8192
    /// how closely packed the rings are, from the inner edge to the outer
    private(set) var dense: [Float] = []
    private(set) var inner: Float = 0, outer: Float = 1

    init(gpu: GPU, quality: Quality) throws {
        self.gpu = gpu
        bakePSO = try gpu.pso("fsq_vs", "rings_planet_bake_fs", format: .rgba8Unorm_srgb, samples: 1, depth: false)
        func picture(_ w: Int, _ h: Int, _ f: MTLPixelFormat, _ u: MTLTextureUsage, _ s: MTLStorageMode) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: true)
            d.usage = u; d.storageMode = s
            return gpu.device.makeTexture(descriptor: d)!
        }
        let w = quality == .low ? 2560 : 5120
        clouds = picture(w, w / 20 * 9, .rgba8Unorm_srgb, [.renderTarget, .shaderRead], .private)
        lanes = picture(RingsPlanet.steps, 1, .rgba16Unorm, [.shaderRead], gpu.apple ? .shared : .managed)
    }

    /// Paints the clouds of this visit's planet. gentle: while something else is on screen.
    func paint(_ v: Visit, gentle: Bool) {
        var b = RingsPaint()
        b.seed = V4(v.r(60) * 6, v.r(61) * 6, v.r(62) * 6, 0)
        // cream, ochre, grey-blue: from the dark belts to the pale zones, and the haze over the pole
        let kinds: [(V3, V3, V3, V3)] = [
            (V3(0.205, 0.130, 0.072), V3(0.350, 0.255, 0.155), V3(0.480, 0.410, 0.300), V3(0.200, 0.240, 0.265)),
            (V3(0.180, 0.135, 0.095), V3(0.330, 0.270, 0.190), V3(0.460, 0.420, 0.340), V3(0.170, 0.225, 0.270)),
            (V3(0.215, 0.115, 0.060), V3(0.365, 0.235, 0.130), V3(0.485, 0.385, 0.260), V3(0.230, 0.235, 0.235)),
            (V3(0.120, 0.140, 0.155), V3(0.235, 0.255, 0.260), V3(0.430, 0.415, 0.375), V3(0.255, 0.185, 0.120)),
        ]
        let k = kinds[v.pick(63, kinds.count)]
        b.belt = (V4(k.0, 0), V4(k.1, 0), V4(k.2, 0), V4(k.3, 0))
        var rng = Rng(v.seed ^ 0x57)
        func storm(_ lat: Float, _ size: Float, _ way: Float) -> V4 { let a = rng.range(0, 2 * .pi); return V4(cosf(lat) * cosf(a), sinf(lat), cosf(lat) * sinf(a), size * way) }
        b.storm = (storm(rng.range(0.20, 0.45), rng.range(0.085, 0.13), 1), storm(rng.range(0.15, 0.6), rng.range(0.04, 0.07), -1), storm(rng.range(0.3, 0.7), rng.range(0.035, 0.06), 1),
                   storm(rng.range(0.5, 0.9), 0.05, 1), storm(rng.range(0.12, 0.3), 0.035, -1), storm(rng.range(0.7, 1.0), 0.045, 1))
        b.look.x = 0.85 + 0.4 * v.r(64)
        // the belts from pole to pole: broad ones, fine ones, and where they are grey
        let belts = gpu.buf((0..<4096).map { i -> V4 in
            let s = Float(i) / 4094 * 2.04 - 1.02
            return V4(0.5 + 0.5 * sinf(s * 21 + b.seed.x * 6 + 1.6 * sinf(s * 7 + b.seed.y)), vnoise(s * 46 + b.seed.z * 9, 0.5) * 0.6 + vnoise(s * 118, 3.5) * 0.4, smooth(0.40, 0.92, vnoise(s * 12 + b.seed.y * 5, 9.5)), 0)
        })
        let strips = 96, h = clouds.height
        gpu.once("planet", pieces: strips, gentle: gentle) { cmd, s in
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = clouds
            rp.colorAttachments[0].loadAction = s == 0 ? .dontCare : .load
            rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                e.setScissorRect(MTLScissorRect(x: 0, y: s * h / strips, width: clouds.width, height: (s + 1) * h / strips - s * h / strips))
                e.setRenderPipelineState(bakePSO)
                e.setFragmentBytes(&b, length: MemoryLayout<RingsPaint>.stride, index: 0)
                e.setFragmentBuffer(belts, offset: 0, index: 1)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
            if s == strips - 1, let c = cmd.makeBlitCommandEncoder() { c.generateMipmaps(for: clouds); c.endEncoding() }
        }
    }

    /// What part of the rings we are in.
    enum Part { case dense, thin, edge }
    /// Lays out the lanes. `ours`: how far we are from the planet's middle; `gap`: how far in from us the moon's gap begins and how wide it is (m).
    func lay(_ v: Visit, inner: Float, outer: Float, ours: Float, part: Part, gap: (from: Float, wide: Float)) {
        self.inner = inner; self.outer = outer
        let n = RingsPlanet.steps, s = v.r(70) * 90
        func line(_ x: Float, _ salt: Float) -> Float { vnoise(x + s, salt) }
        var gaps: [(at: Float, wide: Float)] = [(ours - gap.from - gap.wide / 2, gap.wide / 2)]
        var rng = Rng(v.seed ^ 0x91)
        gaps.append((inner + (outer - inner) * 0.60 + rng.range(-3, 3), 4.5))                      // the wide one, seen from afar
        for _ in 0..<5 { let r = rng.range(inner + 8, outer - 4); if abs(r - ours) > 26 { gaps.append((r, rng.range(0.5, 1.6))) } }
        var level = [V4](repeating: V4(), count: n)
        dense = (0..<n).map { i in
            let r = inner + (outer - inner) * (Float(i) + 0.5) / Float(n), off = r - ours
            var d = 0.30 + 0.75 * line(r / 23, 1.5) + 0.34 * (line(r / 9.0, 2.5) - 0.5)
            // lanes, finer and finer
            d += 0.46 * (line(r / 3.4, 3.5) - 0.5) + 0.42 * (line(r / 1.25, 4.5) - 0.5) + 0.32 * (line(r / 0.47, 5.5) - 0.5) + 0.20 * (line(r / 0.17, 6.5) - 0.5)
            let here = expf(-off * off / 500), want: Float = part == .dense ? 0.72 : part == .thin ? 0.42 : 0.64
            d = mixf(d, want + (d - 0.66) * 0.85, here)
            d = max(0.03, min(1, d))
            for g in gaps { d *= smooth(0.0, 0.10 + g.wide * 0.02, abs(r - g.at) - g.wide) }
            d *= smooth(0, 5, r - inner) * smooth(0, 0.8, outer - r)
            let warm = clamp01(0.5 + 1.3 * (line(r / 15, 11.5) - 0.5) + 0.7 * (line(r / 2.2, 12.5) - 0.5)), pale = 0.80 + 0.40 * line(r / 6, 13.5)
            let c = simd_mix(V3(0.365, 0.390, 0.410), V3(0.430, 0.395, 0.345), V3(repeating: warm)) * pale
            level[i] = V4(c, d)
            return d
        }
        // (the picture and its smaller copies: a blit would do it, but this is one line of pixels)
        var w = n
        for l in 0..<lanes.mipmapLevelCount {
            let px = level.map { SIMD4<UInt16>(simd_clamp($0, V4(), V4(repeating: 1)) * 65535, rounding: .toNearestOrAwayFromZero) }
            px.withUnsafeBytes { lanes.replace(region: MTLRegionMake2D(0, 0, w, 1), mipmapLevel: l, withBytes: $0.baseAddress!, bytesPerRow: w * 8) }
            guard w > 1 else { break }
            w /= 2
            level = (0..<w).map { (level[$0 * 2] + level[$0 * 2 + 1]) * 0.5 }
        }
    }
    /// how closely packed the rings are at a distance from our own lane
    func packed(_ off: Float, ours: Float) -> Float {
        let x = (off + ours - inner) / (outer - inner) * Float(RingsPlanet.steps)
        guard x >= 0, x < Float(RingsPlanet.steps) else { return 0 }
        return dense[Int(x)]
    }
}
