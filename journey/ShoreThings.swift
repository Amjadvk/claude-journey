// Clawper — what stands on the Glowing Shore: coconut palms along the bay, the great fishing net on the point, the small
// boat the mascot came in and its lantern. All of it is one kind of vertex drawn by one shader
// (shaders/46_shore_things.metal), so the mirror in the wet sand can draw it a second time.
import Metal
import simd

/// The same for the shaders (struct shore_ThingV).
struct ShoreVert {
    var pos = V4()      // xyz (for thin things the middle of them), w what it is made of
    var nrm = V4()      // xyz the way it faces (for thin things the way out from the middle), w how far the wind moves it (m)
    var more = V4()     // xy along and across it (m), z where in the sway it is, w half its thickness (m), 0 for solid things
}
/// What things are made of (int(pos.w) in the shaders).
enum ShoreStuff { static let bark: Float = 0, leaf: Float = 1, pole: Float = 2, rope: Float = 3, stone: Float = 4, net: Float = 5
    static let plank: Float = 6, inside: Float = 7, paint: Float = 8, iron: Float = 9, glass: Float = 10, nut: Float = 11 }

extension ShoreStuff { static let shell: Float = 17 }

struct ShoreMesh {
    var v: [ShoreVert] = [], i: [UInt32] = []

    /// A round pole, rope or twig; its thickness is kept in the vertex so that it never gets thinner than a pixel or so.
    mutating func tube(_ line: [V3], _ radius: [Float], sides: Int, _ stuff: Float, sway: [Float]? = nil, phase: Float = 0) {
        guard line.count > 1 else { return }
        let base = UInt32(v.count)
        var side = V3(), along: Float = 0
        for k in line.indices {
            let d = simd_normalize(line[min(k + 1, line.count - 1)] - line[max(k - 1, 0)])
            if k == 0 { side = simd_normalize(simd_cross(d, abs(d.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0))) }
            else { side = simd_normalize(side - d * simd_dot(side, d)); along += simd_distance(line[k], line[k - 1]) }
            let up = simd_cross(side, d)
            for s in 0...sides {
                let a = Float(s) / Float(sides) * 2 * .pi
                v.append(ShoreVert(pos: V4(line[k], stuff), nrm: V4(side * cosf(a) + up * sinf(a), sway?[k] ?? 0),
                                   more: V4(along, a * radius[k], phase, radius[k])))
            }
        }
        let row = UInt32(sides + 1)
        for k in 0..<UInt32(line.count - 1) {
            for s in 0..<UInt32(sides) {
                let a = base + k * row + s
                i += [a, a + row, a + 1, a + 1, a + row, a + row + 1]
            }
        }
    }
    /// A leaf blade along a line, flat, `wide` to each side.
    mutating func blade(_ line: [V3], side: V3, _ wide: [Float], sway: [Float], phase: Float, shade: Float) {
        let base = UInt32(v.count)
        for k in line.indices {
            for s: Float in [-1, 1] {
                v.append(ShoreVert(pos: V4(line[k], ShoreStuff.leaf), nrm: V4(side * s, sway[k]),
                                   more: V4(Float(k) / Float(line.count - 1), shade, phase, wide[k])))
            }
        }
        for k in 0..<UInt32(line.count - 1) { let a = base + k * 2; i += [a, a + 2, a + 1, a + 1, a + 2, a + 3] }
    }
    /// A sheet through a grid of points, its normals worked out from its neighbours.
    mutating func sheet(_ p: [[V3]], _ stuff: Float, flip: Bool = false) {
        let base = UInt32(v.count), n = p.count, m = p[0].count
        for a in 0..<n {
            for b in 0..<m {
                let u = p[min(a + 1, n - 1)][b] - p[max(a - 1, 0)][b], w = p[a][min(b + 1, m - 1)] - p[a][max(b - 1, 0)]
                var nn = simd_cross(u, w)
                nn = simd_length(nn) > 1e-9 ? simd_normalize(nn) : V3(0, 1, 0)
                v.append(ShoreVert(pos: V4(p[a][b], stuff), nrm: V4(flip ? -nn : nn, 0),
                                   more: V4(Float(a) / Float(n - 1), Float(b) / Float(m - 1), 0, 0)))
            }
        }
        for a in 0..<UInt32(n - 1) {
            for b in 0..<UInt32(m - 1) { let q = base + a * UInt32(m) + b, r = q + UInt32(m); i += [q, r, q + 1, q + 1, r, r + 1] }
        }
    }
    mutating func box(_ c: V3, _ h: V3, _ stuff: Float) {
        for ax in 0..<3 {
            for s: Float in [-1, 1] {
                var n = V3(), a = V3(), b = V3()
                n[ax] = s; a[(ax + 1) % 3] = h[(ax + 1) % 3]; b[(ax + 2) % 3] = h[(ax + 2) % 3]
                let o = c + n * h, k = UInt32(v.count)
                for (x, y) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                    v.append(ShoreVert(pos: V4(o + a * x + b * y, stuff), nrm: V4(n, 0), more: V4(x * simd_length(a), y * simd_length(b), 0, 0)))
                }
                i += [k, k + 1, k + 2, k, k + 2, k + 3]
            }
        }
    }
    /// A lathe-turned body: rings of (radius, height).
    mutating func turned(_ at: V3, _ ring: [V2], sides: Int, _ stuff: Float) {
        let p = ring.map { r in (0...sides).map { s -> V3 in
            let a = Float(s) / Float(sides) * 2 * .pi
            return at + V3(cosf(a) * r.x, r.y, sinf(a) * r.x) } }
        sheet(p, stuff, flip: true)
    }
}

