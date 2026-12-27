// The boulder the mascot sits on, and the stones beside it (shaders/23_meadow_rock.metal): broken along planes, split by a few
// cracks, layered in ledges, with moss swelling in its hollows. The shape is worked out once at start-up.
import Foundation
import Metal
import simd

struct MeadowRockU { var model = matrix_identity_float4x4; var seat = V4(); var info = V4(1, 1, 1, 0); var pose = V4(1, 0, 0, 0); var feet = (V4(), V4(), V4(), V4()); var hips = (V4(), V4(), V4(), V4()) }

final class MeadowRock {
    private struct Mesh { let vb, ib: MTLBuffer; let count: Int; let verts: [TVert] }
    private let pso: MTLRenderPipelineState
    private let gpu: GPU
    private let boulder, stone: Mesh
    private let pictures: MTLTexture
    private let model: M4
    /// the height of the boulder's top where the mascot stands
    let top: Float
    /// its top round there, read off the mesh: x the height, y how mossy, one a centimetre
    private var relief: [V2] = []
    private static let cells = 100
    private static var corner: V2 { MeadowWorld.rockXZ + V2(0.04, 0.16) - V2(repeating: Float(cells) * 0.005) }
    /// the stone beside it: where, how far it reaches
    static let stones: [(at: V2, r: Float, turn: Float)] = [
        (V2(-2.18, -3.92), 0.27, 0.4),
    ]
    /// Whether nothing grows here: k = 1 at the stone's edge, less inside.
    static func covers(_ x: Float, _ z: Float, _ k: Float) -> Bool {
        let q = V2((x - MeadowWorld.rockXZ.x) / MeadowWorld.rockR.x, (z - MeadowWorld.rockXZ.y) / MeadowWorld.rockR.y)
        if simd_length_squared(q) < k * k { return true }
        return stones.contains { simd_distance_squared($0.at, V2(x, z)) < $0.r * $0.r * k * k * 0.8 }
    }

