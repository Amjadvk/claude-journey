// Clawper — Clockwork's workshop: turns outlines into machined parts. A part is cut from a plate and given a polished
// bevel (extrude), turned on a lathe, or drawn out as a wire. Bridges start as fields (how far a point is from the
// metal), because arms and discs melt into one another there with clean fillets; clockContours finds their outlines.
import Foundation
import simd

/// One corner of a part.
struct ClockVert {
    var pos: V4        // xy from the part's own axis, z height above the main plate; w which part
    var nrm: V4        // w which material (ClockMat)
    var uv: V4         // xy where on the finish (grain is turned about 0,0), z across a bevel 0…1 (-1 on flat faces), w free
}

/// What a surface is made of and how it was finished (clock_mats in 85_clock.metal).
enum ClockMat: Int {
    case steelPolish, stripes, satin, perlage, brass, brassPolish, snail, gold, blued, ruby, enamel, moon, lume, ring, dark, spring,
         bluedSatin, goldSatin, print, bench, brassEdge, blackPolish, gong, floor, caseTop, silver, bugRed, bugBlack, bugWing, star, glass, blackLacquer
}

// ------------------------------------------------------------------ outlines
/// A closed outline, the metal always on its left (the outside runs counter-clockwise, holes clockwise). A sharp corner
/// is two points in the same place with different normals.
struct ClockLoop {
    var p: [V2] = []
    var n: [V2] = []       // which way is out
    var d: [V2] = []       // where the point goes when the outline shrinks by one

    init() {}
    init(_ pts: [V2], sharp: Float = 0.45, miter: Float = 0.3) {
        var q: [V2] = []
        for x in pts where q.last.map({ simd_distance($0, x) > 1e-5 }) ?? true { q.append(x) }
        while q.count > 1, simd_distance(q[0], q[q.count - 1]) < 1e-5 { q.removeLast() }
        let c = q.count, limit = cosf(sharp)
        guard c > 2 else { return }
        for i in 0..<c {
            let a = simd_normalize(q[i] - q[(i + c - 1) % c]), b = simd_normalize(q[(i + 1) % c] - q[i])
            let na = V2(a.y, -a.x), nb = V2(b.y, -b.x)
            let s = na + nb, len = simd_length(s), m = len > 1e-4 ? s / len : na
            let shrink = -m / max(miter, simd_dot(m, na))
            if simd_dot(na, nb) > limit { p.append(q[i]); n.append(m); d.append(shrink) } else {
                p += [q[i], q[i]]; n += [na, nb]; d += [shrink, shrink]
            }
        }
    }
    /// the same outline as the edge of an opening instead of a plate
    var opening: ClockLoop { var l = ClockLoop(); l.p = p.reversed(); l.n = n.reversed().map { -$0 }; l.d = d.reversed().map { -$0 }; return l }
    /// turned by `a` about 0,0, then moved
    func placed(_ a: Float, _ at: V2 = V2()) -> ClockLoop {
        let c = cosf(a), s = sinf(a)
        func r(_ q: V2) -> V2 { V2(q.x * c - q.y * s, q.x * s + q.y * c) }
        var l = ClockLoop(); l.p = p.map { r($0) + at }; l.n = n.map(r); l.d = d.map(r); return l
    }
    var area: Float {
        var s: Float = 0
        for i in p.indices { let a = p[i], b = p[(i + 1) % p.count]; s += a.x * b.y - a.y * b.x }
        return s * 0.5
    }
    static func circle(_ c: V2, _ r: Float, seg: Int = 0, hole: Bool = false) -> ClockLoop {
        let s = seg > 0 ? seg : max(20, min(160, Int(2 * .pi / (2 * acosf(max(0.5, 1 - 0.0012 / r))))))
        return ClockLoop((0..<s).map { let a = Float($0) / Float(s) * 2 * .pi * (hole ? -1 : 1); return c + V2(cosf(a), sinf(a)) * r }, sharp: 1)
    }
}

// ------------------------------------------------------------------ fields
typealias ClockField = (V2) -> Float

