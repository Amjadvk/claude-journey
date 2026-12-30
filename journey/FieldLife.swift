// Clawper — the Forgotten Field: who comes by. An egret that lands on the car's wing or wades along an old bank, a frog on the bonnet, a buffalo far off at the
// edge of the wood, butterflies and dragonflies over the tips by day, fireflies by night. Each is one mesh in parts: a part is placed by its own matrix, and
// necks, legs and tails are tubes bent along four points. Where everything is follows from the time alone, so every screen and every picture agree.
import Metal
import simd

/// struct FieldLifeV in the shaders: where in its part, w which part (from 100 on a tube along the four points its matrix holds: xy round it, z along it 0…1);
/// the way it faces, w how much it covers (below 0: a thin sheet, seen from both sides); its colour, w how it shines.
private struct FieldLifeV { var at = V4(), n = V4(), col = V4() }
private struct FieldLifeMesh {
    var v: [FieldLifeV] = [], i: [UInt32] = []

    private mutating func grid(_ rows: Int, _ across: Int, _ base: UInt32) {
        let w = UInt32(across + 1)
        for j in 0..<UInt32(rows) { for k in 0..<UInt32(across) { let a = base + j * w + k; i += [a, a + 1, a + w + 1, a, a + w + 1, a + w] } }
    }
    /// A body: rings round the points `at`, each so wide and so high, coloured by where along it (0…1) and which way it faces.
    mutating func body(_ part: Int, _ at: [V3], _ r: [V2], sides: Int = 16, _ colour: (Float, V3) -> V4) {
        let base = UInt32(v.count), n = at.count
        var pts: [[V3]] = []
        for j in 0..<n {
            let f = simd_normalize(at[min(j + 1, n - 1)] - at[max(j - 1, 0)] + V3(1e-5, 0, 0))
            var x = simd_cross(V3(0, 1, 0), f); x = simd_length(x) < 0.05 ? V3(1, 0, 0) : simd_normalize(x)
            let y = simd_cross(f, x)
            pts.append((0...sides).map { let c = Float($0) / Float(sides) * 2 * .pi; return at[j] + x * (cosf(c) * r[j].x) + y * (sinf(c) * r[j].y) })
        }
        for j in 0..<n { for k in 0...sides {
            let u = pts[j][(k + 1) % sides] - pts[j][(k + sides - 1) % sides], w = pts[min(j + 1, n - 1)][k] - pts[max(j - 1, 0)][k]
            var q = simd_cross(w, u); q = simd_length(q) < 1e-9 ? simd_normalize(at[min(j + 1, n - 1)] - at[max(j - 1, 0)]) * (j == 0 ? -1 : 1) : simd_normalize(q)
            if simd_dot(q, pts[j][k] - at[j]) < -1e-6 { q = -q }
            v.append(FieldLifeV(at: V4(pts[j][k], Float(part)), n: V4(q, 1), col: colour(Float(j) / Float(n - 1), q)))
        } }
        grid(n - 1, sides, base)
    }
    mutating func ball(_ part: Int, _ c: V3, _ r: V3, _ colour: V4) {
        let n = 8, z = (0...n).map { -cosf(Float($0) / Float(n) * .pi) }
        body(part, z.map { c + V3(0, 0, $0 * r.z) }, z.map { let s = max(0, 1 - $0 * $0).squareRoot() + 0.001; return V2(s * r.x, s * r.y) }, sides: 12) { _, _ in colour }
    }
    /// A thin sheet.
    mutating func sheet(_ part: Int, _ nu: Int, _ nv: Int, _ f: (Float, Float) -> (V3, V4, Float)) {
        let base = UInt32(v.count)
        for j in 0...nv { for i in 0...nu {
            let u = Float(i) / Float(nu), w = Float(j) / Float(nv), p = f(u, w), e: Float = 0.01
            var n = simd_cross(f(u + e, w).0 - f(u - e, w).0, f(u, w + e).0 - f(u, w - e).0); n = simd_length(n) < 1e-10 ? V3(0, 1, 0) : simd_normalize(n)
            v.append(FieldLifeV(at: V4(p.0, Float(part)), n: V4(n.y < 0 ? -n : n, -p.2), col: p.1))
        } }
        grid(nv, nu, base)
    }
    /// A tube along four points that come with the picture.
    mutating func bent(_ part: Int, rings: Int = 10, sides: Int = 10, thick: (Float) -> Float = { _ in 1 }, _ colour: (Float, V2) -> V4) {
        let base = UInt32(v.count), s = [Float(-0.012), 0] + (1..<rings).map { Float($0) / Float(rings) } + [1, 1.012]
        for (j, z) in s.enumerated() { for k in 0...sides {
            let a = Float(k) / Float(sides) * 2 * .pi, d = V2(cosf(a), sinf(a)), r = j == 0 || j == s.count - 1 ? 0.05 : thick(z)
            v.append(FieldLifeV(at: V4(d.x * r, d.y * r, z, Float(100 + part)), n: V4(d.x, d.y, 0, 1), col: colour(z, d)))
        } }
        grid(s.count - 1, sides, base)
    }
}

final class FieldLife {
    private static let parts = 20, most = 14
    private enum Kind: Int { case egret, frog, buffalo, dragonfly, butterfly }
    private let gpu: GPU, pso, flyPSO, lampPSO: MTLRenderPipelineState
    private let vb, ib: MTLBuffer
    /// matrices of the pictures still under way: three for each of up to four screens
    private let ring: [MTLBuffer]
    private var turn = 0
    private var spans: [(from: Int, count: Int)] = []
    /// what is drawn now, and where its matrices start
    private var shown: [(kind: Kind, at: Int)] = []
    private let car: FieldCar

    init(gpu: GPU, car: FieldCar) throws {
        self.gpu = gpu; self.car = car
        pso = try gpu.pso("field_life_vs", "field_life_fs", blend: .over)
        flyPSO = try gpu.pso("field_fly_vs", "field_fly_fs", blend: .additive)
        lampPSO = try gpu.pso("field_lit_vs", "field_lit_fs", blend: .additive)
        var v: [FieldLifeV] = [], i: [UInt32] = []
        for m in [FieldLife.egret(), FieldLife.frog(), FieldLife.buffalo(), FieldLife.dragonfly(), FieldLife.butterfly()] {
            let base = UInt32(v.count)
            spans.append((i.count, m.i.count)); v += m.v; i += m.i.map { $0 + base }
        }
        vb = gpu.buf(v); ib = gpu.buf(i)
        ring = (0..<12).map { _ in gpu.device.makeBuffer(length: FieldLife.most * FieldLife.parts * MemoryLayout<M4>.stride, options: .storageModeShared)! }
    }

