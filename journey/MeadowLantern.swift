// The star lantern on its bamboo pole, up in the Christmas weeks (shaders/25_meadow_lantern.metal).
import Foundation
import Metal
import simd

private struct LampV { var pos: V4; var nrm: V4; var uv: V4 }
private struct LampU { var base = V4(), hang = V4(), turn = V4() }

final class MeadowLantern {
    private let pso: MTLRenderPipelineState
    private let vb: MTLBuffer
    private let count: Int
    private let gpu: GPU
    private static let foot = V2(-3.12, -8.7), footNarrow = V2(-0.35, -9.4), top: Float = 2.72, arm: Float = 0.62, cord: Float = 0.62
    private var base = V3()

    init(gpu: GPU) throws {
        self.gpu = gpu
        pso = try gpu.pso("meadow_lamp_vs", "meadow_lamp_fs")
        let v = MeadowLantern.build()
        vb = gpu.buf(v); count = v.count
    }

    /// Where it stands: on a tall narrow screen behind the mascot, else off to its left.
    func stand(narrow: Bool) {
        let f = narrow ? MeadowLantern.footNarrow : MeadowLantern.foot
        base = V3(f.x, MeadowWorld.height(f.x, f.y) - 0.05, f.y)
    }

    /// The swing at time t: the middle of the star, and how it hangs.
    private func hang(_ t: Float, wind: Float) -> (tie: V3, turn: V4, middle: V3) {
        let tie = base + V3(-MeadowLantern.arm, MeadowLantern.top - 0.03, 0)
        let twist = 0.34 * sinf(t * 0.23) + 0.12 * sinf(t * 0.61 + 1.3)
        let sway = V2(0.05 * wind + 0.035 * sinf(t * 2.1) * (0.4 + wind), 0.03 * sinf(t * 1.7 + 0.8))
        return (tie, V4(cosf(twist), sinf(twist), sway.x, sway.y), tie + V3(sway.x, -1, sway.y) * MeadowLantern.cord)
    }
    func middle(_ t: Float, wind: Float) -> V3 { hang(t, wind: wind).middle }

    /// (The caller has bound the camera, the lights, the season and the air.)
    func draw(_ e: MTLRenderCommandEncoder, t: Float, wind: Float) {
        let h = hang(t, wind: wind)
        var u = LampU(base: V4(base, 0), hang: V4(h.tie, MeadowLantern.cord), turn: h.turn)
        e.setRenderPipelineState(pso)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(vb, offset: 0, index: 0)
        e.setVertexBytes(&u, length: MemoryLayout<LampU>.stride, index: 2)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: count)
    }

    private static func build() -> [LampV] {
        var v: [LampV] = []
        // a tube along a few points
        func tube(_ pts: [V3], _ r0: Float, _ r1: Float) {
            let n = 9
            var along: Float = 0
            for i in 0..<(pts.count - 1) {
                let a = pts[i], b = pts[i + 1], d = simd_normalize(b - a), len = simd_distance(a, b)
                let x = simd_normalize(simd_cross(d, abs(d.y) < 0.9 ? V3(0, 1, 0) : V3(0, 0, 1))), y = simd_cross(d, x)
                let ra = r0 + (r1 - r0) * Float(i) / Float(pts.count - 1), rb = r0 + (r1 - r0) * Float(i + 1) / Float(pts.count - 1)
                func p(_ k: Int, _ end: Bool) -> LampV {
                    let g = Float(k) / Float(n), o = x * cosf(g * 2 * .pi) + y * sinf(g * 2 * .pi)
                    return LampV(pos: V4((end ? b : a) + o * (end ? rb : ra), 0), nrm: V4(o, 0), uv: V4(along + (end ? len : 0), g, 0, 0))
                }
                for k in 0..<n { v += [p(k, false), p(k + 1, false), p(k, true), p(k + 1, false), p(k + 1, true), p(k, true)] }
                along += len
            }
        }
        // the pole gives a little under the weight
        tube((0...8).map { let f = Float($0) / 8; return V3(-0.05 * f * f, (top + 0.10) * f, 0) }, 0.026, 0.018)
        tube([V3(0.10, top - 0.04, 0), V3(-0.25, top + 0.015, 0), V3(-arm - 0.05, top - 0.03, 0)], 0.014, 0.010)
        tube([V3(-0.03, top - 0.42, 0.012), V3(-0.33, top + 0.005, 0.012)], 0.009, 0.008)

        func line(_ a: V3, _ b: V3) {
            func p(_ q: V3, _ s: Float) -> LampV { LampV(pos: V4(q, 1), nrm: V4(0, 0, 1, 0), uv: V4(0, s, 0, 0)) }
            v += [p(a, -1), p(a, 1), p(b, -1), p(a, 1), p(b, 1), p(b, -1)]
        }
        let R: Float = 0.36, r: Float = 0.158, thick: Float = 0.085, mid = V3(0, -cord, 0)
        line(V3(0, 0, 0), mid + V3(0, R, 0))
        func at(_ a: Float, _ q: Float) -> V3 { mid + V3(sinf(a) * q, cosf(a) * q, 0) }
        for side in [Float(1), -1] {
            let c = mid + V3(0, 0, thick * side)
            for i in 0..<5 {
                let a = Float(i) / 5 * 2 * .pi, tip = at(a, R)
                for s in [Float(-1), 1] {
                    let notch = at(a + s * .pi / 5, r)
                    var n = simd_normalize(simd_cross(tip - c, notch - c))
                    if n.z * side < 0 { n = -n }
                    v += [LampV(pos: V4(c, 2), nrm: V4(n, 0), uv: V4(0, 0, 0, 0)), LampV(pos: V4(tip, 2), nrm: V4(n, 0), uv: V4(1, 0, 0, 0)),
                          LampV(pos: V4(notch, 2), nrm: V4(n, 0), uv: V4(0, 1, 0, 0))]
                }
            }
        }
        // tassels at the two lower points and between them: strips of cut paper
        var rng = Rng(411)
        for (k, a) in [Float(0.8 * .pi), 1.2 * .pi, .pi].enumerated() {
            let root = at(a, k == 2 ? r : R), long: Float = k == 2 ? 0.46 : 0.30
            for i in 0..<11 {
                let g = Float(i) / 11 * 2 * .pi, out = V3(cosf(g), 0, sinf(g)) * 0.016, len = long * (0.80 + 0.35 * rng.next())
                let across = V3(cosf(g * 2.3 + 0.4), 0, sinf(g * 2.3 + 0.4) * 0.5) * 0.0060, id = Float(k) * 9 + Float(i) * 0.7, tint = Float((i + k) % 3)
                func p(_ s: Float, _ w: Float) -> LampV {
                    LampV(pos: V4(root + out * (0.3 + min(s * 6, 1)) + V3(0, -s * len, 0) + across * w, 3), nrm: V4(0, 0, 1, id), uv: V4(0, w, tint, s * len))
                }
                let n = 16      // (fewer show as corners when the wind bends them)
                for j in 0..<n {
                    let s0 = Float(j) / Float(n), s1 = Float(j + 1) / Float(n)
                    v += [p(s0, -1), p(s0, 1), p(s1, -1), p(s0, 1), p(s1, 1), p(s1, -1)]
                }
            }
        }
        return v
    }
}
