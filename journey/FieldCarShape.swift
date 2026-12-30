// Clawper — the shape of the old racing car, in numbers. Its own space: x from the nose (below 0) to the tail, 0 midway between the wheels,
// y up from the ground it once stood on, z to its left side. Metres. Everything here is the left half; the other side is its mirror picture.
import Foundation
import simd

/// The body's skin as sections across the car, each led by three lines that run from nose to tail: the belt (the black strip round the middle),
/// the shoulder (the fold beside the bonnet, under the windows and under the louvres) and the ridge (screen pillar, roof edge, the crest behind it).
/// A place on it is (x, v): v 0 at the belt, 1 the shoulder, 2 the ridge, 3 the middle of the car.
enum FieldCarShape {
    // the lines that lead it
    static let beltY = FieldCarCurve([(-2.24, 0.468), (-2.10, 0.492), (-1.95, 0.505), (-1.70, 0.515), (-0.85, 0.541), (0.25, 0.578), (1.0, 0.595), (2.05, 0.612)])
    static let beltZ = FieldCarCurve([(-2.24, 0.705), (-2.10, 0.754), (-1.95, 0.795), (-1.70, 0.835), (-1.30, 0.875), (-0.85, 0.905), (-0.30, 0.913), (0.25, 0.914), (0.90, 0.910), (1.40, 0.895), (1.75, 0.875), (2.03, 0.848)])
    static let shoulderY = FieldCarCurve([(-2.24, 0.474), (-2.10, 0.519), (-1.95, 0.567), (-1.75, 0.622), (-1.55, 0.670), (-1.35, 0.711), (-1.15, 0.742), (-0.95, 0.761), (-0.75, 0.772), (-0.40, 0.783), (0, 0.790), (0.30, 0.795), (0.46, 0.803), (0.60, 0.832), (0.75, 0.872), (0.88, 0.890), (1.05, 0.891), (1.40, 0.878), (1.78, 0.861), (1.97, 0.850)])
    static let shoulderZ = FieldCarCurve([(-2.24, 0.690), (-2.10, 0.738), (-1.95, 0.775), (-1.75, 0.810), (-1.55, 0.835), (-1.35, 0.856), (-1.15, 0.866), (-0.95, 0.865), (-0.75, 0.851), (-0.40, 0.830), (0, 0.818), (0.30, 0.812), (0.60, 0.798), (0.88, 0.778), (1.05, 0.773), (1.40, 0.760), (1.78, 0.737), (1.97, 0.717)])
    static let ridgeZ = FieldCarCurve([(-2.24, 0.63), (-1.95, 0.69), (-1.50, 0.745), (-1.15, 0.777), (-0.95, 0.785), (-0.87, 0.773), (-0.70, 0.703), (-0.50, 0.619), (-0.35, 0.556), (-0.262, 0.523), (-0.10, 0.510), (0.40, 0.506), (0.73, 0.507), (0.95, 0.530), (1.24, 0.575), (1.53, 0.620), (1.82, 0.665), (1.97, 0.690)])
    /// where bonnet, roof and tail turn: the ribs of the bonnet, the inner edge of the crests behind the roof
    static let innerZ = FieldCarCurve([(-2.24, 0.235), (-1.85, 0.252), (-1.50, 0.270), (-1.10, 0.291), (-0.80, 0.312), (-0.30, 0.36), (0.20, 0.42), (0.60, 0.462), (0.78, 0.468), (1.08, 0.487), (1.24, 0.500), (1.60, 0.548), (1.88, 0.597), (1.97, 0.610)])
    // heights along the middle
    static let bonnetY = FieldCarCurve([(-2.24, 0.498), (-2.10, 0.570), (-1.95, 0.619), (-1.74, 0.664), (-1.52, 0.712), (-1.30, 0.752), (-1.08, 0.783), (-0.90, 0.799), (-0.70, 0.812)])
    static let roofY = FieldCarCurve([(-0.40, 1.112), (-0.28, 1.1215), (0, 1.136), (0.40, 1.1435), (0.73, 1.134), (0.80, 1.130)])
    static let crestY = FieldCarCurve([(0.70, 1.1115), (0.80, 1.1045), (0.95, 1.0835), (1.24, 1.0390), (1.53, 0.9945), (1.82, 0.9445), (1.97, 0.9120)])
    static let deckDrop = FieldCarCurve([(0.70, 0.060), (1.00, 0.080), (1.40, 0.085), (1.70, 0.076), (1.90, 0.046), (1.97, 0.036)])
    static let ribUp = FieldCarCurve([(-1.99, 0), (-1.90, 0.013), (-1.78, 0.021), (-1.40, 0.019), (-1.16, 0.010), (-1.05, 0)])
    static let ridgeSoft = FieldCarCurve([(-0.95, 0.020), (-0.45, 0.024), (-0.20, 0.055), (0.05, 0.070), (0.55, 0.062), (0.80, 0.030), (1.20, 0.022)])
    static let noseX: Float = -2.225, tailX: Float = 1.945

