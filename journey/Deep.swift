// Claude Journey — stop: the deep sea. The mascot floats in a small glass diving bubble with a warm lamp,
// far below the surface. Schools of fish circle through the light shafts, jellyfish pulse past, marine snow
// drifts down and now and then a whale glides through the haze.
// Arriving: we sink from just under the sunlit surface while the bubble drops in from above.
// Leaving: the bubble drifts off into the dark until only its lamp is left, then that goes too.
import Metal
import simd

private struct DeepVert { var pos: V4; var nrm: V4 }    // pos.w = position along the body, nrm.w = part (0 body, 1 fin)
private struct DeepFish { var off: V4; var info: V4 }    // off xyz in the school's frame, w size; info x school, y phase, z jitter, w tone
private struct DeepSchool { var center: V4; var radii: V4; var motion: V4; var extra: V4 }
// center.w: extra body depth. radii.w: its first fish. motion: x angular speed (loop) or period (pass), y phase, z kind (0 loop,
// 1 straight pass, 2 placed by hand), w how many fish swim by themselves (DeepLife; 0: they stay in formation)
// extra: x wiggle freq, y wiggle amp, z how it swims (0 tail sideways, 1 up and down, 2 wings), w kind (0 sardine, 1 fusilier, 2 jack, 3 whale, 4 manta)
private struct DeepKelp { var pos: V4; var info: V4 }     // pos xyz root, w height; info x phase, y sway, z tone, w blade length
private struct DeepJelly { var pos: V4; var info: V4 }   // pos xyz, w bell radius; info x hue, y phase, z rise speed, w tentacle length

private struct DeepMesh { let vb: MTLBuffer; let ib: MTLBuffer; let count: Int }

final class DeepStop: Stop {
    let name = "The Deep"
    let arrives = Channel.down
    let leaves = Channel.dark
    let pivot: Float = 4.7, gravity: Float = 0.5, waterBend: Float = 1
    private let gpu: GPU
    private let shared: SharedObjects
    private let fishPSO, kelpPSO, bgPSO, shaftPSO, jellyPSO, snowPSO, bubblePSO, glowPSO, floorPSO, stonePSO, anglerPSO, lurePSO: MTLRenderPipelineState
    private let tapInst: MTLBuffer
    private let fish: DeepMesh
    private let whale: DeepMesh
    private let manta: DeepMesh
    private let kelpBuf: MTLBuffer
    private let kelpCount: Int
    private let fishInst: MTLBuffer
    private let fishCount: Int
    /// the schools as DeepLife needs them (the curious fish's, which changes, is not among them)
    private let schoolBuf: MTLBuffer
    private let life: DeepLife
    private let whaleInst: MTLBuffer
    private let jellyBuf: MTLBuffer
    private let jellyCount: Int
    private let ground: DeepGround
    private var schools: [DeepSchool]
    private var t: Float = 120
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()

    private static let trailCount = 140
    private static let jellyVerts = (12 * 28 + 14 * 22 + 4 * 18) * 6
    private static let bubbleVerts = 64 * 32 * 6
    private static let kelpVerts = (24 + 24 * 9 + 9 * 6) * 6

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        fishPSO = try gpu.pso("deep_fish_vs", "deep_fish_fs")
        floorPSO = try gpu.pso("deep_floor_vs", "deep_floor_fs")
        stonePSO = try gpu.pso("deep_stone_vs", "deep_stone_fs")
        kelpPSO = try gpu.pso("deep_kelp_vs", "deep_kelp_fs")
        bgPSO = try gpu.pso("fsq_vs", "deep_bg_fs")
        shaftPSO = try gpu.pso("deep_shaft_vs", "deep_shaft_fs", blend: .additive)
        jellyPSO = try gpu.pso("deep_jelly_vs", "deep_jelly_fs", blend: .additive)
        snowPSO = try gpu.pso("deep_snow_vs", "deep_snow_fs", blend: .additive)
        bubblePSO = try gpu.pso("deep_bubble_vs", "deep_bubble_fs", blend: .additive)
        glowPSO = try gpu.pso("deep_glow_vs", "deep_glow_fs", blend: .additive)
        anglerPSO = try DeepLife.over(gpu, "deep_angler_vs", "deep_angler_fs")
        lurePSO = try gpu.pso("deep_lure_vs", "deep_glow_fs", blend: .additive)
        tapInst = gpu.buf([DeepFish(off: V4(0, 0, 0, DeepStop.tapSize), info: V4(4, 0, 0.5, 1.08))])

