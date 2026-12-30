// Clawper — the Forgotten Field: what the wide surfaces are painted with. A tile of soft vapour for clouds, mist and mottled ground, a tile of rice for the far
// carpet, and the outlines of the wooded hills behind the field, three of them, one behind the other.
import Metal
import simd

final class FieldAir {
    let vapour, grain, hills: MTLTexture
    /// the bearings the hills cover (radians to both sides), as in 86_field.metal
    static let round: Float = 1.95

    init(gpu: GPU) throws {
        func tile(_ w: Int, _ h: Int, _ fmt: MTLPixelFormat, _ kernel: String) throws -> MTLTexture {
            let t = gpu.lotusTex(w, h, fmt, [.shaderRead, .shaderWrite], mips: true), pso = try gpu.compute(kernel)
            gpu.once("the field's tile \(kernel)") { cmd, _ in
                if let c = cmd.makeComputeCommandEncoder() {
                    c.setComputePipelineState(pso); c.setTexture(t, index: 0)
                    c.dispatchThreads(MTLSize(width: w, height: h, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1)); c.endEncoding()
                }
                if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding() }
            }
            return t
        }
        vapour = try tile(512, 512, .rgba8Unorm, "field_vapour_cs"); grain = try tile(1024, 512, .rg8Unorm, "field_grain_cs")
        // how high each hill stands (radians over the horizon); the crowns of its trees make its outline
        let n = 8192
        hills = gpu.tex(n, 1, .rgba16Unorm, .shaderRead, .shared)
        func bump(_ a: Float, _ at: Float, _ wide: Float) -> Float { expf(-powf((a - at) / wide, 2)) }
        /// the heads of trees along a ridge, 0…1: of every size, one leaning over the next, their tops ragged (plain round ones look like a row of beads)
        func crowns(_ a: Float, _ many: Float, _ row: Int32) -> Float {
            let x = a * many, c = Int32(floorf(x)); var h: Float = 0
            for i in (c - 1)...(c + 1) { let size = 0.35 + 0.75 * hash2i(i, row), d = (x - Float(i) - hash2i(i, row + 50)) / size; if abs(d) < 1 { h = max(h, sqrtf(1 - d * d) * (0.3 + 0.7 * hash2i(i, row + 90))) } }
            return (h * 0.55 + 0.45 * vnoise(x * 2.3, Float(row) + 40) + 0.25 * vnoise(x * 5.9, Float(row) + 60)) * (0.10 + 1.3 * vnoise(x * 0.13, Float(row)))
        }
        let px = (0..<n).map { i -> SIMD4<UInt16> in
            let a = (Float(i) / Float(n - 1) * 2 - 1) * FieldAir.round
            let far = 0.046 + 0.016 * vnoise(a * 2.6 + 14, 1) + 0.010 * bump(a, 0.03, 0.06) + 0.030 * bump(a, 0.27, 0.075) + 0.044 * bump(a, 0.62, 0.20) + 0.012 * vnoise(a * 17, 2) + crowns(a, 260, 3) * 0.0026 + crowns(a, 520, 5) * 0.0016
            let mid = 0.032 + 0.016 * vnoise(a * 3.7 + 9, 3) + 0.018 * bump(a, 0.13, 0.07) + 0.040 * bump(a, 0.50, 0.15) + 0.016 * bump(a, -0.02, 0.06) + 0.006 * vnoise(a * 23, 4) + crowns(a, 170, 7) * 0.0044 + crowns(a, 330, 9) * 0.0026
            let near = 0.006 + 0.018 * vnoise(a * 5.3 + 21, 7) + 0.022 * bump(a, 0.40, 0.10) + 0.005 * vnoise(a * 31, 8) + crowns(a, 110, 11) * 0.0064 + crowns(a, 230, 13) * 0.0038
            return SIMD4<UInt16>(simd_clamp(V4(far, mid, near, 0), V4(), V4(repeating: 1)) * 65535)
        }
        px.withUnsafeBytes { hills.replace(region: MTLRegionMake2D(0, 0, n, 1), mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: n * 8) }
    }
}
