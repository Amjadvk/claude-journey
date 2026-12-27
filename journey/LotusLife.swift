// Clawper — Koi Pond: who comes by. A frog that climbs on to a leaf and leaps, the kingfisher that dives from the brass lamp, a dragonfly over the lotus.
// Each is one small mesh in parts; a part is placed by its own matrix, worked out here from the time alone, so every screen and every picture agree.
import Metal
import simd

final class LotusLife {
    static let parts = 16
    private struct Mesh { var v: [LotusVert] = [], i: [UInt32] = [] }
    private let vb, ib: MTLBuffer
    private var spans: [(from: Int, count: Int)] = []
    let ring: LotusRing
    /// what is drawn now: which mesh, and where its matrices start
    private var shown: [(mesh: Int, at: Int)] = []

    init(gpu: GPU) {
        var v: [LotusVert] = [], i: [UInt32] = []
        for m in [LotusLife.frog(), LotusLife.bird(), LotusLife.fly(), LotusLife.bowls()] {
            let base = UInt32(v.count)
            spans.append((i.count, m.i.count)); v += m.v; i += m.i.map { $0 + base }
        }
        vb = gpu.buf(v); ib = gpu.buf(i)
        ring = LotusRing(gpu, bytes: 4 * LotusLife.parts * 64)
    }

    // ------------------------------------------------------------------ meshes
    /// A tube through `at`, its rings `r` wide and high, coloured by where along it (0…1) and which way it looks.
    private static func tube(_ m: inout Mesh, part: Int, _ at: [V3], _ r: [V2], sides: Int = 14, colour: (Float, V3) -> V4) {
        let base = UInt32(m.v.count), n = at.count
        // the ways across stay level, so that high means high
        var pts: [[V3]] = []
        for j in 0..<n {
            let a = at[max(j - 1, 0)], b = at[min(j + 1, n - 1)], f = simd_normalize(b - a + V3(1e-5, 0, 0))
            var x = simd_cross(V3(0, 1, 0), f); x = simd_length(x) < 0.05 ? V3(1, 0, 0) : simd_normalize(x)
            let y = simd_cross(f, x)
            pts.append((0...sides).map { k in let c = Float(k) / Float(sides) * 2 * .pi; return at[j] + x * (cosf(c) * r[j].x) + y * (sinf(c) * r[j].y) })
        }
        for j in 0..<n { for k in 0...sides {
            let u = pts[j][(k + 1) % sides] - pts[j][(k + sides - 1) % sides], w = pts[min(j + 1, n - 1)][k] - pts[max(j - 1, 0)][k]
            var nn = simd_cross(w, u); nn = simd_length(nn) < 1e-9 ? simd_normalize(at[min(j + 1, n - 1)] - at[max(j - 1, 0)]) * (j == 0 ? -1 : 1) : simd_normalize(nn)
            if simd_dot(nn, pts[j][k] - at[j]) < -1e-6 { nn = -nn }
            m.v.append(LotusVert(pos: V4(pts[j][k], Float(part)), nrm: V4(nn, 1), uv: colour(Float(j) / Float(n - 1), nn)))
        } }
        let row = UInt32(sides + 1)
        for j in 0..<UInt32(n - 1) { for k in 0..<UInt32(sides) { let a = base + j * row + k; m.i += [a, a + 1, a + row + 1, a, a + row + 1, a + row] } }
    }
    private static func ball(_ m: inout Mesh, part: Int, _ c: V3, _ r: V3, _ colour: V4) {
        let n = 8, z = (0...n).map { -cosf(Float($0) / Float(n) * .pi) }
        tube(&m, part: part, z.map { c + V3(0, 0, $0 * r.z) }, z.map { let s = max(0, 1 - $0 * $0).squareRoot() + 0.001; return V2(s * r.x, s * r.y) }, sides: 12) { _, _ in colour }
    }
    /// A flat sheet: rows of points, each with a colour; `solid` is how much it covers.
    private static func sheet(_ m: inout Mesh, part: Int, _ nu: Int, _ nv: Int, _ f: (Float, Float) -> (V3, V4, Float)) {
        let base = UInt32(m.v.count), row = UInt32(nu + 1)
        for j in 0...nv { for i in 0...nu {
            let u = Float(i) / Float(nu), v = Float(j) / Float(nv), p = f(u, v), e: Float = 0.01
            var n = simd_cross(f(u + e, v).0 - f(u - e, v).0, f(u, v + e).0 - f(u, v - e).0); n = simd_length(n) < 1e-10 ? V3(0, 1, 0) : simd_normalize(n)
            m.v.append(LotusVert(pos: V4(p.0, Float(part)), nrm: V4(n.y < 0 ? -n : n, p.2), uv: p.1))
        } }
        for j in 0..<UInt32(nv) { for i in 0..<UInt32(nu) { let a = base + j * row + i; m.i += [a, a + 1, a + row + 1, a, a + row + 1, a + row] } }
    }

