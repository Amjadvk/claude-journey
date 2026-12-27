// Clawper — what drives past the rainy window: an old round saloon, an auto-rickshaw and a small country bus. Each is shaped once from
// distances (smooth fenders, real wheel arches, hoods you can look into) and drawn, once per picture on screen, into a small picture of its
// own as seen from the window, lit like the town. That is what the wiped glass shows sharp and the misted glass soft.
// Paint, windows, doors and lamps are in 64_rain_cars.metal; which one comes when, and where on the road it is, is at the end of this file.
import Metal
import simd

/// = RainCar in 60_rain.metal, where each part is explained.
struct RainCarU {
    var at = V4(), fwd = V4(), up = V4(), view = V4(), sway = V4(), lamp = V4(), lamp2 = V4(), head = V4(), look = V4(), paint = V4()
    var near = (V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4())
}

enum RainCarKind: Int, CaseIterable {
    case saloon, rickshaw, bus
    /// half its length and width, its height
    var size: V3 { switch self { case .saloon: V3(2.16, 0.86, 1.56); case .rickshaw: V3(1.42, 0.74, 1.76); case .bus: V3(4.10, 1.24, 3.25) } }
    /// where its axles are along it, front and rear
    var axles: (Float, Float) { switch self { case .saloon: (1.24, -1.24); case .rickshaw: (1.00, -0.86); case .bus: (2.45, -1.95) } }
    /// its headlamps: along, up, across, radius; and its tail lamps
    var head: V4 { switch self { case .saloon: V4(2.02, 0.77, 0.61, 0.095); case .rickshaw: V4(1.34, 0.80, 0.0, 0.095); case .bus: V4(4.05, 0.92, 0.86, 0.110) } }
    var tail: V4 { switch self { case .saloon: V4(-2.03, 0.72, 0.64, 0.060); case .rickshaw: V4(-1.31, 0.66, 0.50, 0.050); case .bus: V4(-4.05, 0.98, 1.00, 0.070) } }
    /// metres a second, up here in the rain
    var speed: Float { switch self { case .saloon: 6.6; case .rickshaw: 5.6; case .bus: 5.3 } }
}

/// What a part is made of (= the numbers in rain_car_fs).
private enum Part { static let body: Float = 0, chrome: Float = 1, tyre: Float = 2, lens: Float = 3, tail: Float = 4, black: Float = 5, plate: Float = 6, hood: Float = 7, seat: Float = 8, cloth: Float = 9, skin: Float = 10, glass: Float = 11, amber: Float = 12, tarp: Float = 13, iron: Float = 14 }

// ---------------------------------------------------------------------- shapes made of distances
private func box(_ p: V3, _ c: V3, _ h: V3, _ r: Float) -> Float {
    let q = simd_abs(p - c) - (h - V3(repeating: r))
    return simd_length(simd_max(q, V3())) + min(max(q.x, max(q.y, q.z)), 0) - r
}
private func rod(_ p: V3, _ a: V3, _ b: V3, _ ra: Float, _ rb: Float) -> Float {
    let pa = p - a, ba = b - a, h = clamp01(simd_dot(pa, ba) / simd_dot(ba, ba))
    return simd_length(pa - ba * h) - mixf(ra, rb, h)
}
private func egg(_ p: V3, _ c: V3, _ r: V3) -> Float { let q = p - c, k = simd_length(q / r), g = simd_length(q / (r * r)); return g < 1e-5 ? -min(r.x, min(r.y, r.z)) : k * (k - 1) / g }
private func melt(_ a: Float, _ b: Float, _ k: Float) -> Float { let h = max(k - abs(a - b), 0) / k; return min(a, b) - h * h * k * 0.25 }
private func cut(_ a: Float, _ b: Float, _ k: Float) -> Float { -melt(-a, b, k) }          // a without b
/// where a line that comes from `p` meets the shape
private func meet(_ f: (V3) -> Float, _ p: V3, _ way: V3) -> V3 {
    var q = p
    for _ in 0..<60 { let d = f(q); if d < 0.0008 { break }; q += way * d * 0.8 }
    return q
}
/// an axle hole: everything within r of this line across the car, outside |z| > in
private func arch(_ p: V3, _ x: Float, _ y: Float, _ r: Float, _ inner: Float) -> Float { max(simd_length(V2(p.x - x, p.y - y)) - r, inner - abs(p.z)) }

