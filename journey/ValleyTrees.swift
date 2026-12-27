// The trees of the valley (shaders/82_valley_trees.metal): grown from a few rules into eight shapes, each in three finenesses,
// planted once on the graphics chip, and picked out again each frame for what the camera sees.
import Metal
import simd

final class ValleyTrees {
    private struct Shape { var p = V4(), n = V4() }                // p: in shares of the height, w how open to the sky; n: outward, w 1 the trunk
    private struct Call { var indices: UInt32 = 0, instances: UInt32 = 0, first: UInt32 = 0, base: Int32 = 0, start: UInt32 = 0 }
    private struct Rank { var planes: (V4, V4, V4, V4), room, first: SIMD4<UInt32> }
    private struct Fineness { var verts = 0, start = 0, first = 0, indices = 0 }

    private let gpu: GPU
    private let rankPSO, blankPSO: MTLComputePipelineState, treePSO, castPSO: MTLRenderPipelineState
    private let shapes, ib, castIB, crowns, casts, calls, blank, many: MTLBuffer
    private let trees: MTLBuffer
    private var fine: [Fineness] = []
    private static let kinds = 8
    /// room for all trees along the flight, and for how many of each fineness are in view at once (JOURNEY_COUNT=1 prints how many there are)
    private static let room = 420_000, seen = [18_000, 40_000, 60_000], shadows = 12_000

    init(gpu: GPU, land: ValleyLand, town: MTLBuffer) throws {
        self.gpu = gpu
        func kernel(_ n: String) throws -> MTLComputePipelineState {
            guard let f = gpu.lib.makeFunction(name: n) else { throw JourneyError(description: "missing \(n)") }
            return try gpu.device.makeComputePipelineState(function: f)
        }
        rankPSO = try kernel("valley_rank_cs"); blankPSO = try kernel("valley_blank_cs"); treePSO = try gpu.pso("valley_tree_vs", "valley_tree_fs")
        castPSO = try gpu.valleyOver("valley_cast_vs", "valley_cast_fs", src: .zero, dst: .sourceColor)        // (it only darkens what is there)

        var v: [Shape] = [], idx: [UInt32] = []
        for rings in [[1, 6, 11, 14, 14], [1, 5, 8, 9], [1, 5, 6]] { fine.append(ValleyTrees.grow(rings, &v, &idx)) }
        shapes = gpu.buf(v); ib = gpu.buf(idx)
        func room(_ n: Int, _ size: Int) -> MTLBuffer { gpu.device.makeBuffer(length: n * size, options: .storageModePrivate)! }
        trees = room(ValleyTrees.room, 32)
        crowns = room(ValleyTrees.seen.reduce(0, +), 64); casts = room(ValleyTrees.shadows, 32); calls = room(4, 20); many = room(4, 4)
        blank = gpu.buf(fine.map { Call(indices: UInt32($0.indices), first: UInt32($0.first)) } + [Call(indices: 6)])
        castIB = gpu.buf([0, 1, 2, 2, 1, 3] as [UInt32])

        let plant = try kernel("valley_plant_cs"), cells = 1120, deep = 1620, pieces = 112
        var way = (1...8).map { V4(Flight.at(Float($0) / 8), 0) }
        gpu.once("valley trees", pieces: pieces) { cmd, k in
            if k == 0, let b = cmd.makeBlitCommandEncoder() { b.fill(buffer: many, range: 0..<16, value: 0); b.endEncoding() }
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            c.setComputePipelineState(plant)
            for (i, t) in [land.height, land.cover, land.facing, land.noise].enumerated() { c.setTexture(t, index: i) }
            c.setBuffer(trees, offset: 0, index: 0); c.setBytes(&way, length: 128, index: 1)
            c.setBuffer(many, offset: 0, index: 3); c.setBuffer(town, offset: 0, index: 5)
            var room = SIMD4<UInt32>(UInt32(ValleyTrees.room), 0, 0, 0)
            c.setBytes(&room, length: 16, index: 4)
            GPU.slice(c, from: SIMD3(UInt32(k * cells / pieces), 0, 0), MTLSize(width: cells / pieces, height: deep, depth: 1))
            c.endEncoding()
        }
    }