    // ------------------------------------------------------------------ the meshes
    /// The egret: looks along +z, as high as 1 when it stands with its neck up. Its body turns about the hips.
    private static func egret() -> FieldLifeMesh {
        var m = FieldLifeMesh()
        let white = V3(0.70, 0.71, 0.68), black = V3(0.018, 0.018, 0.017)
        func plume(_ a: Float, _ b: Float) -> V4 { V4(white * (0.86 + 0.20 * fbm(a, b, 3)), 0.12) }
        body: do {
            let z: [Float] = [-0.245, -0.22, -0.17, -0.11, -0.04, 0.03, 0.085, 0.125, 0.155, 0.180, 0.195], y: [Float] = [0.000, -0.002, -0.004, -0.006, -0.010, -0.010, 0.000, 0.014, 0.030, 0.046, 0.056]
            let w: [Float] = [0.004, 0.017, 0.033, 0.049, 0.060, 0.063, 0.059, 0.052, 0.044, 0.034, 0.016], h: [Float] = [0.004, 0.015, 0.032, 0.050, 0.066, 0.073, 0.070, 0.061, 0.050, 0.038, 0.018]
            m.body(0, z.indices.map { V3(0, y[$0], z[$0]) }, z.indices.map { V2(w[$0], h[$0]) }, sides: 22) { s, n in plume(s * 6, n.x * 5) }
            // the tail, and a few long fine plumes that hang over it
            m.sheet(0, 6, 5) { u, q in (V3((u - 0.5) * (0.050 + 0.035 * q), 0.004 - 0.03 * abs(u - 0.5) - 0.012 * q, -0.20 - (0.115 - 0.05 * abs(u - 0.5)) * q), plume(u * 9, q), 1) }
            for k in 0..<5 {
                let x = (Float(k) - 2) * 0.015, l = 0.15 + 0.08 * hash2i(Int32(k), 5)
                m.body(0, [V3(x * 0.8, 0.066, -0.02), V3(x, 0.060, -0.10), V3(x * 1.3, 0.030, -0.12 - l * 0.5), V3(x * 1.7, 0.004, -0.10 - l)], [V2(0.006, 0.003), V2(0.007, 0.003), V2(0.004, 0.002), V2(0.0006, 0.0006)], sides: 5) { s, _ in plume(s * 3, x * 90) }
            }
        }
        for s: Float in [-1, 1] {
            // a wing folded against its side: the feathers' tips cross over the tail
            m.body(1, [V3(s * 0.052, 0.040, 0.125), V3(s * 0.064, 0.036, 0.10), V3(s * 0.073, 0.022, 0.03), V3(s * 0.069, 0.012, -0.06), V3(s * 0.050, 0.006, -0.15), V3(s * 0.026, 0.000, -0.225), V3(s * 0.010, -0.004, -0.265)],
                   [V2(0.003, 0.008), V2(0.012, 0.032), V2(0.016, 0.056), V2(0.015, 0.058), V2(0.013, 0.042), V2(0.009, 0.020), V2(0.002, 0.003)], sides: 14) { q, n in
                let edge = 0.5 + 0.5 * sinf(q * 44 + n.y * 6); return V4(white * (0.80 + 0.17 * edge * smooth(0.25, 0.5, q) + 0.14 * (1 - smooth(0.25, 0.5, q))), 0.15) }
        }
        // the head: 0 where the neck ends; a dagger of a bill, bare skin before the eye
        let hz: [Float] = [-0.034, -0.028, -0.012, 0.010, 0.030, 0.044, 0.052], hr: [Float] = [0.003, 0.014, 0.0225, 0.0235, 0.0175, 0.0115, 0.008]
        m.body(2, hz.map { V3(0, 0.004, $0) }, hr.map { V2($0 * 0.84, $0) }, sides: 14) { q, n in q > 0.72 ? V4(0.42, 0.44, 0.14, 0.3) : plume(q * 5, n.y * 4) }
        let yellow = V3(0.62, 0.36, 0.035)
        for (y, h, l) in [(Float(0.0045), Float(0.0062), Float(0.172)), (-0.0030, 0.0050, 0.166)] {
            m.body(2, [V3(0, y, 0.040), V3(0, y, 0.052), V3(0, y * 0.9, 0.10), V3(0, y * 0.4, l - 0.012), V3(0, 0, l)], [V2(0.0076, h), V2(0.0076, h), V2(0.0055, h * 0.72), V2(0.0018, 0.0018), V2(0.0004, 0.0004)], sides: 10) { q, _ in V4(mix(yellow, V3(0.10, 0.08, 0.03), t: smooth(0.75, 1, q) * 0.7), 0.55) }
        }
        for s: Float in [-1, 1] { m.ball(2, V3(s * 0.0165, 0.0085, 0.021), V3(0.0042, 0.0050, 0.0050), V4(0.62, 0.50, 0.12, 0.8)); m.ball(2, V3(s * 0.0188, 0.0085, 0.0215), V3(0.0026, 0.0030, 0.0030), V4(0.004, 0.004, 0.004, 1)) }
        // open wings, from the shoulder out along ±x: the arm and the hand, thick in front, single feathers behind and at the tip
        for s in 0..<2 {
            let d: Float = s == 0 ? -1 : 1
            func feather(_ hand: Bool, _ u: Float, _ q: Float) -> (V3, V4, Float) {
                let c = q < 0.5 ? 2 * q : 2 - 2 * q, top: Float = q < 0.5 ? 1 : -1, x = (hand ? 0.40 : 0.29) * u, chord = hand ? mixf(0.205, 0.050, powf(max(0, u), 2.2)) : mixf(0.165, 0.205, smooth(0, 1, u))
                let front = hand ? 0.050 - 0.120 * u * u : 0.030 + 0.020 * u, comb = (0.5 + 0.5 * cosf(u * (hand ? 52 : 40))) * smooth(0.6, 1, c) * (hand ? 0.030 : 0.012)
                let y = 0.020 * sinf(min(1, c * 1.25) * .pi * 0.8) * (1 - 0.6 * (hand ? u : 0)) + top * 0.010 * (1 - c) * max(0, c).squareRoot() * (hand ? 1 - 0.7 * u : 1.6)
                return (V3(d * x, y, front - chord * c + comb), V4(white * (0.90 + 0.10 * cosf(u * (hand ? 52 : 40)) * smooth(0.35, 0.8, c)), 0.12), 1)
            }
            m.sheet(3 + s * 2, 14, 14) { feather(false, $0, $1) }; m.sheet(4 + s * 2, 20, 14) { feather(true, $0, $1) }
            // the toes: three in front, one behind
            for (x, z) in [(Float(-0.030), Float(0.060)), (0, 0.074), (0.030, 0.060), (0, -0.040)] {
                m.body(7 + s, [V3(0, 0.005, 0), V3(x * 0.5, 0.006, z * 0.5), V3(x, 0.003, z), V3(x * 1.08, 0.001, z * 1.1)], [V2(0.0055, 0.005), V2(0.0045, 0.0042), V2(0.0036, 0.0034), V2(0.0006, 0.0006)], sides: 6) { _, _ in V4(black * 1.5, 0.3) }
            }
        }
        // its shade on what it stands on
        m.sheet(9, 12, 12) { u, q in let r = hypotf(u - 0.5, q - 0.5) * 2; return (V3((u - 0.5) * 0.30, 0.004, (q - 0.5) * 0.42), V4(0, 0, 0, -1), 0.42 * powf(max(0, 1 - r), 1.3)) }
        m.bent(10, rings: 26, sides: 12) { s, d in plume(s * 7, d.x * 3) }
        for s in 0..<2 {
            m.bent(11 + s, rings: 6) { s, d in plume(s * 3, d.x * 3) }
            for k in 0..<2 { m.bent(13 + s + k * 2, rings: 6, sides: 8, thick: { 1 + 0.28 * expf(-powf(($0 - (k == 0 ? 1 : 0)) / 0.05, 2)) }) { _, _ in V4(black, 0.35) } }
        }
        return m
    }

