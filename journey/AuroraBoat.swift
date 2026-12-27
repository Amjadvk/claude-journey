// Clawper — the rowboat of Aurora Lake, plank by plank: a clinker-built hull with ribs, rails and seats, oars at rest, a rope,
// a wool blanket over the side, and a lantern hanging from a crook at the bow. +x is the bow, y = 0 the water. The stuffs (pos.w) are
// painted in shaders/73_aurora_boat.metal.
import Metal
import simd

struct AuroraVert { var pos: V4; var nrm: V4; var uv: V4 }

struct AuroraBoat {
    let vb, ib: MTLBuffer, count: Int
    /// the middle seat, where the crook holds the lantern, and the flame below that
    static let seat = V3(-0.02, 0.312, 0.04), hook = V3(0.62, 0.735, 0.0), flame = V3(0.62, 0.590, 0.0)

    private enum Stuff { static let hull: Float = 0, rail: Float = 1, board: Float = 2, oar: Float = 3, iron: Float = 4, flame: Float = 5, wool: Float = 6, rope: Float = 7 }

    init(gpu: GPU) {
        var b = Builder()
        AuroraBoat.hull(&b)
        AuroraBoat.fittings(&b)
        AuroraBoat.cargo(&b)
        AuroraBoat.lantern(&b)
        vb = gpu.buf(b.v); ib = gpu.buf(b.idx); count = b.idx.count
    }

    // ------------------------------------------------------------------ the lines of the hull
    private static func halfBeam(_ u: Float) -> Float {
        u >= 0 ? 0.41 * powf(max(0, 1 - powf(u, 2.15)), 0.62) : 0.41 * powf(max(0, 1 - 0.80 * powf(-u, 3.0)), 0.62)
    }
    private static func top(_ u: Float) -> Float { 0.285 + 0.055 * u * u + 0.055 * powf(max(u, 0), 2.5) }
    private static func keel(_ u: Float) -> Float { -0.12 + 0.07 * u * u + 0.10 * powf(max(u, 0), 7) }
    /// s: 0 at the keel, 1 at the top edge of either side
    static func side(_ u: Float, _ s: Float) -> V3 {
        let k = keel(u), tp = top(u)
        return V3(u + 0.045 * s * max(0, u) * max(0, u), k + (tp - k) * powf(abs(s), 2.0), halfBeam(u) * powf(abs(s), 0.86) * (s < 0 ? -1 : 1))
    }
    private static func insideZ(_ u: Float, _ y: Float) -> Float {
        let k = keel(u), tp = top(u)
        return halfBeam(u) * powf(clamp01((y - k) / (tp - k)), 0.43)
    }
    private static func outward(_ u: Float, _ s: Float) -> V3 {
        let e: Float = 0.004, sg: Float = s < 0 ? -1 : 1
        let n = simd_cross(side(min(0.998, u + e), s) - side(u - e, s), side(u, sg * min(1, abs(s) + e)) - side(u, sg * max(0.001, abs(s) - e)))
        let m = simd_length(n) < 1e-9 ? V3(0, -1, 0) : simd_normalize(n)
        return m.z * sg < 0 ? -m : m
    }