/// Distances to simple shapes, negative inside, and ways to join them.
enum ClockShape {
    @inline(__always) static func disc(_ p: V2, _ c: V2, _ r: Float) -> Float { simd_distance(p, c) - r }
    /// a bar with round ends, r0 wide at a and r1 at b
    @inline(__always) static func bar(_ p: V2, _ a: V2, _ b: V2, _ r0: Float, _ r1: Float) -> Float {
        let pa = p - a, ba = b - a
        let h = max(0, min(1, simd_dot(pa, ba) / simd_dot(ba, ba)))
        return simd_length(pa - ba * h) - (r0 + (r1 - r0) * h)
    }
    /// part of a ring about c, from angle a0 to a1 (counter-clockwise), round ends
    static func arc(_ p: V2, _ c: V2, _ r: Float, _ a0: Float, _ a1: Float, _ w: Float) -> Float {
        let q = p - c, mid = (a0 + a1) * 0.5, half = (a1 - a0) * 0.5
        let a = atan2f(q.y, q.x) - mid, x = atan2f(sinf(a), cosf(a))
        if abs(x) <= half { return abs(simd_length(q) - r) - w }
        let e = mid + (x > 0 ? half : -half)
        return simd_distance(q, V2(cosf(e), sinf(e)) * r) - w
    }
    @inline(__always) static func box(_ p: V2, _ c: V2, _ h: V2, _ ang: Float = 0, round r: Float = 0) -> Float {
        let q = p - c, cs = cosf(ang), sn = sinf(ang)
        let l = V2(q.x * cs + q.y * sn, -q.x * sn + q.y * cs)
        let e = simd_abs(l) - h + V2(repeating: r)
        return simd_length(simd_max(e, V2())) + min(max(e.x, e.y), 0) - r
    }
    /// joined with a fillet of about k
    @inline(__always) static func join(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let h = max(k - abs(a - b), 0) / k
        return min(a, b) - h * h * k * 0.25
    }
    /// a without b, the edge between them rounded by about k
    @inline(__always) static func cut(_ a: Float, _ b: Float, _ k: Float) -> Float { -join(-a, b, k) }
}

