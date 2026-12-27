// The country round the meadow's hill (shaders/22_meadow_land.metal): walked over once at start-up into a strip of the
// horizon that says what is there, which way it faces and how far off it is; and the ground of the hill itself.
import Metal
import simd

final class MeadowLand {
    private let gpu: GPU
    private let groundPSO: MTLRenderPipelineState
    private let groundVB, groundIB: MTLBuffer
    private let groundCount: Int
    let what: MTLTexture
    private let facing: MTLTexture

    init(gpu: GPU) throws {
        self.gpu = gpu
        groundPSO = try gpu.pso("meadow_ground_vs", "meadow_ground_fs")
        let g = MeadowLand.ground()
        groundVB = gpu.buf(g.0); groundIB = gpu.buf(g.1); groundCount = g.1.count

        let w = 8192, h = 640, parts = 8
        func strip(_ w: Int, _ h: Int, mip: Bool) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: mip)
            d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
            guard let t = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "no memory for the land") }
            return t
        }
        what = try strip(w, h, mip: true); facing = try strip(w, h, mip: true)
        let walk = try gpu.meadowCompute("meadow_land_cs"), fold = try gpu.meadowCompute("meadow_land_fold")
        // walked at twice the size, a strip at a time, and folded together for clean edges
        let a = try strip(w * 2 / parts, h * 2, mip: false), b = try strip(w * 2 / parts, h * 2, mip: false)
        gpu.once("meadow land", pieces: parts) { cmd, k in
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            var u = V4(Float(k * w * 2 / parts), Float(w * 2), MeadowWorld.eye.y, 0)
            c.setBytes(&u, length: 16, index: 0)
            for (i, t) in [a, b, what, facing].enumerated() { c.setTexture(t, index: i) }
            c.setComputePipelineState(walk)
            c.dispatchThreads(MTLSize(width: a.width, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            c.setComputePipelineState(fold)
            c.dispatchThreads(MTLSize(width: w / parts, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            c.endEncoding()
            if k == parts - 1, let m = cmd.makeBlitCommandEncoder() { m.generateMipmaps(for: what); m.generateMipmaps(for: facing); m.endEncoding() }
        }
    }

    /// The hill: rings round us, fine close by.
    private static func ground() -> ([TVert], [UInt32]) {
        let rings = 84, spokes = 150
        var v: [TVert] = []
        for j in 0..<rings {
            let r = 0.15 + 78 * powf(Float(j) / Float(rings - 1), 2.4)
            for i in 0..<spokes {
                let a = (Float(i) / Float(spokes - 1) * 2 - 1) * 2.05
                let x = sinf(a) * r, z = -cosf(a) * r, e: Float = 0.08
                let nx = MeadowWorld.height(x - e, z) - MeadowWorld.height(x + e, z)
                let nz = MeadowWorld.height(x, z - e) - MeadowWorld.height(x, z + e)
                v.append(TVert(pos: V4(x, MeadowWorld.height(x, z), z, 1), nrm: V4(simd_normalize(V3(nx, 2 * e, nz)), 0)))
            }
        }
        var idx: [UInt32] = []
        for j in 0..<(rings - 1) {
            for i in 0..<(spokes - 1) {
                let a = UInt32(j * spokes + i), b = a + 1, c = a + UInt32(spokes), d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
        return (v, idx)
    }

    /// (The caller has bound the camera, the lights and the season.)
    func drawGround(_ e: MTLRenderCommandEncoder) {
        e.setRenderPipelineState(groundPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(groundVB, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: groundCount, indexType: .uint32, indexBuffer: groundIB, indexBufferOffset: 0)
    }

    func bind(_ e: MTLRenderCommandEncoder) {
        e.setFragmentTexture(what, index: 4)
        e.setFragmentTexture(facing, index: 5)
    }
}