enum ShoreThings {
    /// Half a scallop lying on its rim, 1 unit across: ribs run from the hinge to a scalloped edge.
    static func shell() -> ShoreMesh {
        var m = ShoreMesh()
        m.sheet((0...10).map { a in (0...54).map { b in
            let r = 0.06 + 0.094 * Float(a), v = Float(b) / 54, an = (v - 0.5) * 2.5, rib = cosf(v * 2 * .pi * 9)
            let out = r * (1 - 0.10 * (1 - cosf(an))) * (1 + 0.025 * rib * r)
            return V3(sinf(an) * out * 0.62, (0.30 * sinf(min(r * 1.25, 1) * .pi) * 0.9 + 0.012 * rib * r) * cosf(an * 0.55) , cosf(an) * out - 0.45)
        } }, ShoreStuff.shell)
        return m
    }

    private static func turn(_ v: V3, _ a: Float, _ ax: V3) -> V3 { simd_quatf(angle: a, axis: simd_normalize(ax)).act(v) }

    /// A coconut palm: the trunk leans out toward the light and then turns up; the youngest fronds stand, the oldest hang.
    /// `leaflets` to each side of a frond (fewer and wider far away, where they would only shimmer).
    static func palm(seed: UInt64, height: Float, lean: Float, leaflets: Int, joints: Int = 3) -> ShoreMesh {
        var m = ShoreMesh(), r = Rng(seed)
        let up = V3(0, 1, 0), n = 26
        var line: [V3] = [], fat: [Float] = [], sway: [Float] = [], p = V3()
        for k in 0...n {
            let f = Float(k) / Float(n), a = lean * 1.9 * powf(1 - f, 1.1) + lean * 0.25 * sinf(f * 3)
            line.append(p); fat.append(0.17 * (1 - 0.45 * f) + 0.13 * expf(-f * 14)); sway.append(0.22 * f * f)
            p += (up * cosf(a) + V3(1, 0, 0) * sinf(a)) * (height / Float(n))
        }
        m.tube(line, fat, sides: 9, ShoreStuff.bark, sway: sway)
        let top = line[n], axis = simd_normalize(line[n] - line[n - 1]), fronds = 24
        let thick: Float = 0.034 * sqrtf(50 / Float(leaflets))
        for k in 0..<fronds {
            let age = Float(k) / Float(fronds - 1), az = Float(k) * 2.39996 + r.range(-0.25, 0.25)
            let el = (80 - 100 * powf(age, 0.8) + r.range(-9, 9)) * .pi / 180
            let len = (3.9 + 1.5 * sinf(.pi * min(1, age + 0.18))) * r.range(0.86, 1.1)
            let h = V3(cosf(az), 0, sinf(az)), phase = r.next() * 6.28
            var d = h * cosf(el) + up * sinf(el), side = simd_normalize(simd_cross(d, up)), q = top + axis * 0.1 + h * 0.12
            let droop = 0.70 + 0.75 * age + r.range(-0.15, 0.25), twist = r.range(-0.9, 0.9), steps = 18
            var spine: [V3] = [], dirs: [V3] = [], sides: [V3] = []
            for s in 0...steps {
                let f = Float(s) / Float(steps)
                spine.append(q); dirs.append(d); sides.append(side)
                q += d * (len / Float(steps))
                d = simd_normalize(turn(d, -droop * (0.35 + 1.9 * f) / Float(steps) * 1.05, side))
                side = turn(side, twist / Float(steps), d)
            }
            let give = (0...steps).map { 0.22 + 0.34 * powf(Float($0) / Float(steps), 1.6) }
            // (the rib of a frond far away needs fewer corners)
            let every = joints == 3 ? 1 : (joints == 2 ? 2 : 6), rib = Array(stride(from: 0, through: steps, by: every))
            m.tube(rib.map { spine[$0] }, rib.map { 0.035 * (1 - Float($0) / Float(steps)) + 0.006 }, sides: joints == 3 ? 4 : 3, ShoreStuff.leaf, sway: rib.map { give[$0] }, phase: phase)
            for l in 0..<leaflets {
                let f = 0.13 + 0.87 * (Float(l) + 0.5) / Float(leaflets), x = f * Float(steps), j = min(steps - 1, Int(x)), g = x - Float(j)
                let o = spine[j] + (spine[j + 1] - spine[j]) * g, dd = dirs[j], sd = sides[j], nn = simd_cross(sd, dd)
                for s: Float in [-1, 1] {
                    let long = 1.02 * powf(sinf(.pi * min(1, f * 0.84 + 0.16)), 0.6) * (1 - 0.22 * f) * r.range(0.74, 1.08)
                    let hang = (0.45 + 0.55 * age + 0.25 * f) * r.range(0.7, 1.3)
                    var dir = simd_normalize(sd * (s * 0.94) + nn * (0.30 * (1 - age * 0.6)) + dd * (0.55 + 0.75 * f)), at = o
                    var pts = [o]
                    for t in 0..<joints {
                        dir = simd_normalize(dir - up * (hang * 1.26 / Float(joints) * (t == 0 ? 0.3 : 1)))
                        at += dir * (long / Float(joints))
                        pts.append(at)
                    }
                    let give = 0.22 + 0.34 * powf(f, 1.6)
                    m.blade(pts, side: simd_normalize(simd_cross(dir, simd_cross(dd, dir))), joints == 3 ? [thick, thick, thick * 0.8, thick * 0.15] : (joints == 2 ? [thick, thick * 0.95, thick * 0.15] : [thick, thick * 0.4]),
                            sway: joints == 3 ? [give, give + 0.02, give + 0.05, give + 0.09] : (joints == 2 ? [give, give + 0.04, give + 0.09] : [give, give + 0.09]), phase: phase + f, shade: 0.35 + 0.65 * (1 - age * 0.7))
                }
            }
        }
        for k in 0..<9 {
            let a = Float(k) * 2.4, c = top - axis * 0.35 + V3(cosf(a), 0, sinf(a)) * 0.26 - up * (0.2 * r.next())
            m.turned(c, [V2(0.01, -0.15), V2(0.10, -0.09), V2(0.13, 0), V2(0.10, 0.09), V2(0.01, 0.14)], sides: 7, ShoreStuff.nut)
        }
        return m
    }