    // ---- the frog: looks along +z, its body 1 long
    private static func frog() -> Mesh {
        var m = Mesh()
        let green = V3(0.115, 0.175, 0.030), dark = V3(0.035, 0.058, 0.014), pale = V3(0.42, 0.41, 0.24)
        let z: [Float] = [-0.52, -0.46, -0.34, -0.18, 0.0, 0.16, 0.30, 0.42, 0.49, 0.51], y: [Float] = [0.10, 0.11, 0.14, 0.17, 0.195, 0.205, 0.20, 0.185, 0.17, 0.165]
        let w: [Float] = [0.01, 0.08, 0.165, 0.225, 0.245, 0.235, 0.215, 0.165, 0.085, 0.01], h: [Float] = [0.01, 0.07, 0.12, 0.155, 0.17, 0.155, 0.125, 0.09, 0.05, 0.01]
        tube(&m, part: 0, z.indices.map { V3(0, y[$0], z[$0]) }, z.indices.map { V2(w[$0], h[$0]) }, sides: 20) { s, n in
            let stripe = expf(-powf((abs(n.x) - 0.52) / 0.10, 2)) * smooth(-0.1, 0.4, n.y), spot = smooth(0.55, 0.7, fbm(s * 9, n.x * 4, 3)) * smooth(0, 0.3, n.y)
            var c = mix(pale, green, t: smooth(-0.35, 0.10, n.y)); c = mix(c, dark, t: spot * 0.8); c = mix(c, V3(0.40, 0.36, 0.10), t: stripe * 0.7)
            return V4(c, 0.8)
        }
        for s: Float in [-1, 1] {
            ball(&m, part: 0, V3(s * 0.125, 0.315, 0.285), V3(0.062, 0.062, 0.068), V4(0.13, 0.19, 0.03, 0.8))
            ball(&m, part: 0, V3(s * 0.158, 0.325, 0.297), V3(0.042, 0.046, 0.052), V4(0.50, 0.34, 0.05, 1))
            ball(&m, part: 0, V3(s * 0.186, 0.328, 0.303), V3(0.020, 0.022, 0.036), V4(0.004, 0.004, 0.004, 1))
        }
        ball(&m, part: 1, V3(0, 0, 0), V3(0.15, 0.09, 0.13), V4(0.46, 0.45, 0.28, 0.6))           // its throat
        func limb(_ p: Int, _ a: Float, _ b: Float, foot: Bool) {
            // from 0 to 1 along z, drawn out between two joints by its matrix
            tube(&m, part: p, [V3(0, 0, -0.02), V3(0, 0, 0.1), V3(0, 0, 0.45), V3(0, 0, 0.9), V3(0, 0, 1.02)], [V2(0.01, 0.01), V2(a, a), V2((a + b) * 0.52, (a + b) * 0.52), V2(b, b), V2(0.01, 0.01)], sides: 10) { s, n in
                V4(mix(mix(green, pale, t: smooth(0.1, -0.7, n.y)), dark, t: smooth(0.6, 0.9, sinf(s * 17)) * 0.7), 0.7)
            }
            if foot { for k in -1...1 { let x = Float(k) * 0.13
                tube(&m, part: p, [V3(0, 0, 0.55), V3(x * 0.5, 0, 0.9), V3(x, 0, 1.28), V3(x * 1.06, 0, 1.33)], [V2(0.02, 0.016), V2(0.018, 0.015), V2(0.015, 0.013), V2(0.004, 0.004)], sides: 6) { _, _ in V4(green * 0.9, 0.6) }
            } }
        }
        for s in 0..<2 { limb(2 + s * 5, 0.085, 0.060, foot: false); limb(3 + s * 5, 0.055, 0.032, foot: false); limb(4 + s * 5, 0.030, 0.026, foot: true); limb(5 + s * 5, 0.045, 0.032, foot: false); limb(6 + s * 5, 0.032, 0.022, foot: true) }
        // its shadow on what it sits on
        sheet(&m, part: 12, 10, 10) { u, v in let p = V3((u - 0.5) * 0.95, 0, (v - 0.5) * 1.35), r = hypotf((u - 0.5) * 2, (v - 0.5) * 2); return (p, V4(0.004, 0.007, 0.003, 0), 0.72 * powf(max(0, 1 - r), 0.9)) }
        return m
    }