    static func bonnet(_ x: Float, _ z: Float) -> Float {
        let c = bonnetY(x), s = shoulderZ(x), q = min(1.2, z / s)
        var y = c - (c - shoulderY(x)) * q * q * (0.8 + 0.2 * q)
        if x > -1.99, x < -1.05 { let d = z - innerZ(x); y += max(0, ribUp(x)) * sstep((d + 0.012) / 0.014) * (1 - sstep((d - 0.013) / 0.062)) }        // the two ribs
        return y
    }
    static func screen(_ x: Float, _ z: Float) -> Float { 0.797 + 0.488 * (x - 0.22 * z * z + 0.945) }
    static func sstep(_ t: Float) -> Float { let t = max(0, min(1, t)); return t * t * (3 - 2 * t) }
    /// The skin seen from above: bonnet, windscreen, roof, and behind it the two crests with the engine's lid between them.
    static func top(_ x: Float, _ z: Float) -> Float {
        if x < -0.99 { return bonnet(x, z) }
        if x < 0.68 {
            let s = screen(x, z)
            if x < -0.50 { return max(bonnet(x, z), s) }
            let r = roofY(x) - 0.13 * z * z, k: Float = 0.009, h = max(k - abs(s - r), 0) / k
            return min(s, r) - h * h * k * 0.25
        }
        let r = roofY(min(x, 0.80)) - 0.13 * z * z, ridge = ridgeZ(x), inner = innerZ(x), c = crestY(x)
        let wide: Float = x < 1.66 ? 0.02 : 0.02 + (x - 1.66) * 0.30
        let rear = c - 0.10 * (ridge - max(z, inner)) - (deckDrop(x) - 0.10 * (ridge - inner)) * sstep((inner - z) / wide)
        return r + (rear - r) * sstep((x - 0.718) / 0.08)
    }