    private static func hull(_ b: inout Builder) {
        let planks = 7, n = 56
        let us = (0...n).map { i -> Float in let f = Float(i) / Float(n); return -1 + 2 * (f + 0.06 * sinf(2 * .pi * f)) }
        for sg: Float in [-1, 1] {
            for p in 0..<planks {
                let s0 = max(0.02, powf(Float(p) / Float(planks), 0.86)), s1 = powf(Float(p + 1) / Float(planks), 0.86)
                // outside, standing out at its lower edge over the plank below; the lip under it; inside
                b.strip(us.map { u in
                    let a = AuroraBoat.outward(u, sg * s0), c = AuroraBoat.outward(u, sg * s1)
                    let tilt = simd_normalize((a + c) * 0.5)
                    return [(side(u, sg * s0) + a * 0.012, tilt, V2(u, 0)), (side(u, sg * s1) + c * 0.002, tilt, V2(u, 1))]
                }, Stuff.hull, piece: Float(p))
                b.strip(us.map { u in
                    let a = AuroraBoat.outward(u, sg * s0)
                    return [(side(u, sg * s0), V3(0, -1, 0), V2(u, 0)), (side(u, sg * s0) + a * 0.012, V3(0, -1, 0), V2(u, 0.02))]
                }, Stuff.hull, piece: Float(p))
                b.strip(us.map { u in
                    let a = AuroraBoat.outward(u, sg * s0), c = AuroraBoat.outward(u, sg * s1)
                    return [(side(u, sg * s0) - a * 0.006, -a, V2(u, 0)), (side(u, sg * s1) - c * 0.010, -c, V2(u, 1))]
                }, Stuff.board, piece: Float(p + 20), ao: 0.30 + 0.65 * Float(p) / Float(planks))
            }
            // ribs
            for i in 0..<11 {
                let u = -0.90 + 0.165 * Float(i)
                var path: [V3] = []
                for j in 0...10 { let s = 0.05 + 0.94 * Float(j) / 10; path.append(side(u, sg * s) - outward(u, sg * s) * 0.018) }
                b.tube(path, V2(0.013, 0.011), sides: 4, Stuff.board, piece: Float(40 + i), ao: 0.6)
            }
            // the rail: a broad cap and a rubbing strake below it outside
            let rail = us.filter { $0 > -0.995 }.map { side($0, sg) + V3(0, 0.008, -sg * 0.008) }
            b.tube(rail, V2(0.026, 0.013), sides: 8, Stuff.rail, piece: 1, flat: true)
            b.tube(us.map { side($0, sg * 0.965) + outward($0, sg * 0.965) * 0.012 }, V2(0.009, 0.013), sides: 6, Stuff.rail, piece: 2, flat: true)
        }
        // the flat stern, and the stem that rises at the bow
        let y1 = top(-1)
        var rows: [[(V3, V3, V2)]] = []
        for j in 0...10 {
            let s = 0.02 + 0.98 * Float(j) / 10, a = side(-1, -s), c = side(-1, s)
            rows.append([(a, V3(-1, 0.1, 0), V2(a.z, Float(j) / 10)), (c, V3(-1, 0.1, 0), V2(c.z, Float(j) / 10))])
        }
        b.strip(rows, Stuff.hull, piece: 3)
        b.box(V3(-0.998, y1 + 0.006, 0), V3(0.016, 0.014, halfBeam(-1) + 0.02), Stuff.rail)
        b.tube([V3(0.80, keel(0.8) - 0.01, 0), V3(0.90, keel(0.9) - 0.01, 0), V3(0.965, keel(0.965), 0), V3(1.005, 0.08, 0), V3(1.032, 0.22, 0), V3(1.045, 0.33, 0), V3(1.05, 0.445, 0)],
               V2(0.020, 0.024), sides: 8, Stuff.rail, piece: 5, flat: true)
    }

    private static func fittings(_ b: inout Builder) {
        // seats, each of two boards, on a rail along the inside
        for (u, y, h) in [(Float(-0.02), Float(0.222), Float(0.092)), (0.52, 0.232, 0.075), (-0.66, 0.225, 0.13)] {
            for k in 0..<2 {
                let c = u + (Float(k) - 0.5) * h
                let z = min(insideZ(c - h * 0.5, y), insideZ(c + h * 0.5, y)) * 0.97
                b.box(V3(c, y, 0), V3(h * 0.5 - 0.0025, 0.012, z), Stuff.board, piece: Float(60 + k) + u * 7, ao: 1, grainZ: true)
            }
        }
        // the small deck at the bow, and the floor boards
        b.strip((0...10).map { i in
            let u = 0.74 + 0.235 * Float(i) / 10, z = insideZ(u, top(u) - 0.02) * 0.98, y = top(u) - 0.012
            return [(V3(u, y, -z), V3(0, 1, 0), V2(u, 0)), (V3(u, y + 0.006, 0), V3(0, 1, 0), V2(u, 0.5)), (V3(u, y, z), V3(0, 1, 0), V2(u, 1))]
        }, Stuff.board, piece: 70, ao: 1)
        b.box(V3(0.735, top(0.735) - 0.022, 0), V3(0.010, 0.022, insideZ(0.735, 0.27) * 0.98), Stuff.rail)
        for k in -2...2 { b.box(V3(-0.12, -0.035, Float(k) * 0.082), V3(0.62, 0.006, 0.038), Stuff.board, piece: Float(80 + k), ao: 0.35) }
        // rowlocks
        for sg: Float in [-1, 1] {
            let at = side(-0.27, sg) + V3(0, 0.018, -sg * 0.006)
            b.box(at, V3(0.040, 0.010, 0.022), Stuff.rail)
            b.tube((0...10).map { i in let a = Float.pi * (1 + Float(i) / 10); return at + V3(0.024 * cosf(a), 0.046 + 0.030 * sinf(a) + (i == 0 || i == 10 ? 0.018 : 0), 0) }, V2(0.0045, 0.0045), sides: 6, Stuff.iron)
        }
        // the crook that holds the lantern
        b.tube([V3(0.80, 0.22, 0), V3(0.803, 0.45, 0), V3(0.800, 0.62, 0), V3(0.785, 0.71, 0), V3(0.745, 0.768, 0), V3(0.69, 0.785, 0), V3(0.645, 0.768, 0), V3(0.622, 0.742, 0), V3(0.632, 0.730, 0)],
               V2(0.0085, 0.0085), sides: 8, Stuff.iron, smooth: 6)
    }