    // ---- the white-throated kingfisher: looks along +z, 1 from the tail to the tip of the bill
    private static let brown = V3(0.150, 0.045, 0.020), teal = V3(0.010, 0.230, 0.420), snow = V3(0.74, 0.70, 0.64), coral = V3(0.62, 0.050, 0.022)
    private static func bird() -> Mesh {
        var m = Mesh()
        let z: [Float] = [-0.26, -0.22, -0.13, -0.02, 0.09, 0.17, 0.22], w: [Float] = [0.012, 0.040, 0.082, 0.108, 0.105, 0.075, 0.04]
        tube(&m, part: 0, z.map { V3(0, 0, $0) }, w.map { V2($0, $0 * 1.04) }, sides: 18) { s, n in
            // brown sides, a white breast, a turquoise back
            var c = mix(brown, snow, t: smooth(0.50, 0.66, s) * smooth(0.25, -0.35, n.y) * smooth(0.95, 0.6, abs(n.x)))
            c = mix(c, teal, t: smooth(0.10, 0.38, n.y))
            return V4(c, 0.35)
        }
        sheet(&m, part: 0, 4, 8) { u, v in (V3((u - 0.5) * (0.075 + 0.025 * v), 0.012 - 0.02 * abs(u - 0.5), -0.20 - 0.24 * v), V4(teal * (0.8 + 0.2 * v), 0.35), 1) }
        // the head turns on its own: 0 is the neck
        let hz: [Float] = [-0.085, -0.07, -0.03, 0.02, 0.07, 0.10, 0.115], hw: [Float] = [0.01, 0.052, 0.078, 0.080, 0.056, 0.030, 0.012]
        tube(&m, part: 1, hz.map { V3(0, 0.045, $0) }, hw.map { V2($0, $0 * 0.98) }, sides: 16) { s, n in V4(mix(brown, snow, t: smooth(-0.25, -0.65, n.y) * smooth(0.15, 0.4, s)), 0.35) }
        for (y, high) in [(Float(0.052), Float(0.018)), (0.036, 0.013)] {
            tube(&m, part: 1, [V3(0, y, 0.085), V3(0, y, 0.12), V3(0, y - 0.002, 0.22), V3(0, 0.043, 0.325), V3(0, 0.043, 0.335)], [V2(0.018, high), V2(0.021, high), V2(0.014, high * 0.7), V2(0.004, 0.004), V2(0.001, 0.001)], sides: 10) { _, _ in V4(coral, 0.8) }
        }
        for s: Float in [-1, 1] { ball(&m, part: 1, V3(s * 0.057, 0.060, 0.062), V3(0.014, 0.014, 0.014), V4(0.003, 0.003, 0.003, 1)) }
        // open wings, from the shoulder out along ±x: the inner half and the hand
        for s in 0..<2 {
            let d: Float = s == 0 ? -1 : 1
            func feather(_ u: Float, _ v: Float, _ a: Float, _ b: Float, _ hand: Bool) -> (V3, V4, Float) {
                let chord = hand ? mixf(0.185, 0.05, powf(max(0, u), 1.6)) : mixf(0.150, 0.185, u), x = a + (b - a) * u, back = v * chord + (hand ? 0.05 * u * u : 0), split = 0.012 * abs(sinf(u * (hand ? 16 : 14))) * smooth(0.7, 1, v)
                let c = v < 0.32 ? brown : mix(teal, hand ? V3(0.012, 0.015, 0.02) : teal * 0.8, t: hand ? smooth(0.45, 0.95, u) : 0)
                return (V3(d * x, 0.012 * sinf(v * .pi) * (1 - u * 0.4), 0.055 - back + split), V4(hand && v > 0.32 && u > 0.12 && u < 0.45 ? mix(c, snow, t: 0.55) : c, 0.3), 1)
            }
            sheet(&m, part: 2 + s * 2, 8, 6) { u, v in feather(u, v, 0, 0.21, false) }
            sheet(&m, part: 3 + s * 2, 10, 6) { u, v in feather(u, v, 0, 0.27, true) }
            // and the same wing folded on its back
            tube(&m, part: 6, [V3(d * 0.066, 0.055, 0.115), V3(d * 0.095, 0.038, 0.05), V3(d * 0.092, 0.030, -0.07), V3(d * 0.055, 0.028, -0.20), V3(d * 0.02, 0.024, -0.29)], [V2(0.008, 0.02), V2(0.022, 0.060), V2(0.022, 0.066), V2(0.016, 0.040), V2(0.004, 0.008)], sides: 10) { q, n in
                V4(q < 0.30 ? brown * 0.9 : teal * (0.85 + 0.25 * sinf(q * 40) * smooth(0.4, 0.6, q)), 0.4) }
            for k in -1...1 { tube(&m, part: 6, [V3(d * 0.035, -0.09, 0.02), V3(d * 0.035, -0.128, 0.04), V3(d * 0.035 + Float(k) * 0.012, -0.132, 0.075)], [V2(0.008, 0.008), V2(0.008, 0.007), V2(0.004, 0.004)], sides: 6) { _, _ in V4(coral * 0.8, 0.5) } }
        }
        // a small fish across its bill
        tube(&m, part: 7, [V3(-0.10, 0, 0), V3(-0.085, 0, 0), V3(-0.04, 0, 0), V3(0.02, 0, 0), V3(0.07, 0, 0), V3(0.10, 0, 0)], [V2(0.002, 0.003), V2(0.010, 0.014), V2(0.014, 0.024), V2(0.011, 0.019), V2(0.004, 0.007), V2(0.001, 0.024)], sides: 10) { _, n in V4(mix(V3(0.60, 0.63, 0.64), V3(0.10, 0.14, 0.13), t: smooth(0.3, 0.8, n.y)), 1) }
        return m
    }

