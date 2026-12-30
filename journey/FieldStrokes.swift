// Clawper — the Forgotten Field: the pointer and dragged windows stroke the rice like a hand. The moving air (Stir.swift) says where and which way; what it has
// laid over stays lying for a while and rises again in its own time. The track is kept as a small picture of the main screen: how far the green lies over at
// each spot, to the right and away from us. When leaves are wet, their drops fly off.
import Metal
import simd

final class FieldStrokes {
    private let gpu: GPU, layPSO: MTLComputePipelineState, dropPSO: MTLRenderPipelineState
    private var lay: [MTLTexture] = [], cur = 0, due: Float = 0, quiet: Float = 99, fresh = true
    private let none: MTLTexture
    static let rises: Float = 16                 // seconds until the last of a track is gone

    init(gpu: GPU) throws {
        self.gpu = gpu
        layPSO = try gpu.compute("field_lay_cs")
        dropPSO = try gpu.pso("field_drop_vs", "field_drop_fs", blend: .over)
        none = gpu.tex(1, 1, .rg16Float, .shaderRead, .shared)
        none.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt32(0)], bytesPerRow: 4)
    }
    /// some of the green still lies over
    var there: Bool { quiet < FieldStrokes.rises }
    /// how much of the track still counts: at its very end it fades, so that nothing snaps upright
    var much: Float { smooth(FieldStrokes.rises, FieldStrokes.rises - 5, quiet) }
    var track: MTLTexture { there && !lay.isEmpty ? lay[cur] : none }

    func step(dt: Float) { due = min(due + dt, 0.1); quiet = min(quiet + dt, 99) }

    /// Once per moment, however many screens there are.
    func update(_ cmd: MTLCommandBuffer, stir: Stir) {
        if stir.desk.alive { quiet = 0 }
        guard there else { fresh = true; due = 0; return }
        guard due > 0 else { return }
        if lay.isEmpty { lay = (0..<2).map { _ in gpu.tex(384, 216, .rgba16Float, [.shaderRead, .shaderWrite], .private) } }
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        stir.bind(c)
        var u = V4(due, fresh ? 0 : 1, stir.desk.alive ? 1 : 0, 0)
        c.setComputePipelineState(layPSO); c.setTexture(lay[cur], index: 0); c.setTexture(lay[1 - cur], index: 1); c.setBytes(&u, length: 16, index: 0)
        c.dispatchThreadgroups(MTLSize(width: 48, height: 27, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        c.endEncoding()
        cur = 1 - cur; due = 0; fresh = false
    }
    /// The drops that fly off wet leaves where they are being stroked.
    func drawDrops(_ e: MTLRenderCommandEncoder) {
        e.setRenderPipelineState(dropPSO); e.setDepthStencilState(gpu.depthRead)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 2600)
    }
}