    /// The frog: looks along +z, its body 1 long.
    private static func frog() -> FieldLifeMesh {
        var m = FieldLifeMesh()
        let green = V3(0.150, 0.190, 0.036), dark = V3(0.034, 0.046, 0.014), pale = V3(0.44, 0.42, 0.24)
        let z: [Float] = [-0.52, -0.48, -0.38, -0.22, -0.04, 0.12, 0.26, 0.38, 0.47, 0.515], y: [Float] = [0.09, 0.10, 0.13, 0.175, 0.200, 0.205, 0.198, 0.182, 0.166, 0.160]
        let w: [Float] = [0.01, 0.075, 0.150, 0.215, 0.240, 0.235, 0.220, 0.180, 0.105, 0.01], h: [Float] = [0.01, 0.06, 0.11, 0.150, 0.165, 0.150, 0.125, 0.095, 0.058, 0.01]
        m.body(0, z.indices.map { V3(0, y[$0], z[$0]) }, z.indices.map { V2(w[$0], h[$0]) }, sides: 26) { s, n in
            let fold = expf(-powf((abs(n.x) - 0.56) / 0.09, 2)) * smooth(-0.1, 0.4, n.y), spot = smooth(0.52, 0.66, fbm(s * 8, n.x * 3.5, 3)) * smooth(0, 0.3, n.y), back = expf(-powf(n.x / 0.10, 2)) * smooth(0.3, 0.7, n.y)
            var c = mix(pale, green, t: smooth(-0.35, 0.10, n.y)); c = mix(c, dark, t: spot * 0.75); c = mix(c, V3(0.42, 0.38, 0.12), t: max(fold * 0.6, back * 0.75))
            return V4(c, 0.75)
        }
        for s: Float in [-1, 1] {
            m.ball(0, V3(s * 0.120, 0.300, 0.270), V3(0.066, 0.060, 0.072), V4(0.14, 0.17, 0.035, 0.8))
            m.ball(0, V3(s * 0.150, 0.314, 0.282), V3(0.046, 0.047, 0.054), V4(0.48, 0.32, 0.05, 1))
            m.ball(0, V3(s * 0.180, 0.318, 0.290), V3(0.021, 0.020, 0.036), V4(0.004, 0.004, 0.004, 1))
            m.ball(0, V3(s * 0.196, 0.215, 0.170), V3(0.014, 0.036, 0.036), V4(0.085, 0.075, 0.030, 0.5))
            // the hands and feet: long toes, laid flat
            for (part, l, w) in [(3, Float(0.22), Float(0.10)), (5, 0.42, 0.17)] {
                let p = part + (s < 0 ? 0 : 1)
                for k in 0..<4 { let a = (Float(k) - 1.5) / 1.5
                    m.body(p, [V3(0, 0.014, 0), V3(a * w * 0.45, 0.016, l * 0.55), V3(a * w, 0.010, l * (1 - 0.12 * abs(a))), V3(a * w * 1.05, 0.008, l * (1.05 - 0.12 * abs(a)))], [V2(0.024, 0.014), V2(0.018, 0.013), V2(0.017, 0.010), V2(0.004, 0.004)], sides: 6) { _, _ in V4(green * 0.85, 0.6) } }
            }
        }
        m.ball(1, V3(), V3(0.150, 0.085, 0.13), V4(0.46, 0.45, 0.28, 0.6))           // its throat
        m.sheet(2, 10, 10) { u, q in let r = hypotf(u - 0.5, q - 0.5) * 2; return (V3((u - 0.5) * 1.05, 0.012, (q - 0.5) * 1.40), V4(0, 0, 0, -1), 0.70 * powf(max(0, 1 - r), 0.9)) }
        for p in 10..<18 { m.bent(p, rings: 8) { s, d in V4(mix(mix(green, pale, t: smooth(-0.1, -0.8, d.y)), dark, t: smooth(0.4, 0.8, sinf(s * 15)) * 0.7), 0.65) } }
        return m
    }

    /// The water buffalo: looks along +z, in metres, its hooves at 0.
    private static func buffalo() -> FieldLifeMesh {
        var m = FieldLifeMesh()
        let hide = V3(0.044, 0.041, 0.041), mud = V3(0.105, 0.088, 0.064), horn = V3(0.115, 0.100, 0.082)
        func skin(_ s: Float, _ n: V3, _ low: Float) -> V4 { V4(mix(hide * (0.75 + 0.6 * fbm(s * 9, n.y * 5 + n.x, 3)), mud, t: smooth(0.50, 0.95, fbm(s * 5 + 3, n.y * 2.5, 3) + low * (0.05 - 0.30 * n.y))), 0.35) }
        let z: [Float] = [-0.98, -0.94, -0.84, -0.66, -0.40, -0.10, 0.20, 0.45, 0.64, 0.80, 0.88], y: [Float] = [1.02, 1.02, 1.01, 0.99, 0.94, 0.91, 0.93, 0.97, 1.00, 0.99, 0.98]
        let w: [Float] = [0.02, 0.13, 0.24, 0.32, 0.37, 0.40, 0.37, 0.30, 0.24, 0.16, 0.02], h: [Float] = [0.02, 0.16, 0.29, 0.355, 0.385, 0.405, 0.395, 0.385, 0.33, 0.22, 0.02]
        m.body(0, z.indices.map { V3(0, y[$0], z[$0]) }, z.indices.map { V2(w[$0], h[$0]) }, sides: 24) { s, n in skin(s, n, 0.6) }
        // hip bones, shoulder blades
        for s: Float in [-1, 1] {
            for (c, r) in [(V3(s * 0.17, 1.215, -0.64), V3(0.11, 0.075, 0.20)), (V3(s * 0.165, 1.05, 0.46), V3(0.125, 0.23, 0.22)), (V3(s * 0.19, 0.86, -0.66), V3(0.145, 0.28, 0.25))] {
                let k = (0...10).map { -cosf(Float($0) / 10 * .pi) }
                m.body(0, k.map { c + V3(0, 0, $0 * r.z) }, k.map { let q = max(0, 1 - $0 * $0).squareRoot() + 0.001; return V2(q * r.x, q * r.y) }, sides: 14) { q, n in skin((c.z + r.z * (2 * q - 1) + 0.98) / 1.86, n, 0.6) }
            }
        }
        // the head: 0 at the poll, the muzzle in front; horns that sweep out and back like a sickle
        m.body(1, [V3(0, 0.00, -0.10), V3(0, 0.01, -0.06), V3(0, 0.01, 0.04), V3(0, -0.02, 0.18), V3(0, -0.05, 0.34), V3(0, -0.07, 0.44), V3(0, -0.075, 0.50), V3(0, -0.075, 0.515)], [V2(0.02, 0.02), V2(0.10, 0.10), V2(0.135, 0.145), V2(0.115, 0.135), V2(0.085, 0.10), V2(0.090, 0.085), V2(0.070, 0.062), V2(0.01, 0.01)], sides: 16) { s, n in
            s > 0.80 ? V4(0.030, 0.026, 0.026, 0.9) : skin(s, n, 0) }
        for s: Float in [-1, 1] {
            m.body(1, [V3(s * 0.07, 0.10, -0.02), V3(s * 0.17, 0.13, -0.06), V3(s * 0.31, 0.12, -0.16), V3(s * 0.38, 0.14, -0.32), V3(s * 0.35, 0.21, -0.48), V3(s * 0.27, 0.27, -0.56)], [V2(0.050, 0.036), V2(0.052, 0.036), V2(0.044, 0.030), V2(0.034, 0.024), V2(0.019, 0.015), V2(0.003, 0.003)], sides: 12) { q, _ in V4(horn * (0.65 + 0.35 * sinf(q * 40) * (1 - q) + 0.35 * q), 0.45) }
            m.ball(1, V3(s * 0.112, 0.045, 0.12), V3(0.016, 0.022, 0.026), V4(0.006, 0.005, 0.005, 1))
            m.sheet(s < 0 ? 2 : 3, 6, 6) { u, q in let a = sinf(.pi * min(1, 0.08 + 0.92 * u)); return (V3(s * 0.26 * u, 0.02 * a, (q - 0.5) * 0.13 * a), V4(hide * (1.0 + 0.5 * (0.5 - abs(q - 0.5))), 0.2), 1) }
        }
        m.bent(10, rings: 12, sides: 18) { s, d in skin(s, V3(d.x, d.y, 0), 0.2) }
        for p in 11...14 { m.bent(p, rings: 12, sides: 12) { s, d in s > 0.94 ? V4(0.02, 0.018, 0.016, 0.4) : skin(s, V3(d.x, d.y * 0.3, 0), 1.6 * smooth(0.30, 0.75, s)) } }        // (the mud begins at the knee)
        m.bent(15, rings: 12, sides: 8, thick: { $0 > 0.80 ? 1 + 2.4 * sinf((min($0, 1) - 0.80) / 0.20 * .pi) : 1 }) { s, _ in V4(s > 0.8 ? V3(0.012, 0.011, 0.010) : hide, 0.2) }
        return m
    }