    // ---- a dragonfly: looks along +z, 1 long
    private static func fly() -> Mesh {
        var m = Mesh()
        let red = V3(0.50, 0.045, 0.030)
        tube(&m, part: 0, [V3(0, 0, -0.62), V3(0, 0.005, -0.60), V3(0, 0.012, -0.40), V3(0, 0.012, -0.10), V3(0, 0.02, 0.04), V3(0, 0.03, 0.16), V3(0, 0.02, 0.25), V3(0, 0.015, 0.28)], [V2(0.004, 0.004), V2(0.020, 0.018), V2(0.021, 0.019), V2(0.020, 0.020), V2(0.045, 0.055), V2(0.052, 0.060), V2(0.026, 0.028), V2(0.01, 0.01)], sides: 10) { s, _ in V4(red * (0.75 + 0.25 * sinf(s * 60)), 0.6) }
        for s: Float in [-1, 1] { ball(&m, part: 0, V3(s * 0.034, 0.025, 0.31), V3(0.040, 0.042, 0.042), V4(0.28, 0.03, 0.02, 1)) }
        for (p, z0, len, sd) in [(1, Float(0.14), Float(0.62), Float(-1)), (2, 0.14, 0.62, 1), (3, 0.05, 0.56, -1), (4, 0.05, 0.56, 1)] {
            sheet(&m, part: p, 10, 4) { u, v in
                let w = 0.135 * powf(max(0, sinf(.pi * min(1, 0.10 + 0.86 * u))), 0.6), back = p > 2 ? 0.16 * u : 0.02 * u
                let vein = 0.35 + 0.65 * smooth(0.12, 0, v), spot: Float = u > 0.80 && u < 0.88 && v < 0.35 ? 1 : 0
                return (V3(sd * len * u, 0, z0 + 0.03 - v * w - back), V4(mix(V3(0.55, 0.52, 0.44), V3(0.20, 0.06, 0.02), t: max(spot, (1 - vein) * 0 + smooth(0.2, 0, v) * 0.6)), 1), 0.26 + 0.5 * spot + 0.22 * smooth(0.2, 0, v))
            }
        }
        return m
    }