    /// One section, ready to be asked for points.
    struct Section {
        let x: Float, b: V2, s: V2, c: V2, r: V2, inner: Float      // (z, y) of belt, shoulder, the pull between them, ridge
        let sSide: Float, sUp: Float, rUp: Float, soft: Float, bulge: V2
        init(_ x: Float) {
            self.x = x
            b = V2(beltZ(x), beltY(x)); s = V2(shoulderZ(x), shoulderY(x))
            // the side panel: nearly flat beside the bonnet, rounder from the doors on
            let k = sstep((x + 1.35) / 0.7), d = s - b
            c = b + V2(d.x * (0.30 - 0.16 * k), d.y * (0.55 + 0.17 * k))
            let z = min(ridgeZ(x), s.x - 0.03); r = V2(z, top(x, z)); inner = innerZ(x)
            let up = simd_distance(r, s)
            bulge = V2(1, 1) * 0.7071 * 0.026 * sstep((x + 0.80) / 0.7) * (1 - 0.6 * sstep((x - 0.9) / 0.6))
            sSide = min(0.3, 0.010 / simd_distance(s, c)); sUp = min(0.3, 0.012 / up)
            soft = max(0.018, ridgeSoft(min(max(x, -0.95), 1.2))); rUp = min(0.42, soft / up)
        }
        private func side(_ t: Float) -> V2 { b * ((1 - t) * (1 - t)) + c * (2 * t * (1 - t)) + s * (t * t) }
        private func upper(_ t: Float) -> V2 { s + (r - s) * t + bulge * (4 * t * (1 - t)) }
        private func bend(_ a: V2, _ m: V2, _ e: V2, _ q: Float) -> V2 { a * ((1 - q) * (1 - q)) + m * (2 * q * (1 - q)) + e * (q * q) }
        static let f: Float = 0.1       // how much of v the two folds take on either side
        /// (z, y) at v
        func callAsFunction(_ v: Float) -> V2 {
            let f = Section.f
            if v <= 1 - f { return side(v / (1 - f) * (1 - sSide)) }
            if v < 1 + f { return bend(side(1 - sSide), s, upper(sUp), (v - 1 + f) / (2 * f)) }
            if v <= 2 - f { return upper(sUp + (1 - rUp - sUp) * (v - 1 - f) / (1 - 2 * f)) }
            let z0 = r.x - soft
            if v < 2 + f { return bend(upper(1 - rUp), r, V2(z0, top(x, z0)), (v - 2 + f) / (2 * f)) }
            let z = v < 2.5 ? z0 + (min(inner, z0 - 0.01) - z0) * (v - 2 - f) / (0.5 - f) : min(inner, z0 - 0.01) * (3 - v) * 2
            return V2(z, top(x, abs(z)))
        }
        /// v where the skin is y high (its side) or z wide (its top)
        func v(y: Float) -> Float { y < b.y ? (y - b.y) * 5 : find(0, 2) { self($0).y < y } }
        func v(z: Float) -> Float { if z < 0 { return 3 - z / (2 * min(inner, r.x - soft - 0.01)) }; return find(1, 3) { self($0).x > z } }
        private func find(_ a: Float, _ b: Float, _ below: (Float) -> Bool) -> Float {
            var lo = a, hi = b
            for _ in 0..<18 { let m = (lo + hi) * 0.5; if below(m) { lo = m } else { hi = m } }
            return (lo + hi) * 0.5
        }
    }
    /// The skin leans in at the tail: where a section's place really lies along the car.
    static let endX = FieldCarCurve([(0, 2.004), (0.5, 1.985), (1, 1.958), (1.5, 1.950), (2, 1.944), (3, 1.944)])
    static func along(_ u: Float, _ v: Float) -> Float { u < 1.6 ? u : 1.6 + (u - 1.6) / (tailX - 1.6) * (endX(max(0, min(3, v))) - 1.6) }
    static func skin(_ u: Float, _ v: Float) -> V3 { let x = along(u, v), q = Section(x)(v); return V3(x, q.y, q.x) }
    private static func un(_ x: Float, _ v: Float) -> Float { x < 1.6 ? x : 1.6 + (x - 1.6) * (tailX - 1.6) / (endX(max(0, min(3, v))) - 1.6) }
    /// Outlines drawn from the side (x, y) or from above (x, z), as places on the skin.
    static func fromSide(_ p: [V2]) -> [V2] { p.map { let v = Section($0.x).v(y: $0.y); return V2(un($0.x, v), v) } }
    static func fromAbove(_ p: [V2]) -> [V2] { p.map { let v = Section($0.x).v(z: $0.y); return V2(un($0.x, v), v) } }

