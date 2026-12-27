// Clawper — the paper hat it wears from the evening of 31 December to the end of New Year's Day (shaders/11_hat.metal): a cone of striped paper,
// a ruffle of crepe paper round its edge, a pompom of wool on top. It sits a little to one side, pressed into the felt.
import Metal
import simd

final class PartyHat {
    private let pso: MTLRenderPipelineState, vb: MTLBuffer, ib: MTLBuffer, count: Int, gpu: GPU
    /// where it sits on the body, and how it leans (the felt round it is a little darker there: mascot_fs)
    private static func seat(_ x: Float) -> M4 { translation(V3(x, 0.640, -0.01)) * rotZ(-x) * rotX(-0.07) }

    init(gpu: GPU) throws {
        self.gpu = gpu
        pso = try gpu.pso("hat_vs", "hat_fs")
        var v: [MVert] = [], idx: [UInt32] = []
        // rows of points round the axis, from below upwards; n: the slope of the outline (out, up)
        func turned(_ n: Int, _ rows: [(r: (Float) -> Float, y: (Float) -> Float, n: V2)], part: Float) {
            let base = UInt32(v.count), w = UInt32(n + 1)
            for row in rows {
                for i in 0...n {
                    let a = Float(i) / Float(n) * 2 * .pi, r = row.r(a), d = V3(cosf(a), 0, sinf(a))
                    v.append(MVert(pos: V4(d * r + V3(0, row.y(a), 0), part), nrm: V4(simd_normalize(d * row.n.x + V3(0, row.n.y, 0)), a)))
                }
            }
            for j in 0..<UInt32(rows.count - 1) {
                for i in 0..<UInt32(n) { let a = base + j * w + i; idx += [a, a + 1, a + w + 1, a, a + w + 1, a + w] }
            }
        }
        let R: Float = 0.132, H: Float = 0.30, thick: Float = 0.005, slope = simd_normalize(V2(H, R))
        // the paper: its inside, its edge, its outside
        let cone: [(Float, Float, V2)] = [(R - thick, 0.0, V2(-1, 0)), (R - thick, 0.0, V2(0, -1)), (R, 0.0, V2(0, -1))] + (0...6).map { let k = Float($0) / 6; return (mixf(R, 0.006, k), H * k, slope) }
        turned(72, cone.map { c in (r: { _ in c.0 }, y: { _ in c.1 }, n: c.2) }, part: 0)
        // the ruffle: a strip folded to and fro, standing out below and lying on above
        let folds: Float = 26
        func pleat(_ a: Float, _ s: Float) -> Float { 0.0085 * s * cosf(a * folds) + 0.0022 * s * sinf(a * 5 + 1) }
        let strip: [(Float, Float, Float, V2)] = [(0.002, 0.030, 0.0, V2(0.8, 0.6)), (0.011, 0.031, 0.5, V2(0.7, 0.7)), (0.018, 0.020, 0.85, V2(1, 0.2)), (0.023, 0.006, 1.0, V2(1, 0.1)), (0.024, -0.007, 1.15, V2(1, 0)), (0.012, -0.008, 0.6, V2(0, -1))]
        turned(260, strip.reversed().map { s in (r: { R - s.1 * R / H + s.0 + pleat($0, s.2) }, y: { s.1 + 0.0018 * s.2 * sinf($0 * folds) }, n: s.3) }, part: 1)
        // the pompom: a ball of short threads, each row of them a little different
        let ball: Float = 0.050
        turned(40, (0...22).map { j in
            let b = (Float(j) / 22 - 0.5) * .pi
            return (r: { a in (ball + 0.006 * (hash2i(Int32((a / (2 * .pi) * 40).rounded()) % 40, 70 + Int32(j)) - 0.5)) * cosf(b) },
                    y: { a in H + 0.012 + (ball + 0.006 * (hash2i(Int32((a / (2 * .pi) * 40).rounded()) % 40, 170 + Int32(j)) - 0.5)) * sinf(b) }, n: V2(cosf(b), sinf(b)))
        }, part: 2)
        vb = gpu.buf(v); ib = gpu.buf(idx); count = idx.count
    }

    /// (On the body as it was just drawn; its soil.w: how far to the side.)
    func draw(_ e: MTLRenderCommandEncoder, cam: inout Cam, on body: MascotU, rig: inout LightRig) {
        var u = body
        u.model = body.model * PartyHat.seat(body.soil.w)
        e.setRenderPipelineState(pso)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(vb, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<MascotU>.stride, index: 2)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<MascotU>.stride, index: 2)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)
    }
}
