// The physical sky shared by the outdoor places (see shaders/05_atmos.metal): three small lookup tables, made
// in the place's prepass, then bound for its shaders at fixed slots.
import Metal
import simd

struct AtmosU { var sun = V4(); var k = V4() }
struct AtmosS {
    var sun = V4()     // xyz toward the sun, w share of the sky that is physical (0 = the place's own)
    var k = V4()       // exposure, desaturation, haze distance scale, 0
    var sunT = V4()    // sunlight colour after the atmosphere, w sun disc brightness
    var tint = V4(1, 1, 1, 1)   // grade over the sky, w aerosol amount
}

final class Atmosphere {
    /// fragment slots the scenes read the sky from
    static let bufIndex = 10, skyIndex = 10, transIndex = 11
    /// JOURNEY_SKY=old draws every place with its original hand-made sky (for comparing)
    static let enabled = knobs["SKY"] != "old"

    private let gpu: GPU
    private let transPSO, msPSO, skyPSO: MTLRenderPipelineState
    let trans, ms, sky: MTLTexture
    private var madeFor: V2 = V2(-1, -1)   // (aerosol, ozone) the fixed tables were made with
    private var skyFor = V3()              // the sun the sky was made with
    private(set) var frame = AtmosS()

    init(gpu: GPU) throws {
        self.gpu = gpu
        func pso(_ fs: String) throws -> MTLRenderPipelineState {
            try gpu.pso("fsq_vs", fs, format: .rgba16Float, samples: 1, depth: false)
        }
        transPSO = try pso("atmos_trans_fs")
        msPSO = try pso("atmos_ms_fs")
        skyPSO = try pso("atmos_sky_fs")
        trans = gpu.tex(256, 64, .rgba16Float, [.shaderRead, .renderTarget], .private)
        ms = gpu.tex(32, 32, .rgba16Float, [.shaderRead, .renderTarget], .private)
        sky = gpu.tex(192, 96, .rgba16Float, [.shaderRead, .renderTarget], .private)
    }

    private func pass(_ cmd: MTLCommandBuffer, _ target: MTLTexture, _ pso: MTLRenderPipelineState,
                      _ u: AtmosU, _ inputs: [MTLTexture]) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setRenderPipelineState(pso)
        var u = u
        e.setFragmentBytes(&u, length: MemoryLayout<AtmosU>.stride, index: 0)
        for (i, t) in inputs.enumerated() { e.setFragmentTexture(t, index: i) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// Remakes the sky view for this sun (and the fixed tables when the air itself changed). `sun` points toward
    /// the sun, y up; `aerosol` 1 = a clear day, 3-6 = hazy, `ozone` 1 = normal.
    func update(_ cmd: MTLCommandBuffer, sun: V3, aerosol: Float, ozone: Float = 1, look: AtmosS) {
        var u = AtmosU(sun: V4(simd_normalize(sun), 0.25), k: V4(aerosol, ozone, 0.3, 0))
        let key = V2(aerosol, ozone)
        if simd_distance(key, madeFor) > 0.01 {
            pass(cmd, trans, transPSO, u, [])
            pass(cmd, ms, msPSO, u, [trans])
            madeFor = key; skyFor = V3()
        }
        u.k = V4(madeFor.x, madeFor.y, 0.3, 0)
        // (the sun goes this far in less than half a second: a step a tenth of what can be seen, even at dusk)
        let to = V3(u.sun.x, u.sun.y, u.sun.z)
        if simd_distance(to, skyFor) > 3e-5 { pass(cmd, sky, skyPSO, u, [trans, ms]); skyFor = to }
        frame = look
        frame.sun = V4(simd_normalize(sun), look.sun.w)
        frame.tint.w = madeFor.x
        frame.sunT = V4(sunLight, look.sunT.w)
    }

    /// the colour of direct sunlight for the last update's sun (see sunTransmittance)
    private(set) var sunLight = V3(repeating: 1)
    /// Call before `update` to know this frame's sunlight colour (it lights the place's objects too).
    func prepareSun(_ sun: V3, aerosol: Float) -> V3 {
        sunLight = Atmosphere.sunTransmittance(elevation: asinf(max(-1, min(1, simd_normalize(sun).y))), aerosol: aerosol)
        return sunLight
    }

    func bind(_ e: MTLRenderCommandEncoder) {
        var f = frame
        e.setFragmentBytes(&f, length: MemoryLayout<AtmosS>.stride, index: Atmosphere.bufIndex)
        e.setFragmentTexture(sky, index: Atmosphere.skyIndex)
        e.setFragmentTexture(trans, index: Atmosphere.transIndex)
        e.setVertexBytes(&f, length: MemoryLayout<AtmosS>.stride, index: Atmosphere.bufIndex)
        e.setVertexTexture(sky, index: Atmosphere.skyIndex)
    }

    func bind(_ e: MTLComputeCommandEncoder) {
        var f = frame
        e.setBytes(&f, length: MemoryLayout<AtmosS>.stride, index: Atmosphere.bufIndex)
        e.setTexture(sky, index: Atmosphere.skyIndex)
    }

    /// Sunlight left after crossing the atmosphere toward a sun at `elevation` radians, seen from the valley: the
    /// colour of direct light (white high up, gold low down, red at the horizon). Same air as the shaders.
    static func sunTransmittance(elevation: Float, aerosol: Float) -> V3 {
        let rg: Float = 6360, rt: Float = 6460, r = rg + 0.25
        let mu = sinf(elevation)
        let disc = r * r * (mu * mu - 1) + rt * rt
        guard disc > 0 else { return V3(repeating: 0) }
        let len = -r * mu + sqrtf(disc)
        let n = 64
        let dt = len / Float(n)
        var od = V3(repeating: 0)
        let ray = V3(5.802e-3, 13.558e-3, 33.1e-3), oz = V3(0.650e-3, 1.881e-3, 0.085e-3)
        for i in 0..<n {
            let t = (Float(i) + 0.5) * dt
            let h = sqrtf(r * r + t * t + 2 * r * mu * t) - rg
            if h < 0 { return V3(repeating: 0) }
            let dR = expf(-h / 8), dM = expf(-h / 1.2), dO = max(0, 1 - abs(h - 25) / 15)
            od += (ray * dR + V3(repeating: 4.44e-3 * dM * aerosol) + oz * dO) * dt
        }
        return V3(expf(-od.x), expf(-od.y), expf(-od.z))
    }
}
