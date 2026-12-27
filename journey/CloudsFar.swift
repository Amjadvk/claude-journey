// A goose, one metre and a bit across (its place in the skein and its wingbeat are worked out in shaders/84_valley_life.metal;
// the kites are cut from the same mesh).
import Metal
import simd

final class CloudsGeese {
    let vb, ib: MTLBuffer
    let count: Int
    init(gpu: GPU) {
        var v: [MVert] = [], idx: [UInt32] = []
        // the body: a spindle with a long neck stretched forward
        let line: [(x: Float, r: Float, y: Float)] = [(-0.44, 0.012, 0.02), (-0.32, 0.050, 0.01), (-0.12, 0.092, 0), (0.08, 0.088, 0), (0.22, 0.050, 0.01),
                                                      (0.34, 0.026, 0.03), (0.50, 0.021, 0.04), (0.56, 0.032, 0.045), (0.62, 0.022, 0.04), (0.70, 0.004, 0.03)]
        let ring = 10
        for l in line { for i in 0..<ring {
            let a = Float(i) / Float(ring) * 2 * .pi, n = V3(0, sinf(a), cosf(a))
            v.append(MVert(pos: V4(l.x, l.y + n.y * l.r, n.z * l.r, 0), nrm: V4(n, 0)))
        } }
        for j in 0..<(line.count - 1) { for i in 0..<ring {
            let a = UInt32(j * ring + i), b = UInt32(j * ring + (i + 1) % ring), r = UInt32(ring)
            idx += [a, a + r, b, b, a + r, b + r]
        } }
        // the wings: broad at the shoulder, bent at the wrist, fingers at the tip
        let wing: [(z: Float, front: Float, back: Float)] = [(0.05, 0.12, -0.16), (0.22, 0.15, -0.17), (0.42, 0.17, -0.13), (0.60, 0.11, -0.12), (0.78, 0.01, -0.13), (0.92, -0.09, -0.16)]
        for side in [Float(1), -1] {
            let base = UInt32(v.count)
            for w in wing { for (k, x) in [w.front, (w.front + w.back) / 2, w.back].enumerated() {
                v.append(MVert(pos: V4(x, k == 1 ? 0.045 : 0.03, w.z * side, 1), nrm: V4(0, 1, 0, 0)))
            } }
            for j in 0..<UInt32(wing.count - 1) { for k in 0..<UInt32(2) {
                let a = base + j * 3 + k
                idx += [a, a + 3, a + 1, a + 1, a + 3, a + 4]
            } }
        }
        vb = gpu.buf(v); ib = gpu.buf(idx); count = idx.count
    }
}