    // ---- the lower half: a band round the car. `plan` is its outline from above, places on it (along the outline, height)
    struct Plan {
        let at: [V2], s: [Float]
        init(_ p: [V2], fine: Int = 6) {
            // a smooth line through the points (Catmull-Rom), then measured
            var q: [V2] = []
            for k in 0..<p.count - 1 {
                let a = k > 0 ? p[k - 1] : V2(p[1].x, -p[1].y), b = p[k], c = p[k + 1], d = k + 2 < p.count ? p[k + 2] : c * 2 - b
                for j in 0..<fine {
                    let t = Float(j) / Float(fine), t2 = t * t, t3 = t2 * t
                    let w0 = 2 * t2 - t3 - t, w1 = 2 - 5 * t2 + 3 * t3, w2 = t + 4 * t2 - 3 * t3, w3 = t3 - t2
                    q.append((a * w0 + b * w1 + c * w2 + d * w3) * 0.5)
                }
            }
            q.append(p[p.count - 1]); at = q
            var l: [Float] = [0]; for k in 1..<q.count { l.append(l[k - 1] + simd_distance(q[k], q[k - 1])) }
            s = l
        }
        var length: Float { s[s.count - 1] }
        private func cell(_ t: Float) -> Int { var lo = 0, hi = s.count - 1; while hi - lo > 1 { let m = (lo + hi) / 2; if s[m] <= t { lo = m } else { hi = m } }; return lo }
        func point(_ t: Float) -> V2 { let k = cell(t), w = (t - s[k]) / (s[k + 1] - s[k]); return at[k] + (at[k + 1] - at[k]) * w }
        /// which way is out
        func out(_ t: Float) -> V2 {
            func p(_ t: Float) -> V2 { t < 0 ? point(-t) * V2(1, -1) : point(min(length, t)) }
            let d = simd_normalize(p(t + 0.02) - p(t - 0.02)); return V2(-d.y, d.x) * (at[0].x < 0 ? 1 : -1)
        }
        /// how far along the outline the car is z wide (near its ends)
        func s(z: Float) -> Float { var lo: Float = 0, hi = length; for _ in 0..<18 { let m = (lo + hi) / 2; if point(m).y < z { lo = m } else { hi = m } }; return z < 0 ? z : (lo + hi) / 2 }
    }
    /// From the middle of the nose round the corner to the front wheel; from the middle of the tail to the rear wheel.
    static let nose = Plan([V2(-2.245, 0), V2(-2.243, 0.22), V2(-2.234, 0.44), V2(-2.215, 0.58), V2(-2.172, 0.685), V2(-2.10, 0.757), V2(-1.98, 0.800), V2(-1.82, 0.829), V2(-1.62, 0.853), V2(-1.50, 0.866)])
    static let tail = Plan([V2(2.092, 0), V2(2.090, 0.30), V2(2.084, 0.55), V2(2.070, 0.70), V2(2.036, 0.795), V2(1.965, 0.846), V2(1.85, 0.872), V2(1.70, 0.888), V2(1.52, 0.898)])