    private static func cargo(_ b: inout Builder) {
        // oars laid along the boat, their blades out over the stern
        for (z, y, yaw) in [(Float(0.250), Float(0.262), Float(0.045)), (-0.285, 0.236, -0.050)] {
            let a = V3(0.60, y + 0.004, z * 0.62), e = V3(-1.18, y + 0.105, z + yaw)
            let d = simd_normalize(e - a), len = simd_length(e - a)
            b.tube([a, a + d * 0.09, a + d * 0.095, a + d * (len - 0.36)], V2(0.0135, 0.0135), sides: 8, Stuff.oar, piece: z * 9, radii: [0.75, 0.75, 1, 1])
            let across = simd_normalize(simd_cross(d, V3(0, 1, 0.25 * (z > 0 ? 1 : -1)))), up = simd_normalize(simd_cross(across, d))
            var rows: [[(V3, V3, V2)]] = []
            for i in 0...10 {
                let f = Float(i) / 10, c = a + d * (len - 0.37 + 0.40 * f)
                let w = 0.012 + 0.043 * smooth(0, 0.35, f) * (1 - 0.25 * smooth(0.9, 1, f)), t: Float = 0.0125 * (1 - 0.65 * f)
                rows.append((0...8).map { k in
                    let q = Float(k) / 8 * 2 * .pi, n = simd_normalize(across * (cosf(q) * 0.25) + up * sinf(q))
                    return (c + across * (w * cosf(q)) + up * (t * sinf(q)), n, V2(f, Float(k) / 8))
                })
            }
            b.strip(rows, Stuff.oar, piece: z * 9)
        }
        // a rope coiled on the bow deck, its end over the side
        var coil: [V3] = []
        for i in 0...150 {
            let f = Float(i) / 150, a = f * 5 * 2 * .pi, r: Float = 0.058 - 0.004 * sinf(a * 0.37) - 0.012 * f
            coil.append(V3(0.865 + r * cosf(a) * 0.9, top(0.86) + 0.004 + 0.011 * f * 5 * 0.8, r * sinf(a) * 0.82))
        }
        b.tube(coil, V2(0.0068, 0.0068), sides: 6, Stuff.rope)
        throwOverSeat(&b)
        // the blanket: from the stern seat over the rail and down outside, in soft folds
        do {
            let u0: Float = -0.80, u1: Float = -0.42, sg: Float = 1, near = V3(1, 1, -1)      // made on one side, laid over the one we see
            let n = 26, m = 34
            var P = [[V3]](repeating: [], count: m + 1)
            for j in 0...m {
                let f = Float(j) / Float(m)
                for i in 0...n {
                    let g = Float(i) / Float(n), u = mixf(u0, u1, g) + 0.018 * sinf(f * 5 + 1) * (g - 0.5)
                    let rail = side(u, sg) + V3(0, 0.026, 0)
                    var p: V3
                    let inner = V3(u, 0.243, rail.z - 0.17)
                    if f < 0.30 { let k = f / 0.30; p = simd_mix(inner, V3(u, rail.y - 0.028, rail.z - 0.055), V3(repeating: k)); p.y += 0.012 * sinf(k * .pi) }
                    else if f < 0.46 { let k = (f - 0.30) / 0.16, a = Float.pi * (1 - k); p = rail + V3(0, 0.012 + 0.024 * sinf(a) - 0.034 * (1 - sinf(a)), 0.050 * cosf(a) * (k < 0.5 ? 1 : 0.9)) }
                    else {
                        let k = (f - 0.46) / 0.54, long = 0.150 + 0.018 * sinf(g * 9) + 0.02 * g
                        let s = 1 - 0.34 * k, w = side(u, sg * s)
                        p = V3(u, rail.y - 0.022 - long * k, max(w.z, rail.z - 0.02) + 0.036)
                    }
                    let fold = sinf(g * 21 + 1.2 * sinf(f * 4)) * 0.6 + sinf(g * 34 + 2) * 0.35
                    let hang = smooth(0.42, 0.75, f)
                    p.z += fold * 0.010 * (0.25 + hang); p.y += fold * 0.004 * (1 - hang)
                    P[j].append(p)
                }
            }
            b.strip((0...m).map { j in
                (0...n).map { i in
                    let a = P[min(m, j + 1)][i] - P[max(0, j - 1)][i], c = P[j][min(n, i + 1)] - P[j][max(0, i - 1)]
                    var q = simd_normalize(simd_cross(c, a))
                    if j > m / 2 ? q.z < 0 : q.y < 0 { q = -q }
                    return (P[j][i] * near, q * near, V2(Float(i) / Float(n) * 0.4, Float(j) / Float(m)))
                }
            }, Stuff.wool)
            for i in 0..<46 {                                                         // the fringe
                let g = (Float(i) + 0.5) / 46 * Float(n), k = min(n - 1, Int(g)), p = simd_mix(P[m][k], P[m][k + 1], V3(repeating: g - Float(k))) * near
                b.tube([p, p + V3(0.002 * sinf(Float(i) * 2.1), -0.012, 0.001), p + V3(0.004 * sinf(Float(i) * 1.7), -0.024, 0)], V2(0.0024, 0.0024), sides: 4, Stuff.wool, piece: 2, ao: 0.8)
            }
        }
    }

