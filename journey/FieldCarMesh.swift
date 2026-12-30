// Clawper — the old racing car's workshop: panels cut out of smooth surfaces along exact outlines, their edges rolled over like real
// sheets, and the simple shapes of everything bolted on. FieldCarShape has the surfaces, FieldCarParts puts the car together.
import Foundation
import simd

/// One corner of the car. at.w: what it is made of (FieldCarMat), n.w: free.
struct FieldCarV { var at = V4(), n = V4() }

/// What a part is made of (fcar_mats in 87_field_car.metal).
enum FieldCarMat: Int { case paint, rubber, glass, tyre, rim, dark, amber, clear, red, steel, cloth, lamp }

/// A smooth line through a few measured points (a natural cubic spline: no ripples in the reflections); straight on beyond its ends.
struct FieldCarCurve {
    private let x: [Float], y: [Float], m: [Float]
    init(_ p: [(Float, Float)]) {
        x = p.map(\.0); y = p.map(\.1)
        let n = p.count
        var a = [Float](repeating: 0, count: n), b = [Float](repeating: 0, count: n), m = [Float](repeating: 0, count: n)
        for i in 1..<max(1, n - 1) {
            let h0 = x[i] - x[i - 1], h1 = x[i + 1] - x[i], r = 6 * ((y[i + 1] - y[i]) / h1 - (y[i] - y[i - 1]) / h0)
            let d = 2 * (h0 + h1) - h0 * a[i - 1]
            a[i] = h1 / d; b[i] = (r - h0 * b[i - 1]) / d
        }
        for i in stride(from: n - 2, to: 0, by: -1) { m[i] = b[i] - a[i] * m[i + 1] }
        self.m = m
    }
    func callAsFunction(_ t: Float) -> Float {
        let n = x.count
        var i = 0
        while i < n - 2 && t > x[i + 1] { i += 1 }
        let h = x[i + 1] - x[i], a = (x[i + 1] - t) / h, b = (t - x[i]) / h, s = (y[i + 1] - y[i]) / h
        if t < x[0] { return y[0] + (t - x[0]) * (s - h * m[1] / 6) }
        if t > x[n - 1] { return y[n - 1] + (t - x[n - 1]) * (s + h * m[n - 2] / 6) }
        return a * y[i] + b * y[i + 1] + ((a * a * a - a) * m[i] + (b * b * b - b) * m[i + 1]) * h * h / 6
    }
}