/// The old saloon: round fenders that carry the lamps, a bonnet between them, a high round roof. x forward, y up, z to its right.
private func saloon(_ p0: V3) -> Float {
    var p = p0; p.z = abs(p.z)
    let ends = 1 + 0.10 * smooth(0.9, 2.1, abs(p.x)), q = V3(p.x, p.y, p.z * ends)
    var d = box(q, V3(0, 0.60, 0), V3(2.00, 0.29, 0.75), 0.20)
    d = melt(d, box(q + V3(0, 0.085 * smooth(0.5, 2.0, p.x) + 0.10 * p.z * p.z, 0), V3(1.20, 0.89, 0), V3(0.80, 0.17, 0.52), 0.15), 0.10)                 // bonnet
    d = melt(d, rod(p, V3(1.80, 0.770, 0.605), V3(0.55, 0.700, 0.60), 0.205, 0.20), 0.10)                                                       // front fender
    d = melt(d, egg(p, V3(-1.36, 0.66, 0.62), V3(0.82, 0.30, 0.205)), 0.12)                                                                    // rear fender
    d = melt(d, box(q + V3(0, 0.16 * smooth(-1.0, -2.0, p.x), 0), V3(-1.46, 0.86, 0), V3(0.56, 0.18, 0.56), 0.16), 0.12)                          // boot
    let y = p.y + 0.045 * (p.x + 0.2) * (p.x + 0.2) + 0.09 * p.z * p.z, k = max(0, min(1.15, (y - 0.88) / 0.66))
    let front = mixf(0.90, 0.36, k), back = mixf(-1.28, -0.82, k * k * 0.5 + k * 0.5), wide = mixf(0.715, 0.575, k)
    d = melt(d, box(V3(p.x - (front + back) / 2, y, p.z), V3(0, 1.18, 0), V3((front - back) / 2, 0.375, wide), 0.17) * 0.86, 0.07)
    d = cut(d, arch(p, 1.24, 0.335, 0.385, 0.44), 0.035)
    return cut(d, arch(p, -1.24, 0.335, 0.375, 0.44), 0.035)
}
/// The rickshaw below its hood: a narrow nose over one wheel, a floor, half-high sides, the engine box.
private func rickshaw(_ p0: V3) -> Float {
    var p = p0; p.z = abs(p.z)
    let nose = mixf(0.585, 0.33, smooth(0.62, 1.34, p.x)), lean = p.x + 0.16 * (p.y - 0.6)
    var d = box(V3(lean, p.y, p.z), V3(0.99, 0.70, 0), V3(0.36, 0.32, nose), 0.13)
    d = cut(d, box(V3(lean, p.y, p.z), V3(0.88, 0.74, 0), V3(0.40, 0.42, nose - 0.060), 0.10), 0.030)
    d = melt(d, egg(p, V3(1.02, 0.36, 0), V3(0.36, 0.19, 0.135)), 0.10)                      // over the front wheel
    d = cut(d, max(simd_length(V2(p.x - 1.00, p.y - 0.225)) - 0.255, p.z - 0.10), 0.02)
    d = melt(d, box(p, V3(-0.10, 0.335, 0), V3(0.98, 0.050, 0.585), 0.035), 0.03)
    let rear = box(p, V3(-0.94, 0.63, 0), V3(0.36, 0.36, 0.635), 0.10)
    d = melt(d, rear, 0.05)
    d = melt(d, box(p, V3(-0.44, 0.60, 0.605), V3(0.30, 0.27, 0.034), 0.030), 0.04)
    d = melt(d, egg(p, V3(-0.86, 0.47, 0.60), V3(0.42, 0.20, 0.115)), 0.06)                  // rear mudguards
    return cut(d, arch(p, -0.86, 0.225, 0.275, 0.46), 0.03)
}
/// Its hood: canvas over a frame, open at the sides, a small window behind.
private func hood(_ p0: V3) -> Float {
    var p = p0; p.z = abs(p.z)
    let y = p.y + 0.10 * p.z * p.z + 0.030 * (p.x + 0.35) * (p.x + 0.35) + 0.006 * cosf((p.x + 0.36) * 17), wide = mixf(0.655, 0.590, clamp01((p.y - 0.95) / 0.75))
    let front = mixf(0.86, 0.56, clamp01((p.y - 0.98) / 0.62)), q = V3(p.x - (front - 1.29) / 2, y, p.z), h = V3((front + 1.29) / 2, 0.80, wide)
    let outer = box(q, V3(0, 0.93, 0), h, 0.19), inner = box(q, V3(0, 0.93, 0), h - V3(0.055, 0.055, 0.055), 0.15)
    var d = cut(cut(outer, inner, 0.02), p.y - 0.965, 0.02)
    let lean = p.x + 0.42 * (p.y - 1.22)
    d = cut(d, melt(box(V3(lean, p.y, p.z), V3(0.31, 1.18, 0.6), V3(0.395, 0.355, 0.30), 0.10), box(p, V3(-0.44, 1.18, 0.6), V3(0.42, 0.345, 0.30), 0.13), 0.05), 0.025)      // open at the side
    d = cut(d, box(p, V3(0.85, 1.245, 0), V3(0.36, 0.285, 0.72), 0.07), 0.025)                                 // windscreen
    return cut(d, box(p, V3(-1.3, 1.28, 0), V3(0.2, 0.125, 0.30), 0.06), 0.02)
}
/// The country bus: a long rounded box, its front leaning back a little.
private func bus(_ p0: V3) -> Float {
    var p = p0; p.z = abs(p.z)
    let x = p.x + (p.x > 0 ? 0.10 * max(0, p.y - 1.35) : -0.03 * max(0, p.y - 1.4)), y = p.y + 0.055 * p.z * p.z
    var d = box(V3(x, y, p.z), V3(0, 1.62, 0), V3(4.03, 1.22, 1.14), 0.20)
    d = melt(d, box(p, V3(0, 1.36, 0), V3(4.00, 0.035, 1.155), 0.03), 0.02)                  // a rib along its waist
    d = cut(d, arch(p, 2.45, 0.46, 0.545, 0.72), 0.04)
    return cut(d, arch(p, -1.95, 0.46, 0.545, 0.72), 0.04)
}