    // ------------------------------------------------------------------ where they are
    private static func frame(_ p: V3, _ f: V3, roll: Float = 0) -> M4 {           // +z along f
        let z = simd_normalize(f); var x = simd_cross(V3(0, 1, 0), z); x = simd_length(x) < 0.02 ? V3(1, 0, 0) : simd_normalize(x)
        let y = simd_cross(z, x)
        return M4(columns: (V4(x, 0), V4(y, 0), V4(z, 0), V4(p, 1))) * rotZ(roll)
    }
    private static func bone(_ a: V3, _ b: V3) -> M4 { let l = simd_length(b - a); return frame(a, b - a + V3(0, 1e-4, 0)) * scaling(V3(1, 1, max(l, 0.01))) }
    /// Two links from a to b that bend toward `way`.
    private static func knee(_ a: V3, _ b: V3, _ l0: Float, _ l1: Float, _ way: V3) -> V3 {
        let d = b - a, r = min(simd_length(d), (l0 + l1) * 0.999), u = simd_normalize(d), x = (r * r + l0 * l0 - l1 * l1) / (2 * r)
        var w = way - u * simd_dot(way, u); w = simd_normalize(w + V3(1e-5, 0, 0))
        return a + u * x + w * max(0, l0 * l0 - x * x).squareRoot()
    }
    private var out: UnsafeMutablePointer<M4>!
    func start() { ring.next(); shown = []; out = ring.now.contents().bindMemory(to: M4.self, capacity: 4 * LotusLife.parts) }
    private func put(_ mesh: Int, _ m: [Int: M4], _ all: M4) {
        let at = shown.count * LotusLife.parts, none = scaling(V3(repeating: 0))
        for i in 0..<LotusLife.parts { out[at + i] = m[i].map { all * $0 } ?? none }
        shown.append((mesh, at))
    }

    // ---- the lamps that drift: bowls of clay, one part each
    private static func bowls() -> Mesh {
        var m = Mesh()
        let cut: [V2] = [V2(0.001, 0), V2(0.026, 0), V2(0.036, 0.008), V2(0.050, 0.026), V2(0.056, 0.040), V2(0.051, 0.041), V2(0.040, 0.028), V2(0.001, 0.022)]
        for i in 0..<LotusBank.adrift {
            tube(&m, part: i, cut.map { V3(0, $0.y, 0) }, cut.map { V2($0.x, $0.x) }, sides: 20) { t, _ in t > 0.9 ? V4(0.42, 0.26, 0.08, 0.7) : V4(t > 0.6 ? 0.42 : 0.30, t > 0.6 ? 0.19 : 0.125, t > 0.6 ? 0.09 : 0.062, 0.12) }
        }
        return m
    }
    func float(_ at: [V3]) {
        var m: [Int: M4] = [:]
        for (i, p) in at.enumerated() { m[i] = translation(p) }
        put(3, m, M4(1))
    }

