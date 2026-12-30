// Clawper — the Forgotten Field: the lie of the land. One sheet of rice from our feet to the edge of the jungle. The banks between the old panes have sunk into
// it and show only as darker lanes, a little askew. Everything that grows asks here how high it may stand; under it lies a dark ground that rises, further off,
// to just below the tips, so that the green is closed.
import Metal
import simd

enum FieldLand {
    /// How far a spot is from the outline of the car on the ground (below 0: under it).
    static func hull(_ p: V2) -> Float { let q = inCar(p); return simd_length(V2(max(0, abs(q.x) - 1.72), max(0, abs(q.y) - 0.55))) - 0.36 }
    /// The spot in the car's own space (x to its tail, y to its left side).
    static func inCar(_ p: V2) -> V2 { let q = FieldPlan.car.inverse * V4(p.x, 0, p.y, 1); return V2(q.x, q.z) }

    /// Old banks and foot tracks: from where to where, how wide.
    private static let lanes: [(a: V2, b: V2, half: Float)] = [(V2(3.4, -4.4), V2(46, -61), 0.28), (V2(4.5, -12), V2(50, -92), 0.32), (V2(-22, 6), V2(14, -58), 0.36), (V2(-30, -20), V2(60, -34), 0.32), (V2(-20, -47), V2(70, -70), 0.6), (V2(-14, -84), V2(80, -92), 0.9)]
    /// How much of a lane a spot is, 0…1.
    static func lane(_ p: V2) -> Float {
        let g = p + (V2(vnoise(p.x * 0.23 + 3, p.y * 0.23), vnoise(p.x * 0.23, p.y * 0.23 + 40)) - 0.5) * 0.8
        var k: Float = 0
        for l in lanes {
            let d = l.b - l.a, t = simd_dot(g - l.a, d) / simd_length_squared(d)
            if t < -0.01 || t > 1 { continue }
            k = max(k, smooth(2.0, 0.5, simd_distance(g, l.a + d * t) / l.half) * smooth(-0.10, 0.26, vnoise(p.x * 0.35 + 8, p.y * 0.35 + 70)))
        }
        return k
    }
    /// How high the green stands at a spot (m).
    static func tall(_ p: V2) -> Float {
        var h = 0.43 + 0.20 * vnoise(p.x * 0.19 + 5, p.y * 0.19 + 11) + 0.10 * (vnoise(p.x * 0.85 + 31, p.y * 0.85) - 0.5) + 0.16 * smooth(0.74, 0.90, vnoise(p.x * 0.42 + 90, p.y * 0.42 + 17))
        h *= 1 - 0.78 * lane(p)
        // toward the wood it gives way in bays, where ferns and shrubs have stepped out into it
        let out = wood(p)
        if out < 6 { h *= 1 - 0.55 * smooth(6, 0.5, out) * smooth(0.36, 0.62, vnoise(p.x * 0.42 + 21, p.y * 0.42 + 33)) }
        // on our side of the car it is lower, so that the car is seen; behind it the tips look over its edge
        let q = inCar(p), d = hull(p)
        if d < 2.6 {
            let ours = max(smooth(-0.2, 0.5, q.y), smooth(-1.7, -2.2, q.x))
            // (it lies over the sill in single high tufts, never as a hedge; the wheels stay free of them)
            let over = 0.27 * smooth(0.46, 0.80, vnoise(p.x * 1.5 + 4, p.y * 1.5 + 9)) * smooth(0.9, 0.1, d) * smooth(0.36, 0.62, min(abs(q.x + 1.28), abs(q.x - 1.28)))
            let low = mixf(0.33, 0.50, smooth(0.1, 1.5, d)) + 0.10 * (vnoise(p.x * 1.9, p.y * 1.9 + 6) - 0.5) + over
            h = mixf(mixf(max(h, 0.60), h, smooth(0.3, 1.8, d)), min(h, low), ours * smooth(2.6, 1.9, d))
        }
        return h
    }
    /// The strip before the bumper, 0…1: low and leafy, as if trodden, so that the car's face shows; to the sides it rises again.
    static func trodden(_ p: V2) -> Float { let q = inCar(p); return smooth(-1.60, -1.92, q.x) * smooth(1.45, 1.0, abs(q.y)) * smooth(-3.35, -2.85, q.x) }
    /// How far it still is to the wood, straight away from our eye (m).
    static func wood(_ p: V2) -> Float { let q = p - V2(FieldPlan.eye.x, FieldPlan.eye.z); return edge(atan2f(q.x, -q.y)) - simd_length(q) }
    /// Along the wood it runs wild: how much higher single tufts stand there (m).
    static func rim(_ p: V2) -> Float { let d = wood(p); return d < 9 ? (0.85 + 0.9 * smooth(45, 90, simd_distance(p, V2(FieldPlan.eye.x, FieldPlan.eye.z)))) * smooth(9, 1, d) * smooth(0.50, 0.85, vnoise(p.x * 0.55 + 3, p.y * 0.55 + 61)) : 0 }
    /// The way a tuft leans (radians, x to z) and how far: neighbours lean together, as bundles do.
    static func lean(_ p: V2) -> (way: Float, much: Float) { (4 * .pi * vnoise(p.x * 1.15 + 40, p.y * 1.15 + 8), 0.06 + 0.26 * smooth(0.35, 0.95, vnoise(p.x * 1.7 + 2, p.y * 1.7 + 77))) }
    /// Where broad leaves and creepers have the upper hand, 0…1: at the front wheel and in patches in front.
    static func broad(_ p: V2) -> Float { max(smooth(0.95, 0.35, simd_distance(p, wheel)), 0.9 * smooth(0.56, 0.78, vnoise(p.x * 1.1 + 61, p.y * 1.1 + 23)) * smooth(7, 5, simd_distance(p, V2(FieldPlan.eye.x, FieldPlan.eye.z)))) }
    private static let wheel: V2 = { let w = FieldPlan.world(V3(-1.28, 0, 1.15)); return V2(w.x, w.z) }()
    /// How much of what stands there is weeds instead of rice, 0…1: round the car, and in the wild front on the left.
    static func weedy(_ p: V2) -> Float {
        let patch = vnoise(p.x * 0.75 + 14, p.y * 0.75 + 55)
        // (further to the left, where only a second screen looks, they stand in patches among the rice, with no line where they end)
        let side = smooth(-2.6, -4.6, p.x), front = p.y + side * 5.0 * (vnoise(p.x * 0.42 + 33, p.y * 0.42 + 9) - 0.5), wild = mixf(1, 0.85 * smooth(0.34, 0.72, vnoise(p.x * 0.62 + 71, p.y * 0.62 + 27)), side)
        return clamp01(max(0.80 * smooth(1.9, 0.15, hull(p)), 0.95 * wild * smooth(0.9, -0.9, p.x) * smooth(-0.2 - 1.5 * side, 1.2 + 2.0 * side, front)) + 0.55 * (patch - 0.5) * smooth(9, 5, simd_length(p - V2(FieldPlan.eye.x, FieldPlan.eye.z))))
    }

