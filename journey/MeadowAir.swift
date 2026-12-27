// The meadow's air, worked out once a frame instead of at every pixel: the soft part of the sky (its gradient, glow and
// clouds have no detail finer than the clouds' own small texture), and the colour of the distance for every bearing.
import Metal
import simd

final class MeadowAir {
    /// the texture slots the meadow's shaders read these from
    static let skyIndex = 8, horizonIndex = 9
    private let gpu: GPU
    private let skyPSO, horizonPSO: MTLComputePipelineState
    private let horizon: MTLTexture
    /// one per size of screen, kept: screens take turns
    private var skies: [MTLTexture] = []
    private(set) var sky: MTLTexture?

    init(gpu: GPU) throws {
        self.gpu = gpu
        func pso(_ name: String) throws -> MTLComputePipelineState {
            guard let f = gpu.lib.makeFunction(name: name) else { throw JourneyError(description: "missing \(name)") }
            return try gpu.device.makeComputePipelineState(function: f)
        }
        skyPSO = try pso("meadow_sky_cs")
        horizonPSO = try pso("meadow_horizon_cs")
        horizon = gpu.tex(512, 1, .rgba16Float, [.shaderRead, .shaderWrite], .private)
    }

    /// `clouds`: this frame's volumetric clouds (a 1x1 stand-in: the shader paints its own). The caller has bound the sky tables.
    func update(_ c: MTLComputeCommandEncoder, cam: inout Cam, size: V2, clouds: MTLTexture) {
        c.setBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        c.setTexture(horizon, index: MeadowAir.horizonIndex)
        c.setComputePipelineState(horizonPSO)
        c.dispatchThreads(MTLSize(width: horizon.width, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))

        let own = clouds.width <= 1
        let w = own ? max(8, Int(size.x) / 4) : clouds.width, h = own ? max(8, Int(size.y) / 4) : clouds.height
        let t: MTLTexture
        if let have = skies.first(where: { $0.width == w && $0.height == h }) { t = have } else {
            if skies.count >= 4 { skies.removeFirst() }
            t = gpu.tex(w, h, .rgba16Float, [.shaderRead, .shaderWrite], .private)
            skies.append(t)
        }
        sky = t
        c.setComputePipelineState(skyPSO)
        c.setTexture(t, index: 0)
        c.setTexture(clouds, index: VClouds.texIndex)
        c.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
    }

    func bind(_ e: MTLRenderCommandEncoder) {
        e.setFragmentTexture(sky, index: MeadowAir.skyIndex)
        e.setFragmentTexture(horizon, index: MeadowAir.horizonIndex)
        e.setVertexTexture(horizon, index: MeadowAir.horizonIndex)
    }
}