    /// A dragonfly: looks along +z, its tail 0.62 long, its body 1.
    private static func dragonfly() -> FieldLifeMesh {
        var m = FieldLifeMesh()
        let gold = V3(0.44, 0.185, 0.022)
        m.body(0, [V3(0, 0, -0.62), V3(0, 0.004, -0.60), V3(0, 0.012, -0.40), V3(0, 0.012, -0.10), V3(0, 0.02, 0.04), V3(0, 0.03, 0.16), V3(0, 0.02, 0.25), V3(0, 0.015, 0.28)], [V2(0.004, 0.004), V2(0.022, 0.018), V2(0.022, 0.019), V2(0.021, 0.020), V2(0.045, 0.055), V2(0.052, 0.060), V2(0.026, 0.028), V2(0.01, 0.01)], sides: 12) { s, n in V4(mix(gold, V3(0.030, 0.016, 0.006), t: max(0.75 * smooth(0.5, 0.9, sinf(s * 60)), 0.6 * smooth(0.75, 0.95, n.y))), 0.6) }
        for s: Float in [-1, 1] { m.ball(0, V3(s * 0.034, 0.025, 0.31), V3(0.040, 0.042, 0.042), V4(0.16, 0.045, 0.02, 1)) }
        for (p, z0, len, d) in [(1, Float(0.14), Float(0.62), Float(-1)), (2, 0.14, 0.62, 1), (3, 0.05, 0.56, -1), (4, 0.05, 0.56, 1)] {
            m.sheet(p, 12, 4) { u, q in
                let w = 0.135 * powf(max(0, sinf(.pi * min(1, 0.10 + 0.86 * u))), 0.6), rib = smooth(0.2, 0, q), spot: Float = u > 0.80 && u < 0.90 && q < 0.35 ? 1 : 0
                return (V3(d * len * u, 0, z0 + 0.03 - q * w - (p > 2 ? 0.16 : 0.02) * u), V4(mix(V3(0.50, 0.50, 0.46), V3(0.10, 0.05, 0.02), t: max(spot, rib * 0.6)), 1), 0.20 + 0.55 * spot + 0.25 * rib)
            }
        }
        return m
    }

    /// A small white butterfly: looks along +z, each wing about 1 long.
    private static func butterfly() -> FieldLifeMesh {
        var m = FieldLifeMesh()
        m.body(0, [V3(0, 0, -0.42), V3(0, 0, -0.36), V3(0, 0.01, -0.1), V3(0, 0.02, 0.10), V3(0, 0.02, 0.26), V3(0, 0.02, 0.34)], [V2(0.01, 0.01), V2(0.040, 0.040), V2(0.050, 0.050), V2(0.075, 0.075), V2(0.050, 0.055), V2(0.01, 0.01)], sides: 8) { _, _ in V4(0.075, 0.070, 0.060, 0.1) }
        for s in 0..<2 {
            let d: Float = s == 0 ? -1 : 1
            m.sheet(1 + s, 10, 22) { u, q in
                // the fore wing's tip lies far out in front, the hind wing is round; a notch between them
                let a = mixf(-1.35, 1.10, q), r = 0.66 + 0.40 * expf(-powf((a - 0.62) / 0.34, 2)) + 0.14 * expf(-powf((a + 0.70) / 0.45, 2)) - 0.10 * expf(-powf((a + 0.02) / 0.13, 2)), tip = smooth(0.80, 0.94, u) * smooth(0.25, 0.55, a)
                return (V3(d * u * r * cosf(a), 0.03 * u * u, u * r * sinf(a) + 0.05), V4(mix(V3(0.70, 0.71, 0.62), V3(0.07, 0.07, 0.065), t: tip * 0.85), 0.05), 1)
            }
        }
        return m
    }

    // ------------------------------------------------------------------ placing
    private var out: UnsafeMutablePointer<M4>!
    /// Before anything is put into this picture.
    func start() { turn = (turn + 1) % ring.count; shown = []; out = ring[turn].contents().bindMemory(to: M4.self, capacity: FieldLife.most * FieldLife.parts) }

    /// The parts of one animal, collected before they are placed in the world.
    private struct Parts {
        let all: M4, size: Float
        var m = [M4](repeating: M4(0), count: FieldLife.parts)
        init(_ all: M4, _ size: Float) { self.all = all * scaling(V3(repeating: size)); self.size = size }
        mutating func set(_ i: Int, _ p: M4) { m[i] = all * p }
        /// a tube along a, b, c, d, this thick at each of them
        mutating func bend(_ i: Int, _ a: V3, _ b: V3, _ c: V3, _ d: V3, _ r: V4) {
            func at(_ p: V3, _ r: Float) -> V4 { let q = all * V4(p, 1); return V4(q.x, q.y, q.z, r * size) }
            m[i] = M4(columns: (at(a, r.x), at(b, r.y), at(c, r.z), at(d, r.w)))
        }
        mutating func bone(_ i: Int, _ a: V3, _ b: V3, _ r0: Float, _ r1: Float) { bend(i, a, a + (b - a) / 3, a + (b - a) * 2 / 3, b, V4(r0, mixf(r0, r1, 0.33), mixf(r0, r1, 0.67), r1)) }
    }
    private func put(_ k: Kind, _ p: Parts) {
        guard shown.count < FieldLife.most else { return }
        let at = shown.count * FieldLife.parts
        for i in 0..<FieldLife.parts { out[at + i] = p.m[i] }
        shown.append((k, at))
    }
    private static func turn(_ m: M4, _ p: V3) -> V3 { let q = m * V4(p, 1); return V3(q.x, q.y, q.z) }
    /// Two links from a to b that bend toward `way`: where their joint is.
    private static func knee(_ a: V3, _ b: V3, _ l0: Float, _ l1: Float, _ way: V3) -> V3 {
        let d = b - a, r = min(simd_length(d), (l0 + l1) * 0.999), u = simd_normalize(d), x = (r * r + l0 * l0 - l1 * l1) / (2 * r), w = simd_normalize(way - u * simd_dot(way, u) + V3(1e-5, 0, 0))
        return a + u * x + w * max(0, l0 * l0 - x * x).squareRoot()
    }
    private static func path(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ k: Float) -> V3 { let r = 1 - k; return a * (r * r * r) + b * (3 * r * r * k) + c * (3 * r * k * k) + d * (k * k * k) }

