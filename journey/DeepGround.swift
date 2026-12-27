// Clawper — the bottom of the deep sea: sand in soft dunes, banked up against boulders and loose stones, and a map of the soft
// shadows under everything that stands on it (stones, the roots of the kelp). Built once.
import Metal
import simd

final class DeepGround {
    private struct Vert { var pos: V4; var nrm: V4 }   // pos.w: how high above the sand it is (stones)
    let sand, sandIndex, stones, stoneIndex: MTLBuffer
    let sandCount: Int, stoneCount: Int
    /// how much light the things standing there keep off the sand; covers x -32…32, z -44…4
    let shade: MTLTexture

    private static let boulders: [(x: Float, z: Float, lift: Float, size: V3, turn: Float)] = [
        (-7.5, -16, 0.35, V3(2.2, 1.7, 1.9), 0.4), (6.0, -21, 0.3, V3(3.0, 2.0, 2.6), 1.9), (-2.0, -26, 0.1, V3(1.6, 1.0, 1.4), 3.1),
        (12.0, -14, 0.3, V3(1.6, 1.4, 1.5), 4.4), (-9.5, -11, 0.25, V3(1.8, 1.2, 1.6), 5.2), (8.6, -10.5, 0.1, V3(1.3, 0.9, 1.2), 0.9),
        (-14.0, -22, 0.5, V3(3.4, 2.4, 2.8), 2.4), (1.5, -13, 0.0, V3(0.8, 0.5, 0.7), 1.3),
    ]
    private static func dunes(_ x: Float, _ z: Float) -> Float {
        -5.1 + 1.6 * (fbm(x * 0.06, z * 0.06, 4) - 0.5) + 0.35 * (fbm(x * 0.3 + 7, z * 0.3, 3) - 0.5)
    }
    /// how far it is from the middle of a boulder: 1 about at its foot
    private static func away(_ b: (x: Float, z: Float, lift: Float, size: V3, turn: Float), _ x: Float, _ z: Float) -> Float {
        let c = cosf(b.turn), s = sinf(b.turn), dx = x - b.x, dz = z - b.z
        return simd_length(V2((dx * c - dz * s) / b.size.x, (dx * s + dz * c) / b.size.z))
    }
    /// The sand, higher where the current has banked it against a boulder.
    static func height(_ x: Float, _ z: Float) -> Float {
        var y = dunes(x, z)
        for b in boulders {
            let d = away(b, x, z)
            if d < 2.4 { y += b.size.y * 0.24 * expf(-powf(max(0, d - 0.7) / 0.42, 2)) * (0.7 + 0.6 * vnoise(x * 0.9, z * 0.9)) }
        }
        return y
    }

    /// The nearest place beside the boulders: nothing takes root inside one, nor close behind it, where the stone would cut off its foot.
    static func beside(_ x: Float, _ z: Float) -> V2 {
        var p = V2(x, z)
        for b in boulders {
            let d = max(0.05, away(b, p.x, p.y))
            if d < 1.4 { p = V2(b.x, b.z) + (p - V2(b.x, b.z)) * (1.4 / d) }
            let mid = V2(b.x, b.z), ray = simd_normalize(mid), side = V2(-ray.y, ray.x), wide = 1.25 * max(b.size.x, b.size.z)
            let behind = simd_dot(p - mid, ray), off = simd_dot(p - mid, side)
            if behind > 0, behind < 4.5, abs(off) < wide { p += side * ((off < 0 ? -wide : wide) - off) }
        }
        return p
    }