/// The outlines of the metal in a field, within a box. `cell`: the finest gap or web it must not miss.
func clockContours(_ f: ClockField, from lo: V2, to hi: V2, cell: Float = 0.14) -> [ClockLoop] {
    let nx = Int(((hi.x - lo.x) / cell).rounded(.up)), ny = Int(((hi.y - lo.y) / cell).rounded(.up))
    var g = [Float](repeating: 1, count: (nx + 1) * (ny + 1))
    for j in 1..<ny { for i in 1..<nx { g[j * (nx + 1) + i] = f(lo + V2(Float(i), Float(j)) * cell) } }     // the rim stays empty
    // marching squares: from each crossed cell edge to the next one, keeping the metal on the left
    func h(_ i: Int, _ j: Int) -> Int { (j * (nx + 1) + i) * 2 }
    func v(_ i: Int, _ j: Int) -> Int { (j * (nx + 1) + i) * 2 + 1 }
    var next = [Int32](repeating: -1, count: g.count * 2)
    for j in 0..<ny { for i in 0..<nx {
        let a = g[j * (nx + 1) + i] < 0, b = g[j * (nx + 1) + i + 1] < 0
        let c = g[(j + 1) * (nx + 1) + i + 1] < 0, d = g[(j + 1) * (nx + 1) + i] < 0
        if a == b && b == c && c == d { continue }
        let S = h(i, j), E = v(i + 1, j), N = h(i, j + 1), W = v(i, j)
        func go(_ s: Int, _ e: Int) { next[s] = Int32(e) }
        switch (a, b, c, d) {
        case (true, false, false, false): go(S, W)
        case (false, true, false, false): go(E, S)
        case (false, false, true, false): go(N, E)
        case (false, false, false, true): go(W, N)
        case (true, true, false, false): go(E, W)
        case (false, true, true, false): go(N, S)
        case (false, false, true, true): go(W, E)
        case (true, false, false, true): go(S, N)
        case (true, true, true, false): go(N, W)
        case (false, true, true, true): go(W, S)
        case (true, false, true, true): go(S, E)
        case (true, true, false, true): go(E, N)
        case (true, false, true, false): go(S, W); go(N, E)
        case (false, true, false, true): go(E, S); go(W, N)
        default: break
        }
    } }
    func onEdge(_ e: Int) -> V2 {
        let k = e / 2, i = k % (nx + 1), j = k / (nx + 1)
        let a = g[k], b = e % 2 == 0 ? g[k + 1] : g[k + nx + 1]
        let t = max(0.02, min(0.98, a / (a - b)))
        return lo + V2(Float(i) + (e % 2 == 0 ? t : 0), Float(j) + (e % 2 == 0 ? 0 : t)) * cell
    }
    // slide a point onto the true edge
    func settle(_ q: V2) -> V2 {
        var p = q
        for _ in 0..<3 {
            let e: Float = 0.002, v = f(p)
            let gr = V2(f(p + V2(e, 0)) - f(p - V2(e, 0)), f(p + V2(0, e)) - f(p - V2(0, e))) / (2 * e)
            let l = simd_length_squared(gr)
            if l < 0.05 || abs(v) < 1e-5 { break }
            let s = gr * (v / l), sl = simd_length(s)
            p -= sl > cell ? s * (cell / sl) : s
        }
        return p
    }
    var out: [ClockLoop] = []
    for s in next.indices where next[s] >= 0 {
        var pts: [V2] = [], e = s
        while next[e] >= 0 { pts.append(settle(onEdge(e))); let n = Int(next[e]); next[e] = -1; e = n }
        guard pts.count > 3 else { continue }
        // more points where it bends, fewer where it runs straight
        var fine: [V2] = []
        func between(_ a: V2, _ b: V2, _ depth: Int) {
            let m = (a + b) * 0.5
            guard depth > 0, simd_distance(a, b) > 0.012 else { return }
            let q = settle(m)
            if simd_distance(q, m) < 0.0011 { return }
            between(a, q, depth - 1); fine.append(q); between(q, b, depth - 1)
        }
        for i in pts.indices { fine.append(pts[i]); between(pts[i], pts[(i + 1) % pts.count], 4) }
        var keep: [V2] = [fine[0]], from = 0
        for i in 1..<fine.count {
            let a = fine[from], b = fine[(i + 1) % fine.count], ab = b - a, l = max(simd_length(ab), 1e-6)
            var far: Float = 0
            for k in (from + 1)...i { let q = fine[k] - a; far = max(far, abs(ab.x * q.y - ab.y * q.x) / l) }
            if far > 0.0009 || l > 1.6 { keep.append(fine[i]); from = i }
        }
        out.append(ClockLoop(keep))
    }
    return out
}