    /// The thick blanket Claude sits on: laid over the middle seat, it gives under him, runs on under his feet across the rail and hangs a little way down
    /// outside. Its ends sink softly down to the seat.
    private static func throwOverSeat(_ b: inout Builder) {
        let n = 44, m = 64, x0: Float = -0.225, x1: Float = 0.43, far: Float = 0.33, hang: Float = 0.082
        func at(_ g: Float, _ f: Float) -> V3 {
            let x = mixf(x0, x1, g) + 0.010 * sinf(f * 7 + g * 2)
            let edge = halfBeam(x) + 0.002, rail = top(x) + 0.008 + 0.013, bend: Float = 0.028
            let end = edge + bend * .pi / 2 + hang + 0.012 * sinf(g * 7 + 1)
            let s = mixf(-far, end, f)
            let folds = 0.5 * sinf(g * 15 + 1.5 * sinf(f * 3.4)) + 0.3 * sinf(g * 27 + f * 5) + 0.2 * sinf(f * 19 + g * 6)
            // over the seat: as high as he sits, hollow where he does, sinking away toward its ends
            let over = smooth(edge - 0.10, edge - 0.015, s), ends = max(smooth(0.13, 0, g), smooth(0.87, 1, g)), back = smooth(-far + 0.10, -far, s)
            let hollow = expf(-powf((x - seat.x) / 0.20, 4) - powf((-s - seat.z) / 0.20, 4))
            var y = seat.y + 0.010 - 0.013 * hollow + folds * 0.0045 * (1 - hollow)
            y -= 0.075 * (ends * ends * (1 - over) + 0.6 * back)
            y = mixf(y, max(y, rail + 0.006) * 0.35 + (rail + 0.006) * 0.65, over)
            guard s > edge else { return V3(x, y, -s) }
            let a = min((s - edge) / bend, .pi / 2), down = max(0, s - edge - bend * .pi / 2), loose = smooth(0, hang, down)
            return V3(x, y - bend * (1 - cosf(a)) - down, -(edge + bend * sinf(a) + folds * 0.007 * loose - 0.10 * down))
        }
        var P = (0...m).map { j in (0...n).map { i in at(Float(i) / Float(n), Float(j) / Float(m)) } }
        func skin(_ P: [[V3]], _ flip: Float) -> [[(V3, V3, V2)]] {
            (0...m).map { j in (0...n).map { i in
                let a = P[min(m, j + 1)][i] - P[max(0, j - 1)][i], c = P[j][min(n, i + 1)] - P[j][max(0, i - 1)]
                return (P[j][i], simd_normalize(simd_cross(a, c)) * flip, V2(Float(i) / Float(n) * 0.7, 0.04 + 0.85 * Float(j) / Float(m)))
            } }
        }
        let up = simd_cross(P[m / 3 + 1][n / 2] - P[m / 3][n / 2], P[m / 3][n / 2 + 1] - P[m / 3][n / 2]).y > 0 ? Float(1) : -1
        let face = skin(P, up)
        b.strip(face, Stuff.wool, piece: 1)
        // its thickness: the rim rolls over to a second skin close below
        for j in 0...m { for i in 0...n { P[j][i] -= face[j][i].1 * 0.011 } }
        let rims: [[(Int, Int)]] = [(0...m).map { ($0, 0) }, (0...m).map { ($0, n) }, (0...n).map { (m, $0) }]
        for r in rims {
            b.strip(r.enumerated().map { k, q in
                let p = face[q.0][q.1], low = P[q.0][q.1], inward = face[q.0 == m && r.count == n + 1 ? m - 1 : q.0][r.count == n + 1 ? q.1 : (q.1 == 0 ? 1 : n - 1)].0
                let out = simd_normalize(p.0 - inward)
                return (0...6).map { h in
                    let a = Float(h) / 6 * .pi, mid = (p.0 + low) * 0.5
                    let d = p.1 * cosf(a) + out * sinf(a)
                    return (mid + d * 0.0055, d, p.2)
                }
            }, Stuff.wool, piece: 1)
        }
        for i in 0..<70 {                                                         // the fringe
            let g = (Float(i) + 0.5) / 70 * Float(n), k = min(n - 1, Int(g)), p = simd_mix(face[m][k].0, face[m][k + 1].0, V3(repeating: g - Float(k)))
            b.tube([p, p + V3(0.002 * sinf(Float(i) * 2.1), -0.011, 0.001), p + V3(0.004 * sinf(Float(i) * 1.7), -0.022, 0)], V2(0.0026, 0.0026), sides: 4, Stuff.wool, piece: 2, ao: 0.8)
        }
    }