        // ---- small fish: a laterally flattened spindle with a forked tail, dorsal and anal fins
        func fishProfile(_ x: Float) -> (Float, Float) {
            let u = clamp01((x + 0.30) / 0.80)
            let hh = 0.105 * powf(max(0, sinf(.pi * powf(u, 0.85))), 0.75) + 0.022 * (1 - u)
            return (hh, hh * 0.42)
        }
        let fh = { (x: Float) in fishProfile(x).0 }
// fins are cut from curved outlines (fans of triangles): a forked tail, dorsal, anal, pelvic and pectoral fins
        func fan(_ hub: V3, _ rim: [V3]) -> [[V3]] { (0..<(rim.count - 1)).map { [hub, rim[$0], rim[$0 + 1]] } }
        var fishFins: [[V3]] = []
        for s: Float in [1, -1] {
            fishFins += fan(V3(-0.285, 0, 0), [V3(-0.285, s * 0.024, 0), V3(-0.36, s * 0.085, 0), V3(-0.455, s * 0.158, 0), V3(-0.535, s * 0.185, 0),
                                               V3(-0.505, s * 0.125, 0), V3(-0.46, s * 0.065, 0), V3(-0.43, s * 0.02, 0), V3(-0.425, 0, 0)])
        }
        fishFins += fan(V3(0.0, fh(0) - 0.012, 0), [V3(0.15, fh(0.15) - 0.008, 0), V3(0.115, fh(0.115) + 0.047, 0), V3(0.06, fh(0.06) + 0.062, 0),
                                                     V3(0.0, fh(0) + 0.05, 0), V3(-0.06, fh(-0.06) + 0.036, 0), V3(-0.12, fh(-0.12) + 0.022, 0), V3(-0.145, fh(-0.145) - 0.006, 0)])
        fishFins += fan(V3(-0.10, -fh(-0.10) + 0.012, 0), [V3(-0.02, -fh(-0.02) + 0.008, 0), V3(-0.065, -fh(-0.065) - 0.05, 0), V3(-0.12, -fh(-0.12) - 0.036, 0),
                                                           V3(-0.19, -fh(-0.19) - 0.014, 0), V3(-0.215, -fh(-0.215) + 0.006, 0)])
        for s: Float in [1, -1] {
            let zw = fishProfile(0.2).1
            fishFins += fan(V3(0.245, -0.012, s * zw), [V3(0.21, 0.004, s * (zw + 0.004)), V3(0.15, 0.0, s * (zw + 0.03)), V3(0.125, -0.028, s * (zw + 0.04)),
                                                         V3(0.155, -0.045, s * (zw + 0.034)), V3(0.215, -0.03, s * (zw + 0.006))])
            fishFins += fan(V3(0.13, -fh(0.13) + 0.008, s * 0.006), [V3(0.15, -fh(0.15) + 0.004, s * 0.008), V3(0.085, -fh(0.085) - 0.036, s * 0.02), V3(0.06, -fh(0.06) + 0.004, s * 0.008)])
        }
        fish = DeepStop.bodyMesh(gpu: gpu, segments: 22, ring: 14, x0: -0.30, x1: 0.5, profile: fishProfile, fins: fishFins)

        // ---- whale: long heavy body, horizontal flukes, long pectoral fins (seen only as a shape in the haze)
        func whaleProfile(_ x: Float) -> (Float, Float) {
            // heaviest ahead of the middle, a long slender tail stock, a blunt rounded head
            let u = clamp01((x + 0.40) / 0.90)
            let r = 0.098 * powf(max(0, sinf(.pi * powf(u, 1.5))), 0.62) + 0.007 * (1 - u)
            return (r * 0.88, r)
        }
        // flukes and flippers with curved edges, and a small swept back fin with a hollow rear edge
        var whaleFins: [[V3]] = []
        for s: Float in [-1, 1] {
            whaleFins += fan(V3(-0.375, 0, 0), [V3(-0.35, 0, s * 0.018), V3(-0.385, 0.002, s * 0.05), V3(-0.43, 0.005, s * 0.105), V3(-0.468, 0.008, s * 0.152), V3(-0.502, 0.011, s * 0.182),
                                                V3(-0.486, 0.008, s * 0.135), V3(-0.468, 0.004, s * 0.08), V3(-0.463, 0.001, s * 0.03), V3(-0.448, 0, 0)])
            let front = [V3(0.245, -0.045, s * 0.068), V3(0.20, -0.072, s * 0.17), V3(0.135, -0.096, s * 0.27), V3(0.06, -0.114, s * 0.345), V3(0.005, -0.122, s * 0.385)]
            let rear = [V3(0.145, -0.055, s * 0.068), V3(0.125, -0.074, s * 0.15), V3(0.085, -0.094, s * 0.235), V3(0.035, -0.112, s * 0.315), V3(0.002, -0.122, s * 0.383)]
            for i in 0..<4 { whaleFins += [[front[i], front[i + 1], rear[i + 1]], [front[i], rear[i + 1], rear[i]]] }
        }
        let back = { (x: Float, up: Float) in V3(x, whaleProfile(x).0 + up, 0) }
        whaleFins += fan(back(-0.165, -0.003), [back(-0.075, -0.002), back(-0.105, 0.007), back(-0.135, 0.017), back(-0.162, 0.0245), back(-0.186, 0.0275), back(-0.194, 0.0265),
                                                back(-0.187, 0.019), back(-0.184, 0.011), back(-0.190, 0.004), back(-0.208, -0.002)])
        whale = DeepStop.bodyMesh(gpu: gpu, segments: 30, ring: 16, x0: -0.40, x1: 0.5, profile: whaleProfile, fins: whaleFins)

        manta = DeepStop.mantaMesh(gpu: gpu)