    /// The black strip runs out to a point towards the nose (1 its full height); what lies under it rises to meet it.
    static func thin(_ x: Float) -> Float { max(0.18, min(1, (x + 2.13) / 0.42)) }
    /// A band's cross-section: how far out of the plan's outline (first), how high (second); one row for the ends of the car, one for its sides.
    struct Band {
        let plan: Plan, end: [V2], side: [V2], turn: (Float, Float), side0: Float
        var rise: Float = 0            // the first rows stand higher in the middle
        /// `turn`: the x between which the ends become the sides; heights of the side rows are meant for a belt `side0` high and follow it.
        func callAsFunction(_ s: Float, _ v: Float, lift: Float = 0) -> V3 {
            let p = plan.point(abs(s)), k = max(0, min(1, (p.x - turn.0) / (turn.1 - turn.0))), w = k * k * (3 - 2 * k)
            let j = max(0, min(end.count - 2, Int(v))), t = v - Float(j)
            var q = end[j] + (end[j + 1] - end[j]) * t
            if w > 0 { let r = side[j] + (side[j + 1] - side[j]) * t + V2(0, side0 > 0 ? FieldCarShape.beltY(p.x) - side0 + (rise > 0 ? (1 - FieldCarShape.thin(p.x)) * 0.0335 * max(0, min(1, (9 - v) / 3)) : 0) : 0); q += (r - q) * w }
            let o = plan.out(abs(s)), c = p + o * (q.x + lift)
            if rise > 0, v < 6 { q.y += rise * FieldCarShape.sstep((0.215 - p.y) / 0.045) * min(1, 6 - v) }
            return V3(c.x, q.y, s < 0 ? -c.y : c.y)
        }
        /// v where it is y high, between rows a and b
        func v(_ s: Float, y: Float, _ a: Int, _ b: Int) -> Float {
            var lo = Float(a), hi = Float(b)
            for _ in 0..<14 { let m = (lo + hi) / 2; if self(s, m).y > y { lo = m } else { hi = m } }
            return (lo + hi) / 2
        }
        /// An outline seen from the front (z, y), as places on the band.
        func fromFront(_ p: [V2], _ a: Int, _ b: Int) -> [V2] { p.map { let s = plan.s(z: $0.x); return V2(s, v(s, y: $0.y, a, b)) } }
    }
    static let bumper = Band(plan: nose, end: [V2(-0.050, 0.470), V2(-0.040, 0.492), V2(-0.030, 0.500), V2(-0.012, 0.5015), V2(-0.003, 0.497), V2(0, 0.487), V2(-0.002, 0.458), V2(-0.006, 0.4505), V2(-0.015, 0.447),
                                                V2(-0.0175, 0.442), V2(-0.036, 0.345), V2(-0.0335, 0.3395), V2(-0.028, 0.337), V2(-0.0255, 0.331), V2(-0.030, 0.316), V2(-0.038, 0.306), V2(-0.050, 0.301), V2(-0.120, 0.300)],
                             side: [V2(-0.030, 0.462), V2(-0.016, 0.474), V2(-0.010, 0.4785), V2(-0.003, 0.4785), V2(0.0025, 0.474), V2(0.004, 0.467), V2(0.004, 0.447), V2(0.001, 0.440), V2(-0.002, 0.436),
                                    V2(-0.003, 0.430), V2(-0.022, 0.340), V2(-0.025, 0.330), V2(-0.027, 0.322), V2(-0.030, 0.312), V2(-0.036, 0.290), V2(-0.046, 0.270), V2(-0.058, 0.264), V2(-0.120, 0.262)], turn: (-2.19, -1.90), side0: 0.515, rise: 0.008)
    /// The low black lip under the bumper, set back from it.
    static let lipPlan = Plan([V2(-2.062, 0), V2(-2.060, 0.25), V2(-2.049, 0.46), V2(-2.022, 0.60), V2(-1.972, 0.690), V2(-1.890, 0.738), V2(-1.780, 0.760), V2(-1.660, 0.772)])
    static let lip = Band(plan: lipPlan, end: [V2(0.060, 0.3005), V2(0.006, 0.2990), V2(-0.002, 0.2955), V2(-0.004, 0.2880), V2(0.004, 0.1760), V2(0.010, 0.1690), V2(0.011, 0.1640), V2(0.007, 0.1595), V2(-0.002, 0.1580), V2(-0.120, 0.1580)],
                          side: [V2(0.050, 0.2580), V2(0.006, 0.2570), V2(-0.002, 0.2540), V2(-0.004, 0.2470), V2(0.004, 0.1760), V2(0.010, 0.1690), V2(0.011, 0.1640), V2(0.007, 0.1595), V2(-0.002, 0.1580), V2(-0.120, 0.1580)], turn: (-2.03, -1.86), side0: 0)
    static let stern = Band(plan: tail, end: [V2(-0.060, 0.572), V2(-0.050, 0.5785), V2(-0.012, 0.5765), V2(-0.003, 0.571), V2(0, 0.560), V2(-0.001, 0.535), V2(-0.030, 0.415), V2(-0.052, 0.330), V2(-0.075, 0.240)],
                            side: [V2(-0.034, 0.566), V2(-0.018, 0.573), V2(-0.008, 0.573), V2(-0.001, 0.568), V2(0.001, 0.560), V2(0, 0.535), V2(-0.012, 0.415), V2(-0.024, 0.330), V2(-0.040, 0.240)], turn: (2.05, 1.93), side0: 0)
    /// An outline seen from the side, as places on a band's skin (rows `top` … `last`, falling); above and below them it runs on past the edge.
    static func fromSide(_ q: [V2], on plan: Plan, _ top: Float, _ last: Float, _ f: (Float, Float) -> V3) -> [V2] {
        q.map { q in
            var a: Float = 0, b = plan.length; let tail = plan.at[0].x > 0
            for _ in 0..<16 { let m = (a + b) / 2; if (plan.point(m).x > q.x) == tail { a = m } else { b = m } }
            if q.y > f(a, top).y { return V2(a, top - (q.y - f(a, top).y) * 40) }; if q.y < f(a, last).y { return V2(a, last + 1.3) }
            var lo = top, hi = last; for _ in 0..<14 { let m = (lo + hi) / 2; if f(a, m).y > q.y { lo = m } else { hi = m } }
            return V2(a, lo)
        }
    }
    static func sternFoot(_ x: Float) -> Float { min(0.424, 0.283 + (x - 1.67) * 0.372) }
    /// The same down to where the slope under the tail begins (rows 0…5 as they are, 6 the lower edge, 7 and 8 its turn inwards).
    static func sternSkin(_ s: Float, _ v: Float) -> V3 {
        if v <= 5 { return stern(s, v) }
        let foot = sternFoot(tail.point(abs(s)).x)
        func low(_ y: Float, _ o: Float) -> V3 { stern(s, stern.v(s, y: y, 5, 8), lift: o) }
        if v <= 6 { return low(0.535 + (foot + 0.010 - 0.535) * (v - 5), 0) }
        let a = low(foot + 0.010, 0), b = low(foot + 0.002, -0.004), c = low(foot, -0.012), d = low(foot + 0.001, -0.060)
        return v < 6.5 ? a + (b - a) * (v - 6) * 2 : v < 7 ? b + (c - b) * (v - 6.5) * 2 : c + (d - c) * (v - 7)
    }
    /// The body's corner at the tail, at a place v of its section: from the skin's end (a) round (c) to the flat of the tail (e).
    static func tailFold(_ v: Float) -> (a: V3, c: V3, e: V3) {
        let a = skin(tailX, v), t = simd_normalize(a - skin(tailX - 0.01, v))
        var c = a; for _ in 0..<4 { c = a + t * ((sternX(c.y) - a.x) / t.x) }
        let p = Section(tailX), d = p(min(3, v + 0.02)) - p(max(0, v - 0.02)), n = simd_normalize(V2(-d.y, d.x)), m = V2(c.z, c.y)
        let z = m + n * (simd_dot(n, V2(0.35, 0.70) - m) < 0 ? -0.018 : 0.018)
        return (a, c, V3(sternX(z.y), z.y, v >= 2.999 ? 0 : max(0, z.x)))
    }
    static func bend(_ f: (a: V3, c: V3, e: V3), _ q: Float) -> V3 {
        let w: Float = 1.5, s = (1 - q) * (1 - q) + 2 * w * q * (1 - q) + q * q
        return (f.a * ((1 - q) * (1 - q)) + f.c * (2 * w * q * (1 - q)) + f.e * (q * q)) / s
    }
    /// The door's lower half: how far out of the belt line, how far below its strip.
    static let door: [V2] = [V2(-0.028, 0.012), V2(-0.012, 0), V2(-0.003, 0.002), V2(0.003, 0.008), V2(0.005, 0.018), V2(0.004, 0.070), V2(0.001, 0.140), V2(-0.006, 0.210), V2(-0.018, 0.275), V2(-0.030, 0.313), V2(-0.041, 0.325), V2(-0.080, 0.327)]
    static func doorSkin(_ x: Float, _ v: Float) -> V3 {
        let j = max(0, min(door.count - 2, Int(v))), q = door[j] + (door[j + 1] - door[j]) * (v - Float(j)), y = beltY(x) - 0.036
        return V3(x, y - q.y * (y - 0.250) / 0.327, beltZ(x) + q.x)
    }
    /// The flat of the tail.
    static let sternX = FieldCarCurve([(0.58, 2.038), (0.66, 2.033), (0.74, 2.022), (0.80, 2.007), (0.86, 1.986), (0.92, 1.962)])
    /// How wide the body is at (x, y): what is bolted on ends there.
    static func side(_ x: Float, _ y: Float) -> Float {
        if y > beltY(x) - 0.02 { let s = Section(x); return s(s.v(y: max(y, beltY(x)))).x }
        if x > -1.0 && x < 1.05 { var lo: Float = 1, hi: Float = 10; for _ in 0..<14 { let m = (lo + hi) / 2; if doorSkin(x, m).y > y { lo = m } else { hi = m } }; return doorSkin(x, lo).z }
        let b = x > 0 ? stern : y > 0.262 ? bumper : lip, last = b.end.count - 2
        var lo: Float = 0, hi = b.plan.length
        for _ in 0..<16 { let m = (lo + hi) / 2; if (b.plan.point(m).x > x) == (x < 0) { hi = m } else { lo = m } }
        return b(lo, b.v(lo, y: y, 2, last)).z
    }
}