    /// The fishing net on the point (cheena vala): two masts leaning out over the water, stones at the tail to balance them,
    /// and a square net hung from four bowed arms. x out to sea, z along the shore.
    static func fishingNet() -> ShoreMesh {
        var m = ShoreMesh(), r = Rng(77)
        // no pole is quite straight
        func pole(_ a: V3, _ b: V3, _ ra: Float, _ rb: Float, bend: Float = 0.012) {
            let len = simd_distance(a, b), off = V3(r.range(-1, 1), r.range(-1, 1), r.range(-1, 1)) * (len * bend)
            let n = 6
            m.tube((0...n).map { let f = Float($0) / Float(n); return a + (b - a) * f + off * (4 * f * (1 - f)) },
                   (0...n).map { mixf(ra, rb, Float($0) / Float(n)) }, sides: 7, ShoreStuff.pole)
        }
        func rope(_ a: V3, _ b: V3, slack: Float = 0.02) {
            let n = 8, len = simd_distance(a, b)
            m.tube((0...n).map { let f = Float($0) / Float(n); return a + (b - a) * f - V3(0, len * slack * 4 * f * (1 - f), 0) },
                   [Float](repeating: 0.018, count: n + 1), sides: 4, ShoreStuff.rope)
        }
        let foot = V3(0, 1.2, 0), a: Float = 56 * .pi / 180, long: Float = 11.5, z = V3(0, 0, 1)
        let mast = V3(cosf(a), sinf(a), 0), tip = foot + mast * long
        for s: Float in [-1.9, 1.9] { pole(foot + z * s, tip + z * (s * 0.1), 0.13, 0.075) }
        for f: Float in [0.22, 0.45, 0.68] { let w = 1.9 * (1 - f * 0.9), p = foot + mast * (long * f); pole(p - z * w, p + z * w, 0.055, 0.055) }
        let b = a + 74 * .pi / 180, beam = V3(cosf(b), sinf(b), 0), tail = foot + beam * 6.5
        for s: Float in [-1.9, 1.9] { pole(foot + z * s, tail + z * (s * 0.25), 0.12, 0.08) }
        for f: Float in [0.35, 0.7, 1] { let w = 1.9 * (1 - f * 0.75), p = foot + beam * (6.5 * f); pole(p - z * w, p + z * w, 0.05, 0.05) }
        for s: Float in [-0.35, 0.35] { rope(tail + z * s, tip + z * (s * 0.3)) }
        for s: Float in [-0.8, 0.8] { rope(tail, foot + mast * (long * 0.55) + z * s, slack: 0.01) }
        for k in 0..<6 {
            let p = tail + V3(0.25 * Float(k / 3), 0, -0.54 + 0.54 * Float(k % 3)), d = 1.7 + 0.5 * Float(k % 2) + 0.35 * Float(k / 3)
            rope(p, p - V3(0, d, 0), slack: 0)
            let w = r.range(0.20, 0.27)
            m.turned(p - V3(0, d + 0.24, 0), [V2(0.02, 0.26), V2(w * 0.8, 0.14), V2(w, 0), V2(w * 0.85, -0.16), V2(0.02, -0.27)], sides: 8, ShoreStuff.stone)
        }
        let hub = tip - V3(0, 1.1, 0), half: Float = 5.6, drop: Float = 3.6
        rope(tip, hub, slack: 0)
        let corner = [V2(-1, -1), V2(1, -1), V2(1, 1), V2(-1, 1)].map { hub + V3($0.x * half, -drop, $0.y * half) }
        for c in corner {
            let n = 12
            m.tube((0...n).map { let f = Float($0) / Float(n); var p = hub + (c - hub) * f; p.y = hub.y - drop * powf(f, 2.1); return p },
                   (0...n).map { 0.055 * (1 - 0.5 * Float($0) / Float(n)) }, sides: 6, ShoreStuff.pole)
        }
        let n = 20
        m.sheet((0...n).map { i in (0...n).map { j -> V3 in
            let u = Float(i) / Float(n), w = Float(j) / Float(n), x = 1 - powf(2 * u - 1, 2), y = 1 - powf(2 * w - 1, 2)
            let p = (corner[0] * (1 - u) + corner[1] * u) * (1 - w) + (corner[3] * (1 - u) + corner[2] * u) * w
            return p - V3(0, 2.5 * powf(x * y, 0.8) + 0.55 * (x * powf(abs(2 * w - 1), 6) + y * powf(abs(2 * u - 1), 6)), 0)
        } }, ShoreStuff.net)
        // the staging it stands on
        for x: Float in [-6.5, -4.2, -1.6, 0.6] { for s: Float in [-2.4, 2.4] { pole(V3(x, -1.6, s), V3(x + 0.05, 1.35, s * 0.96), 0.10, 0.09) } }
        for s: Float in [-2.4, 0, 2.4] { pole(V3(-7.2, 1.2, s), V3(1.2, 1.2, s), 0.08, 0.08, bend: 0.004) }
        for k in 0..<18 { let x = -7.1 + Float(k) * 0.48; pole(V3(x, 1.28, -2.6), V3(x + r.range(-0.05, 0.05), 1.28, 2.6), 0.055, 0.05, bend: 0.004) }
        return m
    }