    // ------------------------------------------------------------------ the egret
    private struct Bird {
        var at = V3(), yaw: Float = 0
        var tilt: Float = 0.55       // how steeply the body stands
        var air: Float = 0           // 0 it stands … 1 it flies: the neck drawn in, the legs behind
        var reach: Float = 0.5       // the neck: 0 drawn in … 1 up
        var strike: Float = 0, preen: Float = 0
        var head = V2()              // turned to its left, down
        var open: Float = 0, beat: Float = 0, much: Float = 0
        var crouch: Float = 0
        var step = V2(), lift = V2() // how far each foot is in front, and off the ground
        var shade: Float = 1
    }
    private func put(_ b: Bird, size: Float) {
        let L = FieldLife.self
        var p = Parts(translation(b.at) * rotY(b.yaw), size)
        let body = translation(V3(0, 0.46 - 0.11 * b.crouch, 0)) * rotX(-b.tilt), fwd = V3(0, sinf(b.tilt), cosf(b.tilt)), up = V3(0, cosf(b.tilt), -sinf(b.tilt))
        p.set(0, body)
        if b.open < 0.35 { p.set(1, body) }
        // ---- neck and head
        let n0 = L.turn(body, V3(0, 0.030, 0.150)), stand = 1 - b.air
        var h = mix(n0 + V3(0, 0.150, 0.050), n0 + V3(0, 0.430, 0.085), t: b.reach), p1 = mix(n0 + V3(0, 0.010, 0.170), n0 + V3(0, 0.130, 0.185), t: b.reach), p2 = mix(h + V3(0, -0.020, -0.200), h + V3(0, -0.150, -0.150), t: b.reach)
        h = mix(h, n0 + V3(0, -0.230, 0.360), t: b.strike); p1 = mix(p1, n0 + V3(0, 0.120, 0.120), t: b.strike); p2 = mix(p2, n0 + V3(0, 0.020, 0.330), t: b.strike)
        h = mix(h, n0 + V3(0.020, 0.115, 0.115), t: b.preen); p1 = mix(p1, n0 + V3(0, 0.200, 0.070), t: b.preen); p2 = mix(p2, n0 + V3(0.01, 0.240, 0.110), t: b.preen)
        h = mix(h, n0 + fwd * 0.085 + up * 0.050, t: b.air); p1 = mix(p1, n0 + fwd * 0.120 - up * 0.030, t: b.air); p2 = mix(p2, n0 + fwd * 0.000 + up * 0.105, t: b.air)
        p.bend(10, n0 - fwd * 0.085 - up * 0.012, p1, p2, h, V4(0.044, 0.038, 0.017, 0.0195))
        p.set(2, translation(h) * rotY(b.head.x * stand) * rotX(mixf(b.head.y + 1.05 * b.strike + 1.95 * b.preen, 0.02, b.air)) * translation(V3(0, 0, 0.018)))
        // ---- legs
        for i in 0..<2 {
            let d: Float = i == 0 ? -1 : 1, hip = L.turn(body, V3(d * 0.030, -0.045, -0.015)), st = i == 0 ? b.step.x : b.step.y, lf = i == 0 ? b.lift.x : b.lift.y
            let foot = mix(V3(d * 0.030, 0.006 + lf, 0.030 + st), L.turn(body, V3(d * 0.016, -0.030, -0.545)), t: b.air), kn = mix(L.knee(hip, foot, 0.205, 0.235, V3(0, 0, -1)), (hip + foot) * 0.5, t: b.air)
            p.bone(11 + i, hip, hip + (kn - hip) * 0.55, 0.031, 0.010); p.bone(13 + i, hip, kn, 0.0085, 0.0075); p.bone(15 + i, kn, foot, 0.0078, 0.0070)
            p.set(7 + i, translation(foot - V3(0, 0.006, 0) * stand) * rotX(1.45 * b.air + 0.9 * smooth(0, 0.05, lf)))
        }
        if b.air < 0.02, b.shade > 0 { p.set(9, scaling(V3(repeating: b.shade))) }
        // ---- wings
        if b.open > 0.02 {
            let f = sinf(b.beat) * b.much, late = sinf(b.beat - 0.8) * b.much, shut = 1 - b.open
            for i in 0..<2 {
                let d: Float = i == 0 ? -1 : 1, arm = body * translation(V3(d * 0.045, 0.045, 0.075)) * rotZ(d * (0.10 + 0.62 * f)) * rotY(d * (0.06 + 1.25 * shut)) * rotX(-0.10 * f)
                p.set(3 + i * 2, arm * scaling(V3(1 - 0.35 * shut, 1, 1 - 0.3 * shut))); p.set(4 + i * 2, arm * translation(V3(d * 0.285 * (1 - 0.35 * shut), 0, 0)) * rotZ(d * (0.05 + 0.48 * late)) * rotY(d * (0.10 + 0.30 * shut)) * scaling(V3(1 - 0.55 * shut, 1, 1 - 0.3 * shut)))
            }
        }
        put(.egret, p)
    }
    private static let lands: Float = 6.2, goes: Float = 33.2
    /// The way in and the way out: from far on the right, off to far on the left.
    private static func flown(_ s: Float, _ b: inout Bird, down: V3, off: V3, facing: Float, leaving: Float, size: Float) {
        func fly(_ g: (Float) -> V3, _ k: Float) { b.at = g(k); let f = simd_normalize(g(min(1, k + 0.01)) - g(max(0, k - 0.01)) + V3(1e-4, 0, 0)); b.yaw = atan2f(f.x, f.z); b.tilt = asinf(max(-1, min(1, f.y))) + 0.06 }
        func toward(_ a: Float, _ c: Float, _ k: Float) -> Float { a + atan2f(sinf(c - a), cosf(c - a)) * k }
        b.beat = s * 2 * .pi * 2.5; b.shade = 0
        if s < lands {
            let k = s / lands, u = 1 - powf(1 - k, 1.5), from = simd_normalize(V3(0.72, 0, -0.69))
            fly({ path(V3(62, 15, -58), V3(30, 7, -30), down + from * 4.5 + V3(0, -0.10, 0), down, $0) }, u)
            // it brakes: the body comes up, the legs reach out, the wings beat against the air
            let brake = smooth(0.82, 0.95, k), feet = smooth(0.86, 0.985, k)
            b.yaw = toward(b.yaw, facing, smooth(0.90, 1, k)); b.tilt = mixf(b.tilt, 0.95, brake) + (0.55 - 0.95) * smooth(0.96, 1, k)
            b.air = 1 - feet; b.reach = 0.35; b.open = 1; b.much = mixf(0.30 + 0.70 * smooth(0.25, 0.55, 0.5 + 0.5 * sinf(s * 1.9)), 1.15, brake)
        } else {
            let k = (s - goes) / (40 - goes), u = 0.35 * k + 0.65 * k * k
            fly({ path(off, off + V3(-2.2, 1.2, 0.4), V3(-26, 8, -22), V3(-64, 17, -58), $0) }, u)
            b.yaw = toward(leaving, b.yaw, smooth(0, 0.14, k)); b.tilt = mixf(0.70, b.tilt, smooth(0, 0.12, k)); b.air = smooth(0.01, 0.13, k); b.reach = 0.6; b.open = 1; b.much = 1.15 - 0.25 * smooth(0.1, 0.4, k)
        }
    }
    /// The egret at `s` seconds: on the car's wing, or in the rice.
    func egret(_ s: Float, onWing: Bool) {
        let L = FieldLife.self
        var b = Bird()
        let quick: (Float) -> Float = { smooth(0, 0.12, $0) }
        if onWing {
            let at = FieldPlan.world(V3(2.07, 1.208, 0.10)), facing: Float = -0.85
            b.at = at; b.yaw = facing; b.shade = 1
            if s < L.lands || s > L.goes { L.flown(s, &b, down: at, off: at, facing: facing, leaving: facing - 0.25, size: 0.62) } else {
                // it folds its wings, looks about, puts its feathers in order, draws in its neck, wakes, and is off
                b.open = 1 - smooth(L.lands, L.lands + 0.55, s) + smooth(L.goes - 0.28, L.goes, s); b.much = smooth(L.lands + 0.4, L.lands, s) * 0.8; b.beat = s * 2 * .pi * 2.5
                b.crouch = 0.7 * smooth(L.lands + 0.5, L.lands, s) * smooth(L.lands - 0.01, L.lands + 0.1, s) + smooth(L.goes - 0.45, L.goes - 0.12, s) * smooth(L.goes + 0.01, L.goes - 0.08, s)
                b.preen = smooth(14.6, 15.6, s) * smooth(21.4, 20.6, s); b.reach = mixf(0.35, 0.95, smooth(7, 7.8, s)) - 0.75 * smooth(23.4, 25.2, s) * smooth(30.2, 29.6, s)
                let k = floorf(s * 0.62), a = hash2i(Int32(k) - 1, 71), c = hash2i(Int32(k), 71)
                b.head = V2((mixf(a, c, quick(s * 0.62 - k)) - 0.5) * 1.7, 0.10) * (1 - b.preen) + V2(0.5 + 0.10 * sinf(s * 9), 0.10 * sinf(s * 13)) * b.preen
                b.yaw -= 0.25 * smooth(12.6, 13.2, s); b.lift.x = 0.05 * max(0, sinf((s - 12.6) / 0.3 * .pi)) * (s < 12.9 && s > 12.6 ? 1 : 0); b.lift.y = 0.05 * (s > 12.9 && s < 13.2 ? sinf((s - 12.9) / 0.3 * .pi) : 0)
                b.tilt = 0.62 + 0.10 * b.reach - 0.12 * b.preen + 0.35 * b.crouch + 0.025 * sinf(s * 34) * smooth(21.6, 21.7, s) * smooth(22.5, 22.3, s)
            }
            put(b, size: 0.62)
        } else {
            // it wades down the old bank toward us: a slow step, a pause; twice the bill shoots down
            let from = V3(6.7, 0.07, -8.8), way = simd_normalize(V3(-0.62, 0, 0.78)), facing = atan2f(way.x, way.z), stride: Float = 0.30, gone = L.wade(L.goes)
            func spot(_ n: Float) -> V3 { from + way * (n * stride) }
            if s < L.lands || s > L.goes { L.flown(s, &b, down: from, off: spot(gone), facing: facing, leaving: facing, size: 0.95) } else {
                let n = L.wade(s), k = floorf(n), u = n - k, e = smooth(0.1, 0.9, u), left = Int(k) % 2 == 0
                b.at = spot(n); b.yaw = facing + 0.10 * sinf(s * 0.4)
                // (the feet stay where they stand; the one that steps is lifted out of the water)
                let still = 0.5 * (0.5 - u), goes = -0.5 * (0.5 - u) + (e - u) * 0.5; b.step = (left ? V2(goes, still) : V2(still, goes)) * (stride / 0.95); b.lift = (left ? V2(1, 0) : V2(0, 1)) * (0.10 * sinf(.pi * u))
                func hit(_ t: Float) -> Float { smooth(t, t + 0.13, s) * smooth(t + 0.85, t + 0.35, s) }
                b.strike = max(hit(14.6), hit(25.4)); let aim = max(smooth(12.6, 14.2, s) * smooth(15.6, 15.4, s), smooth(23.4, 25, s) * smooth(26.4, 26.2, s)), gulp = max(expf(-powf((s - 15.9) / 0.35, 2)), expf(-powf((s - 26.7) / 0.35, 2)))
                b.reach = 0.80 - 0.38 * aim + 0.10 * sinf(u * 2 * .pi) * (u > 0 ? 1 : 0) + 0.2 * gulp; b.tilt = 0.62 - 0.30 * aim - 0.20 * b.strike
                let q = floorf(s * 0.5), a = hash2i(Int32(q) - 1, 72), c = hash2i(Int32(q), 72); b.head = V2((mixf(a, c, quick(s * 0.5 - q)) - 0.5) * 1.3 * (1 - aim), 0.12 + 0.40 * aim - 0.75 * gulp)
                b.open = 1 - smooth(L.lands, L.lands + 0.55, s) + smooth(L.goes - 0.28, L.goes, s); b.much = smooth(L.lands + 0.4, L.lands, s) * 0.8; b.beat = s * 2 * .pi * 2.5
                b.crouch = smooth(L.goes - 0.45, L.goes - 0.12, s) * smooth(L.goes + 0.01, L.goes - 0.08, s); b.shade = 0
            }
            put(b, size: 0.95)
        }
    }
    /// How many steps it has made by then.
    private static func wade(_ s: Float) -> Float {
        var n: Float = 0
        for (i, t) in [Float(8.2), 9.8, 11.4, 17.4, 19.0, 20.6, 22.2, 28.4, 30.0].enumerated() { n = s > t + 1.3 ? Float(i + 1) : s > t ? Float(i) + (s - t) / 1.3 : n }
        return n
    }