    // ---- shapes -----------------------------------------------------------------------------------
    /// Is this point (in shares of the height) inside the crown? Broad crowns are heaps of leaves round a middle, firs are tiers.
    private static func inside(_ kind: Int, _ p: V3, _ heaps: [V4]) -> Bool {
        if kind == 4 || kind == 5 {
            guard p.y > 0.05, p.y < 1 else { return false }
            let tier = (1 - p.y) * (kind == 4 ? 6.5 : 5), a = atan2f(p.x, p.z), saw = tier - tier.rounded(.down)
            let r = (kind == 4 ? 0.205 : 0.25) * powf(1 - p.y, 0.85) * (0.74 + 0.40 * saw) * (1 + 0.16 * sinf(a * 5 + tier.rounded(.down) * 2.4) + 0.10 * sinf(a * 9 + 1.3 * tier.rounded(.down)))
            return simd_length(V2(p.x, p.z)) < r + 0.006
        }
        return heaps.contains { simd_length_squared(p - V3($0.x, $0.y, $0.z)) < $0.w * $0.w }
    }
    private static func heaps(_ kind: Int) -> [V4] {
        var out: [V4] = []; let k = Int32(kind)
        func r(_ i: Int32, _ s: Int32) -> Float { hash2i(i * 31 + k * 977, s) }
        // (middle, half width, half height, how big the heaps are, how many)
        let c: (y: Float, w: Float, h: Float, size: Float, n: Int32) = kind == 6 ? (0.70, 0.27, 0.20, 0.13, 15) : kind == 7 ? (0.42, 0.52, 0.42, 0.26, 10) : (0.57, 0.36, 0.33, 0.185, 17)
        out.append(V4(0, c.y, 0, min(c.w, c.h) * 0.86))
        for i in 0..<c.n {
            let y = 1 - 1.55 * (Float(i) + 0.5) / Float(c.n), a = Float(i) * 2.39996 + r(i, 3) * 0.8, s = sqrtf(max(0, 1 - y * y)), q = c.size * (0.75 + 0.5 * r(i, 5)), out1 = 0.78 + 0.28 * r(i, 7)
            out.append(V4(cosf(a) * s * c.w * out1, c.y + y * c.h * out1, sinf(a) * s * c.w * out1, q))
        }
        return out
    }
    /// All shapes with these rings of corners round the way to the viewer (who looks down on them a little), and the trunk.
    private static func grow(_ rings: [Int], _ v: inout [Shape], _ idx: inout [UInt32]) -> Fineness {
        var f = Fineness(verts: 0, start: v.count, first: idx.count, indices: 0)
        let tilt: Float = 0.33, reach: Float = 1.86, trunk = rings.count > 3
        var starts: [Int] = [], n = 0
        for r in rings { starts.append(n); n += r }
        let crown = n; if trunk { n += 6 }
        f.verts = n
        for kind in 0..<kinds {
            let H = heaps(kind), middle = V3(0, kind == 4 || kind == 5 ? 0.34 : kind == 6 ? 0.70 : kind == 7 ? 0.42 : 0.57, 0)
            func at(_ a: Float, _ b: Float) -> V3 {                        // a: from the way to the viewer, b: round it
                let q = V3(sinf(a) * cosf(b), sinf(a) * sinf(b), cosf(a)), d = V3(q.x, q.y * cosf(tilt) + q.z * sinf(tilt), q.z * cosf(tilt) - q.y * sinf(tilt))
                var lo: Float = 0.02, hi: Float = 1
                while hi > lo + 0.05, !inside(kind, middle + d * hi, H) { hi -= 0.04 }
                lo = hi; hi += 0.04
                for _ in 0..<9 { let m = (lo + hi) / 2; if inside(kind, middle + d * m, H) { lo = m } else { hi = m } }
                return middle + d * lo
            }
            for (j, r) in rings.enumerated() { for i in 0..<r {
                let a = reach * powf(Float(j) / Float(rings.count - 1), 0.92), b = (Float(i) + (j % 2 == 0 ? 0 : 0.5)) / Float(r) * 2 * .pi, e: Float = 0.10
                let p = at(max(a, 0.001), b)
                var m = simd_cross(at(a + e, b) - at(max(a - e, 0.001), b), at(max(a, 0.05), b + e / max(sinf(a), 0.2)) - at(max(a, 0.05), b - e / max(sinf(a), 0.2)))
                let out = simd_normalize((p - middle) * V3(1, kind == 4 || kind == 5 ? 0.35 : 1, 1))
                m = simd_length(m) < 1e-6 ? out : simd_normalize(m); if simd_dot(m, out) < 0 { m = -m }
                // hollows between the heaps get less of the sky
                let round = [(Float(0.35), Float(0)), (-0.35, 0), (0, 0.35), (0, -0.35)].map { simd_length(at(max(a + $0.0, 0.001), b + $0.1 / max(sinf(a), 0.3)) - middle) }.reduce(0, +) / 4
                v.append(Shape(p: V4(p, clamp01(0.85 + 3.2 * (simd_length(p - middle) - round))), n: V4(simd_normalize(m * 0.75 + out * 0.45), 0)))
            } }
            if trunk { for j in 0..<2 { for i in 0..<3 {
                let a = (Float(i) - 1) * 1.45, w: Float = (kind == 7 ? 0.0 : 0.026) * (j == 0 ? 1.3 : 0.8)
                v.append(Shape(p: V4(sinf(a) * w, j == 0 ? 0 : middle.y, cosf(a) * w, 0.6), n: V4(sinf(a), 0, cosf(a), 1)))
            } } }
        }
        // the net between the rings: each step goes round the one that lies behind
        for j in 0..<(rings.count - 1) {
            let a = rings[j], b = rings[j + 1]; var i = 0, k = 0
            func inner(_ i: Int) -> UInt32 { UInt32(starts[j] + i % a) }
            func outer(_ k: Int) -> UInt32 { UInt32(starts[j + 1] + k % b) }
            if a == 1 { for k in 0..<b { idx += [inner(0), outer(k), outer(k + 1)] }; continue }
            let ha: Float = j % 2 == 0 ? 0 : 0.5, hb: Float = (j + 1) % 2 == 0 ? 0 : 0.5
            while i < a || k < b {
                if k >= b || (i < a && (Float(i) + 1 + ha) / Float(a) < (Float(k) + 1 + hb) / Float(b)) { idx += [inner(i), outer(k), inner(i + 1)]; i += 1 } else { idx += [inner(i), outer(k), outer(k + 1)]; k += 1 }
            }
        }
        if trunk { for i in 0..<2 { let a = UInt32(crown + i); idx += [a, a + 1, a + 3, a + 1, a + 4, a + 3] } }
        f.indices = idx.count - f.first
        return f
    }