// ------------------------------------------------------------------ flat faces
/// Cuts a flat shape with holes into triangles by clipping ears (after Mapbox's earcut). loops[0] is the outside.
/// Returns indices into the loops' points, one loop after the other.
func clockTriangles(_ loops: [[V2]]) -> [UInt32] {
    final class Node {
        let i: Int32, p: V2
        unowned(unsafe) var prev: Node!, next: Node!
        var z: Int32 = 0
        unowned(unsafe) var prevZ: Node?, nextZ: Node?
        init(_ i: Int32, _ p: V2) { self.i = i; self.p = p }
    }
    var store: [Node] = []
    func node(_ i: Int32, _ p: V2) -> Node { let n = Node(i, p); store.append(n); return n }
    func area(_ a: Node, _ b: Node, _ c: Node) -> Float { (b.p.y - a.p.y) * (c.p.x - b.p.x) - (b.p.x - a.p.x) * (c.p.y - b.p.y) }
    func same(_ a: Node, _ b: Node) -> Bool { a.p == b.p }
    func remove(_ n: Node) {
        n.next.prev = n.prev; n.prev.next = n.next
        if let q = n.prevZ { q.nextZ = n.nextZ }
        if let q = n.nextZ { q.prevZ = n.prevZ }
    }
    func list(_ pts: [V2], _ start: Int32, clockwise: Bool) -> Node? {
        var s: Float = 0
        for i in pts.indices { let a = pts[i], b = pts[(i + pts.count - 1) % pts.count]; s += (b.x - a.x) * (a.y + b.y) }
        var last: Node?
        func put(_ k: Int) {
            let n = node(start + Int32(k), pts[k])
            if let l = last { n.next = l.next; n.prev = l; l.next.prev = n; l.next = n } else { n.prev = n; n.next = n }
            last = n
        }
        if clockwise == (s > 0) { for k in pts.indices { put(k) } } else { for k in pts.indices.reversed() { put(k) } }
        if let l = last, same(l, l.next) { remove(l); return l.next }
        return last
    }
    func filter(_ start: Node, _ stop: Node? = nil) -> Node {
        var end = stop ?? start, p = start, again = false
        repeat {
            again = false
            if same(p, p.next) || area(p.prev, p, p.next) == 0 {
                remove(p); p = p.prev; end = p
                if p === p.next { break }
                again = true
            } else { p = p.next }
        } while again || p !== end
        return end
    }
    func inTri(_ a: V2, _ b: V2, _ c: V2, _ p: V2) -> Bool {
        (c.x - p.x) * (a.y - p.y) >= (a.x - p.x) * (c.y - p.y) && (a.x - p.x) * (b.y - p.y) >= (b.x - p.x) * (a.y - p.y)
            && (b.x - p.x) * (c.y - p.y) >= (c.x - p.x) * (b.y - p.y)
    }
    var tris: [UInt32] = []
    var start = Int32(loops[0].count)
    guard var outer = list(loops[0], 0, clockwise: true) else { return [] }
    // ---- join each hole to the outside by a thin cut
    func locallyInside(_ a: Node, _ b: Node) -> Bool {
        area(a.prev, a, a.next) < 0 ? area(a, b, a.next) >= 0 && area(a, a.prev, b) >= 0 : area(a, b, a.prev) < 0 || area(a, a.next, b) < 0
    }
    func split(_ a: Node, _ b: Node) -> Node {
        let a2 = node(a.i, a.p), b2 = node(b.i, b.p), an = a.next!, bp = b.prev!
        a.next = b; b.prev = a; a2.next = an; an.prev = a2; b2.next = a2; a2.prev = b2; bp.next = b2; b2.prev = bp
        return b2
    }
    func bridge(_ hole: Node, _ outerNode: Node) -> Node? {
        var p = outerNode, qx = -Float.infinity, m: Node?
        let hx = hole.p.x, hy = hole.p.y
        if same(hole, p) { return p }
        repeat {
            if same(hole, p.next) { return p.next }
            if hy <= p.p.y && hy >= p.next.p.y && p.next.p.y != p.p.y {
                let x = p.p.x + (hy - p.p.y) * (p.next.p.x - p.p.x) / (p.next.p.y - p.p.y)
                if x <= hx && x > qx { qx = x; m = p.p.x < p.next.p.x ? p : p.next; if x == hx { return m } }
            }
            p = p.next
        } while p !== outerNode
        guard var best = m else { return nil }
        let stop = best, mx = best.p.x, my = best.p.y
        var tanMin = Float.infinity
        p = best
        repeat {
            if hx >= p.p.x && p.p.x >= mx && hx != p.p.x && inTri(V2(hy < my ? hx : qx, hy), V2(mx, my), V2(hy < my ? qx : hx, hy), p.p) {
                let t = abs(hy - p.p.y) / (hx - p.p.x)
                if locallyInside(p, hole) && (t < tanMin || (t == tanMin && p.p.x > best.p.x)) { best = p; tanMin = t }
            }
            p = p.next
        } while p !== stop
        return best
    }
    var holes: [Node] = []
    for l in loops.dropFirst() {
        if let n = list(l, start, clockwise: false) {
            var left = n, p: Node = n
            repeat { if p.p.x < left.p.x || (p.p.x == left.p.x && p.p.y < left.p.y) { left = p }; p = p.next } while p !== n
            holes.append(left)
        }
        start += Int32(l.count)
    }
    for hole in holes.sorted(by: { $0.p.x < $1.p.x }) {
        guard let b = bridge(hole, outer) else { continue }
        let r = split(b, hole)
        _ = filter(r, r.next)
        outer = filter(b, b.next)
    }
    // ---- a space-filling curve finds the points near an ear quickly
    var lo = V2(repeating: .infinity), hi = V2(repeating: -.infinity)
    for p in loops[0] { lo = simd_min(lo, p); hi = simd_max(hi, p) }
    let inv = 32767 / max(hi.x - lo.x, hi.y - lo.y, 1e-6)
    func order(_ p: V2) -> Int32 {
        var x = Int32(max(0, min(32767, (p.x - lo.x) * inv))), y = Int32(max(0, min(32767, (p.y - lo.y) * inv)))
        x = (x | (x << 8)) & 0x00FF00FF; x = (x | (x << 4)) & 0x0F0F0F0F; x = (x | (x << 2)) & 0x33333333; x = (x | (x << 1)) & 0x55555555
        y = (y | (y << 8)) & 0x00FF00FF; y = (y | (y << 4)) & 0x0F0F0F0F; y = (y | (y << 2)) & 0x33333333; y = (y | (y << 1)) & 0x55555555
        return x | (y << 1)
    }
    func index(_ s: Node) {
        var all: [Node] = [], p = s
        repeat { p.z = order(p.p); all.append(p); p = p.next } while p !== s
        all.sort { $0.z < $1.z }
        for i in all.indices { all[i].prevZ = i > 0 ? all[i - 1] : nil; all[i].nextZ = i + 1 < all.count ? all[i + 1] : nil }
    }
    func isEar(_ ear: Node) -> Bool {
        let a = ear.prev!, b = ear, c = ear.next!
        if area(a, b, c) >= 0 { return false }
        let l = simd_min(simd_min(a.p, b.p), c.p), h = simd_max(simd_max(a.p, b.p), c.p)
        let z0 = order(l), z1 = order(h)
        func blocks(_ n: Node) -> Bool {
            n.p.x >= l.x && n.p.x <= h.x && n.p.y >= l.y && n.p.y <= h.y && n !== a && n !== c
                && inTri(a.p, b.p, c.p, n.p) && area(n.prev, n, n.next) >= 0
        }
        var p = ear.prevZ
        while let q = p, q.z >= z0 { if blocks(q) { return false }; p = q.prevZ }
        p = ear.nextZ
        while let q = p, q.z <= z1 { if blocks(q) { return false }; p = q.nextZ }
        return true
    }
    func sign(_ v: Float) -> Int { v > 0 ? 1 : v < 0 ? -1 : 0 }
    func crosses(_ a: Node, _ b: Node, _ c: Node, _ d: Node) -> Bool {
        sign(area(a, b, c)) != sign(area(a, b, d)) && sign(area(c, d, a)) != sign(area(c, d, b))
    }
    func clip(_ first: Node, _ pass: Int) {
        var ear = first
        if pass == 0 { index(ear) }
        var stop = ear
        while ear.prev !== ear.next {
            let a = ear.prev!, c = ear.next!
            if isEar(ear) {
                tris += [UInt32(a.i), UInt32(ear.i), UInt32(c.i)]
                remove(ear)
                ear = c.next; stop = c.next
                continue
            }
            ear = c
            if ear === stop {
                if pass == 0 { clip(filter(ear), 1) } else if pass == 1 {
                    // untangle tiny crossings
                    var p = ear, s = ear
                    repeat {
                        let a = p.prev!, b = p.next.next!
                        if !same(a, b) && crosses(a, p, p.next, b) && locallyInside(a, b) && locallyInside(b, a) {
                            tris += [UInt32(a.i), UInt32(p.i), UInt32(b.i)]
                            remove(p); remove(p.next)
                            p = b; s = b
                        }
                        p = p.next
                    } while p !== s
                    clip(filter(p), 2)
                }
                break
            }
        }
    }
    clip(filter(outer), 0)
    return tris
}