extension RainMesh {
    /// The surface of a shape made of distances, on a grid of `cell` metres, every point then moved onto it exactly.
    mutating func carve(_ lo: V3, _ hi: V3, _ cell: Float, part: Float, _ f: (V3) -> Float) {
        let n = SIMD3<Int>(Int((hi.x - lo.x) / cell) + 2, Int((hi.y - lo.y) / cell) + 2, Int((hi.z - lo.z) / cell) + 2), nx = n.x, nxy = n.x * n.y
        var g = [Float](repeating: 1, count: nxy * n.z), at = [UInt32](repeating: .max, count: nxy * n.z)
        func p(_ i: Int, _ j: Int, _ k: Int) -> V3 { lo + V3(Float(i), Float(j), Float(k)) * cell }
        // (blocks far from the surface are not looked at closely)
        let B = 5, far = Float(B) * cell * 1.35
        for kb in stride(from: 0, to: n.z, by: B) { for jb in stride(from: 0, to: n.y, by: B) { for ib in stride(from: 0, to: nx, by: B) {
            let m = f(p(ib, jb, kb) + V3(repeating: Float(B - 1) * 0.5 * cell)), skip = abs(m) > far
            for k in kb..<min(n.z, kb + B) { for j in jb..<min(n.y, jb + B) { for i in ib..<min(nx, ib + B) { g[k * nxy + j * nx + i] = skip ? m : f(p(i, j, k)) } } }
        } } }
        func slope(_ q: V3, _ e: Float) -> V3 {
            let a = V3(1, -1, -1), b = V3(-1, -1, 1), c = V3(-1, 1, -1), d = V3(1, 1, 1)
            return simd_normalize(a * f(q + a * e) + b * f(q + b * e) + c * f(q + c * e) + d * f(q + d * e) + V3(1e-9, 0, 0))
        }
        let corner = [0, 1, nx, nx + 1, nxy, nxy + 1, nxy + nx, nxy + nx + 1]
        for k in 0..<(n.z - 1) { for j in 0..<(n.y - 1) { for i in 0..<(nx - 1) {
            let o = k * nxy + j * nx + i
            var inside = 0; for c in corner where g[o + c] < 0 { inside += 1 }
            guard inside > 0, inside < 8 else { continue }
            var sum = V3(), many: Float = 0
            for a in 0..<8 { for b in [1, 2, 4] where a & b == 0 {
                let ga = g[o + corner[a]], gb = g[o + corner[a | b]]
                guard (ga < 0) != (gb < 0) else { continue }
                let t = ga / (ga - gb)
                sum += V3(Float(a & 1) + (b == 1 ? t : 0), Float(a >> 1 & 1) + (b == 2 ? t : 0), Float(a >> 2 & 1) + (b == 4 ? t : 0)); many += 1
            } }
            var q = p(i, j, k) + sum / many * cell
            for _ in 0..<2 { let d = f(q); q -= slope(q, 0.002) * max(-cell, min(cell, d)) * 0.9 }
            at[o] = UInt32(v.count)
            v.append(RainV(pos: V4(q, part), nrm: V4(slope(q, 0.006), 0), uv: V4()))
        } } }
        for k in 1..<(n.z - 1) { for j in 1..<(n.y - 1) { for i in 1..<(nx - 1) {
            let o = k * nxy + j * nx + i, s = g[o] < 0
            for (step, u, w) in [(1, nx, nxy), (nx, nxy, 1), (nxy, 1, nx)] where s != (g[o + step] < 0) {
                let a = at[o - u - w], b = at[o - w], c = at[o], d = at[o - u]
                guard a != .max, b != .max, c != .max, d != .max else { continue }
                idx += s ? [a, b, c, a, c, d] : [a, c, b, a, d, c]
            }
        } } }
    }
    /// The same with far fewer points, for where it is seen small and blurred: the carved points of each `cell` become one.
    func coarse(_ cell: Float, but: Range<Int>) -> (mesh: RainMesh, but: Range<Int>) {
        var m = RainMesh(), at: [SIMD4<Int32>: UInt32] = [:], new = [UInt32](repeating: 0, count: v.count), many: [Float] = []
        for (i, p) in v.enumerated() {
            let k = SIMD4<Int32>(Int32((p.pos.x / cell).rounded(.down)), Int32((p.pos.y / cell).rounded(.down)), Int32((p.pos.z / cell).rounded(.down)), Int32(p.pos.w))
            if p.uv == V4(), p.nrm.w == 0, let o = at[k] { m.v[Int(o)].pos += p.pos; m.v[Int(o)].nrm += p.nrm; many[Int(o)] += 1; new[i] = o; continue }
            new[i] = UInt32(m.v.count); if p.uv == V4(), p.nrm.w == 0 { at[k] = new[i] }
            m.v.append(p); many.append(1)
        }
        for i in m.v.indices where many[i] > 1 { m.v[i].pos /= many[i]; m.v[i].nrm = V4(simd_normalize(V3(m.v[i].nrm.x, m.v[i].nrm.y, m.v[i].nrm.z) + V3(0, 1e-6, 0)), 0) }
        var from = 0
        for t in stride(from: 0, to: idx.count, by: 3) {
            if t == but.lowerBound { from = m.idx.count }
            let a = new[Int(idx[t])], b = new[Int(idx[t + 1])], c = new[Int(idx[t + 2])]
            if a != b, b != c, c != a { m.idx += [a, b, c] }
        }
        return (m, but.isEmpty ? 0..<0 : from..<m.idx.count)
    }
    /// Turned on a lathe about the line from `c` along `axis`: points (out from it, along it), one after the other.
    mutating func turned(_ c: V3, _ axis: V3, _ line: [V2], sides: Int = 28, part: Float, own: V4 = V4()) {
        let d = simd_normalize(axis), u = simd_normalize(simd_cross(d, abs(d.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0))), w = simd_cross(d, u), k = UInt32(v.count), n = UInt32(line.count)
        for i in 0...sides {
            let t = Float(i) / Float(sides) * 2 * .pi, out = u * cosf(t) + w * sinf(t)
            for (j, q) in line.enumerated() {
                let a = line[max(0, j - 1)], b = line[min(line.count - 1, j + 1)], s = simd_normalize(b - a + V2(1e-7, 0))
                v.append(RainV(pos: V4(c + out * q.x + d * q.y, part), nrm: V4(simd_normalize(out * s.y - d * s.x + d * 1e-6), own.w), uv: V4(own.x, own.y, q.x, t)))
            }
        }
        for i in 0..<UInt32(sides) { for j in 0..<(n - 1) { let a = k + i * n + j; idx += [a, a + 1, a + n, a + 1, a + n + 1, a + n] } }
    }
    /// A round rod with round ends.
    mutating func round(_ a: V3, _ b: V3, _ r: Float, part: Float, sides: Int = 10) {
        let l = simd_distance(a, b)
        turned(a, b - a, [V2(0.001, -r), V2(r * 0.7, -r * 0.7), V2(r, 0), V2(r, l), V2(r * 0.7, l + r * 0.7), V2(0.001, l + r)], sides: sides, part: part)
    }
    /// A round pane or knob, bulging outward.
    mutating func dome(_ c: V3, _ axis: V3, _ r: Float, _ h: Float, part: Float) {
        turned(c, axis, (0...6).map { let t = Float($0) / 6 * .pi / 2; return V2(max(r * cosf(t), 0.0005), h * sinf(t)) }, part: part)
    }
    mutating func ring(_ c: V3, _ axis: V3, _ r: Float, _ thick: Float, part: Float) {
        turned(c, axis, (0...10).map { let t = Float($0) / 10 * 2 * .pi; return V2(r + thick * cosf(t), thick * sinf(t)) }, part: part)
    }
    /// A wheel on the axle at x, y; `out` which way its hub cap looks. Its middle is kept with every point, so that it can turn and steer.
    mutating func wheel(_ x: Float, _ y: Float, _ z: Float, r: Float, wide: Float, out: Float, steers: Bool) {
        let w = wide / 2, h = r * 0.60
        turned(V3(x, y, z), V3(0, 0, out), [V2(0.001, -w), V2(h, -w), V2(r * 0.90, -w), V2(r * 0.985, -w * 0.62), V2(r, 0), V2(r * 0.985, w * 0.62), V2(r * 0.90, w * 0.96), V2(h * 1.06, w * 0.90), V2(h, w * 0.62),
                                           V2(h * 0.86, w * 0.50), V2(h * 0.60, w * 0.62), V2(h * 0.54, w * 0.88), V2(h * 0.30, w * 1.05), V2(0.001, w * 1.10)], sides: 36, part: Part.tyre, own: V4(x, y, 0, steers ? r : -r))
    }
}