    /// The mascot's boat, a narrow plank canoe with upswept ends (vallam). z along it, bow toward +z.
    static func boat() -> ShoreMesh {
        var m = ShoreMesh()
        let long: Float = 1.6
        func beam(_ s: Float) -> Float { 0.40 * powf(max(1 - powf(abs(s), 2.5), 0), 0.72) }
        func top(_ s: Float) -> Float { 0.34 + 0.36 * powf(abs(s), 3) + 0.10 * powf(max(s, 0), 6) }
        func hull(_ s: Float, _ v: Float, _ inset: Float) -> V3 {
            let keel = 0.02 + 1.24 * powf(max(abs(s) - 0.55, 0), 1.7) + inset * 1.2, a = v * .pi / 2
            let b = max(beam(s) - inset, 0.004) * powf(max(sinf(a), 0), 0.62)
            // the stem is raked: its foot stands back from its head
            let rake = 1 - 0.13 * (1 - v) * powf(abs(s), 6)
            return V3(b, keel + (top(s) - keel) * powf(1 - cosf(a), 0.8), long * s * (1 + 0.05 * powf(abs(s), 4)) * rake)
        }
        let n = 60, k = 16
        for side: Float in [-1, 1] {
            let across = V3(side, 1, 1)
            func skin(_ inset: Float) -> [[V3]] { (0...n).map { a in (0...k).map { hull(Float(a) / Float(n) * 2 - 1, Float($0) / Float(k), inset) * across } } }
            m.sheet(skin(0), ShoreStuff.plank, flip: side > 0)
            m.sheet(skin(0.028), ShoreStuff.inside, flip: side < 0)
            m.sheet((0...n).map { a in
                let s = Float(a) / Float(n) * 2 - 1, o = hull(s, 1, 0), i = hull(s, 1, 0.028)
                return [o + V3(0.018, 0, 0), o + V3(0.018, 0.028, 0), i + V3(-0.012, 0.028, 0), i + V3(-0.012, -0.01, 0)].map { $0 * across }
            }, ShoreStuff.paint, flip: side > 0)
            for rib in 0..<9 {
                let s = -0.78 + 1.56 * Float(rib) / 8
                m.sheet((0...11).map { v in
                    let f = Float(v) / 11 * 0.97, c = hull(s, f, 0.028), e = hull(s, f, 0.056)
                    return [c, e, e + V3(0, 0, 0.035), c + V3(0, 0, 0.035)].map { $0 * across }
                }, ShoreStuff.inside, flip: side > 0)
            }
        }
        for z: Float in [-0.88, 0.02, 0.84] { m.box(V3(0, 0.285, z), V3(beam(z / long) * 0.90 - 0.02, 0.013, 0.08), ShoreStuff.inside) }
        return m
    }