// ------------------------------------------------------------------ the parts
final class ClockMesh {
    var v: [ClockVert] = [], idx: [UInt32] = []
    /// how much of idx is the watch itself; the rest lies around it
    var watch = 0
    /// the part being made
    var part = 0
    /// where the centre of its grain is
    var grain = V2()

    @inline(__always) private func put(_ p: V3, _ n: V3, _ m: ClockMat, _ bevel: Float = -1, _ w: Float = 0) {
        v.append(ClockVert(pos: V4(p, Float(part)), nrm: V4(n, Float(m.rawValue)), uv: V4(p.x - grain.x, p.y - grain.y, bevel, w)))
    }

    /// A plate cut to an outline, standing from z0 to z1, its top edge bevelled `bevel` wide and `drop` deep. The bevel is
    /// a hair rounded, as polishing leaves it. `tag` is passed to the finish.
    func extrude(_ loops: [ClockLoop], _ z0: Float, _ z1: Float, bevel: Float, drop: Float? = nil,
                 top: ClockMat, edge: ClockMat, side: ClockMat, tag: Float = 0) {
        let h = drop ?? bevel, slope = simd_normalize(V2(h, bevel)), round: Float = 0.24
        let outerN = simd_normalize(V2(slope.x + round * 0.7, slope.y - round * 0.7)), innerN = simd_normalize(V2(slope.x - round, slope.y + round))
        var caps: [[V2]] = [], capAt: [UInt32] = []
        for l in loops {
            let c = l.p.count
            guard c > 2 else { continue }
            var ring: [V2] = []
            let base = UInt32(v.count)
            for i in 0..<c {
                let p = l.p[i], n = l.n[i], q = p + l.d[i] * bevel
                put(V3(p, z0), V3(n, 0), side, -1, tag); put(V3(p, z1 - h), V3(n, 0), side, -1, tag)
                put(V3(p, z1 - h), V3(n * outerN.x, outerN.y), edge, 0, tag); put(V3(q, z1), V3(n * innerN.x, innerN.y), edge, 1, tag)
                if ring.last.map({ simd_distance($0, q) > 1e-5 }) ?? true { ring.append(q) }
            }
            for i in 0..<c {
                let j = (i + 1) % c
                if l.p[i] == l.p[j] { continue }
                let a = base + UInt32(i) * 4, b = base + UInt32(j) * 4
                idx += [a, b, b + 1, a, b + 1, a + 1]
                if bevel > 0 { idx += [a + 2, b + 2, b + 3, a + 2, b + 3, a + 3] }
            }
            if ring.count > 1, simd_distance(ring[0], ring[ring.count - 1]) < 1e-5 { ring.removeLast() }
            caps.append(ring)
        }
        for group in ClockMesh.plates(caps) {
            capAt.removeAll(keepingCapacity: true)
            for r in group { for q in r { capAt.append(UInt32(v.count)); put(V3(q, z1), V3(0, 0, 1), top, -1, tag) } }
            let t = clockTriangles(group)
            for k in stride(from: 0, to: t.count, by: 3) {
                let a = capAt[Int(t[k])], b = capAt[Int(t[k + 1])], c = capAt[Int(t[k + 2])]
                let pa = v[Int(a)].pos, pb = v[Int(b)].pos, pc = v[Int(c)].pos
                idx += (pb.x - pa.x) * (pc.y - pa.y) - (pb.y - pa.y) * (pc.x - pa.x) > 0 ? [a, b, c] : [a, c, b]
            }
        }
    }
    /// Sorts outlines into plates: each outside (counter-clockwise) with the holes that lie in it.
    private static func plates(_ all: [[V2]]) -> [[[V2]]] {
        func area(_ r: [V2]) -> Float { r.indices.reduce(0) { let a = r[$1], b = r[($1 + 1) % r.count]; return $0 + a.x * b.y - a.y * b.x } }
        func inside(_ q: V2, _ r: [V2]) -> Bool {
            var c = false, j = r.count - 1
            for i in r.indices { if (r[i].y > q.y) != (r[j].y > q.y), q.x < (r[j].x - r[i].x) * (q.y - r[i].y) / (r[j].y - r[i].y) + r[i].x { c.toggle() }; j = i }
            return c
        }
        var out: [[[V2]]] = [], holes: [[V2]] = []
        for r in all where r.count > 2 { if area(r) > 0 { out.append([r]) } else { holes.append(r) } }
        for h in holes { if let k = out.count == 1 ? 0 : out.firstIndex(where: { inside(h[0], $0[0]) }) { out[k].append(h) } }
        return out
    }