    init(gpu: GPU) throws {
        self.gpu = gpu
        pso = try gpu.pso("meadow_rock_vs", "meadow_rock_fs")
        boulder = MeadowRock.shape(gpu, detail: 6, seed: 3.7, size: V3(1.02, 0.50, 0.84), flat: 0.86, seat: V2(-0.02, 0.21))
        stone = MeadowRock.shape(gpu, detail: 4, seed: 9.2, size: V3(1.0, 0.72, 0.85), flat: 1.2)
        let at = MeadowWorld.rockXZ
        model = translation(V3(at.x, MeadowWorld.height(at.x, at.y) + 0.05, at.y)) * rotY(0.32)
        var t: Float = -10
        for v in boulder.verts where abs(v.pos.x) < 0.24 && abs(v.pos.z - 0.1) < 0.22 { t = max(t, (model * V4(v.pos.x, v.pos.y, v.pos.z, 1)).y) }
        top = t
        relief = MeadowRock.relief(boulder, model, t)

        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1024, height: 1024, mipmapped: true)
        d.textureType = .type2DArray; d.arrayLength = 3
        d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
        guard let p = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "no stone") }
        pictures = p
        let bake = try gpu.meadowCompute("meadow_stone_bake")
        gpu.once("meadow stone", pieces: 3) { cmd, k in
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            c.setComputePipelineState(bake)
            c.setTexture(p, index: 0)
            GPU.slice(c, from: SIMD3(0, 0, UInt32(k)), MTLSize(width: 1024, height: 1024, depth: 1))
            c.endEncoding()
            if k == 2, let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: p); b.endEncoding() }
        }
    }

    private static func relief(_ mesh: Mesh, _ model: M4, _ top: Float) -> [V2] {
        let n = cells, c = corner
        var sum = [V3](repeating: V3(), count: n * n)
        for v in mesh.verts where v.nrm.y > 0.2 {
            let w = model * V4(v.pos.x, v.pos.y, v.pos.z, 1), p = (V2(w.x, w.z) - c) * 100
            guard p.x > -2, p.y > -2, p.x < Float(n) + 2, p.y < Float(n) + 2 else { continue }
            for y in max(0, Int(p.y) - 1)..<max(1, min(n, Int(p.y) + 3)) {
                for x in max(0, Int(p.x) - 1)..<max(1, min(n, Int(p.x) + 3)) {
                    let k = max(0, 1 - simd_distance_squared(V2(Float(x), Float(y)), p) / 3.2)
                    sum[y * n + x] += V3(w.y, v.pos.w, 1) * (k * k)
                }
            }
        }
        return sum.map { $0.z > 1e-4 ? V2($0.x, $0.y) / $0.z : V2(top - 0.03, 0) }
    }
    /// What a foot finds at a spot: how high the stone is, and how high the moss comes up round it.
    func ground(_ at: V2) -> (h: Float, soil: Float) {
        let n = MeadowRock.cells, p = simd_clamp((at - MeadowRock.corner) * 100, V2(), V2(repeating: Float(n) - 1.01)), x = Int(p.x), y = Int(p.y), f = p - V2(Float(x), Float(y))
        let a = relief[y * n + x] * (1 - f.x) + relief[y * n + x + 1] * f.x, b = relief[(y + 1) * n + x] * (1 - f.x) + relief[(y + 1) * n + x + 1] * f.x, r = a * (1 - f.y) + b * f.y
        return (r.x, 0.0065 * smooth(0.36, 0.56, r.y))
    }

    /// `at`: the mascot, `low`: how far it has sat down, `sitting`: how much of it is there. The caller has bound the camera, the lights, the season and the air.
    func draw(_ e: MTLRenderCommandEncoder, at p: Pose, low: Float, sitting: Float) {
        let seat = p.pos
        e.setRenderPipelineState(pso)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back)
        e.setFrontFacing(.counterClockwise)
        e.setFragmentTexture(pictures, index: 0)
        func one(_ m: Mesh, _ u: MeadowRockU) {
            var u = u
            e.setVertexBuffer(m.vb, offset: 0, index: 0)
            e.setVertexBytes(&u, length: MemoryLayout<MeadowRockU>.stride, index: 2)
            e.setFragmentBytes(&u, length: MemoryLayout<MeadowRockU>.stride, index: 2)
            e.drawIndexedPrimitives(type: .triangle, indexCount: m.count, indexType: .uint32, indexBuffer: m.ib, indexBufferOffset: 0)
        }
        // the legs, as the shared mascot shader draws them: from the hip to just above the sole, and how thick
        func hip(_ i: Int) -> V4 { p.model * V4(Stance.hip[i], Stance.hipUp, 0, 1) }
        func foot(_ i: Int) -> V4 {
            let a = p.legPitch[i], b = p.legSwing[i], l = Stance.reach * p.legLong[i] - (p.ground[i].w > 1 ? 0.048 * (p.ground[i].w - 1) : 0.03)
            let f = p.model * V4(Stance.hip[i] + l * cosf(a) * sinf(b), Stance.hipUp - l * cosf(a) * cosf(b), l * sinf(a), 1)
            return V4(f.x, f.y, f.z, (0.062 + 0.006 * max(0, p.ground[i].w - 1)) * p.scale)
        }
        one(boulder, MeadowRockU(model: model, seat: V4(seat, sitting), info: V4(1.25, 1, 1, MeadowWorld.height(MeadowWorld.rockXZ.x, MeadowWorld.rockXZ.y)), pose: V4(cosf(p.yaw), sinf(p.yaw), low, 0.31),
                                 feet: (foot(0), foot(1), foot(2), foot(3)), hips: (hip(0), hip(1), hip(2), hip(3))))
        for s in MeadowRock.stones {
            let m = translation(V3(s.at.x, MeadowWorld.height(s.at.x, s.at.y) + s.r * 0.30, s.at.y)) * rotY(s.turn) * scaling(V3(repeating: s.r))
            one(stone, MeadowRockU(model: m, seat: V4(seat, 0), info: V4(1.25 * s.r * 1.4, 0.75, 1.06, MeadowWorld.height(s.at.x, s.at.y)), pose: V4(1, 0, 0, 0.20)))
        }
        e.setCullMode(.none)
    }

    /// A stone: a ball cut by planes, then worn. Verts carry how mossy (pos.w) and how open to the sky (nrm.w) they are.
    private static func shape(_ gpu: GPU, detail: Int, seed: Float, size: V3, flat: Float, seat: V2? = nil) -> Mesh {
        var (pts, tris) = ball(detail)
        let n = pts.count
        var rng = Rng(UInt64(seed * 1000))
        var cuts: [(V3, Float)] = [(simd_normalize(V3(0.06, 1, 0.10)), flat)]
        for i in 0..<15 {
            let a = Float(i) * 2.39996 + rng.range(-0.5, 0.5), up = rng.range(-0.35, 0.62)
            cuts.append((simd_normalize(V3(cosf(a), up, sinf(a))), rng.range(0.80, 1.0)))
        }
        let splits: [(V3, Float)] = [(simd_normalize(V3(0.90, 0.15, 0.55)), 0.30), (simd_normalize(V3(-0.55, 0.30, 0.85)), 0.42), (simd_normalize(V3(0.30, 0.95, 0.12)), 0.02)]
        func each(_ f: @escaping (Int) -> Void) { DispatchQueue.concurrentPerform(iterations: 16) { b in for i in (b * n / 16)..<((b + 1) * n / 16) { f(i) } } }
        pts.withUnsafeMutableBufferPointer { p in
            nonisolated(unsafe) let p = p
            each { i in
                let d = p[i]
                let warp = V3(fbm3(d * 1.9 + seed, 3), fbm3(d * 1.9 + seed + 17, 3), fbm3(d * 1.9 + seed + 31, 3)) - 0.5
                let w = simd_normalize(d + warp * 0.34)
                // the nearest plane cuts it off; where two meet the edge is chipped, not sharp
                var a: Float = 1.12, b: Float = 1.12
                for c in cuts { let k = simd_dot(w, c.0); if k > 0.08 { let r = c.1 / k; if r < a { b = a; a = r } else if r < b { b = r } } }
                let edge = 1 - smooth(0, 0.12, b - a)
                var r = a - 0.045 * edge * (0.35 + 1.1 * vnoise3(d * 9 + seed))
                r += 0.075 * (fbm3(d * 3.1 + seed * 2, 4) - 0.5)
                // ledges: the layers it was laid down in, worn back between
                let lay = (d.y * r + 0.12 * d.x + 0.10 * (fbm3(d * 2.3 + 50, 3) - 0.5)) * 8.5
                let f = lay - lay.rounded(.down)
                if detail > 5 { r -= 0.032 * smooth(0.45, 0.80, f) * (1 - smooth(0.82, 1.0, f)) * smooth(0.35, 0.6, vnoise3(d * 2.7 + 5)) * (1 - smooth(0.75, 0.95, d.y)) }
                // cracks right through it
                for s in splits {
                    let q = abs(simd_dot(d * r, s.0) - s.1 + 0.16 * (fbm3(d * 4.2 + s.1 * 40, 3) - 0.5))
                    r -= 0.060 * (1 - smooth(0.004, 0.034, q)) * smooth(0.30, 0.50, vnoise3(d * 1.7 + s.1 * 90))
                }
                r += 0.020 * (fbm3(d * 13 + seed, 3) - 0.5)
                p[i] = d * r * size
            }
        }
        // worn level where one sits
        func wear() {
            guard let s = seat else { return }
            func off(_ q: V3) -> Float { simd_length((V2(q.x, q.z) - s) / V2(0.34, 0.21)) }
            let level = pts.filter { off($0) < 0.8 }.map(\.y).max()! - 0.026
            for i in 0..<n where pts[i].y > 0 && pts[i].y < level {
                pts[i].y += (level - pts[i].y) * smooth(1.45, 0.75, off(pts[i])) * (0.80 + 0.25 * fbm3(pts[i] * 14, 2))
            }
        }
        wear()
        func normals(_ p: [V3]) -> [V3] {
            var o = [V3](repeating: .zero, count: n)
            for t in tris {
                let a = p[Int(t.x)], f = simd_cross(p[Int(t.y)] - a, p[Int(t.z)] - a)
                o[Int(t.x)] += f; o[Int(t.y)] += f; o[Int(t.z)] += f
            }
            return o.map { simd_normalize($0) }
        }
        // how deep each point lies below the stone smoothed over: hollows are shaded, and moss gathers in them
        var count = [Float](repeating: 0, count: n)
        for t in tris { count[Int(t.x)] += 2; count[Int(t.y)] += 2; count[Int(t.z)] += 2 }
        func smoothed(_ p: [V3], _ times: Int) -> [V3] {
            var p = p
            for _ in 0..<times {
                var s = [V3](repeating: .zero, count: n)
                for t in tris {
                    let a = p[Int(t.x)], b = p[Int(t.y)], c = p[Int(t.z)]
                    s[Int(t.x)] += b + c; s[Int(t.y)] += a + c; s[Int(t.z)] += a + b
                }
                for i in 0..<n { p[i] = s[i] / count[i] }
            }
            return p
        }
        var nrm = normals(pts)
        let near = smoothed(pts, 3), wide = smoothed(near, detail > 5 ? 22 : 7)
        var moss = [Float](repeating: 0, count: n), open = [Float](repeating: 1, count: n)
        for i in 0..<n {
            let hollow = simd_dot(near[i] - pts[i], nrm[i]) * 60, deep = simd_dot(wide[i] - pts[i], nrm[i]) * 14
            open[i] = clamp01(1 - max(0, hollow) * 0.8 - max(0, deep) * 0.9) * (0.72 + 0.28 * clamp01(nrm[i].y * 0.5 + 0.6))
            let d = pts[i] / size
            moss[i] = clamp01(smooth(0.05, 0.75, nrm[i].y) * (0.10 + 0.95 * smooth(0.45, 0.70, fbm3(d * 2.4 + seed + 60, 4))) + max(0, deep) * 0.55 + max(0, hollow) * 0.18)
        }
        // Cushions with real height, rounded and running out softly at their edges; thin under the one who sits there, whose feet
        // stand on one level.
        for _ in 0..<4 {
            var s = [Float](repeating: 0, count: n)
            for t in tris {
                let a = moss[Int(t.x)], b = moss[Int(t.y)], c = moss[Int(t.z)]
                s[Int(t.x)] += b + c; s[Int(t.y)] += a + c; s[Int(t.z)] += a + b
            }
            for i in 0..<n { moss[i] = 0.35 * moss[i] + 0.65 * s[i] / count[i] }
        }
        let soft = smoothed(nrm, 3)
        for i in 0..<n {
            let d = pts[i] / size, k = smooth(0.36, 0.78, moss[i])
            let thin = seat.map { smooth(0.8, 1.5, simd_length((V2(pts[i].x, pts[i].z) - $0) / V2(0.34, 0.21))) } ?? 1
            pts[i] += simd_normalize(soft[i]) * k * (0.012 + 0.030 * smooth(0.25, 0.75, fbm3(d * 11 + 7, 2))) * (0.2 + 0.8 * thin)
        }
        wear()
        nrm = normals(pts)
        let v = (0..<n).map { TVert(pos: V4(pts[$0], moss[$0]), nrm: V4(nrm[$0], open[$0])) }
        let idx = tris.flatMap { [$0.x, $0.y, $0.z] }
        return Mesh(vb: gpu.buf(v), ib: gpu.buf(idx), count: idx.count, verts: v)
    }

    private static func ball(_ detail: Int) -> ([V3], [SIMD3<UInt32>]) {
        let t: Float = (1 + sqrtf(5)) / 2
        var pts: [V3] = [V3(-1, t, 0), V3(1, t, 0), V3(-1, -t, 0), V3(1, -t, 0), V3(0, -1, t), V3(0, 1, t),
                         V3(0, -1, -t), V3(0, 1, -t), V3(t, 0, -1), V3(t, 0, 1), V3(-t, 0, -1), V3(-t, 0, 1)].map { simd_normalize($0) }
        var tris: [SIMD3<UInt32>] = [
            [0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
            [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
        for _ in 0..<detail {
            var made: [UInt64: UInt32] = [:]
            made.reserveCapacity(tris.count * 2)
            func mid(_ a: UInt32, _ b: UInt32) -> UInt32 {
                let key = a < b ? (UInt64(a) << 32 | UInt64(b)) : (UInt64(b) << 32 | UInt64(a))
                if let m = made[key] { return m }
                pts.append(simd_normalize(pts[Int(a)] + pts[Int(b)]))
                made[key] = UInt32(pts.count - 1)
                return UInt32(pts.count - 1)
            }
            var next: [SIMD3<UInt32>] = []
            next.reserveCapacity(tris.count * 4)
            for tr in tris {
                let a = mid(tr.x, tr.y), b = mid(tr.y, tr.z), c = mid(tr.z, tr.x)
                next.append([tr.x, a, c]); next.append([tr.y, b, a]); next.append([tr.z, c, b]); next.append([a, b, c])
            }
            tris = next
        }
        return (pts, tris)
    }
}