    // ------------------------------------------------------------------ the frog
    /// A leap from a to b that rises `over` above the higher end: thrown, then falling.
    private static func leap(_ a: V3, _ b: V3, over: Float) -> (lasts: Float, at: (Float) -> V3) {
        let g: Float = 9.81, top = max(a.y, b.y) + over, v = (2 * g * (top - a.y)).squareRoot(), t = v / g + (2 * (top - b.y) / g).squareRoot()
        return (t, { let k = $0 / t; return V3(mixf(a.x, b.x, k), a.y + v * $0 - g / 2 * $0 * $0, mixf(a.z, b.z, k)) })
    }
    private static let perched = V2(-1.56, -0.06)
    private func bonnet(_ p: V2) -> V3 { FieldPlan.world(V3(p.x, (car.skin(p.x, p.y)?.y ?? 0.7) + 0.002, p.y)) }
    private lazy var stops = [FieldPlan.world(V3(-2.42, 0.10, -0.42)), bonnet(V2(-1.96, -0.36)), bonnet(FieldLife.perched), FieldPlan.world(V3(-2.62, 0.10, -0.75))]
    private lazy var leaps = [FieldLife.leap(stops[0], stops[1], over: 0.13), FieldLife.leap(stops[1], stops[2], over: 0.12), FieldLife.leap(stops[2], stops[3], over: 0.16)]
    private static let leapsAt: [Float] = [0.7, 2.9, 10.3]
    /// The frog at `s` seconds: out of the green on to the bonnet, beside the mascot, and off again. Returns where it is, or was last.
    func frog(_ s: Float) -> V3 {
        let L = FieldLife.self, size: Float = 0.135, starts = L.leapsAt
        guard s > starts[0], s < starts[2] + leaps[2].lasts else { return s < 1 ? stops[0] : stops[3] }
        var p = stops[0], way = simd_normalize(stops[1] - stops[0]), stretch: Float = 0, pitch: Float = -0.40, air = false
        for i in 0..<3 where s >= starts[i] {
            let l = leaps[i], k = (s - starts[i]) / l.lasts, d = simd_normalize(stops[i + 1] - stops[i])
            if k < 1 {
                p = l.at(s - starts[i]); way = d; air = true
                stretch = smooth(0, 0.20, k) * (1 - 0.85 * smooth(0.50, 0.95, k)); let f = l.at(s - starts[i] + 0.01) - l.at(s - starts[i] - 0.01); pitch = -atan2f(f.y, hypotf(f.x, f.z)) * 0.9 - 0.2 * smooth(0.6, 1, k)
            } else { p = stops[i + 1]; way = d; pitch = -0.40 + 0.18 * expf(-(k - 1) * l.lasts * 14) }
        }
        if !air {
            // it turns in two short moves: to the one beside it, then to us and the way out
            let seat = simd_normalize(FieldPlan.world(FieldPlan.seat) - stops[2]), off = simd_normalize(stops[3] - stops[2])
            if s > starts[1] { way = simd_normalize(mix(mix(way, seat, t: 0.75 * smooth(4.6, 4.85, s)), off, t: smooth(8.0, 8.3, s))) }
            let ready = max(smooth(starts[1] - 0.45, starts[1] - 0.1, s) * (s < starts[1] ? 1 : 0), smooth(starts[2] - 0.5, starts[2] - 0.1, s)); pitch += 0.16 * ready; p.y -= 0.012 * ready * size
        }
        // it stands on the metal as steep as it lies there
        let level = air ? V3(0, 1, 0) : { let e: Float = 0.06, c = s < starts[1] ? V2(-1.96, -0.36) : L.perched, a = bonnet(c + V2(e, 0)) - bonnet(c - V2(e, 0)), b = bonnet(c + V2(0, e)) - bonnet(c - V2(0, e)); let n = simd_normalize(simd_cross(b, a)); return n.y < 0 ? -n : n }()
        let z = simd_normalize(way - level * simd_dot(way, level)), x = simd_cross(level, z)
        var q = Parts(M4(columns: (V4(x, 0), V4(level, 0), V4(z, 0), V4(p, 1))), size)
        let body = translation(V3(0, 0.02 + 0.06 * stretch, 0)) * rotX(pitch), throat = 1 + 0.32 * max(0, sinf(s * 7.5)) * (air ? 0 : 1)
        q.set(0, body); q.set(1, body * translation(V3(0, 0.115, 0.33)) * scaling(V3(throat, throat, 1)))
        for i in 0..<2 {
            let d: Float = i == 0 ? -1 : 1, hip = L.turn(body, V3(d * 0.12, 0.12, -0.36)), sh = L.turn(body, V3(d * 0.17, 0.12, 0.20))
            // folded: the knees out in front, the heels by the hips; stretched: one long line behind
            let heel = mix(V3(d * 0.27, 0.025, -0.40), L.turn(body, V3(d * 0.13, 0.06, -1.10)), t: stretch), toe = mix(V3(d * 0.36, 0.012, -0.02), L.turn(body, V3(d * 0.17, 0.02, -1.45)), t: stretch), kn = L.knee(hip, heel, 0.44, 0.44, V3(d * 0.9, 0.35, 0.9))
            let hand = mix(V3(d * 0.25, 0.010, 0.30), L.turn(body, V3(d * 0.21, 0.0, 0.05)), t: stretch * (air ? 1 : 0.5)), el = L.knee(sh, hand, 0.17, 0.17, V3(d * 0.8, 0.1, -0.7))
            q.bone(10 + i * 4, hip, kn, 0.090, 0.058); q.bone(11 + i * 4, kn, heel, 0.056, 0.030); q.bone(12 + i * 4, sh, el, 0.048, 0.034); q.bone(13 + i * 4, el, hand, 0.034, 0.022)
            func flat(_ a: V3, _ to: V3) -> M4 { let f = simd_normalize(to), r = simd_normalize(simd_cross(V3(0, 1, 0), f)); return M4(columns: (V4(r, 0), V4(simd_cross(f, r), 0), V4(f, 0), V4(a, 1))) }
            q.set(3 + i, flat(hand, V3(d * 0.35, -0.02, 1))); q.set(5 + i, flat(heel, toe - heel + V3(0, 1e-4, 0)))
        }
        if !air { q.set(2, M4(1)) }
        put(.frog, q)
        return p
    }