enum RainCars {
    struct Shape { var mesh = RainMesh(); var glass: Range<Int> = 0..<0; var small = RainMesh(); var smallGlass: Range<Int> = 0..<0 }

    static func shape(_ kind: RainCarKind) -> Shape {
        var m = RainMesh(), s = Shape()
        let H = kind.head, T = kind.tail, a = kind.axles
        switch kind {
        case .saloon:
            m.carve(V3(-2.20, 0.22, -0.96), V3(2.20, 1.66, 0.96), 0.036, part: Part.body, saloon)
            m.carve(V3(-1.9, 0.30, -0.70), V3(1.9, 0.60, 0.70), 0.09, part: Part.iron) { box($0, V3(0, 0.46, 0), V3(1.75, 0.10, 0.60), 0.05) }
            for z in [Float(-1), 1] {
                m.wheel(a.0, 0.325, z * 0.665, r: 0.325, wide: 0.165, out: z, steers: true); m.wheel(a.1, 0.325, z * 0.665, r: 0.325, wide: 0.165, out: z, steers: false)
                m.ring(V3(H.x - 0.035, H.y, z * H.z), V3(1, 0, 0), H.w + 0.012, 0.020, part: Part.chrome)
                m.dome(V3(H.x - 0.035, H.y, z * H.z), V3(1, 0, 0), H.w + 0.004, 0.040, part: Part.lens)
                m.dome(meet(saloon, V3(2.5, H.y - 0.175, z * H.z), V3(-1, 0, 0)) + V3(-0.008, 0, 0), V3(1, 0, 0), 0.040, 0.034, part: Part.amber)
                let b = meet(saloon, V3(-2.5, T.y, z * T.z), V3(1, 0, 0)) + V3(0.012, 0, 0), c = meet(saloon, V3(-2.5, T.y - 0.115, z * T.z), V3(1, 0, 0)) + V3(0.008, 0, 0)
                m.dome(b, V3(-1, 0.12, 0), T.w, 0.055, part: Part.tail); m.ring(b, V3(-1, 0.12, 0), T.w + 0.006, 0.013, part: Part.chrome)
                m.dome(c, V3(-1, 0, 0), 0.036, 0.034, part: Part.amber)
                for x in [Float(-0.12), -0.86] { let a = meet(saloon, V3(x, 0.868, z * 1.2), V3(0, 0, -z)), b = meet(saloon, V3(x + 0.13, 0.872, z * 1.2), V3(0, 0, -z)); m.round(a + V3(0, 0, z * 0.014), b + V3(0, 0, z * 0.014), 0.011, part: Part.chrome) }
                m.round(V3(0.98, 0.90, z * 0.66), V3(1.00, 1.02, z * 0.735), 0.010, part: Part.chrome, sides: 6)
                m.dome(V3(1.02, 1.04, z * 0.745), V3(1, 0, 0), 0.062, 0.045, part: Part.chrome)
                // over-riders on both bumpers
                m.round(V3(2.115, 0.40, z * 0.30), V3(2.115, 0.56, z * 0.30), 0.032, part: Part.chrome); m.round(V3(-2.115, 0.40, z * 0.32), V3(-2.115, 0.56, z * 0.32), 0.032, part: Part.chrome)
            }
            for e in [Float(1), -1] {        // bumpers, bent round the corners
                m.carve(V3(e > 0 ? 1.5 : -2.25, 0.36, -0.95), V3(e > 0 ? 2.25 : -1.5, 0.60, 0.95), 0.030, part: Part.chrome) { p in
                    let bend = 2.09 - 0.20 * p.z * p.z - 0.55 * powf(max(abs(p.z) - 0.62, 0), 1.3), d = V2(max(abs(p.y - 0.475) - 0.045, 0), (e * p.x - bend) * 0.86)
                    return max(simd_length(d) - 0.028, abs(p.z) - 0.86)
                }
            }
            m.plate(V3(2.135, 0.375, 0), out: 1, V2(0.24, 0.055)); m.plate(V3(-2.045, 0.66, 0), out: -1, V2(0.20, 0.065))
            m.round(V3(2.02, 0.875, 0), V3(1.86, 0.945, 0), 0.012, part: Part.chrome)                       // the ornament's strip down the bonnet
        case .rickshaw:
            m.carve(V3(-1.40, 0.16, -0.76), V3(1.46, 1.12, 0.76), 0.024, part: Part.body, rickshaw)
            m.carve(V3(-1.40, 0.90, -0.74), V3(1.00, 1.80, 0.74), 0.022, part: Part.hood, hood)
            m.wheel(a.0, 0.225, 0, r: 0.225, wide: 0.105, out: 1, steers: true); m.wheel(a.0, 0.225, 0, r: 0.225, wide: 0.105, out: -1, steers: true)
            for z in [Float(-1), 1] {
                m.wheel(a.1, 0.225, z * 0.555, r: 0.225, wide: 0.110, out: z, steers: false)
                m.dome(meet(rickshaw, V3(-1.7, T.y, z * T.z), V3(1, 0, 0)), V3(-1, 0, 0), T.w, 0.03, part: Part.tail); m.dome(meet(rickshaw, V3(-1.7, T.y - 0.12, z * T.z), V3(1, 0, 0)), V3(-1, 0, 0), 0.036, 0.025, part: Part.amber)
                m.dome(meet(rickshaw, V3(1.7, 0.80, z * 0.245), V3(-1, 0, 0)), V3(1, 0, 0.3 * z), 0.042, 0.032, part: Part.amber)
                m.round(V3(0.80, 1.00, z * 0.60), V3(0.86, 1.10, z * 0.74), 0.008, part: Part.black, sides: 6); m.dome(V3(0.875, 1.13, z * 0.76), V3(1, 0, 0), 0.060, 0.030, part: Part.black)
                // its windscreen's frame, the rail that keeps the passengers in
                m.round(V3(0.86, 0.985, z * 0.578), V3(0.60, 1.58, z * 0.533), 0.026, part: Part.black)
                m.round(V3(-0.14, 0.88, z * 0.600), V3(-0.14, 1.60, z * 0.560), 0.016, part: Part.iron)
                // the driver's arms, and the bar they hold
                m.round(V3(0.05, 1.12, z * 0.20), V3(0.24, 0.93, z * 0.27), 0.047, part: Part.cloth); m.round(V3(0.24, 0.93, z * 0.27), V3(0.50, 0.99, z * 0.27), 0.034, part: Part.skin)
                m.round(V3(0.06, 0.74, z * 0.11), V3(0.42, 0.72, z * 0.13), 0.075, part: Part.cloth); m.round(V3(0.42, 0.72, z * 0.13), V3(0.50, 0.40, z * 0.13), 0.055, part: Part.cloth)
            }
            m.round(V3(0.52, 0.99, -0.34), V3(0.52, 0.99, 0.34), 0.017, part: Part.black); m.round(V3(0.52, 0.99, 0), V3(0.78, 0.55, 0), 0.030, part: Part.black)
            m.round(V3(0.86, 0.985, -0.575), V3(0.86, 0.985, 0.575), 0.016, part: Part.black)
            let nose = meet(rickshaw, V3(1.7, H.y, 0), V3(-1, 0, 0)) + V3(0.012, 0, 0)
            m.turned(nose - V3(0.05, 0, 0), V3(1, 0, 0), [V2(H.w + 0.004, 0), V2(H.w + 0.016, 0.03), V2(H.w + 0.018, 0.055), V2(H.w + 0.006, 0.066)], part: Part.black)
            m.ring(nose + V3(0.010, 0, 0), V3(1, 0, 0), H.w + 0.006, 0.014, part: Part.chrome); m.dome(nose + V3(0.008, 0, 0), V3(1, 0, 0), H.w, 0.045, part: Part.lens)
            m.carve(V3(-1.1, 0.40, -0.62), V3(0.35, 1.30, 0.62), 0.045, part: Part.seat) { p in
                min(min(box(p, V3(0.02, 0.60, 0), V3(0.18, 0.075, 0.30), 0.05), box(p, V3(-0.17, 0.86, 0), V3(0.040, 0.17, 0.26), 0.035)),
                    min(box(p, V3(-0.62, 0.66, 0), V3(0.24, 0.09, 0.53), 0.06), box(V3(p.x + 0.16 * (p.y - 0.9), p.y, p.z), V3(-0.90, 0.96, 0), V3(0.060, 0.27, 0.53), 0.05)))
            }
            m.carve(V3(-0.25, 0.62, -0.32), V3(0.30, 1.28, 0.32), 0.032, part: Part.cloth) { p in melt(egg(p, V3(0.02, 0.95, 0), V3(0.145, 0.30, 0.205)), rod(p, V3(0.03, 1.13, -0.16), V3(0.03, 1.13, 0.16), 0.075, 0.075), 0.08) }
            m.carve(V3(-0.15, 1.10, -0.18), V3(0.30, 1.58, 0.18), 0.024, part: Part.skin) { p in min(egg(p, V3(0.075, 1.37, 0), V3(0.105, 0.130, 0.088)), rod(p, V3(0.04, 1.18, 0), V3(0.06, 1.30, 0), 0.050, 0.048)) }
            m.plate(meet(rickshaw, V3(1.7, 0.545, 0), V3(-1, 0, 0)) + V3(0.012, 0, 0), out: 1, V2(0.15, 0.042)); m.plate(V3(-1.315, 0.52, 0), out: -1, V2(0.17, 0.055))
            m.round(V3(1.36, 0.36, -0.24), V3(1.36, 0.36, 0.24), 0.018, part: Part.chrome)
            m.round(V3(-1.33, 0.34, -0.52), V3(-1.33, 0.34, 0.52), 0.022, part: Part.black)
            let k = m.idx.count
            m.quad(V3(0.845, 1.00, -0.550), V3(0.845, 1.00, 0.550), V3(0.605, 1.555, 0.505), V3(0.605, 1.555, -0.505), mat: Part.glass)
            s.glass = k..<m.idx.count
        case .bus:
            m.carve(V3(-4.20, 0.30, -1.28), V3(4.20, 2.98, 1.28), 0.055, part: Part.body, bus)
            m.carve(V3(-3.9, 0.34, -1.1), V3(3.9, 0.80, 1.1), 0.14, part: Part.iron) { box($0, V3(0, 0.56, 0), V3(3.7, 0.14, 0.92), 0.05) }
            for z in [Float(-1), 1] {
                m.wheel(a.0, 0.46, z * 0.98, r: 0.46, wide: 0.25, out: z, steers: true); m.wheel(a.1, 0.46, z * 0.95, r: 0.46, wide: 0.36, out: z, steers: false)
                m.ring(V3(H.x - 0.02, H.y, z * H.z), V3(1, 0, 0), H.w + 0.014, 0.022, part: Part.chrome); m.dome(V3(H.x - 0.02, H.y, z * H.z), V3(1, 0, 0), H.w, 0.045, part: Part.lens)
                m.dome(V3(H.x - 0.02, H.y + 0.21, z * (H.z + 0.05)), V3(1, 0, 0), 0.055, 0.03, part: Part.amber)
                m.dome(V3(T.x + 0.03, T.y, z * T.z), V3(-1, 0, 0), T.w, 0.03, part: Part.tail); m.dome(V3(T.x + 0.03, T.y + 0.16, z * T.z), V3(-1, 0, 0), 0.055, 0.03, part: Part.amber)
                // big mirrors on arms
                m.round(V3(3.86, 2.30, z * 1.10), V3(4.16, 2.22, z * 1.30), 0.016, part: Part.black, sides: 6)
                m.carve(V3(4.04, 1.76, min(z * 1.18, z * 1.46)), V3(4.24, 2.28, max(z * 1.18, z * 1.46)), 0.035, part: Part.black) { box($0, V3(4.14, 2.02, z * 1.32), V3(0.035, 0.18, 0.085), 0.03) }
                // the rail on the roof
                m.round(V3(-3.3, 3.02, z * 0.86), V3(1.6, 3.02, z * 0.86), 0.020, part: Part.iron, sides: 6)
                for i in 0..<8 { let x = -3.3 + 4.9 * Float(i) / 7; m.round(V3(x, 2.72, z * 0.86), V3(x, 3.02, z * 0.86), 0.015, part: Part.iron, sides: 6) }
                m.round(V3(-4.12, 0.80, z * 0.20 + 0.62), V3(-4.02, 2.92, z * 0.20 + 0.62), 0.018, part: Part.iron, sides: 6)          // the ladder
            }
            for i in 0..<8 { let y = 0.95 + 0.25 * Float(i), x = -4.115 + 0.045 * Float(i) / 7; m.round(V3(x, y, 0.42), V3(x, y, 0.82), 0.013, part: Part.iron, sides: 6) }
            for x in [Float(-3.3), 1.6] { m.round(V3(x, 3.02, -0.86), V3(x, 3.02, 0.86), 0.020, part: Part.iron, sides: 6) }
            // what travels on the roof, under a tarpaulin
            m.carve(V3(-3.2, 2.70, -0.85), V3(0.6, 3.36, 0.85), 0.050, part: Part.tarp) { p in
                let bags = [(V3(-2.55, 2.90, -0.12), V3(0.48, 0.26, 0.56)), (V3(-1.70, 2.88, 0.10), V3(0.52, 0.22, 0.60)), (V3(-0.85, 2.88, -0.06), V3(0.44, 0.29, 0.50)), (V3(-0.15, 2.86, 0.08), V3(0.42, 0.19, 0.48))]
                return bags.reduce(Float(9)) { melt($0, box(p, $1.0, $1.1, 0.13), 0.16) } + 0.012 * sinf(p.x * 11 + p.z * 5) * sinf(p.z * 9 - p.x * 3)
            }
            for e in [Float(1), -1] { m.carve(V3(e > 0 ? 3.95 : -4.25, 0.42, -1.22), V3(e > 0 ? 4.25 : -3.95, 0.76, 1.22), 0.050, part: Part.black) { box($0, V3(e * 4.09, 0.59, 0), V3(0.055, 0.10, 1.13), 0.04) } }
            m.plate(V3(4.155, 0.59, 0), out: 1, V2(0.25, 0.06)); m.plate(V3(-4.155, 0.59, -0.5), out: -1, V2(0.25, 0.06))
        }
        s.mesh = m; (s.small, s.smallGlass) = m.coarse(kind == .bus ? 0.17 : 0.09, but: s.glass)
        return s
    }