/// Outlines: closed lines of points, drawn in a side, top or front view.
enum FieldCarLine {
    /// A closed outline with its corners rounded (one radius for all, or one for each) and long edges cut into steps.
    static func round(_ p: [V2], _ r: [Float], step: Float = 0.05, arc: Int = 4) -> [V2] {
        var out: [V2] = []
        let n = p.count
        for i in 0..<n {
            let a = p[(i + n - 1) % n], b = p[i], c = p[(i + 1) % n], da = simd_normalize(a - b), dc = simd_normalize(c - b)
            let half = 0.5 * acosf(max(-1, min(1, simd_dot(da, dc)))), rr = r[i % r.count]
            let t = min(rr / tanf(max(half, 0.05)), 0.48 * min(simd_distance(a, b), simd_distance(b, c)))
            if t < 1e-4 { out.append(b) } else {
                let s = b + da * t, e = b + dc * t
                for k in 0...arc { let q = Float(k) / Float(arc); out.append((1 - q) * (1 - q) * s + 2 * q * (1 - q) * b + q * q * e) }
            }
        }
        return steps(out, step, closed: true)
    }
    static func steps(_ p: [V2], _ step: Float, closed: Bool) -> [V2] {
        var out: [V2] = []
        for i in 0..<(closed ? p.count : p.count - 1) {
            let a = p[i], b = p[(i + 1) % p.count], n = max(1, Int((simd_distance(a, b) / step).rounded(.up)))
            for k in 0..<n { out.append(a + (b - a) * Float(k) / Float(n)) }
        }
        if !closed { out.append(p[p.count - 1]) }
        return out
    }
    /// The same closed outline without the corners that hardly matter.
    static func fewer(_ p: [V2], _ by: Float = 0.012) -> [V2] {
        func thin(_ a: Int, _ b: Int) -> [Int] {
            var far: Float = 0, at = a; let d = p[b % p.count] - p[a], l = max(1e-6, simd_length(d))
            for k in a + 1..<max(b, a + 1) { let q = p[k] - p[a], h = simd_length(d) < 1e-5 ? simd_length(q) : abs(q.x * d.y - q.y * d.x) / l; if h > far { far = h; at = k } }
            return far > by ? thin(a, at) + thin(at, b) : [a]
        }
        let half = p.count / 2, k = thin(0, half) + thin(half, p.count); return k.count > 2 ? k.map { p[$0] } : p
    }
    static func circle(_ c: V2, _ r: Float, _ n: Int = 24) -> [V2] { (0..<n).map { let a = Float($0) / Float(n) * 2 * .pi; return c + V2(cosf(a), sinf(a)) * r } }
    /// The groove along a line: a thin closed outline, `w` wide.
    static func groove(_ p: [V2], _ w: Float, step: Float = 0.05) -> [V2] {
        let q = steps(p, step, closed: false), n = q.count
        var l: [V2] = [], r: [V2] = []
        for i in 0..<n {
            let a = simd_normalize(q[min(i + 1, n - 1)] - q[max(i - 1, 0)]), s = V2(-a.y, a.x) * w * 0.5
            l.append(q[i] + s); r.append(q[i] - s)
        }
        return l + r.reversed()
    }
    /// The groove round a closed outline: its outer and its inner edge.
    static func ring(_ p: [V2], _ w: Float) -> [[V2]] {
        let n = p.count
        var area: Float = 0
        for i in 0..<n { let a = p[i], b = p[(i + 1) % n]; area += a.x * b.y - a.y * b.x }
        func off(_ d: Float) -> [V2] {
            (0..<n).map { i in
                var j = (i + n - 1) % n, k = (i + 1) % n
                if simd_distance(p[j], p[i]) < 1e-5 { j = (j + n - 1) % n }; if simd_distance(p[k], p[i]) < 1e-5 { k = (k + 1) % n }
                let a = simd_normalize(p[k] - p[j]); return p[i] + V2(a.y, -a.x) * d * (area > 0 ? 1 : -1)
            }
        }
        return [off(w * 0.5), off(-w * 0.5)]
    }
}

struct FieldCarMesh {
    var v: [FieldCarV] = [], i: [UInt32] = []
    /// a simple picture of the car: outlines with fewer corners, no rolled edges
    var rough = false
    var mat = FieldCarMat.paint, part = 0      // (part: 0 the body, 1 flares, 2 dam, 3 wheels, 4 wing, 5 mirrors, wiper, exhaust; only the test views ask)