    /// Turned on a lathe about the axis at c: `prof` runs from the outside bottom up and in, one material per stretch.
    /// Neighbouring stretches that meet at less than `sharp` are blended round.
    func turn(_ prof: [V2], at c: V2 = V2(), seg: Int = 48, _ mats: [ClockMat], sharp: Float = 0.5, tag: Float = 0) {
        let m = prof.count - 1
        guard m > 0 else { return }
        var ns: [V2] = []
        for k in 0..<m { let d = simd_normalize(prof[k + 1] - prof[k]); ns.append(V2(d.y, -d.x)) }
        for k in 0..<m {
            let mat = mats[min(k, mats.count - 1)]
            var na = ns[k], nb = ns[k]
            if k > 0, simd_dot(ns[k - 1], ns[k]) > cosf(sharp) { na = simd_normalize(ns[k - 1] + ns[k]) }
            if k < m - 1, simd_dot(ns[k + 1], ns[k]) > cosf(sharp) { nb = simd_normalize(ns[k + 1] + ns[k]) }
            let base = UInt32(v.count), a = prof[k], b = prof[k + 1]
            for s in 0...seg {
                let t = Float(s) / Float(seg) * 2 * .pi, u = V2(cosf(t), sinf(t))
                put(V3(c + u * a.x, a.y), V3(u * na.x, na.y), mat, abs(na.y) > 0.98 && abs(nb.y) > 0.98 ? -1 : 0, tag)
                put(V3(c + u * b.x, b.y), V3(u * nb.x, nb.y), mat, abs(na.y) > 0.98 && abs(nb.y) > 0.98 ? -1 : 1, tag)
            }
            for s in 0..<seg {
                let i = base + UInt32(s) * 2
                if a.x > 1e-5 { idx += [i, i + 2, i + 1] }
                if b.x > 1e-5 { idx += [i + 1, i + 2, i + 3] }
            }
        }
    }