    private static func lantern(_ b: inout Builder) {
        let c = flame, first = b.v.count
        func turn(_ rows: [(y: Float, r: Float, n: V2)], _ stuff: Float) {
            b.strip(rows.map { q in (0...16).map { k in
                let a = Float(k) / 16 * 2 * .pi, o = V3(cosf(a), 0, sinf(a))
                return (c + o * q.r + V3(0, q.y, 0), simd_normalize(o * q.n.x + V3(0, q.n.y, 0)), V2(c.x, c.z))
            } }, stuff, piece: c.y)
        }
        turn([(-0.060, 0.001, V2(0, -1)), (-0.060, 0.047, V2(0, -1)), (-0.060, 0.047, V2(1, 0)), (-0.040, 0.047, V2(1, 0)), (-0.034, 0.036, V2(0.5, 1))], Stuff.iron)
        turn([(-0.036, 0.026, V2(1, -0.4)), (-0.018, 0.034, V2(1, -0.2)), (0.004, 0.036, V2(1, 0)), (0.026, 0.031, V2(1, 0.3)), (0.042, 0.022, V2(1, 0.5))], Stuff.flame)
        turn([(0.040, 0.040, V2(0, -1)), (0.040, 0.044, V2(1, 0)), (0.047, 0.044, V2(1, 0.6)), (0.062, 0.026, V2(0.5, 1)), (0.074, 0.018, V2(1, 0.4)), (0.080, 0.020, V2(1, 0.5)), (0.088, 0.004, V2(0.2, 1))], Stuff.iron)
        for k in 0..<4 {
            let a = (Float(k) + 0.5) / 4 * 2 * .pi, o = V3(cosf(a), 0, sinf(a))
            b.tube([c + o * 0.043 + V3(0, -0.045, 0), c + o * 0.047 + V3(0, 0, 0), c + o * 0.041 + V3(0, 0.045, 0)], V2(0.0028, 0.0028), sides: 5, Stuff.iron)
        }
        b.tube((0...12).map { i in let a = Float.pi * Float(i) / 12; return c + V3(0.045 * cosf(a), 0.045 + 0.100 * sinf(a), 0) }, V2(0.0030, 0.0030), sides: 5, Stuff.iron)
        for i in first..<b.v.count { b.v[i].uv.w = 1 }
    }