    // ------------------------------------------------------------------ the buffalo
    /// The buffalo at `s` seconds (of 70): out of the wood, grazing in the open, and back into the green. An egret rides on it.
    func buffalo(_ s: Float) {
        let L = FieldLife.self, eye = V3(FieldPlan.eye.x, 0, FieldPlan.eye.z)
        // (as seen from our eye: right, away)
        let a = eye + V3(-22.5, 0, -47), b = eye + V3(-13.4, 0, -43.6), c = eye + V3(-12.2, 0, -44.6), d = eye + V3(-18.6, 0, -58.5)
        func at(_ s: Float) -> V3 { let u = smooth(0, 24, s) * 0.5 + min(1, max(0, s / 24)) * 0.5, v = smooth(24, 45, s), w = smooth(44, 72, s) * 0.4 + min(1, max(0, (s - 44) / 28)) * 0.6; return s < 24 ? a + (b - a) * u : s < 44 ? b + (c - b) * v : L.path(c, c + V3(1.6, 0, -1.8), c + V3(0.6, 0, -7), d, w) }
        let p = at(s), way = at(s + 0.6) - at(s - 0.6), speed = simd_length(way) / 1.2, calm = 1 - smooth(0.05, 0.22, speed)
        let turned = simd_normalize(mix(way + V3(1e-3, 0, 0), V3(0.80, 0, 0.30), t: calm)), graze = smooth(20, 23, s) * (1 - smooth(43, 45.5, s)) * (1 - smooth(32, 33.2, s) * smooth(37.5, 36.4, s))
        // (its steps follow the way it has gone)
        let gone = s < 24 ? simd_distance(p, a) : 9.6 + simd_distance(p, b), beat = gone / 1.15 * 2 * .pi, gait = 1 - calm
        var q = Parts(translation(p) * rotY(atan2f(turned.x, turned.z)), 1.06)
        let body = translation(V3(0.012 * sinf(beat) * gait, 0.012 * sinf(beat * 2) * gait, 0)) * rotZ(0.014 * sinf(beat) * gait)
        q.set(0, body)
        let chew = graze * 0.03 * sinf(s * 4.2), poll = mix(V3(0, 1.12 + 0.03 * sinf(beat * 2) * gait, 1.26), V3(0.10 * sinf(s * 0.45), 0.72, 1.22), t: graze) + V3(0, chew, 0)
        q.bend(10, L.turn(body, V3(0, 1.02, 0.56)), L.turn(body, V3(0, 1.08, 0.86)), poll + V3(0, 0.02, -0.24), poll + V3(0, -0.02, 0.02), V4(0.30, 0.22, 0.155, 0.12))
        let head = translation(poll) * rotY(0.18 * sinf(s * 0.45) * graze + 0.35 * smooth(33, 34, s) * smooth(37, 36, s)) * rotX(mixf(0.42, 1.12, graze) + chew)
        q.set(1, head)
        for i in 0..<2 {
            let d: Float = i == 0 ? -1 : 1, flick = 0.6 * max(0, sinf(s * 11)) * smooth(0.72, 0.8, sinf(s * 0.9 + d))
            q.set(2 + i, head * translation(V3(d * 0.12, 0.05, -0.02)) * rotZ(-d * (0.35 - flick)))
        }
        for (i, l) in [V4(-0.19, 0.92, 0.50, 0), V4(0.19, 0.92, 0.50, 1), V4(-0.20, 0.92, -0.66, 0.75), V4(0.20, 0.92, -0.66, 1.75)].enumerated() {
            let w = beat + l.w * .pi, z = 0.27 * sinf(w) * gait, up = 0.12 * max(0, cosf(w)) * gait, back: Float = i > 1 ? -0.10 : 0.03, hip = L.turn(body, V3(l.x, l.y, l.z))
            q.bend(11 + i, hip, V3(hip.x, 0.52, hip.z + back * 0.2 + z * 0.3), V3(hip.x, 0.30 + up, hip.z + back * 2.0 + z * 0.6), V3(hip.x, 0.02 + up, hip.z + z), V4(0.15, 0.085, 0.052, 0.062))
        }
        let sway = 0.22 * sinf(s * 1.7) * smooth(-0.2, 0.6, sinf(s * 0.31)), root = L.turn(body, V3(0, 1.14, -0.95))
        q.bend(15, root, root + V3(0, -0.10, -0.12), root + V3(sway * 0.6, -0.42, -0.10), root + V3(sway * 1.6, -0.72, -0.06 - abs(sway) * 0.4), V4(0.034, 0.022, 0.016, 0.014))
        put(.buffalo, q)

        var e = Bird(); let k = floorf(s * 0.5), u = smooth(0, 0.15, s * 0.5 - k)
        e.at = L.turn(q.all * body, V3(0.02, 1.255, -0.18)); e.yaw = atan2f(turned.x, turned.z) + 0.5 - 1.1 * smooth(27, 27.5, s); e.tilt = 0.60 + 0.05 * sinf(beat * 2) * gait; e.shade = 0
        e.reach = 0.55 + 0.35 * mixf(hash2i(Int32(k) - 1, 81), hash2i(Int32(k), 81), u); e.head = V2((mixf(hash2i(Int32(k) - 1, 82), hash2i(Int32(k), 82), u) - 0.5) * 1.8, 0.1); e.strike = 0.7 * smooth(29, 29.15, s) * smooth(29.9, 29.4, s)
        put(e, size: 0.58)
    }