    /// When things happen, in seconds from the moment's beginning.
    static let frogOut: Float = 1.1, frogUp: Float = 1.5, frogGo: Float = 8.6, frogIn: Float = 9.14
    /// The frog at `s` seconds: up out of the water on to the leaf at `pad`, a while there, and off in a long leap to `to`.
    func frog(_ s: Float, pad: V3, to: V3, size: Float) {
        let L = LotusLife.self
        guard s > 0.1, s < L.frogIn + 0.25 else { return }
        let side = simd_normalize(V3(pad.x - to.x, 0, pad.z - to.z)), from = pad + side * 0.02 + V3(side.z, 0, -side.x) * 0.26
        var p = pad, way = simd_normalize(to - pad), stretch: Float = 0, air: Float = 0, pitch: Float = -0.42
        if s < L.frogUp {
            let k = smooth(L.frogOut, L.frogUp, s)
            p = from + (pad - from) * k; p.y = mixf(-0.05 - 0.10 * (1 - smooth(0.1, 0.9, s)), pad.y, k) + 0.10 * sinf(k * .pi); way = simd_normalize(V3(pad.x - from.x, 0, pad.z - from.z)); stretch = sinf(k * .pi) * 0.7; pitch = -0.5 + 0.3 * k
        } else if s < L.frogGo {
            let turn = smooth(2.6, 2.9, s) * 0.55 + smooth(5.0, 5.25, s) * 0.45, a = simd_normalize(V3(pad.x - from.x, 0, pad.z - from.z))
            way = simd_normalize(a * (1 - turn) + way * turn + V3(0.01, 0, 0.02)); pitch = -0.42 + 0.22 * smooth(L.frogGo - 0.5, L.frogGo, s)
            p.y -= 0.02 * size * smooth(L.frogGo - 0.4, L.frogGo - 0.1, s)
        } else {
            let k = (s - L.frogGo) / (L.frogIn - L.frogGo)
            p = pad + (to - pad) * k; p.y = pad.y * (1 - k) + 0.27 * 4 * k * (1 - k) - max(0, k - 1) * 0.5
            stretch = smooth(0, 0.18, k) * (1 - 0.55 * smooth(0.45, 1, k)); air = 1; pitch = mixf(-0.65, 0.85, smooth(0.05, 1, k))
        }
        let all = translation(p) * rotY(atan2f(way.x, way.z)) * scaling(V3(repeating: size))
        let body = translation(V3(0, 0.02 + 0.06 * stretch, 0)) * rotX(pitch), throat = 1 + 0.30 * max(0, sinf(s * 7.5)) * (air > 0 ? 0 : 1)
        var m: [Int: M4] = [0: body, 1: body * translation(V3(0, 0.12, 0.33)) * scaling(V3(throat, throat, 1))]
        func at(_ v: V3) -> V3 { let q = body * V4(v, 1); return V3(q.x, q.y, q.z) }
        for i in 0..<2 {
            let d: Float = i == 0 ? -1 : 1, hip = at(V3(d * 0.12, 0.12, -0.36))
            // folded: knees out in front, heels by the hips; stretched: one long line behind
            let heel = mix(V3(d * 0.27, 0.025, -0.40), at(V3(d * 0.13, 0.06, -1.10)), t: stretch), toe = mix(V3(d * 0.36, 0.015, -0.02), at(V3(d * 0.17, 0.02, -1.45)), t: stretch)
            let kn = L.knee(hip, heel, 0.44, 0.44, V3(d * 0.9, 0.35, 0.9)), sh = at(V3(d * 0.17, 0.12, 0.20))
            let hand = mix(V3(d * 0.24, 0.012, 0.33), at(V3(d * 0.21, 0.0, 0.05)), t: stretch * (air > 0 ? 1 : 0.5)), el = L.knee(sh, hand, 0.19, 0.19, V3(d * 0.8, 0.1, -0.7))
            m[2 + i * 5] = L.bone(hip, kn); m[3 + i * 5] = L.bone(kn, heel); m[4 + i * 5] = L.bone(heel, heel + (toe - heel) * 0.78); m[5 + i * 5] = L.bone(sh, el); m[6 + i * 5] = L.bone(el, el + (hand - el) * 0.85)
        }
        if air == 0, s > L.frogUp - 0.05 { m[12] = translation(V3(0, 0.012, 0)) }
        put(0, m, all)
    }