    /// Moves everything made since `from` (a value of v.count).
    func move(since from: Int, _ m: M4) {
        for i in from..<v.count {
            let q = m * V4(v[i].pos.x, v[i].pos.y, v[i].pos.z, 1), n = m * V4(v[i].nrm.x, v[i].nrm.y, v[i].nrm.z, 0)
            v[i].pos = V4(q.x, q.y, q.z, v[i].pos.w)
            v[i].nrm = V4(simd_normalize(V3(n.x, n.y, n.z)), v[i].nrm.w)
        }
    }

    /// A round wire along a path.
    func wire(_ path: [V3], _ r: Float, seg: Int = 10, _ mat: ClockMat, tag: Float = 0) {
        let base = UInt32(v.count), n = path.count
        var side = V3(0, 0, 1)
        for i in 0..<n {
            let t = simd_normalize(path[min(i + 1, n - 1)] - path[max(i - 1, 0)])
            var a = side - t * simd_dot(side, t)
            if simd_length(a) < 1e-3 { a = simd_cross(t, V3(1, 0, 0)) }
            a = simd_normalize(a); side = a
            let b = simd_cross(t, a)
            for s in 0...seg {
                let th = Float(s) / Float(seg) * 2 * .pi, d = a * cosf(th) + b * sinf(th)
                put(path[i] + d * r, d, mat, Float(i) / Float(n - 1), tag)
            }
        }
        let row = UInt32(seg + 1)
        for i in 0..<UInt32(n - 1) { for s in 0..<UInt32(seg) {
            let a = base + i * row + s
            idx += [a, a + 1, a + row + 1, a, a + row + 1, a + row]
        } }
    }
    /// A round cap for the end of a wire, pointing along d.
    func ball(_ c: V3, _ r: Float, _ mat: ClockMat, n: Int = 12, squash: V3 = V3(repeating: 1), tag: Float = 0) {
        let base = UInt32(v.count)
        for j in 0...n { for i in 0...(n * 2) {
            let th = Float(j) / Float(n) * .pi, ph = Float(i) / Float(n * 2) * 2 * .pi
            let d = V3(sinf(th) * cosf(ph), sinf(th) * sinf(ph), cosf(th))
            put(c + d * squash * r, simd_normalize(d / squash), mat, 0.5, tag)
        } }
        let row = UInt32(n * 2 + 1)
        for j in 0..<UInt32(n) { for i in 0..<UInt32(n * 2) {
            let a = base + j * row + i
            idx += [a, a + row, a + row + 1, a, a + row + 1, a + 1]
        } }
    }