    // ------------------------------------------------------------------ over the tips
    /// Butterflies and dragonflies. much: 0 they are down in the green … 1 they fly.
    func small(_ t: Float, much: Float, seed: Int32) {
        guard much > 0.01 else { return }
        let down = -0.9 * (1 - much)
        for (i, c) in [V3(1.75, 0.90, 1.9), V3(-2.3, 0.95, 0.2), V3(1.4, 1.05, -4.6), V3(-3.6, 1.0, -4.8)].enumerated() {
            let n = Int32(i), a = hash2i(n, seed &+ 5) * 40, v = 0.8 + 0.4 * hash2i(n, seed &+ 6), wide: Float = i < 2 ? 0.8 : 1.6
            // it wanders in loops that never quite repeat, and every beat throws it up a little
            func at(_ t: Float) -> V3 { let u = t * v + a; return c + V3(sinf(u * 0.37) * 1.0 + sinf(u * 0.93 + 1) * 0.42, 0.20 * sinf(u * 0.71 + 2) + 0.09 * sinf(u * 2.3), cosf(u * 0.31) * 0.8 + sinf(u * 1.07) * 0.36) * V3(wide, 1, wide) }
            let f = simd_normalize(at(t + 0.08) - at(t - 0.08) + V3(1e-4, 0, 0)), w = (t + a) * 2 * .pi * 7.5, rest = smooth(0.80, 0.95, sinf(t * 0.83 + a)), flap = mixf(0.35 + 0.95 * sinf(w), 0.55, rest)
            var p = Parts(translation(at(t) + V3(0, down - 0.012 * cosf(w) * (1 - rest), 0)) * rotY(atan2f(f.x, f.z)) * rotX(-0.25), 0.030)
            p.set(0, M4(1)); p.set(1, rotZ(-flap)); p.set(2, rotZ(flap))
            put(.butterfly, p)
        }
        for (i, c) in [V3(1.45, 0.86, 2.3), V3(-1.7, 0.90, 2.5), V3(3.3, 1.05, -2.4)].enumerated() {
            // it stands in the air, darts, stands again
            let n = Int32(i) + seed, every = 1.7 + 0.5 * Float(i), time = t + 9 * Float(i)
            func spot(_ k: Float) -> V3 { let j = Int32(truncatingIfNeeded: Int(k)) &* 3 &+ n; return c + V3((hash2i(j, 61) - 0.5) * 1.6, (hash2i(j, 62) - 0.4) * 0.40, (hash2i(j, 63) - 0.5) * 1.2) }
            let k = floorf(time / every), u = time / every - k, a = spot(k), b = spot(k + 1), e = smooth(0.62, 0.84, u)
            let p = a + (b - a) * e + V3(sinf(t * 2.3 + Float(i)), sinf(t * 3.1 + 1), cosf(t * 1.9)) * 0.010 + V3(0, down, 0), was = simd_normalize(a - spot(k - 1) + V3(0.001, 0, 0)), will = simd_normalize(b - a + V3(0.001, 0, 0))
            let f = simd_normalize(mix(was, will, t: smooth(0.40, 0.62, u)) + V3(0.001, 0, 0))
            var q = Parts(translation(p) * rotY(atan2f(f.x, f.z)) * rotX(0.10 + e * (1 - e)), 0.056)
            q.set(0, M4(1)); for i in 1...4 { let d: Float = i % 2 == 1 ? -1 : 1; q.set(i, translation(V3(d * 0.03, 0.05, 0)) * rotZ(d * (0.10 + 0.55 * sinf(t * 190 + (i > 2 ? 2.4 : 0))))) }
            put(.dragonfly, q)
        }
    }

    // ------------------------------------------------------------------ drawing
    /// Before the wood is drawn: whoever stands among its trees is covered by them.
    func draw(_ e: MTLRenderCommandEncoder) { draw(e) { $0 != .dragonfly } }
    /// After it: what one can see through.
    func drawClear(_ e: MTLRenderCommandEncoder) { draw(e) { $0 == .dragonfly } }
    private func draw(_ e: MTLRenderCommandEncoder, _ which: (Kind) -> Bool) {
        guard shown.contains(where: { which($0.kind) }) else { return }
        e.setRenderPipelineState(pso); e.setDepthStencilState(gpu.depthWrite); e.setVertexBuffer(vb, offset: 0, index: 0)
        for s in shown where which(s.kind) {
            e.setVertexBuffer(ring[turn], offset: s.at * MemoryLayout<M4>.stride, index: 4)
            e.drawIndexedPrimitives(type: .triangle, indexCount: spans[s.kind.rawValue].count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: spans[s.kind.rawValue].from * 4)
        }
    }
    /// Fireflies: how many of them are about, 0…1.
    func drawFireflies(_ e: MTLRenderCommandEncoder, much: Float) {
        guard much > 0.01 else { return }
        var u = much
        e.setRenderPipelineState(flyPSO); e.setDepthStencilState(gpu.depthRead); e.setVertexBytes(&u, length: 4, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 170)
    }
    /// The beam of the car's lamp in the mist.
    func drawLamp(_ e: MTLRenderCommandEncoder) {
        e.setRenderPipelineState(lampPSO); e.setDepthStencilState(gpu.depthRead)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
}