    static let birdLands: Float = 2.4, birdGoes: Float = 9.0, birdIn: Float = 9.95, birdOut: Float = 10.5, birdBack: Float = 12.4, birdAway: Float = 19.4
    /// The kingfisher at `s` seconds: it comes to the lamp at `perch`, dives at `to`, comes back with a fish, and goes.
    func bird(_ s: Float, perch: V3, to: V3, size: Float) {
        let L = LotusLife.self, sit = perch + V3(0, 0.128 * size, 0)
        func path(_ a: V3, _ b: V3, _ sag: Float, _ k: Float) -> V3 { a + (b - a) * k + V3(0, sag * 4 * k * (1 - k), 0) }
        var p = sit, f = V3(-0.55, 0, 0.83), open: Float = 0, flap: Float = 0, rate: Float = 17, look = V2(), tuck: Float = 0, up: Float = 0.62, fish: Float = 0
        func fly(_ g: (Float) -> V3, _ k: Float) { p = g(k); f = simd_normalize(g(min(1, k + 0.02)) - g(max(0, k - 0.02)) + V3(1e-4, 0, 0)) }
        if s < L.birdLands {
            let k = s / L.birdLands, e = k + 0.25 * k * (1 - k)
            fly({ path(perch + V3(9, 1.3, 2.2), sit, -0.55, $0) }, min(1, e)); open = smooth(1, 0.985, k); flap = 1; up = 0.62 * smooth(0.86, 1, k)
            if k > 0.86 { f = simd_normalize(mix(f, V3(-0.55, 0, 0.83), t: smooth(0.86, 1, k))); rate = 23 }
        } else if s < L.birdGoes {
            // it sits, looks about with quick turns, bobs when it has seen something
            let k = floorf(s * 0.85), e = smooth(0, 0.10, s * 0.85 - k), a = hash2i(Int32(k) - 1, 41), b = hash2i(Int32(k), 41)
            look = V2((mixf(a, b, e) - 0.5) * 2.0, 0.12 + 0.35 * smooth(7, 7.3, s)) * (1 - 0.8 * smooth(7, 7.3, s)); up = 0.62 - 0.10 * max(0, sinf((s - 7.4) * 9)) * smooth(7.4, 7.5, s)
        } else if s < L.birdIn {
            let k = (s - L.birdGoes) / (L.birdIn - L.birdGoes)
            fly({ path(sit, to, 0.40, $0 * (0.55 + 0.45 * $0)) }, k); open = 1; flap = 1 - smooth(0.35, 0.5, k); tuck = smooth(0.40, 0.7, k); up = 0
        } else if s < L.birdOut { return }
        else if s < L.birdBack {
            let k = (s - L.birdOut) / (L.birdBack - L.birdOut)
            fly({ path(to, sit, 0.30, $0) }, 1 - (1 - k) * (1 - k * 0.4)); open = smooth(1, 0.985, k); flap = 1; rate = 21; fish = 1; up = 0.35 + 0.27 * k
            f = simd_normalize(mix(f, V3(-0.55, 0, 0.83), t: smooth(0.9, 1, k)))
        } else if s < L.birdAway {
            fish = smooth(16.6, 16.4, s); let hit = max(0, sinf((s - 13.2) * 8.5)) * smooth(13.2, 13.3, s) * smooth(15.4, 15.2, s)
            look = V2(0.7 * hit + 0.35 * sinf(s * 0.9) * smooth(17, 17.5, s), 0.25 * hit - 0.75 * smooth(15.7, 16.1, s) * smooth(17.1, 16.8, s))
            // drops shaken off
            up = 0.62 + 0.03 * sinf(s * 42) * smooth(12.5, 12.6, s) * smooth(13.1, 12.9, s)
        } else {
            let k = (s - L.birdAway) / (22 - L.birdAway)
            fly({ path(sit, perch + V3(-10, 2.4, 3.5), -0.5, $0 * (0.5 + 0.5 * $0)) }, k); open = 1; flap = 1; up = 0.3 * smooth(0.1, 0, k)
        }
        let all = translation(p) * rotY(atan2f(f.x, f.z)) * rotX(-asinf(max(-1, min(1, f.y))) - up) * scaling(V3(repeating: size))
        let beat = sinf(s * rate) * flap, late = sinf(s * rate - 0.9) * flap
        let head = translation(V3(0, 0.035, 0.205)) * rotX(up + look.y) * rotY(look.x) * translation(V3(0, 0, 0.03))
        var m: [Int: M4] = [0: M4(1), 1: head]
        if open > 0.01 {
            for i in 0..<2 {
                let d: Float = i == 0 ? -1 : 1, a = d * (0.12 + 0.75 * beat) * (1 - tuck), b = d * (0.10 + 0.55 * late) * (1 - tuck), sweep = d * (0.10 + 1.25 * tuck)
                let sh = translation(V3(d * 0.07, 0.055, 0.05)) * rotZ(a) * rotY(sweep) * scaling(V3(repeating: max(0.02, open)))
                m[2 + i * 2] = sh; m[3 + i * 2] = sh * translation(V3(d * 0.21, 0, 0)) * rotZ(b) * rotY(d * 0.35 * tuck)
            }
        } else { m[6] = M4(1) }
        if fish > 0.01 { m[7] = head * translation(V3(0, 0.043, 0.27)) * scaling(V3(repeating: fish * 0.9)) }
        put(1, m, all)
    }