    mutating func vert(_ p: V3, _ n: V3) -> UInt32 {
        v.append(FieldCarV(at: V4(p, Float(mat.rawValue)), n: V4(n, Float(part)))); return UInt32(v.count - 1)
    }
    /// A triangle, turned so that it faces the way its corners do.
    mutating func tri(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
        func p(_ k: UInt32) -> V3 { let q = v[Int(k)].at; return V3(q.x, q.y, q.z) }
        func n(_ k: UInt32) -> V3 { let q = v[Int(k)].n; return V3(q.x, q.y, q.z) }
        let x = simd_cross(p(b) - p(a), p(c) - p(a))
        if simd_length_squared(x) < 1e-16 { return }
        if simd_dot(x, n(a) + n(b) + n(c)) >= 0 { i += [a, b, c] } else { i += [a, c, b] }
    }
    mutating func quad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) { tri(a, b, c); tri(a, c, d) }
    /// Everything since `from` once more on the car's other side.
    mutating func mirror(from: (v: Int, i: Int)) {
        let base = UInt32(v.count - from.v), n = v.count, m = i.count
        for k in from.v..<n { var q = v[k]; q.at.z = -q.at.z; q.n.z = -q.n.z; v.append(q) }
        for k in stride(from: from.i, to: m, by: 3) { i += [i[k] + base, i[k + 2] + base, i[k + 1] + base] }
    }
    var mark: (v: Int, i: Int) { (v.count, i.count) }

    // ---- sheets
    /// Rows of points, side by side, as one smooth sheet; `out` says which way it faces near a point.
    mutating func sheet(_ r: [[V3]], out: (V3) -> V3, closed: Bool = false) {
        // (the whole sheet is turned one way: rows and columns run on, so that its direction can't change in the middle)
        let a = r.count, b = r[0].count, first = UInt32(v.count)
        var way: Float = 0
        for j in 0..<a {
            for k in 0..<b {
                let u = r[min(j + 1, a - 1)][k] - r[max(j - 1, 0)][k]
                let w = closed ? r[j][(k + 1) % b] - r[j][(k + b - 1) % b] : r[j][min(k + 1, b - 1)] - r[j][max(k - 1, 0)]
                var n = simd_cross(u, w)
                way += simd_dot(n, out(r[j][k]))
                n = simd_length_squared(n) > 1e-14 ? simd_normalize(n) : V3()
                _ = vert(r[j][k], n)
            }
        }
        for k in Int(first)..<v.count {
            let n = V3(v[k].n.x, v[k].n.y, v[k].n.z), m = n == V3() ? simd_normalize(out(V3(v[k].at.x, v[k].at.y, v[k].at.z))) : way < 0 ? -n : n
            v[k].n = V4(m, v[k].n.w)
        }
        for j in 0..<a - 1 {
            for k in 0..<(closed ? b : b - 1) {
                let p = first + UInt32(j * b + k), q = first + UInt32(j * b + (k + 1) % b)
                quad(p, q, q + UInt32(b), p + UInt32(b))
            }
        }
    }
    /// A flat outline (convex) drawn out along `along`, with both ends closed. Corners sharper than `sharp` stay edges.
    mutating func bar(_ p: [V3], along: V3, sharp: Float = 0.6) {
        let n = p.count, d = simd_normalize(along), mid = p.reduce(V3(), +) / Float(n)
        let en: [V3] = (0..<n).map { k in
            let e = simd_normalize(simd_cross(p[(k + 1) % n] - p[k], d)); return simd_dot(e, (p[k] + p[(k + 1) % n]) * 0.5 - mid) < 0 ? -e : e
        }
        for k in 0..<n {
            let a = p[k], b = p[(k + 1) % n], m = en[k], l = en[(k + n - 1) % n], r = en[(k + 1) % n]
            let na = simd_dot(l, m) > cosf(sharp) ? simd_normalize(l + m) : m, nb = simd_dot(r, m) > cosf(sharp) ? simd_normalize(r + m) : m
            quad(vert(a, na), vert(b, nb), vert(b + along, nb), vert(a + along, na))
        }
        for (o, m) in [(V3(), -d), (along, d)] {
            let c = vert(mid + o, m), r = p.map { vert($0 + o, m) }
            for k in 0..<n { tri(c, r[k], r[(k + 1) % n]) }
        }
    }
    /// A box between two corners, its edges a little broken so that they catch the light.
    mutating func box(_ lo: V3, _ hi: V3, bevel b: Float = 0.004) {
        let p = [V3(lo.x + b, lo.y, lo.z), V3(hi.x - b, lo.y, lo.z), V3(hi.x, lo.y + b, lo.z), V3(hi.x, hi.y - b, lo.z), V3(hi.x - b, hi.y, lo.z), V3(lo.x + b, hi.y, lo.z), V3(lo.x, hi.y - b, lo.z), V3(lo.x, lo.y + b, lo.z)]
        bar(p, along: V3(0, 0, hi.z - lo.z), sharp: 0.9)
    }
    /// A round bar along a line of points.
    mutating func tube(_ p: [V3], _ r: Float, seg: Int = 8, caps: Bool = true) {
        var up = abs(simd_normalize(p[1] - p[0]).y) > 0.9 ? V3(1, 0, 0) : V3(0, 1, 0), rows: [[V3]] = []
        for k in p.indices {
            let d = simd_normalize(p[min(k + 1, p.count - 1)] - p[max(k - 1, 0)]), s = simd_normalize(simd_cross(d, up)); up = simd_cross(s, d)
            rows.append((0..<seg).map { let a = Float($0) / Float(seg) * 2 * .pi; return p[k] + (s * cosf(a) + up * sinf(a)) * r })
        }
        for k in 0..<rows.count - 1 {
            let first = UInt32(v.count)
            for (j, c) in [(k, p[k]), (k + 1, p[k + 1])] { for q in rows[j] { _ = vert(q, simd_normalize(q - c)) } }
            for s in 0..<seg { let t = UInt32((s + 1) % seg), s = UInt32(s), n = UInt32(seg); quad(first + s, first + t, first + n + t, first + n + s) }
        }
        guard caps else { return }
        for (row, c, d) in [(rows[0], p[0], p[0] - p[1]), (rows[rows.count - 1], p[p.count - 1], p[p.count - 1] - p[p.count - 2])] {
            let n = simd_normalize(d), m = vert(c, n), q = row.map { vert($0, n) }
            for s in 0..<seg { tri(m, q[s], q[(s + 1) % seg]) }
        }
    }
    /// Turned on a lathe round the axis through `c` along z: (radius, z) from one end to the other; corners sharper than 35° stay edges.
    /// `side`: 1 when the profile's outside is on the left of its direction seen with z up and the radius to the right, else -1.
    mutating func lathe(_ prof: [V2], _ c: V3, seg: Int, side: Float = 1) {
        for k in 0..<prof.count - 1 {
            func edge(_ j: Int) -> V2 { let d = simd_normalize(prof[j + 1] - prof[j]); return V2(d.y, -d.x) * side }
            let m = edge(k), l = k > 0 ? edge(k - 1) : m, r = k < prof.count - 2 ? edge(k + 1) : m
            let na = simd_dot(l, m) > 0.82 ? simd_normalize(l + m) : m, nb = simd_dot(r, m) > 0.82 ? simd_normalize(r + m) : m
            let first = UInt32(v.count)
            for s in 0..<seg {
                let a = Float(s) / Float(seg) * 2 * .pi, u = V3(cosf(a), sinf(a), 0)
                _ = vert(c + u * prof[k].x + V3(0, 0, prof[k].y), simd_normalize(u * na.x + V3(0, 0, na.y)))
                _ = vert(c + u * prof[k + 1].x + V3(0, 0, prof[k + 1].y), simd_normalize(u * nb.x + V3(0, 0, nb.y)))
            }
            for s in 0..<seg { let a = first + UInt32(s) * 2, b = first + UInt32((s + 1) % seg) * 2; quad(a, b, b + 1, a + 1) }
        }
    }
}