    // ------------------------------------------------------------------ on the road
    static let side: Float = 1.5           // how far left of the middle they keep
    /// Where the car is that has come `s` metres along the road (`down`: towards us), both axles on the road.
    static func place(_ town: RainTown, _ kind: RainCarKind, s: Float, down: Bool, t: Float, own: Float, density: Float, picture: V2) -> RainCarU {
        let way: Float = down ? -1 : 1, (af, ar) = kind.axles
        func on(_ x: Float) -> V3 {            // a point of its lane, x metres ahead of its middle
            let q = s + way * x, a = town.onRoad(q - 1.5), b = town.onRoad(q + 1.5), d = simd_normalize(V2(b.x - a.x, b.z - a.z)) * way
            return town.onRoad(q) + V3(d.y, 0, -d.x) * side
        }
        let f = on(af), r = on(ar), fwd = simd_normalize(f - r), right = simd_normalize(simd_cross(fwd, V3(0, 1, 0))), up = simd_cross(right, fwd), mid = r - fwd * ar
        let ahead = on(af + 2.5) - f, turn = asinf(max(-0.5, min(0.5, simd_dot(simd_normalize(ahead), right))))
        var c = RainCarU()
        c.at = V4(mid, 1); c.fwd = V4(fwd, way * s); c.up = V4(up, turn * 1.6)
        // on its springs: over the bumps, out of the bend
        let soft: Float = kind == .bus ? 0.6 : 1
        c.sway = V4(-turn * 0.16 + (vnoise(s * 0.55 + own * 50, 3) - 0.5) * 0.030 * soft, (vnoise(s * 0.70 + own * 50, 8) - 0.5) * 0.022 * soft, (vnoise(s * 0.90 + own * 50, 5) - 0.5) * 0.030 * soft, 0)
        // what its picture has to show: all of it, its shadow, and what the wet road mirrors of it
        var lo = V2(9, 9), hi = V2(-9, -9)
        let h = kind.size
        for i in 0..<8 {
            let p = mid + fwd * (i & 1 == 0 ? -1 : 1) * (h.x + 0.35) + right * (i & 2 == 0 ? -1 : 1) * (h.y + 0.40) + up * (i & 4 == 0 ? -0.9 * h.z : h.z + 0.1)
            let q = V2(p.x, p.y) / max(-p.z, 1); lo = simd_min(lo, q); hi = simd_max(hi, q)
        }
        let need = (hi - lo) / 2, k = min(density, min(picture.x / (2 * need.x), picture.y / (2 * need.y)))
        c.view = V4(lowHalf: (lo + hi) / 2, highHalf: picture / (2 * k))
        // the two lamps on the side that we see
        let to = simd_normalize(-mid), facing = simd_dot(fwd, to), L = facing > 0 ? kind.head : kind.tail
        func seen(_ z: Float) -> V2 { let p = mid + fwd * L.x + up * L.y + right * z; return V2(p.x, p.y) / -p.z }
        c.lamp = V4(lowHalf: seen(-L.z), highHalf: seen(L.z))
        c.lamp2 = V4(-(mid + fwd * L.x).z, facing, 0, L.w)
        c.head = V4(kind.head.x, kind.head.y, kind.head.z, 0)
        c.look = V4(Float(kind.rawValue), own, t, 0)
        return c
    }
}
extension RainMesh {
    /// A number plate (nothing is written on it): a flat box that looks forward or back.
    fileprivate mutating func plate(_ c: V3, out: Float, _ h: V2) {
        quad(c + V3(0, -h.y, out > 0 ? h.x : -h.x), c + V3(0, -h.y, out > 0 ? -h.x : h.x), c + V3(0, h.y, out > 0 ? -h.x : h.x), c + V3(0, h.y, out > 0 ? h.x : -h.x), mat: 6)
    }
}