    /// The dragonfly: it stands in the air, darts, stands again; now and then it rests.
    func fly(_ t: Float, near c: V3, size: Float) {
        func spot(_ k: Float) -> V3 { let i = Int32(k); return c + V3((hash2i(i, 61) - 0.5) * 1.5, (hash2i(i, 62) - 0.35) * 0.42, (hash2i(i, 63) - 0.5) * 1.1) }
        let k = floorf(t / 1.9), u = t / 1.9 - k, a = spot(k), b = spot(k + 1), e = smooth(0.62, 0.86, u)
        var p = a + (b - a) * e; p += V3(sinf(t * 2.3), sinf(t * 3.1 + 1), cosf(t * 1.9)) * 0.010
        let was = simd_normalize(a - spot(k - 1) + V3(0.001, 0, 0)), will = simd_normalize(b - a + V3(0.001, 0, 0)), f = simd_normalize(mix(was, will, t: smooth(0.40, 0.62, u)) + V3(0.001, 0, 0)), fast = 4 * e * (1 - e)
        var m: [Int: M4] = [0: M4(1)]
        for i in 1...4 { let d: Float = i % 2 == 1 ? -1 : 1; m[i] = translation(V3(d * 0.03, 0.05, 0)) * rotZ(d * (0.10 + 0.60 * sinf(t * 190 + (i > 2 ? 2.4 : 0)))) }
        put(2, m, translation(p) * rotY(atan2f(f.x, f.z)) * rotX(0.10 + 0.25 * fast) * scaling(V3(repeating: size)))
    }

    func draw(_ e: MTLRenderCommandEncoder, _ pso: MTLRenderPipelineState) {
        guard !shown.isEmpty else { return }
        e.setRenderPipelineState(pso)
        e.setVertexBuffer(vb, offset: 0, index: 0)
        for s in shown {
            e.setVertexBuffer(ring.now, offset: s.at * 64, index: 3)
            e.drawIndexedPrimitives(type: .triangle, indexCount: spans[s.mesh].count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: spans[s.mesh].from * 4)
        }
    }
}
