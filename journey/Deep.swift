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
// center.w: extra body depth. motion: x angular speed (loop) or period (pass), y phase, z kind (0 loop, 1 straight pass, 2 placed by hand)
// extra: x wiggle freq, y wiggle amp, z how it swims (0 tail sideways, 1 up and down, 2 wings), w kind (0 sardine, 1 fusilier, 2 jack, 3 whale, 4 manta)
private struct DeepKelp { var pos: V4; var info: V4 }     // pos xyz root, w height; info x phase, y sway, z tone, w blade length
private struct DeepJelly { var pos: V4; var info: V4 }   // pos xyz, w bell radius; info x hue, y phase, z rise speed, w tentacle length
private struct DeepTVert { var pos: V4; var nrm: V4 }

private struct DeepMesh { let vb: MTLBuffer; let ib: MTLBuffer; let count: Int }

final class DeepStop: Stop {
    let name = "The Deep"
    let arrives = Channel.down
    let leaves = Channel.dark
    private let gpu: GPU
    private let shared: SharedObjects
    private let fishPSO, kelpPSO, bgPSO, shaftPSO, jellyPSO, snowPSO, bubblePSO, glowPSO, floorPSO, anglerPSO, lurePSO: MTLRenderPipelineState
    private let tapInst: MTLBuffer
    private let fish: DeepMesh
    private let whale: DeepMesh
    private let manta: DeepMesh
    private let mantaInst: MTLBuffer
    private let kelpBuf: MTLBuffer
    private let kelpCount: Int
    private let fishInst: MTLBuffer
    private let fishCount: Int
    private let whaleInst: MTLBuffer
    private let jellyBuf: MTLBuffer
    private let jellyCount: Int
    private let floorVB, floorIB: MTLBuffer
    private let floorCount: Int
    private let rock: RockMesh
    private var schools: [DeepSchool]
    private var t: Float = 120
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()

    private static let snowCount = 1400
    private static let trailCount = 140
    private static let jellyVerts = (12 * 28 + 14 * 22 + 4 * 18) * 6
    private static let bubbleVerts = 44 * 22 * 6
    private static let kelpVerts = (24 + 24 * 5) * 6

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        fishPSO = try gpu.pso("deep_fish_vs", "deep_fish_fs")
        floorPSO = try gpu.pso("deep_floor_vs", "deep_floor_fs")
        kelpPSO = try gpu.pso("deep_kelp_vs", "deep_kelp_fs")
        bgPSO = try gpu.pso("fsq_vs", "deep_bg_fs")
        shaftPSO = try gpu.pso("deep_shaft_vs", "deep_shaft_fs", blend: .additive)
        jellyPSO = try gpu.pso("deep_jelly_vs", "deep_jelly_fs", blend: .additive)
        snowPSO = try gpu.pso("deep_snow_vs", "deep_snow_fs", blend: .additive)
        bubblePSO = try gpu.pso("deep_bubble_vs", "deep_bubble_fs", blend: .additive)
        glowPSO = try gpu.pso("deep_glow_vs", "deep_glow_fs", blend: .additive)
        anglerPSO = try gpu.pso("deep_angler_vs", "deep_angler_fs", alphaToCoverage: true)
        lurePSO = try gpu.pso("deep_lure_vs", "deep_glow_fs", blend: .additive)
        tapInst = gpu.buf([DeepFish(off: V4(0, 0, 0, 0.27), info: V4(4, 0, 0.5, 1.08))])
        mantaInst = gpu.buf([DeepFish(off: V4(0, 0, 0, 3.0), info: V4(5, 0, 0.0, 1))])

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
        var whaleFins: [[V3]] = [
            [V3(-0.38, 0, -0.022), V3(-0.50, 0.01, -0.18), V3(-0.465, 0, 0)],
            [V3(-0.38, 0, 0.022), V3(-0.465, 0, 0), V3(-0.50, 0.01, 0.18)],
            [V3(-0.38, 0, -0.022), V3(-0.465, 0, 0), V3(-0.38, 0, 0.022)],
        ]
        for s: Float in [-1, 1] {
            whaleFins.append([V3(0.24, -0.045, s * 0.07), V3(0.15, -0.055, s * 0.07), V3(0.02, -0.12, s * 0.37)])
            whaleFins.append([V3(0.24, -0.045, s * 0.07), V3(0.02, -0.12, s * 0.37), V3(0.07, -0.105, s * 0.38)])
        }
        whaleFins.append([V3(-0.10, whaleProfile(-0.10).0 - 0.004, 0), V3(-0.19, whaleProfile(-0.19).0 - 0.004, 0), V3(-0.185, whaleProfile(-0.19).0 + 0.03, 0)])
        whale = DeepStop.bodyMesh(gpu: gpu, segments: 30, ring: 16, x0: -0.40, x1: 0.5, profile: whaleProfile, fins: whaleFins)