// ---------------------------------------------------------------------- what comes by, and its pictures
final class RainTraffic {
    private struct Model { let vb: MTLBuffer, ib: MTLBuffer, count: Int, glass: Range<Int> }
    private let gpu: GPU, models, smalls: [Model], carPSO, glassPSO, shadePSO, softPSO: MTLRenderPipelineState
    /// each car's own picture, as large as it is seen on a big screen
    private struct Sheet {
        let pictures: [MTLTexture], colour, depth: MTLTexture
        init(_ gpu: GPU, _ w: Int, _ h: Int) throws {
            pictures = try (0..<2).map { _ in
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: GPU.hdr, width: w, height: h, mipmapped: true)
                d.usage = Halves.usage.union(.renderTarget); d.storageMode = .private
                guard let t = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "the cars") }
                return t
            }
            colour = gpu.tex(w, h, GPU.hdr, .renderTarget, .memoryless, samples: GPU.samples)
            depth = gpu.tex(w, h, GPU.depthFmt, .renderTarget, .memoryless, samples: GPU.samples)
        }
    }
    /// (behind misted glass nobody sees more of them than a quarter of the size shows)
    private let large, small: Sheet
    private var sharp = true
    private lazy var halves = Halves(gpu)
    static let size = V2(1024, 640)
    /// the two of now, the further one first (at.w 0: nobody)
    private(set) var cars = [RainCarU(), RainCarU()]
    var any: Bool { cars[0].at.w + cars[1].at.w > 0 }

    static func shapes() -> [RainCars.Shape] {
        var out = [RainCars.Shape?](repeating: nil, count: RainCarKind.allCases.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: out.count) { i in let s = RainCars.shape(RainCarKind(rawValue: i)!); lock.lock(); out[i] = s; lock.unlock() }
        return out.map { $0! }
    }
    init(gpu: GPU, shapes: [RainCars.Shape], over: (_ vs: String, _ fs: String, _ samples: Int, _ depth: Bool) throws -> MTLRenderPipelineState) throws {
        self.gpu = gpu
        models = shapes.map { Model(vb: gpu.buf($0.mesh.v), ib: gpu.buf($0.mesh.idx), count: $0.mesh.idx.count, glass: $0.glass) }
        smalls = shapes.map { Model(vb: gpu.buf($0.small.v), ib: gpu.buf($0.small.idx), count: $0.small.idx.count, glass: $0.smallGlass) }
        carPSO = try gpu.pso("rain_car_vs", "rain_car_fs"); glassPSO = try over("rain_car_vs", "rain_car_fs", GPU.samples, true)
        shadePSO = try over("rain_carshade_vs", "rain_carshade_fs", GPU.samples, true)
        softPSO = try over("rain_carsoft_vs", "rain_carsoft_fs", 1, false)
        let w = Int(RainTraffic.size.x), h = Int(RainTraffic.size.y)
        large = try Sheet(gpu, w, h); small = try Sheet(gpu, w / 4, h / 4)
    }

    /// Two at most: one comes down the hill, one climbs it. `burn`: how bright their lamps are; `late`: fewer drive then; `lamp`: how bright a lamp of the town is now.
    func move(_ town: RainTown, t: Float, clock: Double, since: Float, burn: Float, dark: Float, late: Float, density: Float, lamp: (RainLamp) -> Float) {
        let L = town.length
        func car(_ slot: Int32, down: Bool) -> RainCarU {
            let P: Double = down ? 58 : 83, u = clock + 31 * Double(slot), n = (u / P).rounded(.down), k = Int32(n), test = knobs.float("CAR_AT")
            let pick = hash2i(k, 331 + slot), own = hash2i(k, 347 + slot)
            var kind: RainCarKind = pick < 0.44 ? .saloon : pick < 0.80 ? .rickshaw : .bus
            if let q = knobs.float("CAR_KIND") { kind = RainCarKind(rawValue: Int(q)) ?? .saloon }
            var gone = Float(u - n * P) * kind.speed
            if let q = test { gone = (down ? L - 3 - q : q - 3) + (knobs.float("CAR_GO") ?? 0) * since; if (knobs.float("CAR_UP") ?? 0) > 1.5 ? false : ((knobs.float("CAR_UP") ?? 0) > 0.5) == down { return RainCarU() } }
            let s = down ? L - 3 - gone : 3 + gone
            guard s > 2.9, s < L - 3, test != nil || hash2i(k, 301 + slot) < 0.80 - 0.5 * late else { return RainCarU() }
            var c = RainCars.place(town, kind, s: s, down: down, t: t, own: own, density: density, picture: RainTraffic.size)
            guard c.view.x - c.view.z < RainTown.half.x, -c.at.z > 6 else { return RainCarU() }
            c.at.w = 1 - smooth(L - 26, L - 6, s)
            c.lamp2.z = burn; c.look.w = kind == .bus ? dark : 0
            c.paint = RainTraffic.paint(kind, knobs.float("CAR_PAINT") ?? own * 97.3)
            // the lamps of the town that light it most (each fades in and out with the fifth)
            let m = V3(c.at.x, c.at.y + 1.2, c.at.z)
            var best = town.lamps.compactMap { l -> (Float, RainLamp)? in
                let d = simd_distance_squared(V3(l.at.x, l.at.y, l.at.z), m), e = max(l.col.x, l.col.z) / (d + 2)
                return e > 0.02 ? (e, l) : nil
            }.sorted { $0.0 > $1.0 }.prefix(5).map { $0 }
            let least = best.count > 4 ? best.removeLast().0 : 0.02
            func put(_ i: Int) -> (V4, V4) { guard i < best.count else { return (V4(), V4()) }; let l = best[i].1; return (l.at, V4(V3(l.col.x, l.col.y, l.col.z) * (lamp(l) * smooth(least, least * 1.6, best[i].0)), 0)) }
            let q = (0..<4).map(put)
            c.near = (q[0].0, q[0].1, q[1].0, q[1].1, q[2].0, q[2].1, q[3].0, q[3].1)
            return c
        }
        let a = car(0, down: true), b = car(1, down: false)
        cars = a.at.w > 0 && b.at.w > 0 && a.at.z > b.at.z ? [b, a] : [a, b]
    }
    private static func paint(_ kind: RainCarKind, _ n: Float) -> V4 {
        let all: [V4]
        switch kind {
        case .saloon: all = [V4(0.018, 0.018, 0.020, 1), V4(0.56, 0.52, 0.42, 0), V4(0.17, 0.29, 0.36, 2), V4(0.20, 0.028, 0.026, 0), V4(0.17, 0.25, 0.17, 2)]
        case .rickshaw: all = [V4(0.020, 0.020, 0.022, 0), V4(0.025, 0.135, 0.060, 0)]
        case .bus: all = [V4(0.36, 0.040, 0.022, 1), V4(0.045, 0.18, 0.32, 2), V4(0.040, 0.19, 0.105, 1)]
        }
        return all[Int(n) % all.count]
    }

    /// Their pictures, before anything looks at them. `sharp`: some of the glass is wiped; `look`: RainU.
    func draw(_ cmd: MTLCommandBuffer, sharp: Bool, dist: MTLTexture, look: (MTLRenderCommandEncoder) -> Void) {
        self.sharp = sharp
        let sheet = sharp ? large : small
        for (i, c) in cars.enumerated() where c.at.w > 0 {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = sheet.colour; rp.colorAttachments[0].resolveTexture = sheet.pictures[i]; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].storeAction = .multisampleResolve
            rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            rp.depthAttachment.texture = sheet.depth; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.storeAction = .dontCare; rp.depthAttachment.clearDepth = 1
            guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { continue }
            look(e)
            var car = c
            let kind = RainCarKind(rawValue: Int(c.look.x)) ?? .saloon, m = (sharp ? models : smalls)[kind.rawValue]
            var size = V4(kind.size.x, kind.size.y, kind.axles.0, kind.axles.1)
            e.setCullMode(.none)
            e.setVertexBytes(&car, length: MemoryLayout<RainCarU>.stride, index: 1); e.setFragmentBytes(&car, length: MemoryLayout<RainCarU>.stride, index: 1)
            e.setVertexBytes(&size, length: 16, index: 3); e.setFragmentBytes(&size, length: 16, index: 3)
            e.setFragmentTexture(dist, index: 2)
            e.setRenderPipelineState(shadePSO); e.setDepthStencilState(gpu.depthRead)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            e.setRenderPipelineState(carPSO); e.setDepthStencilState(gpu.depthWrite)
            e.setVertexBuffer(m.vb, offset: 0, index: 0)
            // (first what the road mirrors, then the car)
            e.drawIndexedPrimitives(type: .triangle, indexCount: m.count - m.glass.count, indexType: .uint32, indexBuffer: m.ib, indexBufferOffset: 0, instanceCount: 2)
            if !m.glass.isEmpty {
                e.setRenderPipelineState(glassPSO); e.setDepthStencilState(gpu.depthRead)
                e.drawIndexedPrimitives(type: .triangle, indexCount: m.glass.count, indexType: .uint32, indexBuffer: m.ib, indexBufferOffset: m.glass.lowerBound * 4, instanceCount: 1, baseVertex: 0, baseInstance: 1)
            }
            e.endEncoding()
        }
        if any { halves.paint(cmd, zip(cars, sheet.pictures).filter { $0.0.at.w > 0 }.map(\.1)) }
    }
    /// Blurred over a disc of this radius (tangents), into a picture of the whole town.
    func soft(_ e: MTLRenderCommandEncoder, radius: Float) {
        guard any else { return }
        e.setRenderPipelineState(softPSO)
        for (i, c) in cars.enumerated() where c.at.w > 0 {
            var car = c, how = V4(radius, max(0, log2f(radius * RainTraffic.size.x * (sharp ? 1 : 0.25) / (2 * c.view.z) * 0.34)), 0, 0)
            e.setVertexBytes(&car, length: MemoryLayout<RainCarU>.stride, index: 1); e.setFragmentBytes(&car, length: MemoryLayout<RainCarU>.stride, index: 1)
            e.setVertexBytes(&how, length: 16, index: 3); e.setFragmentBytes(&how, length: 16, index: 3)
            e.setFragmentTexture((sharp ? large : small).pictures[i], index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }
    /// For shaders that look at them: buffer 5, and their pictures at `first` and the one after it (nil: only the cars).
    func bind(_ e: MTLRenderCommandEncoder, first: Int? = nil) {
        cars.withUnsafeBytes { e.setFragmentBytes($0.baseAddress!, length: $0.count, index: 5); e.setVertexBytes($0.baseAddress!, length: $0.count, index: 5) }
        if let f = first { for (i, p) in (sharp ? large : small).pictures.enumerated() { e.setFragmentTexture(p, index: f + i) } }
    }
}