    /// How far away the jungle begins at a bearing (radians to the right of straight ahead): near on the left and running away from us, farther on the right, open between.
    /// `out`: the same line, this much nearer to us (m).
    static func edge(_ b: Float, out: Float = 0) -> Float {
        if b < 0.02 {
            // (a straight line past us)
            let a = V2(-24.5, 38.5) * (1 - out / 35.34), d = V2(20.5, 62), n = V2(sinf(b), cosf(b)), t = (a.x * d.y - a.y * d.x) / (n.x * d.y - n.y * d.x)
            return t > 0 ? min(t, 112 - out) : 112 - out
        }
        return (b < 0.24 ? 190 : mixf(124, 74, smooth(0.30, 1.35, b))) - out
    }

    /// How yellow the green is at a spot, 0…1, in wide patches and smaller ones.
    static func hue(_ p: V2) -> Float { 0.58 * vnoise(p.x * 0.13 + 70, p.y * 0.13 + 12) + 0.42 * vnoise(p.x * 0.55 + 7, p.y * 0.55 + 2) }
}

/// struct FieldGroundV in the shaders: w the hue of the green there; the bearing and the distance from the middle of the view, how close the wood is 0…1, how much of a lane it is.
private struct FieldGroundV { var at = V4(), n = V4() }

/// The dark ground under the plants, and further off the closed sheet of their leaves.
final class FieldGround {
    private let gpu: GPU, pso: MTLRenderPipelineState
    private let vb, ib: MTLBuffer, count: Int

    init(gpu: GPU) throws {
        self.gpu = gpu
        pso = try gpu.pso("field_ground_vs", "field_ground_fs")
        let eye = V2(FieldPlan.eye.x, FieldPlan.eye.z), n = 260
        var rings: [Float] = [1.2], v: [FieldGroundV] = [], idx: [UInt32] = []
        while rings.last! < 300 { rings.append(rings.last! * 1.028 + 0.02) }
        var rows = [[FieldGroundV]](repeating: [], count: rings.count)
        rows.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let out = p
            DispatchQueue.concurrentPerform(iterations: rings.count) { j in
                let d = rings[j]
                out[j] = (0...n).map { i in
                    let b = (Float(i) / Float(n) * 2 - 1) * 1.85, q = eye + V2(sinf(b), -cosf(b)) * d, h = FieldLand.tall(q)
                    return FieldGroundV(at: V4(q.x, h * mixf(0.62 * smooth(7, 15, d), 0.86, smooth(24, 70, d)), q.y, FieldLand.hue(q)), n: V4(b, d, smooth(7, 0, FieldLand.edge(b) - d), FieldLand.lane(q)))
                }
            }
        }
        for r in rows { v += r }
        for j in 0..<UInt32(rings.count - 1) { for i in 0..<UInt32(n) { let a = j * UInt32(n + 1) + i, b = a + UInt32(n + 1); idx += [a, a + 1, b, a + 1, b + 1, b] } }
        vb = gpu.buf(v); ib = gpu.buf(idx); count = idx.count
    }
    func draw(_ e: MTLRenderCommandEncoder, grain: MTLTexture) {
        e.setRenderPipelineState(pso); e.setFragmentTexture(grain, index: 8); e.setVertexBuffer(vb, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)
    }
}