    /// `roots`: where the stalks of kelp stand (x, z)
    init(gpu: GPU, roots: [V2]) {
        // laid out like a fan around the camera, most of the way round, so that screens standing beside the main one have ground too
        let nx = 280, nz = 90, row = UInt32(nx + 1)
        var tv: [Vert] = [], ti: [UInt32] = []
        for j in 0...nz { for i in 0...nx {
            let turn = (Float(i) / Float(nx) - 0.5) * 5.4, far = 1.5 + 70 * powf(Float(j) / Float(nz), 1.3)
            let x = far * sin(turn), z = -far * cos(turn), e: Float = 0.2
            let n = simd_normalize(V3(DeepGround.height(x - e, z) - DeepGround.height(x + e, z), 2 * e, DeepGround.height(x, z - e) - DeepGround.height(x, z + e)))
            tv.append(Vert(pos: V4(x, DeepGround.height(x, z), z, 0), nrm: V4(n, 0)))
        } }
        for j in 0..<nz { for i in 0..<nx {
            let a = UInt32(j) * row + UInt32(i)
            ti += [a, a + 1, a + row + 1, a, a + row + 1, a + row]
        } }
        sand = gpu.buf(tv); sandIndex = gpu.buf(ti); sandCount = ti.count

        // ---- stones: the boulders, and small ones scattered in loose groups, mostly round their feet
        var sv: [Vert] = [], si: [UInt32] = []
        func lay(_ m: RockMesh, _ at: V3, _ size: V3, _ turn: Float) {
            let base = UInt32(sv.count), rot = simd_quatf(angle: turn, axis: V3(0, 1, 0))
            for v in m.verts {
                let p = at + rot.act(V3(v.pos.x, v.pos.y, v.pos.z) * size)
                sv.append(Vert(pos: V4(p, p.y - DeepGround.height(p.x, p.z)), nrm: V4(simd_normalize(rot.act(V3(v.nrm.x, v.nrm.y, v.nrm.z) / size)), turn)))
            }
            let idx = UnsafeBufferPointer(start: m.ib.contents().assumingMemoryBound(to: UInt32.self), count: m.count)
            si += idx.map { base + $0 }
        }
        let large = buildRockMesh(gpu: gpu, subdiv: 4, seed: 23.7, rough: 0.55) { V3($0.x, $0.y * 0.6, $0.z) }
        for b in DeepGround.boulders { lay(large, V3(b.x, DeepGround.dunes(b.x, b.z) + b.lift, b.z), b.size, b.turn) }
        let small = [31.0, 7.3, 52.9].map { buildRockMesh(gpu: gpu, subdiv: 2, seed: Float($0), rough: 0.6) { V3($0.x, $0.y * 0.62, $0.z) } }
        var rng = Rng(616), pebbles: [(at: V2, r: Float)] = []
        for k in 0..<70 {
            var at = V2(rng.range(-13, 13), rng.range(-24, -8.5))
            if k % 3 > 0 {
                let b = DeepGround.boulders[Int(rng.next() * 7.99)], a = rng.range(0, 6.283), d = rng.range(1.05, 1.7)
                at = V2(b.x + cosf(a) * b.size.x * d, b.z + sinf(a) * b.size.z * d)
            }
            let r = 0.07 + 0.30 * powf(rng.next(), 2.2)
            lay(small[k % 3], V3(at.x, DeepGround.height(at.x, at.y) + r * 0.12, at.y), V3(r * rng.range(0.9, 1.4), r, r), rng.range(0, 6.283))
            pebbles.append((at, r * 1.15))
        }
        stones = gpu.buf(sv); stoneIndex = gpu.buf(si); stoneCount = si.count

        // ---- the shadows at their feet
        let w = 1024, h = 768, cell: Float = 1 / 16
        var dark = [Float](repeating: 0, count: w * h)
        func soften(_ x: Float, _ z: Float, _ reach: Float, _ k: (Float, Float) -> Float) {
            let i0 = max(0, Int((x - reach + 32) / cell)), i1 = min(w - 1, Int((x + reach + 32) / cell))
            let j0 = max(0, Int((z - reach + 44) / cell)), j1 = min(h - 1, Int((z + reach + 44) / cell))
            guard i0 <= i1, j0 <= j1 else { return }
            for j in j0...j1 { for i in i0...i1 {
                let v = k((Float(i) + 0.5) * cell - 32, (Float(j) + 0.5) * cell - 44)
                dark[j * w + i] = 1 - (1 - dark[j * w + i]) * (1 - v)
            } }
        }
        for b in DeepGround.boulders { soften(b.x, b.z, 2 * max(b.size.x, b.size.z)) { 0.72 * expf(-powf(max(0, DeepGround.away(b, $0, $1) - 0.82) / 0.30, 2)) } }
        for p in pebbles { soften(p.at.x, p.at.y, p.r * 3) { 0.6 * expf(-powf(max(0, simd_length(V2($0, $1) - p.at) / p.r - 0.7) / 0.65, 2)) } }
        for r in roots { soften(r.x, r.y, 1.4) { x, z in let d = simd_length(V2(x, z) - r); return 0.42 * expf(-d * d / 0.30) + 0.36 * expf(-d * d / 0.035) } }
        shade = gpu.tex(w, h, .r8Unorm, [.shaderRead], .shared)
        let bytes = dark.map { UInt8(min(255, $0 * 255)) }
        shade.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w)
    }
}