        manta = DeepStop.mantaMesh(gpu: gpu)

        // ---- schools (fish 0…2) and the whale (3)
        schools = [
            DeepSchool(center: V4(1.6, 1.9, -13, 0), radii: V4(6.5, 0.8, 3.5, 0), motion: V4(0.05, 0.6, 0, 0), extra: V4(9.0, 0.075, 0, 0)),
            DeepSchool(center: V4(-2.5, 3.6, -21, 0), radii: V4(9.5, 1.2, 5.0, 0), motion: V4(-0.032, 2.2, 0, 0), extra: V4(8.0, 0.075, 0, 0)),
            DeepSchool(center: V4(2.0, -1.5, -8.6, 0.12), radii: V4(5.5, 0.45, 2.4, 0), motion: V4(0.06, 4.1, 0, 0), extra: V4(6.0, 0.085, 0, 1)),
            DeepSchool(center: V4(-2.0, 5.6, -27, 0), radii: V4(55, 2.0, 7.0, 0), motion: V4(330, 0.10, 1, 0), extra: V4(0.55, 0.035, 1, 3)),
            // 4: the curious fish (placed every frame while its moment runs)
            DeepSchool(center: V4(0, -50, 0, 0.12), radii: V4(1, 0, 0, 0), motion: V4(0, 0, 2, 0), extra: V4(9.0, 0.08, 0, 1)),
            // 5: a manta ray gliding over now and then; 6: a few big dusky jacks patrolling near the bubble
            DeepSchool(center: V4(0.5, 3.0, -11.5, 0), radii: V4(34, -0.4, 3.5, 0), motion: V4(250, 0.86, 1, 0), extra: V4(0.75, 0.16, 2, 4)),
            DeepSchool(center: V4(0.5, -0.9, -9.6, 0.38), radii: V4(7.5, 0.5, 2.6, 0), motion: V4(-0.036, 1.2, 0, 0), extra: V4(3.2, 0.07, 0, 2)),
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
            for _ in 0..<l.count {
                // a soft ellipsoid, denser in the middle
                var p = V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1))
                while simd_length(p) > 1 { p = V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)) }
                p *= powf(simd_length(p), 0.35) / max(simd_length(p), 1e-4)
                inst.append(DeepFish(off: V4(p * l.spread, rng.range(l.size.lowerBound, l.size.upperBound)),
                                     info: V4(l.school, rng.range(0, 6.283), rng.next(), rng.range(0.85, 1.12))))
            }
        }
        fishInst = gpu.buf(inst); fishCount = inst.count
        whaleInst = gpu.buf([DeepFish(off: V4(0, 0, 0, 14), info: V4(3, 0, 0.5, 1))])

        // ---- jellyfish scattered through the water column
        let jellies: [DeepJelly] = [
            DeepJelly(pos: V4(-3.4, 1.6, -7.5, 0.30), info: V4(0.05, 0.0, 0.05, 1.7)),
            DeepJelly(pos: V4(2.1, -0.4, -6.2, 0.22), info: V4(0.55, 1.7, 0.06, 1.6)),
            DeepJelly(pos: V4(1.0, 2.4, -11, 0.42), info: V4(0.30, 3.1, 0.04, 2.0)),
            DeepJelly(pos: V4(-6.5, -1.0, -13, 0.5), info: V4(0.85, 4.4, 0.035, 2.2)),
            DeepJelly(pos: V4(5.8, 3.4, -17, 0.55), info: V4(0.15, 0.9, 0.03, 2.0)),
            DeepJelly(pos: V4(-1.6, -2.6, -16, 0.36), info: V4(0.62, 2.6, 0.05, 1.8)),
            DeepJelly(pos: V4(-9.5, 4.0, -21, 0.6), info: V4(0.40, 5.3, 0.03, 2.1)),
            DeepJelly(pos: V4(9.0, 0.8, -24, 0.65), info: V4(0.92, 1.2, 0.03, 2.0)),
            DeepJelly(pos: V4(-0.4, 5.2, -19, 0.45), info: V4(0.22, 3.9, 0.04, 1.9)),
            // small ones, further off
            DeepJelly(pos: V4(4.2, 1.2, -14, 0.17), info: V4(0.47, 2.0, 0.07, 1.4)),
            DeepJelly(pos: V4(-4.8, 3.0, -18, 0.20), info: V4(0.11, 5.9, 0.06, 1.5)),
            DeepJelly(pos: V4(7.0, -1.6, -20, 0.24), info: V4(0.71, 0.4, 0.05, 1.6)),
            DeepJelly(pos: V4(-12.0, 0.6, -26, 0.30), info: V4(0.33, 4.9, 0.045, 1.8)),
        ]
        jellyBuf = gpu.buf(jellies); jellyCount = jellies.count

        // ---- the sea floor far below: soft dunes and a few boulders
        var tv: [DeepTVert] = [], ti: [UInt32] = []
        let nx = 170, nz = 90
        func floorH(_ x: Float, _ z: Float) -> Float {
            -5.1 + 1.6 * (fbm(x * 0.06, z * 0.06, 4) - 0.5) + 0.35 * (fbm(x * 0.3 + 7, z * 0.3, 3) - 0.5) + 0.0 * x
        }
        for j in 0...nz {
            for i in 0...nx {
                let x = -46 + 92 * Float(i) / Float(nx)
                let z = -1.5 - 70 * powf(Float(j) / Float(nz), 1.3)
                let y = floorH(x, z)
                let e: Float = 0.2
                let n = simd_normalize(V3(floorH(x - e, z) - floorH(x + e, z), 2 * e, floorH(x, z - e) - floorH(x, z + e)))
                tv.append(DeepTVert(pos: V4(x, y, z, 1), nrm: V4(n, 0)))
            }
        }
        let row = UInt32(nx + 1)
        for j in 0..<nz { for i in 0..<nx {
            let a = UInt32(j) * row + UInt32(i)
            ti += [a, a + 1, a + row + 1, a, a + row + 1, a + row]
        } }
        floorVB = gpu.buf(tv); floorIB = gpu.buf(ti); floorCount = ti.count
        rock = buildRockMesh(gpu: gpu, subdiv: 4, seed: 23.7, rough: 0.55) { V3($0.x, $0.y * 0.6, $0.z) }
        floorRocks = [
            (V3(-7.5, floorH(-7.5, -16) + 0.2, -16), V3(2.2, 1.7, 1.9), 0.4),
            (V3(6.0, floorH(6, -21) + 0.1, -21), V3(3.0, 2.0, 2.6), 1.9),
            (V3(-2.0, floorH(-2, -26), -26), V3(1.6, 1.0, 1.4), 3.1),
            (V3(12.0, floorH(12, -14) + 0.1, -14), V3(1.6, 1.4, 1.5), 4.4),
            (V3(-9.5, floorH(-9.5, -11) + 0.1, -11), V3(1.8, 1.2, 1.6), 5.2),
            (V3(8.6, floorH(8.6, -10.5), -10.5), V3(1.3, 0.9, 1.2), 0.9),
            (V3(-14.0, floorH(-14, -22) + 0.3, -22), V3(3.4, 2.4, 2.8), 2.4),
            (V3(1.5, floorH(1.5, -13) - 0.1, -13), V3(0.8, 0.5, 0.7), 1.3),
        ]

        // ---- kelp: stands on both sides framing the open water, a few lone stalks far off
        var kr = Rng(4242)
        var kelp: [DeepKelp] = []
        func plant(_ x: Float, _ z: Float, _ h: Float) {
            kelp.append(DeepKelp(pos: V4(x, floorH(x, z) - 0.15, z, h),
                                 info: V4(kr.range(0, 6.283), kr.range(0.7, 1.25), kr.range(0.5, 1.3), kr.range(0.95, 1.5))))
        }
        for _ in 0..<15 { plant(kr.range(-14.5, -6.6), kr.range(-21, -7.5), kr.range(6.5, 12.5)) }
        for _ in 0..<13 { plant(kr.range(7.2, 15), kr.range(-22, -8.5), kr.range(6, 12)) }
        for _ in 0..<8 { plant(kr.range(-26, 26), kr.range(-36, -25), kr.range(8, 14)) }
        kelpBuf = gpu.buf(kelp); kelpCount = kelp.count
    }

    private var floorRocks: [(V3, V3, Float)] = []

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

    /// A manta ray: a broad flat diamond, thick down the middle and thinning to the wingtips, two head
    /// lobes and a whip tail. x toward the head, z along the wings.
    private static func mantaMesh(gpu: GPU) -> DeepMesh {
        func span(_ x: Float) -> Float {
            let xt: Float = 0.02
            return x > xt ? 0.10 + 0.68 * powf(clamp01((0.45 - x) / (0.45 - xt)), 0.8)
                          : 0.035 + 0.745 * powf(clamp01((x + 0.32) / (xt + 0.32)), 1.3)
        }
        func point(_ x: Float, _ v: Float, _ top: Bool) -> V3 {
            let u = clamp01((x + 0.32) / 0.77)
            let mid = powf(max(0, sinf(.pi * powf(u, 0.8))), 0.6)
            let th = 0.062 * mid * powf(max(0, 1 - abs(v)), 1.4) * (0.25 + 0.75 * expf(-powf(v / 0.35, 2)))
            return V3(x, top ? th : -th * 0.75, v * span(x))
        }
        var v: [DeepVert] = [], idx: [UInt32] = []
        let nx = 26, nz = 16
        for top in [true, false] {
            let base = UInt32(v.count)
            for i in 0...nx { for j in 0...(2 * nz) {
                let x = -0.32 + 0.77 * Float(i) / Float(nx)
                let w = Float(j - nz) / Float(nz)
                let p = point(x, w, top)
                let e: Float = 0.01
                var n = simd_cross(point(x, w + e, top) - point(x, w - e, top), point(x + e, w, top) - point(x - e, w, top))
                n = simd_length(n) > 1e-9 ? simd_normalize(n) : V3(0, 1, 0)
                if (n.y < 0) == top { n = -n }
                v.append(DeepVert(pos: V4(p, x), nrm: V4(n, 0)))
            } }
            let row = UInt32(2 * nz + 1)
            for i in 0..<nx { for j in 0..<(2 * nz) {
                let a = base + UInt32(i) * row + UInt32(j)
                idx += [a, a + 1, a + row + 1, a, a + row + 1, a + row]
            } }
        }
        var fins: [[V3]] = [[V3(-0.31, 0, 0.014), V3(-0.31, 0, -0.014), V3(-1.0, 0.01, 0)]]
        for s: Float in [-1, 1] { fins.append([V3(0.44, 0, s * 0.10), V3(0.44, 0, s * 0.045), V3(0.545, -0.025, s * 0.085)]) }
        for f in fins {
            let n = simd_normalize(simd_cross(f[1] - f[0], f[2] - f[0]))
            let base = UInt32(v.count)
            for p in f { v.append(DeepVert(pos: V4(p, p.x), nrm: V4(n, 1))) }
            idx += [base, base + 1, base + 2]
        }
        return DeepMesh(vb: gpu.buf(v), ib: gpu.buf(idx), count: idx.count)
    }

    func step(dt: Float) { t += dt }

    /// Each visit: a different moment in the schools' loops, murkier or clearer water, brighter or
    /// dimmer light from above, and the bubble hanging a little higher or lower.
    private var clarity: Float = 1, shafts: Float = 1, homeY: Float = 0, yawOff: Float = 0
    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.nap, .curious, .hum])
        guard visit.seed != 0 else { return }
        t = 120 + visit.r(1) * 1500
        clarity = 0.82 + 0.36 * visit.r(2)
        shafts = 0.8 + 0.45 * visit.r(3)
        homeY = (visit.r(4) - 0.5) * 0.35
        yawOff = (visit.r(5) - 0.5) * 0.06
    }

    /// water colour looking horizontally at depth D (matches deep_water in the shader)
    private func waterColor(_ D: Float) -> V3 {
        let k: Float = 0.124
        let deep = simd_mix(V3(0.003, 0.011, 0.022), V3(0.03, 0.10, 0.15), V3(repeating: k))
        let shal = simd_mix(V3(0.022, 0.09, 0.13), V3(0.085, 0.27, 0.35), V3(repeating: k))
        return simd_mix(shal, deep, V3(repeating: D))
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        var D: Float = 1             // 0 just under the surface … 1 deep
        var dark: Float = 0          // leaving: the whole sea fades to black
        var pitch: Float = 0.05
        var drop: Float = 0          // the bubble sinking in from above
        var away: Float = 0          // the bubble drifting off into the dark
        var lampK: Float = 1
        var trail: Float = 0
        switch phase {
        case .idle: break
        case .arriving(let a):
            D = 0.04 + 0.96 * ease(a / 0.95)
            pitch = mixf(0.95, 0.05, ease((a - 0.08) / 0.88))
            drop = powf(1 - ease((a - 0.12) / 0.88), 1.5)
            trail = 1 - smooth(0.75, 1.0, a)
        case .leaving(let l):
            dark = smooth(0.08, 0.56, l)
            away = ease(l / 0.62)
            pitch = 0.05 - ease(l / 0.62) * 0.22
            lampK = 1 - smooth(0.42, 0.62, l)
        }
        let aspect = size.x / size.y
        let fovy: Float = aspect < 1.4 ? 0.9 : 0.74
        let eye = V3(sinf(t * 0.031) * 0.12, sinf(t * 0.043) * 0.08, 0)
        let target = eye + dirFrom(yaw: yawOff + sinf(t * 0.017) * 0.025, pitch: pitch + sinf(t * 0.05) * 0.008) * 10
        var cam = Cam()
        cam.setup(eye: eye, target: target, fovy: fovy, size: size, time: t, near: 0.05, far: 400)
        let L = simd_normalize(V3(0.18, 1, -0.12))
        cam.sunDir = V4(L, 0)
        // the hour: a little more soft light from above by day, darker water and more glow at night
        let world = shared.world
        let waterK = (1 + 0.28 * world.day - 0.5 * world.night) * clarity
        let light = mixf(1.25, 0.34, D) * (1 + 0.45 * world.day - 0.45 * world.night) * shafts
        cam.sunCol = V4(V3(0.36, 0.66, 0.78) * light, 0)

        // ---- the mascot and its bubble
        var pose = Pose()
        pose.scale = 0.62
        let home = V3(aspect < 1.4 ? -0.55 : -0.95, 0.12 + homeY, -4.6)
        var pos = home + V3(0.14 * sinf(t * 0.13) + 0.05 * sinf(t * 0.29), 0.09 * sinf(t * 0.6) + 0.03 * sinf(t * 1.1), 0.12 * sinf(t * 0.09))
        pos.y += drop * 12
        pos.x -= drop * 0.6
        pos += V3(1.4, -1.8, -16) * away
        pose.pos = pos
        pose.yaw = 0.28 * sinf(t * 0.07) - 0.05 + drop * 0.4
        pose.roll = 0.06 * sinf(t * 0.37) + drop * 0.2
        pose.pitch = 0.05 * sinf(t * 0.23) - drop * 0.25
        pose.open = eyeOpen(t)
        pose.look = V2(0.75 * sinf(t * 0.09) + 0.2 * sinf(t * 0.23), 0.35 * sinf(t * 0.07 + 1) + drop * 0.6)
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 0.28 + 0.32 * sinf(t * 1.05 + fi * 1.4)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * (0.1 + 0.06 * sinf(t * 0.8 + fi * 1.9))
        }
        pose.fade = 1 - smooth(0.32, 0.6, away)
        let bubbleC = pos + V3(0, 0.2 * pose.scale, 0)
        let bubbleR: Float = 0.84 * pose.scale
        let lamp = bubbleC + simd_normalize(V3(0.5, 0.72, 0.38)) * bubbleR * 0.74

        // ---- moment: a curious fish swims up, taps the bubble twice and darts off
        var idle = false
        if case .idle = phase { idle = true }
        var tapFish: (pos: V3, fwd: V3)? = nil
        var ripple = V4(0, 1, 0, -1)
        if idle, let p = world.moment("deep.tap", t: t, every: 420, lasts: 16, chance: 0.55, salt: 21) {
            let tapDir = simd_normalize(V3(0.78, 0.04, 0.62))
            let hoverGap: Float = 0.11
            let taps: [Float] = [0.42, 0.53]
            var gap = hoverGap + 0.015 * sinf(p * 16 * 2.1)
            for tp in taps { gap -= (hoverGap + 0.012) * expf(-powf((p - tp) / 0.011, 2)) }
            let H = bubbleC + tapDir * (bubbleR + 0.14 + gap)
            let S = bubbleC + V3(3.4, -0.9, -3.8)
            let Cc = H + tapDir * 1.3 + V3(0.4, -0.5, -0.8)
            let E = bubbleC + V3(3.2, 1.7, -7.0)
            var fp = H, fw = -tapDir
            if p < 0.3 {
                let u = ease(p / 0.3)
                let a = (1 - u) * (1 - u), b = 2 * u * (1 - u), c = u * u
                fp = S * a + Cc * b + H * c
                let tan = (Cc - S) * (2 * (1 - u)) + (H - Cc) * (2 * u)
                fw = simd_normalize(simd_normalize(tan) * (1 - smooth(0.85, 1, u)) + (-tapDir) * smooth(0.85, 1, u) + V3(0, 0, 0.0001))
            } else if p > 0.7 {
                let u = clamp01((p - 0.7) / 0.3)
                let turn = smooth(0, 0.15, u)
                fw = simd_normalize(-tapDir * (1 - turn) + simd_normalize(E - H) * turn)
                fp = H + (E - H) * (u * u * (1 + u))
            } else {
                fw = simd_normalize(-tapDir + V3(0, 0.08 * sinf(p * 40), 0.05 * sinf(p * 23)))
            }
            tapFish = (fp, fw)
            // the latest tap's ripple
            for tp in taps where p >= tp { ripple = V4(tapDir, (p - tp) * 16) }
            // Claude watches it
            let w = smooth(0.12, 0.28, p) * (1 - smooth(0.78, 0.92, p))
            let rel = fp - (pos + V3(0, 0.3 * pose.scale, 0))
            let lk = V2(max(-1, min(1, rel.x / 0.9)), max(-1, min(1, rel.y / 0.9)))
            pose.look = pose.look * (1 - w) + lk * w
        }
        if let f = tapFish {
            schools[4].center = V4(f.pos, 0)
            schools[4].radii = V4(f.fwd, 0)
        }

        // ---- moment: far below, a faint anglerfish lure bobs in the dark, the fish barely revealed
        var angler: [V4]? = nil
        if idle, let p = world.moment("deep.angler", t: t, every: 540, lasts: 26, chance: 0.5, salt: 22) {
            let lure = smooth(0.0, 0.14, p) * (1 - smooth(0.84, 1.0, p)) * (0.75 + 0.25 * sinf(p * 26 * 1.3))
            let reveal = smooth(0.30, 0.50, p) * (1 - smooth(0.62, 0.82, p))
            let c = V3(3.0 - 1.2 * p, -2.2 + 0.25 * sinf(p * 26 * 0.4), -12.5)
            angler = [V4(c, 1.25), V4(lure, reveal * 0.85, -1, sinf(p * 26 * 0.9))]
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
        var dk = [V4(1 - dark, 0, 0, 0), ripple]
        e.setCullMode(.none)
        e.setRenderPipelineState(floorPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBuffer(floorVB, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawIndexedPrimitives(type: .triangle, indexCount: floorCount, indexType: .uint32, indexBuffer: floorIB, indexBufferOffset: 0)

        var rockRig = rig
        rockRig.keyDir = V4(L, 0); rockRig.keyCol = V4(V3(0.36, 0.66, 0.78) * light * 1.1 * (1 - dark), 0)
        rockRig.rimCol = V4(0, 0, 0, 0)
        rockRig.ambTop = V4(V3(0.05, 0.12, 0.16) * light * (1 - dark), 0); rockRig.ambBot = V4(0.006, 0.014, 0.02, 0) * (1 - dark)
        rockRig.fog = V4(waterColor(D) * waterK * (1 - dark), 0.04)
        for (p, s, seed) in floorRocks {
            var ru = RockU(model: translation(p) * rotY(seed) * scaling(s), contact: V4(), params: V4(0, 0, 0.9, seed * 5))
            shared.drawRock(e, mesh: rock, cam: &cam, u: &ru, rig: &rockRig)
        }

        e.setRenderPipelineState(fishPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        schools.withUnsafeBytes { e.setVertexBytes($0.baseAddress!, length: $0.count, index: 5) }
        e.setVertexBuffer(fish.vb, offset: 0, index: 0)
        e.setVertexBuffer(fishInst, offset: 0, index: 4)
        e.drawIndexedPrimitives(type: .triangle, indexCount: fish.count, indexType: .uint32, indexBuffer: fish.ib,
                                indexBufferOffset: 0, instanceCount: fishCount)
        e.setVertexBuffer(whale.vb, offset: 0, index: 0)
        e.setVertexBuffer(whaleInst, offset: 0, index: 4)
        e.drawIndexedPrimitives(type: .triangle, indexCount: whale.count, indexType: .uint32, indexBuffer: whale.ib,
                                indexBufferOffset: 0, instanceCount: 1)

        e.setVertexBuffer(manta.vb, offset: 0, index: 0)
        e.setVertexBuffer(mantaInst, offset: 0, index: 4)
        e.drawIndexedPrimitives(type: .triangle, indexCount: manta.count, indexType: .uint32, indexBuffer: manta.ib,
                                indexBufferOffset: 0, instanceCount: 1)

        if tapFish != nil {
            e.setVertexBuffer(fish.vb, offset: 0, index: 0)
            e.setVertexBuffer(tapInst, offset: 0, index: 4)
            e.drawIndexedPrimitives(type: .triangle, indexCount: fish.count, indexType: .uint32, indexBuffer: fish.ib,
                                    indexBufferOffset: 0, instanceCount: 1)
        }

        if var a = angler {
            e.setRenderPipelineState(anglerPSO)
            e.setDepthStencilState(gpu.depthWrite)
            e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
            e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
            e.setVertexBytes(&a, length: MemoryLayout<V4>.stride * 2, index: 2)
            e.setFragmentBytes(&a, length: MemoryLayout<V4>.stride * 2, index: 2)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        }

        e.setRenderPipelineState(kelpPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBuffer(kelpBuf, offset: 0, index: 4)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: DeepStop.kelpVerts, instanceCount: kelpCount)

        if pose.fade > 0.002 { shared.drawMascot(e, cam: &cam, pose: shared.activity(pose, plan: plan, t: t), rig: &rig) }

        // ---- the water itself, behind everything
        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // ---- light: shafts, jellyfish, marine snow, the bubble glass and its lamp
        e.setCullMode(.none)
        e.setDepthStencilState(gpu.depthRead)
        e.setRenderPipelineState(shaftPSO)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: 16)

        e.setRenderPipelineState(jellyPSO)
        e.setVertexBuffer(jellyBuf, offset: 0, index: 4)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: DeepStop.jellyVerts, instanceCount: jellyCount)

        e.setRenderPipelineState(snowPSO)
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: DeepStop.snowCount + (trail > 0.001 ? DeepStop.trailCount : 0))

        if pose.fade > 0.002 {
            e.setRenderPipelineState(bubblePSO)
            e.setFragmentBytes(&dk, length: MemoryLayout<V4>.stride * 2, index: 2)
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