    /// A hand along +y from y0 to y1, `wide` its half width at each height: two polished facets that rise from the edge and meet
    /// in a ridge where it is narrow; where it is wider they stand `frame` wide round a bed of luminous paint.
    func hand(_ y0: Float, _ y1: Float, _ z0: Float, _ z1: Float, frame b: Float, metal: ClockMat, fill: ClockMat?, wide: (Float) -> Float) {
        let n = 72, foot = z0 + 0.035
        func row(_ i: Int) -> (V3, V3) {                       // the edge and the top of the facet beside it, right half
            let y = y0 + (y1 - y0) * Float(i) / Float(n), w = wide(y)
            return (V3(w, y, foot), V3(max(0, w - b), y, foot + (z1 - foot) * min(1, w / b)))
        }
        for side in [Float(1), -1] {
            func at(_ p: V3) -> V3 { V3(p.x * side, p.y, p.z) }
            let base = UInt32(v.count)
            for i in 0...n {
                let (a, c) = row(i), (a0, c0) = row(max(0, i - 1)), (a1, c1) = row(min(n, i + 1))
                let along = simd_normalize((a1 - a0) + (c1 - c0)), up = i == n ? row(n - 1).1 - row(n - 1).0 : c - a
                var f = simd_cross(along, up); f = simd_normalize(f.z < 0 ? -f : f)
                put(at(V3(a.x, a.y, z0)), at(V3(1, 0, 0)), metal); put(at(a), at(V3(1, 0, 0)), metal)
                put(at(a), at(f), metal, 0); put(at(c), at(f), metal, 1)
                put(at(V3(c.x, c.y, z1 - 0.012)), V3(0, 0, 1), fill ?? metal, 1); put(V3(0, c.y, z1 - 0.012), V3(0, 0, 1), fill ?? metal, 0)
            }
            for i in 0..<UInt32(n) { for q in [0, 2, 4] as [UInt32] {
                if q == 4 && (fill == nil || (row(Int(i)).1.x <= 0 && row(Int(i) + 1).1.x <= 0)) { continue }
                let a = base + i * 6 + q, c = a + 6
                idx += side > 0 ? [a, c, c + 1, a, c + 1, a + 1] : [a, c + 1, c, a, a + 1, c + 1]
            } }
        }
    }
    /// A small star with five points, folded to a peak in its middle.
    func star(_ c: V2, _ z: Float, _ r: Float, _ ang: Float, _ mat: ClockMat) {
        for k in 0..<10 {
            func p(_ k: Int) -> V3 { let a = ang + Float(k) * .pi / 5, q = k % 2 == 0 ? r : r * 0.42; return V3(c.x + cosf(a) * q, c.y + sinf(a) * q, z) }
            let a = p(k), b = p(k + 1), m = V3(c, z + r * 0.30), n = simd_normalize(simd_cross(a - m, b - m)), at = UInt32(v.count)
            for q in [m, a, b] { put(q, n, mat, 0) }
            idx += [at, at + 1, at + 2]
        }
    }
}