        // ---- schools (fish 0…2) and the whale (3)
        schools = [
            DeepSchool(center: V4(1.6, 1.9, -13, 0), radii: V4(6.5, 0.8, 3.5, 0), motion: V4(0.05, 0.6, 0, 0), extra: V4(9.0, 0.075, 0, 0)),
            DeepSchool(center: V4(-2.5, 3.6, -21, 0), radii: V4(9.5, 1.2, 5.0, 0), motion: V4(-0.032, 2.2, 0, 0), extra: V4(8.0, 0.075, 0, 0)),
            DeepSchool(center: V4(2.0, -1.5, -9.4, 0.12), radii: V4(5.5, 0.45, 2.4, 0), motion: V4(0.06, 4.1, 0, 0), extra: V4(6.0, 0.085, 0, 1)),
            DeepSchool(center: V4(-2.0, 5.6, -27, 0), radii: V4(55, 2.0, 7.0, 0), motion: V4(330, 0.10, 1, 0), extra: V4(0.55, 0.035, 1, 3)),
            // 4: the curious fish (placed every frame while its moment runs)
            DeepSchool(center: V4(0, -50, 0, 0.12), radii: V4(1, 0, 0, 0), motion: V4(0, 0, 2, 0), extra: V4(9.0, 0.08, 0, 1)),
            // 5: a manta ray gliding over now and then; 6: a few big dusky jacks patrolling near the bubble
            DeepSchool(center: V4(0.5, 3.0, -11.5, 0), radii: V4(34, -0.4, 3.5, 0), motion: V4(250, 0.86, 1, 0), extra: V4(0.75, 0.10, 2, 4)),
            DeepSchool(center: V4(0.5, -0.9, -10.6, 0.38), radii: V4(7.5, 0.5, 2.6, 0), motion: V4(-0.036, 1.2, 0, 0), extra: V4(3.2, 0.07, 0, 2)),
        ]
        var rng = Rng(9191)
        var inst: [DeepFish] = []
        let layout: [(school: Float, count: Int, spread: V3, size: ClosedRange<Float>)] = [
            (0, 360, V3(2.0, 0.8, 3.4), 0.15...0.21),
            (1, 640, V3(3.4, 1.4, 5.8), 0.17...0.24),
            (2, 80, V3(1.1, 0.5, 1.9), 0.27...0.36),
            (6, 7, V3(1.6, 0.7, 2.6), 0.46...0.66),
        ]
        for l in layout {
            schools[Int(l.school)].radii.w = Float(inst.count); schools[Int(l.school)].motion.w = Float(l.count)
            var taken: [V3] = []
            for _ in 0..<l.count {
                // a soft ellipsoid, denser in the middle; the larger fish, seen one by one, each take the freest of a few places
                var p = V3(), free: Float = -1
                for _ in 0..<(l.count < 100 ? 16 : 1) {
                    var q = V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1))
                    while simd_length(q) > 1 { q = V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)) }
                    q *= powf(simd_length(q), 0.35) / max(simd_length(q), 1e-4)
                    let room = taken.map { simd_length(($0 - q) * l.spread * V3(1, 2, 1)) }.min() ?? 9
                    if room > free { p = q; free = room }
                }
                taken.append(p)
                inst.append(DeepFish(off: V4(p * l.spread, rng.range(l.size.lowerBound, l.size.upperBound)),
                                     info: V4(l.school, rng.range(0, 6.283), rng.next(), rng.range(0.85, 1.12))))
            }
        }
        fishCount = inst.count
        // the manta comes last in the same list
        schools[5].radii.w = Float(inst.count); schools[5].motion.w = 1
        inst.append(DeepFish(off: V4(0, 0, 0, 2.7), info: V4(5, 0, 0.0, 1)))
        fishInst = gpu.buf(inst)
        schoolBuf = gpu.buf(schools)
        whaleInst = gpu.buf([DeepFish(off: V4(0, 0, 0, 14), info: V4(3, 0, 0.5, 1))])

        // ---- jellyfish: drawn in front of the kelp and the schools, see deep_forward. x: where its column is (heights from the middle)
        let columns: [(x: Float, jelly: DeepJelly)] = [
            (-0.57, DeepJelly(pos: V4(0, 1.6, -7.5, 0.30), info: V4(0.05, 0.0, 0.05, 1.7))),
            (0.32, DeepJelly(pos: V4(0, -0.4, -6.2, 0.22), info: V4(0.55, 1.7, 0.06, 1.6))),
            (0.1, DeepJelly(pos: V4(0, 2.4, -11, 0.42), info: V4(0.30, 3.1, 0.04, 2.0))),
            (-0.77, DeepJelly(pos: V4(0, -1.0, -13, 0.5), info: V4(0.85, 4.4, 0.035, 2.2))),
            (0.56, DeepJelly(pos: V4(0, 3.4, -17, 0.55), info: V4(0.15, 0.9, 0.03, 2.0))),
            (0.01, DeepJelly(pos: V4(0, -2.6, -16, 0.36), info: V4(0.62, 2.6, 0.05, 1.8))),
            (-0.68, DeepJelly(pos: V4(0, 4.0, -21, 0.6), info: V4(0.40, 5.3, 0.03, 2.1))),
            (0.72, DeepJelly(pos: V4(0, 0.8, -24, 0.65), info: V4(0.92, 1.2, 0.03, 2.0))),
            (0.21, DeepJelly(pos: V4(0, 5.2, -19, 0.45), info: V4(0.22, 3.9, 0.04, 1.9))),
            // small ones, further off
            (0.4, DeepJelly(pos: V4(0, 1.2, -14, 0.17), info: V4(0.47, 2.0, 0.07, 1.4))),
            (-0.5, DeepJelly(pos: V4(0, 3.0, -18, 0.20), info: V4(0.11, 5.9, 0.06, 1.5))),
            (0.64, DeepJelly(pos: V4(0, -1.6, -20, 0.24), info: V4(0.71, 0.4, 0.05, 1.6))),
            (-0.83, DeepJelly(pos: V4(0, 0.6, -26, 0.30), info: V4(0.33, 4.9, 0.045, 1.8))),
        ]
        let jellies = columns.map(\.jelly)
        jellyBuf = gpu.buf(jellies); jellyCount = jellies.count

        // ---- kelp: stands on both sides framing the open water, a few lone stalks far off
        var kr = Rng(4242)
        var kelp: [DeepKelp] = []
        func plant(_ x: Float, _ z: Float, _ h: Float) {
            let p = DeepGround.beside(x, z)
            kelp.append(DeepKelp(pos: V4(p.x, DeepGround.height(p.x, p.y) - 0.15, p.y, h),
                                 info: V4(kr.range(0, 6.283), kr.range(0.7, 1.25), kr.range(0.5, 1.3), kr.range(0.95, 1.5))))
        }
        for _ in 0..<15 { plant(kr.range(-14.5, -6.6), kr.range(-21, -7.5), kr.range(6.5, 12.5)) }
        for _ in 0..<13 { plant(kr.range(7.2, 15), kr.range(-22, -8.5), kr.range(6, 12)) }
        for _ in 0..<8 { plant(kr.range(-26, 26), kr.range(-36, -25), kr.range(8, 14)) }
        ground = DeepGround(gpu: gpu, roots: kelp.map { V2($0.pos.x, $0.pos.z) })
        kelpBuf = gpu.buf(kelp); kelpCount = kelp.count
        life = try DeepLife(gpu: gpu, fish: fishCount + 1, jellies: DeepJellies(columns.map {
            DeepJellies.Kind(x: $0.x, y: $0.jelly.pos.y, z: -$0.jelly.pos.z, r: $0.jelly.pos.w, rise: $0.jelly.info.z, len: $0.jelly.info.w, phase: $0.jelly.info.y)
        }), kelp: kelp.count)
    }

    private static func bodyMesh(gpu: GPU, segments S: Int, ring N: Int, x0: Float, x1: Float,
                                 profile: (Float) -> (Float, Float), fins: [[V3]]) -> DeepMesh {
        var v: [DeepVert] = [], idx: [UInt32] = []
        for k in 0...S {
            let x = x0 + (x1 - x0) * Float(k) / Float(S)
            let (hh, hw) = profile(x)
            let e: Float = 0.01
            let dr = (profile(x + e).0 - profile(x - e).0) / (2 * e)
            for j in 0..<N {
                let th = Float(j) / Float(N) * 2 * .pi
                let p = V3(x, max(hh, 0.001) * cosf(th), max(hw, 0.0005) * sinf(th))
                let nyz = simd_normalize(V2(cosf(th) / max(hh, 0.002), sinf(th) / max(hw, 0.001)))
                let n = simd_normalize(V3(-dr, nyz.x, nyz.y))
                v.append(DeepVert(pos: V4(p, x), nrm: V4(n, 0)))
            }
        }
        for k in 0..<S { for j in 0..<N {
            let a = UInt32(k * N + j), b = UInt32(k * N + (j + 1) % N)
            idx += [a, b, b + UInt32(N), a, b + UInt32(N), a + UInt32(N)]
        } }
        for f in fins {
            let n = simd_normalize(simd_cross(f[1] - f[0], f[2] - f[0]))
            let base = UInt32(v.count)
            for p in f { v.append(DeepVert(pos: V4(p, p.x), nrm: V4(n, 1))) }
            idx += [base, base + 1, base + 2]
        }
        return DeepMesh(vb: gpu.buf(v), ib: gpu.buf(idx), count: idx.count)
    }

    /// A manta ray: broad wings with a rounded front edge and a hollow rear one, drawn out to soft drooping tips, thick only down
    /// the middle; two curled paddles beside the mouth and a whip of a tail. x toward the head, z along the wings; pos.w: 0 at
    /// the wings' edges … 1 inside.
    private static func mantaMesh(gpu: GPU) -> DeepMesh {
        func point(_ c: Float, _ w: Float, _ top: Bool) -> V3 {
            let a = abs(w), out = max(0, a - 0.11) / 0.89          // (the head is straight between the paddles)
            let lead = 0.43 - 0.13 * out - 0.40 * powf(out, 2.3)
            let chord = 0.66 * powf(1 - a, 1.35) + 0.14 * powf(a, 0.8) * sqrtf(max(0, 1 - powf(a, 3)))
            let body = expf(-powf(a / 0.17, 2)), along = powf(max(0, sinf(.pi * powf(c, 0.75))), 0.7)
            let th = (0.066 * body + 0.014 * (1 - a)) * along
            return V3(lead - chord * c, (top ? th : -th * 0.7) - 0.05 * a * a, w * 0.86)
        }
        var v: [DeepVert] = [], idx: [UInt32] = []
        let nx = 18, nz = 22
        for top in [true, false] {
            let base = UInt32(v.count)
            for i in 0...nx { for j in 0...(2 * nz) {
                // (closer together toward the tips, which are round)
                let c = Float(i) / Float(nx), k = Float(j - nz) / Float(nz), w = k * (2 - abs(k)), e: Float = 0.01
                let p = point(c, w, top)
                var n = simd_cross(point(c, min(1, w + e), top) - point(c, max(-1, w - e), top), point(max(0, c - e), w, top) - point(min(1, c + e), w, top))
                n = simd_length(n) > 1e-9 ? simd_normalize(n) : V3(0, 1, 0)
                if (n.y < 0) == top { n = -n }
                v.append(DeepVert(pos: V4(p, min(1, 4 * c * (1 - c)) * min(1, (1 - abs(w)) * 5)), nrm: V4(n, 0)))
            } }
            let row = UInt32(2 * nz + 1)
            for i in 0..<nx { for j in 0..<(2 * nz) {
                let a = base + UInt32(i) * row + UInt32(j)
                idx += [a, a + 1, a + row + 1, a, a + row + 1, a + row]
            } }
        }
        func strip(_ l: [V3], _ r: [V3]) {
            for i in 0..<(l.count - 1) { for t in [[l[i], l[i + 1], r[i + 1]], [l[i], r[i + 1], r[i]]] {
                var n = simd_cross(t[1] - t[0], t[2] - t[0])
                n = simd_length(n) > 1e-12 ? simd_normalize(n) : V3(0, 1, 0)
                let base = UInt32(v.count)
                for p in t { v.append(DeepVert(pos: V4(p, 1), nrm: V4(n, 1))) }
                idx += [base, base + 1, base + 2]
            } }
        }
        let thin = (0...8).map { i -> (Float, Float) in let u = Float(i) / 8; return (-0.22 - 0.62 * u, 0.013 * (1 - u) + 0.0015) }
        strip(thin.map { V3($0.0, 0.004, $0.1) }, thin.map { V3($0.0, 0.004, -$0.1) })
        strip(thin.map { V3($0.0, 0.004 + $0.1, 0) }, thin.map { V3($0.0, 0.004 - $0.1, 0) })
        for s: Float in [-1, 1] {
            // each paddle reaches forward, bends down and rolls in toward the mouth
            let mid = (0...6).map { i -> V3 in let u = Float(i) / 6; return V3(0.40 + 0.105 * sinf(u * 1.9), 0.004 - 0.055 * u * u, s * (0.108 - 0.028 * u * u)) }
            let wide = (0...6).map { i -> V3 in let u = Float(i) / 6; return V3(0, 0.45, s) * (0.026 * sqrtf(max(0, 1 - powf(u, 4))) + 0.002) }
            strip(zip(mid, wide).map { $0 + $1 }, zip(mid, wide).map { $0 - $1 })
        }
        return DeepMesh(vb: gpu.buf(v), ib: gpu.buf(idx), count: idx.count)
    }

    func step(dt: Float) { t += dt; life.step(dt) }

    /// Each visit: a different moment in the schools' loops, murkier or clearer water, brighter or
    /// dimmer light from above, and the bubble hanging a little higher or lower.
    private var clarity: Float = 1, shafts: Float = 1, homeY: Float = 0, yawOff: Float = 0
    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.nap, .curious, .hum])
        life.restart()
        guard visit.seed != 0 else { return }
        t = 120 + visit.r(1) * 1500
        clarity = 0.82 + 0.36 * visit.r(2)
        shafts = 0.8 + 0.45 * visit.r(3)
        homeY = (visit.r(4) - 0.5) * 0.35
        yawOff = (visit.r(5) - 0.5) * 0.06
        life.jellies.prepare(visit.r)
    }

    /// water colour looking horizontally at depth D (matches deep_water in the shader)
    private func waterColor(_ D: Float) -> V3 {
        let k: Float = 0.124
        let deep = simd_mix(V3(0.003, 0.011, 0.022), V3(0.03, 0.10, 0.15), V3(repeating: k))
        let shal = simd_mix(V3(0.022, 0.09, 0.13), V3(0.085, 0.27, 0.35), V3(repeating: k))
        return simd_mix(shal, deep, V3(repeating: D))
    }

    /// Where a trip stands, and where we look from.
    private struct Scene {
        var D: Float = 1             // 0 just under the surface … 1 deep
        var dark: Float = 0          // leaving: the whole sea fades to black
        var drop: Float = 0          // the bubble sinking in from above
        var away: Float = 0          // the bubble drifting off into the dark
        var lampK: Float = 1
        var trail: Float = 0
        var eye = V3(), target = V3(), fovy: Float = 0.74
        /// the middle of the mascot's body, bottom, before the water pushes it
        var home = V3()
        /// the same before a trip carries it off: what gets out of the ball's way does so here
        var berth = V3()
    }
    private func scene(_ phase: Phase, aspect: Float) -> Scene {
        var s = Scene()
        var pitch: Float = 0.05
        switch phase {
        case .idle: break
        case .arriving(let a):
            s.D = 0.04 + 0.96 * ease(a / 0.95)
            pitch = mixf(0.95, 0.05, ease((a - 0.08) / 0.88))
            s.drop = powf(1 - ease((a - 0.12) / 0.88), 1.5)
            s.trail = 1 - smooth(0.75, 1.0, a)
        case .leaving(let l):
            s.dark = smooth(0.08, 0.56, l)
            s.away = ease(l / 0.62)
            pitch = 0.05 - ease(l / 0.62) * 0.22
            s.lampK = 1 - smooth(0.42, 0.62, l)
        }
        s.fovy = aspect < 1.4 ? 0.9 : 0.74
        s.eye = V3(sinf(t * 0.031) * 0.12, sinf(t * 0.043) * 0.08, 0)
        s.target = s.eye + dirFrom(yaw: yawOff + sinf(t * 0.017) * 0.025, pitch: pitch + sinf(t * 0.05) * 0.008) * 10
        let home = V3(aspect < 1.4 ? -0.40 : -0.95, 0.12 + homeY, -4.6)
        s.home = home + V3(0.14 * sinf(t * 0.13) + 0.05 * sinf(t * 0.29), 0.09 * sinf(t * 0.6) + 0.03 * sinf(t * 1.1), 0.12 * sinf(t * 0.09))
        s.berth = V3(s.home.x, home.y, s.home.z)          // (its bobbing is too quick for a jellyfish to follow)
        s.home.y += s.drop * 12
        s.home.x -= s.drop * 0.6
        s.home += V3(1.4, -1.8, -16) * s.away
        return s
    }
    private static let tapSize: Float = 0.34         // the curious fish's
    private static let size: Float = 0.62            // the mascot's, m
    private static let ballR: Float = 0.84 * size
    private static func ball(_ home: V3) -> V3 { home + V3(0, 0.2 * size, 0) }

    // ---- moment: a curious fish swims up, puts its mouth to the ball, knocks twice and darts off
    private static let taps: [Float] = [0.42, 0.53]
    private var tapSeen: Float = 1
    /// Where it is, which way it looks and how far it has got; `at`: where on the ball it taps (from its middle), `dent`: how far
    /// the glass gives there just now.
    private func caller(ball: V3, eye: V3) -> (pos: V3, fwd: V3, p: Float, at: V3, dent: Float)? {
        guard let p = shared.world.moment("deep.tap", t: t, every: 420, lasts: 16, chance: 0.55, salt: 21) else { return nil }
        // on the outline of the ball as we see it: there its mouth can be seen to touch the glass from outside
        let toEye = eye - ball, dist = simd_length(toEye), front = toEye / dist
        let side = simd_normalize(simd_cross(V3(0, 1, 0), front)), sine = DeepStop.ballR / dist
        let at = simd_normalize((side + V3(0, 0.06, 0)) * sqrtf(1 - sine * sine) + front * sine)
        // its mouth rests on the glass, which gives a little, from just before the first knock till after the second
        let close = smooth(0.32, 0.39, p) * (1 - smooth(0.57, 0.66, p)), gap = (0.10 + 0.012 * sinf(p * 16 * 2.1)) * (1 - close)
        var dent = -0.010 * smooth(0.9, 1, close)
        for tp in DeepStop.taps {
            let age = (p - tp) * 16
            // pressed in, then it swings out and in again a few times
            dent -= age < 0 ? 0.045 * expf(-powf(age / 0.09, 2)) : 0.045 * expf(-age * 2.8) * cosf(age * 15)
        }
        let nose = 0.5 * DeepStop.tapSize, H = ball + at * (DeepStop.ballR * life.swell(at) * (1 + dent) + nose + gap)
        let S = ball + V3(3.4, -0.9, -3.8), C = H + at * 1.3 + V3(0.4, -0.5, -0.8), E = ball + V3(3.2, 1.7, -7.0)
        var pos = H, fwd = -at
        if p < 0.3 {
            let u = ease(p / 0.3), near = smooth(0.85, 1, u)
            pos = S * ((1 - u) * (1 - u)) + C * (2 * u * (1 - u)) + H * (u * u)
            let way = (C - S) * (2 * (1 - u)) + (H - C) * (2 * u)
            fwd = simd_normalize(simd_normalize(way) * (1 - near) - at * near + V3(0, 0, 0.0001))
        } else if p > 0.7 {
            let u = clamp01((p - 0.7) / 0.3), turn = smooth(0, 0.15, u)
            fwd = simd_normalize(-at * (1 - turn) + simd_normalize(E - H) * turn + V3(0, 0, -0.3) * turn * (1 - turn))
            pos = H + (E - H) * (u * u * (1 + u))
        } else {
            // (its mouth stays where it is while the rest of it hovers)
            fwd = simd_normalize(-at + V3(0, 0.07 * sinf(p * 40), 0.05 * sinf(p * 23)))
            pos = H + at * -nose - fwd * nose
        }
        return (pos, fwd, p, at, dent)
    }

    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        let desk = shared.world.desk, aspect = desk.on ? desk.aspect : size.x / size.y
        let s = scene(phase, aspect: aspect)
        let (eye, target) = CamView.leaned(s.eye, s.target)
        var idle = false
        if case .idle = phase { idle = true }
        if idle, let f = caller(ball: DeepStop.ball(s.home) + life.push, eye: s.eye) {
            if DeepStop.taps.contains(where: { tapSeen < $0 && f.p >= $0 }) { life.tap(DeepStop.ball(s.home) + life.push + f.at * DeepStop.ballR, f.at) }
            tapSeen = f.p
        } else { tapSeen = 1 }
        life.encode(cmd, t: t, view: DeepLife.View(eye: eye, target: target, fovy: s.fovy, aspect: aspect), world: shared.world, stir: shared.stir,
                    fish: fishInst, schools: schoolBuf, jellies: jellyBuf, kelp: kelpBuf, ball: DeepStop.ball(s.home), ballR: DeepStop.ballR, berth: DeepStop.ball(s.berth), turn: yawOff, calm: idle)
        // the mascot would turn to jelly in a view bent as much as the open water
        let glass = life.view.seen(DeepStop.ball(s.home) + life.push)
        shared.stir.spare = V4(glass.x / aspect + 0.5, 0.5 - glass.y, life.view.radius(DeepStop.ballR, glass.z), 0.7)
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        let aspect = size.x / size.y
        let now = scene(phase, aspect: aspect)
        let D = now.D, dark = now.dark, drop = now.drop, away = now.away, lampK = now.lampK, trail = now.trail
        var cam = Cam()
        cam.setup(eye: now.eye, target: now.target, fovy: now.fovy, size: size, time: t, near: 0.05, far: 400)
        let L = simd_normalize(V3(0.18, 1, -0.12))
        cam.sunDir = V4(L, 0)
        // the hour: a little more soft light from above by day, darker water and more glow at night
        let world = shared.world
        let waterK = (1 + 0.28 * world.day - 0.5 * world.night) * clarity
        let light = mixf(1.25, 0.34, D) * (1 + 0.45 * world.day - 0.45 * world.night) * shafts
        cam.sunCol = V4(V3(0.36, 0.66, 0.78) * light, 0)

        // ---- the mascot and its bubble
        var pose = Pose()
        pose.scale = DeepStop.size
        let pos = now.home + life.push
        pose.pos = pos
        pose.yaw = 0.28 * sinf(t * 0.07) - 0.05 + drop * 0.4
        pose.roll = 0.06 * sinf(t * 0.37) + drop * 0.2 + life.roll
        pose.pitch = 0.05 * sinf(t * 0.23) - drop * 0.25
        pose.open = eyeOpen(t)
        pose.look = V2(0.75 * sinf(t * 0.09) + 0.2 * sinf(t * 0.23), 0.35 * sinf(t * 0.07 + 1) + drop * 0.6)
        // a wave of water: it looks where that came from, and holds out its arms
        let heed = life.heeding * life.heeding * (3 - 2 * life.heeding)
        pose.yaw += (life.heed.x * 0.5 - pose.yaw) * 0.7 * heed
        pose.look += (V2(life.heed.x * 0.9, life.heed.y * 0.7) - pose.look) * heed
        pose.open = max(pose.open, 1.12 * heed)
        pose.arms = V2(max(0, life.roll), max(0, -life.roll)) * 1.6 + V2(repeating: 0.12 * heed)
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 0.28 + 0.32 * sinf(t * 1.05 + fi * 1.4)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * (0.1 + 0.06 * sinf(t * 0.8 + fi * 1.9))
        }
        pose.fade = 1 - smooth(0.32, 0.6, away)
        let bubbleC = DeepStop.ball(pos), bubbleR = DeepStop.ballR
        let lamp = bubbleC + simd_normalize(V3(0.5, 0.72, 0.38)) * bubbleR * 0.74

        var idle = false
        if case .idle = phase { idle = true }
        let tapFish = idle ? caller(ball: bubbleC, eye: now.eye) : nil
        if let f = tapFish {
            // the mascot watches it
            let w = smooth(0.12, 0.28, f.p) * (1 - smooth(0.78, 0.92, f.p)), rel = f.pos - (pos + V3(0, 0.3 * pose.scale, 0))
            pose.look = simd_mix(pose.look, V2(max(-1, min(1, rel.x / 0.9)), max(-1, min(1, rel.y / 0.9))), V2(repeating: w))
            pose.yaw += (0.42 - pose.yaw) * 0.75 * w
        }
        if let f = tapFish {
            schools[4].center = V4(f.pos, 0)
            schools[4].radii = V4(f.fwd, 0)
        }

        // ---- moment: far below, a faint anglerfish lure bobs in the dark, the fish barely revealed
        var angler: [V4]? = nil
        if idle, let p = world.moment("deep.angler", t: t, every: 540, lasts: 26, chance: 0.5, salt: 22) {
            let lure = smooth(0.0, 0.14, p) * (1 - smooth(0.84, 1.0, p)) * (0.75 + 0.25 * sinf(p * 26 * 1.3))
            let reveal = smooth(0.24, 0.42, p) * (1 - smooth(0.66, 0.84, p))
            let c = V3(3.0 - 1.2 * p, -2.2 + 0.25 * sinf(p * 26 * 0.4), -12.5)
            angler = [V4(c, 1.25), V4(lure, reveal, -1, sinf(p * 26 * 0.9))]
        }

        cam.p0 = V4(D, dark, lampK, aspect)
        cam.p1 = V4(lamp, 1.0)
        cam.p2 = V4(bubbleC, bubbleR)
        cam.p3 = V4(0.048, trail, world.night, waterK)

        let water = waterColor(D) * waterK
        let keyDir = simd_normalize(lamp - (pos + V3(0, 0.25 * pose.scale, 0)))
        var rig = LightRig(keyDir: V4(keyDir, 0), keyCol: V4(1.05, 0.70, 0.46, 0) * 1.25 * lampK,
                           rimDir: V4(simd_normalize(V3(-0.2, 0.75, -0.6)), 0), rimCol: V4(V3(0.22, 0.52, 0.72) * light * 1.1, 0),
                           ambTop: V4(V3(0.05, 0.12, 0.17) * light + V3(0.02, 0.012, 0.008), 0), ambBot: V4(0.02, 0.045, 0.06, 0) * light,
                           fog: V4(water * (1 - dark), 0.035))

        // ---- opaque: sea floor, boulders, fish, whale, mascot
        var dk = [V4(1 - dark, 0, 0, 0), V4(tapFish?.at ?? V3(0, 1, 0), tapFish?.dent ?? 0), life.dent.0, life.dent.1]
        e.setCullMode(.none)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setRenderPipelineState(stonePSO)
        e.setVertexBuffer(ground.stones, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: ground.stoneCount, indexType: .uint32, indexBuffer: ground.stoneIndex, indexBufferOffset: 0)
        e.setRenderPipelineState(floorPSO)
        e.setVertexBuffer(ground.sand, offset: 0, index: 0)
        e.setFragmentTexture(ground.shade, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: ground.sandCount, indexType: .uint32, indexBuffer: ground.sandIndex, indexBufferOffset: 0)

        e.setRenderPipelineState(fishPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        schools.withUnsafeBytes { e.setVertexBytes($0.baseAddress!, length: $0.count, index: 5) }
        e.setVertexBuffer(life.swim, offset: 0, index: 6)
        e.setVertexBuffer(fish.vb, offset: 0, index: 0)
        e.setVertexBuffer(fishInst, offset: 0, index: 4)
        e.drawIndexedPrimitives(type: .triangle, indexCount: fish.count, indexType: .uint32, indexBuffer: fish.ib,
                                indexBufferOffset: 0, instanceCount: fishCount)
        e.setVertexBuffer(whale.vb, offset: 0, index: 0)
        e.setVertexBuffer(whaleInst, offset: 0, index: 4)
        e.drawIndexedPrimitives(type: .triangle, indexCount: whale.count, indexType: .uint32, indexBuffer: whale.ib,
                                indexBufferOffset: 0, instanceCount: 1)

        e.setVertexBuffer(manta.vb, offset: 0, index: 0)
        e.setVertexBuffer(fishInst, offset: fishCount * MemoryLayout<DeepFish>.stride, index: 4)
        e.setVertexBuffer(life.swim, offset: fishCount * 4 * MemoryLayout<V4>.stride, index: 6)
        e.drawIndexedPrimitives(type: .triangle, indexCount: manta.count, indexType: .uint32, indexBuffer: manta.ib,
                                indexBufferOffset: 0, instanceCount: 1)

        if tapFish != nil {
            e.setVertexBuffer(fish.vb, offset: 0, index: 0)
            e.setVertexBuffer(tapInst, offset: 0, index: 4)
            e.drawIndexedPrimitives(type: .triangle, indexCount: fish.count, indexType: .uint32, indexBuffer: fish.ib,
                                    indexBufferOffset: 0, instanceCount: 1)
        }

        e.setRenderPipelineState(kelpPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBuffer(kelpBuf, offset: 0, index: 4)
        e.setVertexBuffer(life.lean, offset: 0, index: 6)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: DeepStop.kelpVerts, instanceCount: kelpCount)

        if pose.fade > 0.002 { shared.drawMascot(e, cam: &cam, pose: shared.activity(pose, plan: plan, t: t), rig: &rig, hatAt: -0.17) }      // (its little lamp hangs on the other side)

        // ---- the water itself, behind everything
        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // ---- light: shafts, jellyfish, marine snow, the bubble glass and its lamp
        e.setCullMode(.none)
        e.setDepthStencilState(gpu.depthRead)
        if var a = angler {
            e.setRenderPipelineState(anglerPSO)
            e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
            e.setVertexBytes(&a, length: MemoryLayout<V4>.stride * 2, index: 2)
            e.setFragmentBytes(&a, length: MemoryLayout<V4>.stride * 2, index: 2)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }
        e.setRenderPipelineState(shaftPSO)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: 16)

        e.setRenderPipelineState(jellyPSO)
        e.setVertexBuffer(jellyBuf, offset: 0, index: 4)
        e.setVertexBuffer(life.drift, offset: 0, index: 6)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: DeepStop.jellyVerts, instanceCount: jellyCount)

        e.setRenderPipelineState(snowPSO)
        e.setVertexBuffer(life.carried, offset: 0, index: 6)
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: DeepLife.snow + (trail > 0.001 ? DeepStop.trailCount : 0))

        // (air first: what is behind the glass is seen through it)
        life.drawAir(e, t: t)
        if pose.fade > 0.002 {
            e.setRenderPipelineState(bubblePSO)
            e.setDepthStencilState(gpu.depthRead)
            e.setVertexBytes(&dk, length: MemoryLayout<V4>.stride * 4, index: 2)
            e.setFragmentBytes(&dk, length: MemoryLayout<V4>.stride * 4, index: 2)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: DeepStop.bubbleVerts)
        }
        if lampK > 0.002 {
            e.setRenderPipelineState(glowPSO)
            e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: 2)
        }
        if var a = angler {
            e.setRenderPipelineState(lurePSO)
            e.setVertexBytes(&a, length: MemoryLayout<V4>.stride * 2, index: 2)
            e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: 2)
        }
    }
}
