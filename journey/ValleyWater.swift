// Waterfalls, their spray, and the morning mist (shaders/84_valley_water.metal).
import Metal
import simd

final class ValleyWater {
    private let gpu: GPU, ways: MTLBuffer
    private let fallPSO, sprayPSO, mistPSO: MTLRenderPipelineState
    private static let points = 80
    /// where each brook leaves its hanging valley (x, z), how wide it is (m), a number of its own; then how far it falls and where a
    /// ledge breaks it (m from the lip). The places were looked for in the height map: cliffs that drop straight down as we see them.
    private static let falls = [V4(1944, -6942, 13, 0.13), V4(690, 262, 424, 0), V4(-2364, -4598, 7, 0.57), V4(310, 158, 0, 0), V4(1689, -7016, 6, 0.81), V4(520, 196, 0, 0)]

    init(gpu: GPU, land: ValleyLand) throws {
        self.gpu = gpu
        fallPSO = try gpu.valleyOver("valley_fall_vs", "valley_fall_fs")
        sprayPSO = try gpu.valleyOver("valley_spray_vs", "valley_spray_fs")
        mistPSO = try gpu.valleyOver("valley_mist_vs", "valley_mist_fs")
        let n = ValleyWater.falls.count / 2, ways = gpu.device.makeBuffer(length: n * ValleyWater.points * 16, options: .storageModePrivate)!
        self.ways = ways
        guard let f = gpu.lib.makeFunction(name: "valley_fall_cs") else { throw JourneyError(description: "missing valley_fall_cs") }
        let p = try gpu.device.makeComputePipelineState(function: f)
        gpu.once("valley falls", pieces: 1) { cmd, _ in
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            c.setComputePipelineState(p); c.setTexture(land.height, index: 0)
            c.setBytes(ValleyWater.falls, length: n * 32, index: 0); c.setBuffer(ways, offset: 0, index: 1)
            c.dispatchThreads(MTLSize(width: n, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: n, height: 1, depth: 1))
            c.endEncoding()
        }
    }

    /// After everything solid; the caller has bound the light of the land (sky 2, ValleyU 3, air 4, shadows 2 and 3, noise 5, heights 7).
    func draw(_ e: MTLRenderCommandEncoder, _ u: inout ValleyU, land: ValleyLand) {
        let n = ValleyWater.falls.count / 2
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 1); e.setVertexBuffer(ways, offset: 0, index: 2); e.setVertexBuffer(land.air, offset: 0, index: 3)
        e.setVertexBytes(ValleyWater.falls, length: n * 32, index: 4)
        e.setFragmentBytes(ValleyWater.falls, length: n * 32, index: 6)
        for (i, t) in (land.shadows + [land.noise, land.facing]).enumerated() { e.setVertexTexture(t, index: i) }
        e.setRenderPipelineState(fallPSO)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: ValleyWater.points * 2, instanceCount: n)
        e.setRenderPipelineState(sprayPSO)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n * 6)
        guard u.day.y > 0.01 else { return }
        e.setRenderPipelineState(mistPSO)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 98, instanceCount: u.day.y > 0.5 ? 6 : 4)
    }
}