    /// A small storm lantern, 26 cm high.
    static func lantern() -> ShoreMesh {
        var m = ShoreMesh()
        /// a round outline through a few points
        func round(_ p: [V2]) -> [V2] {
            (0...((p.count - 1) * 5)).map { n in
                let i = min(n / 5, p.count - 2), t = Float(n) / 5 - Float(i), a = p[max(i - 1, 0)], b = p[i], c = p[i + 1], d = p[min(i + 2, p.count - 1)]
                let k1 = (c - a) * t, k2 = (a * 2 - b * 5 + c * 4 - d) * (t * t), k3 = (b * 3 - a - c * 3 + d) * (t * t * t)
                return (b * 2 + k1 + k2 + k3) * 0.5
            }
        }
        let iron = ShoreStuff.iron
        m.turned(V3(), [V2(0, 0), V2(0.063, 0)], sides: 40, iron)
        m.turned(V3(), round([V2(0.063, 0), V2(0.066, 0.005), V2(0.066, 0.012), V2(0.063, 0.018)]), sides: 40, iron)
        m.turned(V3(), round([V2(0.061, 0.018), V2(0.062, 0.034), V2(0.056, 0.048), V2(0.041, 0.056), V2(0.036, 0.062), V2(0.037, 0.070)]), sides: 40, iron)
        m.turned(V3(), round([V2(0.034, 0.070), V2(0.044, 0.086), V2(0.0505, 0.108), V2(0.049, 0.130), V2(0.041, 0.152), V2(0.034, 0.168)]), sides: 48, ShoreStuff.glass)
        m.turned(V3(), round([V2(0.036, 0.166), V2(0.045, 0.170), V2(0.0475, 0.176), V2(0.044, 0.182)]), sides: 40, iron)
        m.turned(V3(), round([V2(0.044, 0.182), V2(0.036, 0.192), V2(0.027, 0.199), V2(0.024, 0.208), V2(0.026, 0.213), V2(0.018, 0.219), V2(0, 0.221)]), sides: 40, iron)
        for s: Float in [-1, 1] { m.tube([V3(0.058 * s, 0.045, 0), V3(0.064 * s, 0.075, 0), V3(0.066 * s, 0.11, 0), V3(0.061 * s, 0.150, 0), V3(0.049 * s, 0.177, 0)], [0.0034, 0.0034, 0.0034, 0.0034, 0.0034], sides: 10, ShoreStuff.iron) }
        m.tube((0...24).map { let a = Float($0) / 24 * .pi; return V3(0.060 * cosf(a), 0.180 + 0.085 * sinf(a), 0) }, [Float](repeating: 0.0026, count: 25), sides: 8, ShoreStuff.iron)
        return m
    }
}