    // ---- each frame -------------------------------------------------------------------------------
    func prepare(_ c: MTLComputeCommandEncoder, _ u: inout ValleyU, land: ValleyLand) {
        c.setComputePipelineState(blankPSO)
        c.setBuffer(blank, offset: 0, index: 0); c.setBuffer(calls, offset: 0, index: 1)
        c.dispatchThreads(MTLSize(width: 20, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 20, height: 1, depth: 1))
        let m = u.viewProj.transpose, P = [m.columns.3 + m.columns.0, m.columns.3 - m.columns.0, m.columns.3 + m.columns.1, m.columns.3 - m.columns.1].map { $0 / simd_length(V3($0.x, $0.y, $0.z)) }
        c.setComputePipelineState(rankPSO)
        c.setBuffer(crowns, offset: 0, index: 1); c.setBuffer(calls, offset: 0, index: 2)
        c.setBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 3); c.setBuffer(land.air, offset: 0, index: 4)
        c.setBuffer(casts, offset: 0, index: 6); c.setBuffer(many, offset: 0, index: 8)
        for (i, t) in (land.shadows + [land.noise]).enumerated() { c.setTexture(t, index: i) }
        let s = ValleyTrees.seen.map { UInt32($0) }
        var r = Rank(planes: (P[0], P[1], P[2], P[3]), room: SIMD4(s[0], s[1], s[2], UInt32(ValleyTrees.shadows)), first: SIMD4(0, s[0], s[0] + s[1], 0))
        c.setBuffer(trees, offset: 0, index: 0); c.setBytes(&r, length: MemoryLayout<Rank>.stride, index: 5)
        c.dispatchThreads(MTLSize(width: ValleyTrees.room, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
    }
    /// (testing)
    func count(_ cmd: MTLCommandBuffer) {
        if knobs.has("COUNT"), let b = cmd.makeBlitCommandEncoder(), let out = gpu.device.makeBuffer(length: 96, options: .storageModeShared) {
            b.copy(from: calls, sourceOffset: 0, to: out, destinationOffset: 0, size: 80); b.copy(from: many, sourceOffset: 0, to: out, destinationOffset: 80, size: 16); b.endEncoding()
            cmd.addCompletedHandler { _ in let p = out.contents().assumingMemoryBound(to: UInt32.self); print("trees: \(p[20]) of \(ValleyTrees.room), in view \(p[1]) \(p[6]) \(p[11]) of \(ValleyTrees.seen), shadows \(p[16])") }
        }
    }

    /// The crowns; the caller has bound the light of the land (sky 2, ValleyU 3, air 4, patterns 6).
    func draw(_ e: MTLRenderCommandEncoder, _ u: inout ValleyU) {
        e.setRenderPipelineState(treePSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBuffer(shapes, offset: 0, index: 0); e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 1)
        var first = 0
        for (k, f) in fine.enumerated() {
            var per = SIMD2<UInt32>(UInt32(f.verts), UInt32(f.start))
            e.setVertexBytes(&per, length: 8, index: 3)
            e.setVertexBuffer(crowns, offset: first * 64, index: 2); first += ValleyTrees.seen[k]
            e.drawIndexedPrimitives(type: .triangle, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0, indirectBuffer: calls, indirectBufferOffset: k * 20)
        }
    }
    /// Their shadows, after everything solid.
    func drawShadows(_ e: MTLRenderCommandEncoder, _ u: inout ValleyU, land: ValleyLand) {
        e.setRenderPipelineState(castPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 1); e.setVertexBuffer(casts, offset: 0, index: 2)
        e.setVertexTexture(land.height, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexType: .uint32, indexBuffer: castIB, indexBufferOffset: 0, indirectBuffer: calls, indirectBufferOffset: 60)
    }
}