    // ------------------------------------------------------------------ shapes
    private struct Builder {
        var v: [AuroraVert] = [], idx: [UInt32] = []
        /// a skin over rows of points (where, which way it faces, along and across)
        mutating func strip(_ rows: [[(V3, V3, V2)]], _ stuff: Float, piece: Float = 0, ao: Float = 1) {
            let base = UInt32(v.count), w = UInt32(rows[0].count)
            for r in rows { for p in r { v.append(AuroraVert(pos: V4(p.0, stuff), nrm: V4(p.1, ao), uv: V4(p.2.x, p.2.y, piece, 0))) } }
            for j in 0..<UInt32(rows.count - 1) { for i in 0..<(w - 1) {
                let a = base + j * w + i
                idx += [a, a + 1, a + w + 1, a, a + w + 1, a + w]
            } }
        }
        mutating func box(_ c: V3, _ h: V3, _ stuff: Float, piece: Float = 0, ao: Float = 1, grainZ: Bool = false) {
            let r = min(0.004, min(h.x, min(h.y, h.z)) * 0.4)          // a small bevel catches the light
            for (N, A, B) in [(V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1)), (V3(0, 1, 0), V3(0, 0, 1), V3(1, 0, 0)), (V3(0, 0, 1), V3(1, 0, 0), V3(0, 1, 0))] {
                for s: Float in [-1, 1] {
                    let n = N * s, ha = simd_dot(h, A), hb = simd_dot(h, B), hn = simd_dot(h, N)
                    func at(_ a: Float, _ q: Float, _ out: Float) -> (V3, V3, V2) {
                        let p = c + n * (hn - (1 - out) * r) + A * a + B * q
                        return (p, simd_normalize(n + (1 - out) * (A * (a > 0 ? 1 : -1) * (abs(a) > ha - r * 0.5 ? 1 : 0) + B * (q > 0 ? 1 : -1) * (abs(q) > hb - r * 0.5 ? 1 : 0))), grainZ ? V2(p.z, p.x) : V2(p.x, p.z + p.y))
                    }
                    strip([[at(-ha, -hb, 0), at(-ha, -hb + r, 0), at(-ha, hb - r, 0), at(-ha, hb, 0)],
                           [at(-ha + r, -hb, 0), at(-ha + r, -hb + r, 1), at(-ha + r, hb - r, 1), at(-ha + r, hb, 0)],
                           [at(ha - r, -hb, 0), at(ha - r, -hb + r, 1), at(ha - r, hb - r, 1), at(ha - r, hb, 0)],
                           [at(ha, -hb, 0), at(ha, -hb + r, 0), at(ha, hb - r, 0), at(ha, hb, 0)]], stuff, piece: piece, ao: ao)
                }
            }
        }
        /// a round (or flat, r.x across, r.y up) bar along a path; `smooth` adds points between those given
        mutating func tube(_ path0: [V3], _ r: V2, sides: Int, _ stuff: Float, piece: Float = 0, ao: Float = 1, flat: Bool = false, smooth sm: Int = 1, radii: [Float]? = nil) {
            var path = path0
            if sm > 1 {
                path = []
                for i in 0..<(path0.count - 1) {
                    let a = path0[max(0, i - 1)], b = path0[i], c = path0[i + 1], d = path0[min(path0.count - 1, i + 2)]
                    for k in 0..<sm {
                        let f = Float(k) / Float(sm), l: V3 = (c - a) * f, q: V3 = (2 * a - 5 * b + 4 * c - d) * (f * f), w: V3 = (3 * b - a - 3 * c + d) * (f * f * f)
                        path.append(b + 0.5 * (l + q + w))
                    }
                }
                path.append(path0.last!)
            }
            var rows: [[(V3, V3, V2)]] = [], along: Float = 0
            for (i, p) in path.enumerated() {
                let T = simd_normalize(path[min(path.count - 1, i + 1)] - path[max(0, i - 1)])
                let ref = abs(T.y) > 0.9 ? V3(0, 0, 1) : V3(0, 1, 0)
                let S = simd_normalize(simd_cross(T, ref)), U = simd_cross(S, T), k = radii?[i] ?? 1
                if i > 0 { along += simd_length(p - path[i - 1]) }
                rows.append((0...sides).map { j in
                    let a = (Float(j) + (flat ? 0.5 : 0)) / Float(sides) * 2 * .pi
                    var x = cosf(a), y = sinf(a)
                    if flat { let m = powf(powf(abs(x), 4) + powf(abs(y), 4), -0.25); x *= m; y *= m }      // squarish, with round corners
                    let n = simd_normalize(S * (cosf(a) / r.x) + U * (sinf(a) / r.y))
                    return (p + (S * (x * r.x) + U * (y * r.y)) * k, n, V2(along, Float(j) / Float(sides)))
                })
            }
            strip(rows, stuff, piece: piece, ao: ao)
        }
    }
}