/// A smooth surface over a grid (u, v), out of which panels are cut. `cuts` take away what lies inside their outlines (given in u, v; two
/// outlines of one cut: what lies between them), `keep` everything outside. A cut's edge rolls over with radius `roll` and goes `deep` into the car.
struct FieldCarPatch {
    struct Cut { var loops: [[V2]], roll: Float = 0.003, deep: Float = 0.018, keep = false, dark = false }        // (dark: the walls of a gap, full of old dirt)
    let us: [Float], vs: [Float]
    private var p: [V3] = [], n: [V3] = []
    var cuts: [Cut] = []

    init(_ us: [Float], _ vs: [Float], out: (V3) -> V3, _ f: (Float, Float) -> V3) {
        self.us = us; self.vs = vs
        p.reserveCapacity(us.count * vs.count); n.reserveCapacity(us.count * vs.count)
        let h: Float = 1.5e-3
        var way: Float = 0
        for u in us {
            for v in vs {
                let at = f(u, v), a = f(u + h, v) - f(u - h, v), b = f(u, v + h) - f(u, v - h)
                var m = simd_cross(a, b); let l = simd_length(m)
                way += simd_dot(m, out(at)); m = l > 1e-12 ? m / l : V3()
                p.append(at); n.append(m)
            }
        }
        for k in n.indices { n[k] = n[k] == V3() ? simd_normalize(out(p[k])) : way < 0 ? -n[k] : n[k] }
    }
    static func lines(_ a: Float, _ b: Float, _ step: Float) -> [Float] {
        let n = max(1, Int(((b - a) / step).rounded(.up))); return (0...n).map { a + (b - a) * Float($0) / Float(n) }
    }
    private static func cell(_ g: [Float], _ x: Float) -> Int {
        var lo = 0, hi = g.count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if g[m] <= x { lo = m } else { hi = m } }
        return lo
    }
    /// place and direction at (u, v) inside cell (i, j)
    private func at(_ i: Int, _ j: Int, _ q: V2) -> (V3, V3) {
        let a = (q.x - us[i]) / (us[i + 1] - us[i]), b = (q.y - vs[j]) / (vs[j + 1] - vs[j]), c = vs.count, k = i * c + j
        let w = V4((1 - a) * (1 - b), (1 - a) * b, a * (1 - b), a * b)
        let m = n[k] * w.x + n[k + 1] * w.y + n[k + c] * w.z + n[k + c + 1] * w.w
        return (p[k] * w.x + p[k + 1] * w.y + p[k + c] * w.z + p[k + c + 1] * w.w, simd_normalize(m))
    }
    private struct Edge { var a: V2, b: V2, cut: Int }

    /// Lays the panel, moved out by `lift` along its own direction, into the mesh.
    func lay(_ m: inout FieldCarMesh, lift: Float = 0) {
        let nu = us.count - 1, nv = vs.count - 1
        var edges = [[Edge]](repeating: [], count: nu * nv), keepMask = 0, before = [[Edge]](repeating: [], count: nv)      // (before: edges left of the grid)
        var split: [(cut: Int, pts: [V2], cells: [Int])] = []       // every outline, cut where it crosses a line of the grid
        for (c, cut) in cuts.enumerated() {
            if cut.keep { keepMask |= 1 << c }
            for l in cut.loops.map({ m.rough ? FieldCarLine.fewer($0) : $0 }) {
                var pts: [V2] = [], cells: [Int] = []
                for k in l.indices {
                    // (a hair off the grid's own lines, so that no edge runs exactly along one)
                    let a = l[k] + V2(1.3e-5, 1.7e-5), b = l[(k + 1) % l.count] + V2(1.3e-5, 1.7e-5), d = b - a
                    if simd_length_squared(d) < 1e-12 { continue }
                    var ts: [Float] = [0]
                    for (g, s, e) in [(us, a.x, d.x), (vs, a.y, d.y)] where abs(e) > 1e-9 {
                        let lo = min(s, s + e), hi = max(s, s + e)
                        var q = FieldCarPatch.cell(g, lo)
                        while q < g.count && g[q] < hi { if g[q] > lo { ts.append((g[q] - s) / e) }; q += 1 }
                    }
                    ts.sort(); ts.append(1)
                    for t in 0..<ts.count - 1 where ts[t + 1] - ts[t] > 1e-6 {
                        let x = a + d * ts[t], y = a + d * ts[t + 1], mid = (x + y) * 0.5
                        let inside = mid.x > us[0] && mid.x < us[nu] && mid.y > vs[0] && mid.y < vs[nv]
                        let cell = inside ? FieldCarPatch.cell(us, mid.x) * nv + FieldCarPatch.cell(vs, mid.y) : -1
                        pts.append(x); cells.append(cell)
                        if inside { edges[cell].append(Edge(a: x, b: y, cut: c)) } else if mid.x <= us[0], mid.y > vs[0], mid.y < vs[nv] {
                            before[FieldCarPatch.cell(vs, mid.y)].append(Edge(a: x, b: y, cut: c))
                        }
                    }
                }
                split.append((c, pts, cells))
            }
        }
        func crossings(_ row: [Edge], _ v: Float) -> Int {
            var mask = 0
            for e in row where (e.a.y <= v) != (e.b.y <= v) { mask ^= 1 << e.cut }
            return mask
        }
        var used = [UInt32](repeating: .max, count: p.count)
        func node(_ i: Int, _ j: Int, _ m: inout FieldCarMesh) -> UInt32 {
            let k = i * (nv + 1) + j
            if used[k] == .max { used[k] = m.vert(p[k] + n[k] * lift, n[k]) }
            return used[k]
        }
        for j in 0..<nv {
            var row = before[j]
            for i in 0..<nu {
                let es = edges[i * nv + j]
                if es.isEmpty {
                    if crossings(row, (vs[j] + vs[j + 1]) * 0.5) ^ keepMask == 0 { m.quad(node(i, j, &m), node(i + 1, j, &m), node(i + 1, j + 1, &m), node(i, j + 1, &m)) }
                    continue
                }
                // the cell in level slices between all corners of outlines in it; in a slice every edge runs straight through
                var ev = [vs[j], vs[j + 1]]
                for e in es { ev.append(e.a.y); ev.append(e.b.y) }
                for a in es.indices { for b in es.indices where b > a && es[a].cut != es[b].cut {
                    let r = es[a].b - es[a].a, s = es[b].b - es[b].a, x = r.x * s.y - r.y * s.x
                    if abs(x) > 1e-12 { let q = es[b].a - es[a].a, t = (q.x * s.y - q.y * s.x) / x, w = (q.x * r.y - q.y * r.x) / x; if t > 0, t < 1, w > 0, w < 1 { ev.append(es[a].a.y + r.y * t) } }
                } }
                ev.sort()
                var made: [(V2, UInt32)] = []
                func corner(_ q: V2, _ m: inout FieldCarMesh) -> UInt32 {
                    if let k = made.first(where: { simd_distance_squared($0.0, q) < 1e-13 }) { return k.1 }
                    let s = at(i, j, q), k = m.vert(s.0 + s.1 * lift, s.1); made.append((q, k)); return k
                }
                for s in 0..<ev.count - 1 where ev[s + 1] - ev[s] > 1e-6 {
                    let va = max(ev[s], vs[j]), vb = min(ev[s + 1], vs[j + 1]), vm = (va + vb) * 0.5
                    if vb <= va { continue }
                    var x: [(a: Float, b: Float, mid: Float, cut: Int)] = []
                    for e in es where (e.a.y <= vm) != (e.b.y <= vm) {
                        func u(_ v: Float) -> Float { max(us[i], min(us[i + 1], e.a.x + (e.b.x - e.a.x) * (v - e.a.y) / (e.b.y - e.a.y))) }
                        x.append((u(va), u(vb), u(vm), e.cut))
                    }
                    x.sort { $0.mid < $1.mid }
                    x.append((us[i + 1], us[i + 1], us[i + 1], -1))
                    var mask = crossings(row, vm) ^ keepMask, la = us[i], lb = us[i]
                    for e in x {
                        if mask == 0 && (e.a - la > 1e-7 || e.b - lb > 1e-7) {
                            m.quad(corner(V2(la, va), &m), corner(V2(e.a, va), &m), corner(V2(e.b, vb), &m), corner(V2(lb, vb), &m))
                        }
                        if e.cut >= 0 { mask ^= 1 << e.cut }
                        la = e.a; lb = e.b
                    }
                }
                row += es
            }
        }
        for (c, pts, cells) in split where cuts[c].roll > 0 && !m.rough { edge(&m, c, pts, cells, lift) }
    }

    /// The rolled edge of one outline, and the wall behind it.
    private func edge(_ m: inout FieldCarMesh, _ c: Int, _ pts: [V2], _ cells: [Int], _ lift: Float) {
        let cut = cuts[c], nv = vs.count - 1, cnt = pts.count
        guard cnt > 2 else { return }
        let boxes: [V4] = cuts.map { o in
            var b = V4(1e9, 1e9, -1e9, -1e9)
            for l in o.loops { for q in l { b = V4(min(b.x, q.x), min(b.y, q.y), max(b.z, q.x), max(b.w, q.y)) } }
            return b
        }
        func inAnother(_ q: V2) -> Bool {        // an edge inside another opening would hang in the air
            for (k, o) in cuts.enumerated() where k != c {
                let b = boxes[k]
                if q.x < b.x || q.y < b.y || q.x > b.z || q.y > b.w { if o.keep { return true }; continue }
                var odd = false
                for l in o.loops { for e in l.indices {
                    let a = l[e], b = l[(e + 1) % l.count]
                    if (a.y <= q.y) != (b.y <= q.y), a.x + (b.x - a.x) * (q.y - a.y) / (b.y - a.y) > q.x { odd.toggle() }
                } }
                if odd != o.keep { return true }
            }
            return false
        }
        // which side of the line is open: a point just beside its longest piece
        var best = 0, len: Float = 0
        for k in 0..<cnt where cells[k] >= 0 { let l = simd_distance(pts[k], pts[(k + 1) % cnt]); if l > len { len = l; best = k } }
        guard len > 0 else { return }
        func inside(_ q: V2) -> Bool {
            var odd = false
            for l in cut.loops { for e in l.indices {
                let a = l[e], b = l[(e + 1) % l.count]
                if (a.y <= q.y) != (b.y <= q.y), a.x + (b.x - a.x) * (q.y - a.y) / (b.y - a.y) > q.x { odd.toggle() }
            } }
            return odd != cut.keep
        }
        let ba = pts[best], bb = pts[(best + 1) % cnt], bd = simd_normalize(bb - ba), bs = V2(-bd.y, bd.x)
        let mid = (ba + bb) * 0.5, cell0 = cells[best], i0 = cell0 / nv, j0 = cell0 % nv
        let openLeft = inside(mid + bs * min(4e-4, len * 0.2))
        let a3 = at(i0, j0, ba), b3 = at(i0, j0, bb), s3 = at(i0, j0, mid + bs * 1e-3).0 - at(i0, j0, mid).0
        let sign: Float = (simd_dot(simd_cross(a3.1, b3.0 - a3.0), s3) > 0) == openLeft ? 1 : -1
        func dir(_ k: Int) -> V3? {
            let cell = cells[k]; guard cell >= 0 else { return nil }
            let d = at(cell / nv, cell % nv, pts[(k + 1) % cnt]).0 - at(cell / nv, cell % nv, pts[k]).0, l = simd_length(d)
            return l > 1e-7 ? d / l : nil
        }
        let roll: [(s: Float, c: Float)] = [(0, 1), (0.7071, 0.7071), (1, 0)]
        func rows(_ q: V3, _ nn: V3, _ t: V3, _ m: inout FieldCarMesh) -> [UInt32] {
            let mat = m.mat; defer { m.mat = mat }
            let b = simd_normalize(simd_cross(nn, t)) * sign, q = q + nn * lift
            var r = roll.map { m.vert(q + b * (cut.roll * $0.s) - nn * (cut.roll * (1 - $0.c)), nn * $0.c + b * $0.s) }
            if cut.dark { m.mat = .dark; r.append(m.vert(q + b * cut.roll - nn * cut.roll, b)) }
            r.append(m.vert(q + b * cut.roll - nn * (cut.roll + cut.deep), b)); return r
        }
        for k in 0..<cnt {
            guard cells[k] >= 0, let d = dir(k), !inAnother((pts[k] + pts[(k + 1) % cnt]) * 0.5) else { continue }
            let i = cells[k] / nv, j = cells[k] % nv, a = at(i, j, pts[k]), b = at(i, j, pts[(k + 1) % cnt])
            func bent(_ o: Int) -> V3 { if let e = dir(o), simd_dot(e, d) > 0.75 { return simd_normalize(e + d) }; return d }
            let ra = rows(a.0, a.1, bent((k + cnt - 1) % cnt), &m), rb = rows(b.0, b.1, bent((k + 1) % cnt), &m)
            for r in 0..<ra.count - 1 where !(cut.dark && r == 2) { m.quad(ra[r], rb[r], rb[r + 1], ra[r + 1]) }
        }
    }
}
