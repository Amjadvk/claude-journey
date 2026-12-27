// Clawper — everything that grows in Paper Valley, cut leaf by leaf. Shapes that sway are drawn from their base at 0,0
// towards +x (fronds, ferns) or hanging down from 0,0 (leaves on a branch).
import CoreGraphics
import Foundation
import simd

enum PaperPlants {
    /// Points along a stem that starts out along +x and bends down by `droop` (radians) towards its tip.
    static func stem(_ length: Float, droop: Float, start: Float = 0, bend: Float = 1.4, steps: Int = 48) -> [V2] {
        var p = V2(), out = [p]
        for i in 1...steps {
            let s = (Float(i) - 0.5) / Float(steps)
            p += paperDir(start - droop * powf(s, bend)) * (length / Float(steps))
            out.append(p)
        }
        return out
    }

    // ------------------------------------------------------------------ coconut palms
    /// One frond: long narrow leaflets combed towards the tip and hanging a little, each its own slip of paper.
    static func palmFrond(_ pen: PaperPen, _ r: inout Rng, length L: Float, droop: Float, leaf: Float, pairs n: Int, wide: Float, hang: Float = 0.3) {
        let rib = stem(L, droop: droop)
        // the far row first, then the near one, from the tip inwards so the older leaflets lie on top
        for side: Float in [1, -1] {
            for i in (0..<n).reversed() {
                let s = 0.12 + 0.875 * powf(Float(i) / Float(n - 1), 0.96)
                let q = PaperPen.along(rib, min(1, s + side * 0.3 / Float(n)))
                let l = leaf * powf(sinf(.pi * min(1, 0.17 + 0.77 * s)), 0.7) * r.range(0.93, 1.05)
                let open = mixf(1.10, 0.24, powf(s, 1.5)) + r.range(-0.045, 0.045)
                let d = simd_normalize(paperTurn(q.dir, side * open) + V2(0, -hang * (side > 0 ? 0.75 : 1)))
                let p = PaperPen.leaf(q.at - d * wide * 0.3, q.at + d * l, wide * mixf(1, 0.72, s), bow: -0.075 * (d.x >= 0 ? 1 : -1) * (side > 0 ? 1.3 : 0.7), belly: 0.36)
                pen.part(p, (side > 0 ? 0.10 : -0.16) + r.range(-0.17, 0.17) - 0.1 * s, gap: 1.1)
            }
        }
        pen.paper(PaperPen.taper(rib, wide * 1.5, wide * 0.4), 0.26)
        pen.paper(PaperPen.circle(V2(0, 0), wide * 1.0), 0.1)
    }
    /// A trunk through the points, ringed where old fronds fell.
    static func palmTrunk(_ pen: PaperPen, _ r: inout Rng, _ p: [V2], _ w0: Float, _ w1: Float, rings: Int) {
        let line = PaperPen.curve(p, 60), body = PaperPen.taper(line, w0, w1)
        pen.paper(body, 0)
        // rounder than it is: light along one side, dark along the other
        pen.inside(body) {
            pen.shadeAlong(line, w0, w1, light: 0.35, dark: 0.5)
            for i in 0..<rings {
                let s = (Float(i) + 0.5) / Float(rings), q = PaperPen.along(line, s), n = V2(-q.dir.y, q.dir.x), w = mixf(w0, w1, s) * 0.5
                pen.score(PaperPen.through([q.at + n * w * 1.1, q.at - q.dir * w * r.range(0.22, 0.4), q.at - n * w * 1.1]), max(w * 0.13, pen.texel * 2.5), r.range(0.6, 1.1))
            }
        }
    }
    static func coconuts(_ pen: PaperPen, _ r: inout Rng, at p: V2, size s: Float) {
        for (x, y, k) in [(Float(-0.9), Float(-0.5), Float(0.86)), (0.95, -0.45, 0.9), (-0.35, -1.0, 1), (0.42, -1.05, 0.95), (0.0, -0.35, 1.05)] {
            let c = p + V2(x, y) * s, q = PaperPen.circle(c, s * 0.62 * k)
            pen.lay(q, r.range(-0.1, 0.12), lift: s * 0.16)
            pen.inside(q) { pen.smudge(c + V2(-0.22, 0.26) * s, s * 0.5, 0.45); pen.smudge(c + V2(0.3, -0.36) * s, s * 0.6, -0.5) }
        }
    }
    /// A whole palm, small, for the sheets further back.
    static func smallPalm(_ pen: PaperPen, _ r: inout Rng, from a: V2, to b: V2, reach R: Float, fronds n: Int = 11, tone: Float = 0, wide: Float = 0) {
        let side = V2(-(b - a).y, (b - a).x), w = wide > 0 ? wide : max(R * 0.05, pen.texel * 3)
        pen.paper(PaperPen.taper(PaperPen.curve([a, a + (b - a) * 0.5 + side * r.range(-0.10, 0.10), b], 14), w * 1.6, w * 0.8), tone - 0.2)
        // the fronds at the back first: straight down, then the sides, then the upright ones
        let all = (0..<n).map { Float($0) / Float(n) * 2 * .pi + r.range(-0.18, 0.18) }.sorted { sinf($0) < sinf($1) }
        for a0 in all {
            let left = cosf(a0) < 0, len = R * r.range(0.90, 1.10) * (sinf(a0) < -0.5 ? 0.80 : 1)
            pen.at(b, turn: left ? a0 - .pi : a0, flip: left) {
                let rib = stem(len, droop: 1.0 + 0.45 * sinf(a0), steps: 14), k = max(6, Int(len / (pen.texel * 12)))
                var up: [V2] = [], low: [V2] = []
                for j in 0...k {
                    let s = 0.08 + 0.92 * Float(j) / Float(k), q = PaperPen.along(rib, s), nrm = V2(-q.dir.y, q.dir.x)
                    let h = len * 0.25 * powf(max(0, sinf(.pi * min(1, 0.14 + 0.86 * s))), 0.8) * powf(1 - 0.98 * s, 0.30)
                    // combed towards the tip: out to a point, back to the rib, out again
                    up.append(q.at + nrm * w * 0.22); up.append(q.at + nrm * h * 0.52 + q.dir * h * 0.80)
                    low.append(q.at - nrm * w * 0.22); low.append(q.at - nrm * h * 0.80 + q.dir * h * 0.46 + V2(0, -h * 0.16))
                }
                let t = tone + 0.22 * sinf(a0) + r.range(-0.10, 0.10)
                pen.paper(PaperPen.polygon(up + low.reversed()), t)
                pen.strip(PaperPen.through(rib), max(w * 0.30, pen.texel * 2.4), t + 0.2)
            }
        }
    }

    // ------------------------------------------------------------------ ferns
    /// A sword fern: a ladder of narrow leaflets, each with a small ear where it meets the stem and a crease down its middle.
    static func swordFern(_ pen: PaperPen, _ r: inout Rng, length L: Float, droop: Float, spread W: Float, pairs n: Int, from: Float = 0.08) {
        let rib = stem(L, droop: droop, bend: 1.7), gap = L * (0.995 - from) / Float(n)
        for side: Float in [1, -1] {
            for i in (0..<n).reversed() {
                let s = from + (0.99 - from) * Float(i) / Float(n - 1)
                let l = W * powf(max(0, 1 - s), 0.55) * (0.55 + 0.45 * smooth(from, from + 0.3, s)) * r.range(0.95, 1.05) + gap * 0.5
                let q = PaperPen.along(rib, min(1, s + side * 0.24 / Float(n))), a = side * (mixf(1.36, 0.62, s * s) + r.range(-0.04, 0.04))
                let axis = stem(l, droop: -side * 0.30, start: atan2f(q.dir.y, q.dir.x) + a - side * 0.06, bend: 1.4, steps: 10).map { $0 + q.at }
                let w = gap * 0.80 * (0.75 + 0.25 * (1 - s))
                let leaf = PaperPen.ribbon(axis) { u in w * powf(max(0, 1 - powf(u, 2.6)), 0.8) * (0.78 + 0.22 * smooth(0, 0.18, u)) }
                let ear = q.at + paperTurn(q.dir, side * 0.55) * gap * 0.62
                leaf.addPath(PaperPen.lobe(q.at, ear, gap * 0.20))
                let tone = (side > 0 ? 0.12 : -0.16) + r.range(-0.12, 0.12)
                pen.part(leaf, tone, gap: 0.9)
                pen.score(PaperPen.through(Array(axis.prefix(9))), max(pen.texel * 2, gap * 0.10), 0.6)
            }
        }
        pen.paper(PaperPen.taper(rib, max(gap * 0.40, pen.texel * 5), gap * 0.14), 0.3)
    }
    /// A lady fern: every side leaf is itself a little fern, its lobes grown together along the stem.
    static func fern(_ pen: PaperPen, _ r: inout Rng, length L: Float, droop: Float, spread W: Float, pairs n: Int, from: Float = 0.10) {
        let rib = stem(L, droop: droop, bend: 1.7), gap = L * (0.995 - from) / Float(n)
        for i in (0..<n).reversed() {
            let s = from + (0.99 - from) * Float(i) / Float(n - 1)
            let l = W * powf(max(0, 1 - s), 0.66) * (0.66 + 0.34 * smooth(from, from + 0.22, s)) * r.range(0.95, 1.04) + gap * 0.5
            for side: Float in [1, -1] {
                let q = PaperPen.along(rib, min(1, s + side * 0.22 / Float(n))), a = side * (mixf(1.30, 0.70, s * s) + r.range(-0.03, 0.03))
                let axis = stem(l, droop: -side * 0.42, start: atan2f(q.dir.y, q.dir.x) + a - side * 0.06, bend: 1.3, steps: 14).map { $0 + q.at }
                let tone = (side > 0 ? 0.12 : -0.16) + r.range(-0.10, 0.10), m = max(3, Int(l / (gap * 0.33)))
                func half(_ f: Float) -> Float { gap * 0.62 * powf(max(0, 1 - f), 0.6) }
                let leaf = PaperPen.ribbon(axis) { half($0) * 0.92 + gap * 0.05 }
                for k in 0..<m {
                    let f = (Float(k) + 0.5) / Float(m), e = PaperPen.along(axis, f), h = half(f)
                    for z: Float in [-1, 1] {
                        let d = paperTurn(e.dir, z * mixf(1.05, 0.55, f))
                        leaf.addPath(PaperPen.lobe(e.at + d * h * 0.25, e.at + d * h * 0.98, gap * 0.155 * powf(1 - f * 0.8, 0.4)))
                    }
                }
                pen.part(leaf, tone, gap: 0.8)
                pen.score(PaperPen.through(Array(axis.prefix(12))), max(pen.texel * 2, gap * 0.10), 0.7)
            }
        }
        pen.paper(PaperPen.taper(rib, max(gap * 0.42, pen.texel * 5), gap * 0.14), 0.3)
    }
    /// A young fern still rolled up: a spiral with a few buds on its outside.
    static func fiddlehead(_ pen: PaperPen, height h: Float, coil R: Float, wide: Float) {
        var p: [V2] = []
        for i in 0...16 { let s = Float(i) / 16; p.append(V2(0.10 * h * sinf(s * 1.6), h * s)) }
        let top = p[p.count - 1], c = top + V2(R, 0)
        for i in 1...64 {
            let s = Float(i) / 64, a = Float.pi - s * 10.4, rr = R * powf(1 - s, 0.75)
            p.append(c + V2(-R * 0.12 * s, 0) + paperDir(a) * rr)
        }
        for i in stride(from: 4, to: 56, by: 3) {
            let a = p[i], d = simd_normalize(p[i + 1] - a), n = V2(-d.y, d.x), k = 1 - Float(i) / 90
            pen.paper(PaperPen.lobe(a, a + n * wide * 1.45 * k + d * wide * 0.5, wide * 0.5 * k), -0.1)
        }
        pen.paper(PaperPen.taper(p, wide, wide * 0.35), 0.12)
    }

    // ------------------------------------------------------------------ large leaves
    /// A banana leaf from its stalk at 0,0 towards +x: folded along its midrib, torn along its veins.
    static func bananaLeaf(_ pen: PaperPen, _ r: inout Rng, length L: Float, droop: Float, wide W: Float, tears: Int) {
        let rib = stem(L, droop: droop, bend: 1.6), from: Float = 0.15
        var up: [V2] = [], down: [V2] = []
        func half(_ u: Float) -> Float { W * powf(max(0, sinf(.pi * powf(u, 0.80))), 0.62) * (1 - 0.10 * u) }
        for i in 0...50 {
            let u = 0.5 - 0.5 * cosf(.pi * Float(i) / 50), q = PaperPen.along(rib, from + (1 - from) * u), n = V2(-q.dir.y, q.dir.x), h = half(u)
            up.append(q.at + n * h); down.append(q.at - n * h)
        }
        let mid = Array(rib[Int(from * 48)...])
        pen.paper(PaperPen.taper(Array(rib.prefix(13)), W * 0.22, W * 0.13), 0.12)
        let upper = PaperPen.through(up), lower = PaperPen.through(down)
        for q in mid.reversed() { upper.addLine(to: paperPt(q)); lower.addLine(to: paperPt(q)) }
        upper.closeSubpath(); lower.closeSubpath()
        pen.paper(PaperPen.through(up + down.reversed(), closed: true), 0)
        pen.paper(upper, 0.16); pen.paper(lower, -0.24)
        for (k, path) in [upper, lower].enumerated() {
            let side: Float = k == 0 ? 1 : -1
            pen.inside(path) {      // the veins, pressed in
                for i in 0..<Int(L / 0.022) {
                    let u = (Float(i) + 0.5) / Float(Int(L / 0.022)), q = PaperPen.along(rib, from + (1 - from) * u)
                    let v = simd_normalize(V2(-q.dir.y, q.dir.x) * side + q.dir * 0.42)
                    pen.score(PaperPen.through([q.at, q.at + v * W * 0.7, q.at + v * W * 1.3 + q.dir * W * 0.1]), 0.0034, 0.34)
                }
            }
        }
        for side: Float in [-1, 1] {
            for k in 0..<tears {
                let u = 0.10 + 0.80 * (Float(k) + r.range(0.1, 0.9)) / Float(tears), q = PaperPen.along(rib, from + (1 - from) * u), h = half(u)
                let v = simd_normalize(V2(-q.dir.y, q.dir.x) * side + q.dir * 0.42), end = q.at + v * (h * 1.4), tip = q.at + v * (h * 1.4 * (1 - r.range(0.35, 0.95)) + W * 0.1)
                let gape = W * (r.next() < 0.3 ? r.range(0.07, 0.15) : r.range(0.02, 0.045)), across = V2(-v.y, v.x), c = CGMutablePath()
                c.move(to: paperPt(tip))
                c.addQuadCurve(to: paperPt(end + across * gape), control: paperPt((tip + end) * 0.5 + across * gape * 0.2))
                c.addLine(to: paperPt(end - across * gape))
                c.addQuadCurve(to: paperPt(tip), control: paperPt((tip + end) * 0.5 - across * gape * 0.2))
                pen.cut(c)
            }
        }
        pen.paper(PaperPen.taper(mid, W * 0.13, W * 0.03), 0.42)
        pen.score(PaperPen.through(mid.map { $0 + V2(0, -W * 0.055) }), 0.004, 0.9)
    }
    /// A split-leaf philodendron: a heart cut deep between its ribs, with a row of windows beside the midrib.
    static func monstera(_ pen: PaperPen, _ r: inout Rng, size S: Float) {
        func edge(_ u: Float, _ side: Float) -> V2 {      // u 0 the notch at the stalk … 1 the tip
            let a = u * .pi, x = -0.20 + 1.22 * (1 - cosf(a)) * 0.5 - 0.10 * sinf(a), w = 0.52 * powf(sinf(a), 0.72) * (1.08 - 0.50 * u) * (1 - 0.35 * smooth(0.80, 1, u))
            return V2(x, side * w) * S
        }
        func half(_ side: Float) -> CGMutablePath { let p = PaperPen.through((0...40).map { edge(0.5 - 0.5 * cosf(.pi * Float($0) / 40), side) }); p.closeSubpath(); return p }
        pen.paper(PaperPen.taper(PaperPen.curve([V2(-1.05, -0.26) * S, V2(-0.5, -0.12) * S, V2(-0.02, 0) * S], 20), 0.040 * S, 0.030 * S), 0.05)
        pen.paper(half(1), 0.17); pen.paper(half(-1), -0.22)
        pen.paper(PaperPen.taper([V2(-0.02, 0) * S, V2(0.5, 0) * S, V2(1.0, 0) * S], 0.012 * S, 0.006 * S), 0)
        for side: Float in [-1, 1] {
            for k in 0..<6 {
                let u = 0.20 + 0.60 * Float(k) / 5, e = edge(u + 0.05, side), root = V2((0.02 + 0.80 * powf(Float(k) / 5.2, 1.05)) * S, side * 0.045 * S)
                // a rib of the leaf, pressed up, and the shade beside it
                let rib = edge(u - 0.02, side)
                pen.score(PaperPen.through([V2(root.x - 0.05 * S, 0), root + (rib - root) * 0.5 + V2(-0.02 * S, 0), rib]), 0.012 * S, 0.7)
                let to = e + simd_normalize(e - root) * 0.06 * S, w = (0.030 + 0.016 * sinf(Float(k) * 1.3 + 0.4)) * S
                let from = root + (to - root) * (k == 0 || k == 5 ? 0.45 : r.range(0.24, 0.34))
                // a teardrop from near the midrib that opens out through the edge
                let v = simd_normalize(to - from), n = V2(-v.y, v.x), len = simd_length(to - from), c = CGMutablePath()
                c.move(to: paperPt(from))
                c.addCurve(to: paperPt(to + n * w * 1.7), control1: paperPt(from + v * len * 0.1 + n * w * 1.5), control2: paperPt(from + v * len * 0.55 + n * w * 0.25))
                c.addLine(to: paperPt(to - n * w * 1.7))
                c.addCurve(to: paperPt(from), control1: paperPt(from + v * len * 0.55 - n * w * 0.25), control2: paperPt(from + v * len * 0.1 - n * w * 1.5))
                pen.cut(c)
                if k > 0 && k < 5 {      // the small windows between them
                    let v2 = simd_normalize(edge(u - 0.045, side) - root), m = root + (edge(u - 0.045, side) - root) * 0.16
                    pen.cut(PaperPen.leaf(m, m + v2 * 0.085 * S, 0.014 * S))
                }
            }
        }
        pen.score(PaperPen.through([V2(0.0, 0) * S, V2(0.5, 0) * S, V2(0.97, 0) * S]), 0.016 * S, 1.2)
    }
    /// A peepal leaf hanging from its stalk at 0,0: a heart with a long drip tip, its veins cut through.
    static func peepal(_ pen: PaperPen, size S: Float, twist: Float) {
        let stalk = [V2(0, 0), V2(0.05 * twist, -0.16), V2(0.02 * twist, -0.36)].map { $0 * S }, top = stalk[2]
        func pt(_ x: Float, _ y: Float) -> CGPoint { paperPt(top + V2(x + 0.10 * twist * y * y, y) * S) }
        func half(_ s: Float) -> CGMutablePath {
            let p = CGMutablePath()
            p.move(to: pt(0, 0.02))
            p.addCurve(to: pt(s * 0.40, -0.30), control1: pt(s * 0.10, 0.13), control2: pt(s * 0.37, 0.02))
            p.addCurve(to: pt(s * 0.050, -0.86), control1: pt(s * 0.42, -0.58), control2: pt(s * 0.13, -0.70))
            p.addCurve(to: pt(0.02 + 0.05 * twist, -1.30), control1: pt(s * 0.01, -0.98), control2: pt(0.01 + s * 0.008, -1.15))
            p.addLine(to: pt(0, -0.86)); p.closeSubpath()
            return p
        }
        pen.paper(PaperPen.taper(PaperPen.curve(stalk, 12), 0.040 * S, 0.034 * S), 0.1)
        pen.paper(half(1), -0.20); pen.paper(half(-1), 0.16)
        pen.strip({ let m = CGMutablePath(); m.move(to: pt(0, 0)); m.addLine(to: pt(0, -0.86)); return m }(), 0.012 * S, 0)
        let w = max(pen.texel * 2.2, 0.016 * S)
        func vein(_ q: [(Float, Float)]) { let v = CGMutablePath(); v.move(to: pt(q[0].0, q[0].1)); v.addQuadCurve(to: pt(q[2].0, q[2].1), control: pt(q[1].0, q[1].1)); pen.slit(v, w) }
        vein([(0, -0.08), (-0.004, -0.45), (-0.004, -0.86)])
        for (k, y) in [Float(-0.15), -0.26, -0.38, -0.51].enumerated() {
            let reach: Float = [0.25, 0.29, 0.23, 0.14][k]
            for s: Float in [-1, 1] { vein([(s * 0.036, y), (s * reach * 0.6, y - 0.03), (s * reach, y + 0.085 - 0.02 * Float(k))]) }
        }
    }

    /// A taro leaf held up on its stalk: a broad heart, its middle at 0,0, pressed veins, one half in the light and one in the shade.
    static func taro(_ pen: PaperPen, _ r: inout Rng, size S: Float) {
        func half(_ s: Float) -> CGMutablePath {
            let p = CGMutablePath()
            p.move(to: paperPt(V2(0, 0.16) * S))
            p.addCurve(to: paperPt(V2(s * 0.46, 0.18) * S), control1: paperPt(V2(s * 0.05, 0.50) * S), control2: paperPt(V2(s * 0.38, 0.50) * S))
            p.addCurve(to: paperPt(V2(s * 0.02, -0.68) * S), control1: paperPt(V2(s * 0.56, -0.18) * S), control2: paperPt(V2(s * 0.16, -0.46) * S))
            p.addLine(to: paperPt(V2(0, -0.68) * S)); p.closeSubpath()
            return p
        }
        for s: Float in [1, -1] {
            let h = half(s)
            pen.paper(h, s > 0 ? -0.20 : 0.20)
            pen.inside(h) {
                pen.shade(h, from: V2(0, 0) * S, s > 0 ? -0.22 : 0.16, to: V2(s * 0.45, 0.1) * S, s > 0 ? 0.10 : -0.06)
                for (x, y, b) in [(Float(0.30), Float(0.46), Float(0.10)), (0.50, 0.16, 0.05), (0.44, -0.12, 0.0), (0.30, -0.36, -0.02), (0.15, -0.54, -0.02)] {
                    let from = V2(0, y > 0 ? 0.12 : 0.10 + y * 0.62) * S, to = V2(s * x, y) * S
                    pen.score(PaperPen.through([from, (from + to) * 0.5 + V2(0, b) * S, to]), max(pen.texel * 2.4, S * 0.016), 0.95)
                }
            }
        }
        pen.score(PaperPen.through([V2(0, 0.14) * S, V2(0, -0.66) * S]), S * 0.022, 1.2)
    }

    // ------------------------------------------------------------------ small things on the ground
    /// A tuft of grass blades growing from `p`.
    static func grass(_ pen: PaperPen, _ r: inout Rng, at p: V2, height h: Float, blades n: Int, wide: Float, lean: Float = 0, tone: Float = 0) {
        for i in 0..<n {
            let u = n > 1 ? Float(i) / Float(n - 1) * 2 - 1 : 0, b = p + V2(u * h * 0.16, -0.012)
            let a = u * 0.55 + lean + r.range(-0.12, 0.12), l = h * r.range(0.6, 1.05) * (1 - 0.25 * abs(u))
            let m = b + V2(sinf(a * 0.5), cosf(a * 0.5)) * l * 0.55, t = b + V2(sinf(a * 1.35), cosf(a * 1.35) * 0.95) * l, half = V2(1, 0) * wide * 0.5, c = CGMutablePath()
            c.move(to: paperPt(b - half)); c.addQuadCurve(to: paperPt(t), control: paperPt(m - half * 0.9)); c.addQuadCurve(to: paperPt(b + half), control: paperPt(m + half * 0.9)); c.closeSubpath()
            pen.paper(c, tone + r.range(-0.2, 0.2))
        }
    }
    /// A frangipani flower: five round petals, each tucked under the next.
    /// A broad leaf laid over an edge to sit on, seen a little from above: its middle pressed flat, its rim falling in soft folds in front.
    /// `W`: from its middle to its side.
    static func pad(_ pen: PaperPen, _ r: inout Rng, wide W: Float) {
        let turn = r.range(0, 6)
        // `out`: 1 the rim, less nearer the middle; `fall`: how far that hangs down where it is past the edge
        func at(_ a: Float, _ out: Float, _ fall: Float) -> V2 {
            let front = max(0, sinf(a)), wave = 1 + 0.030 * sinf(a * 5 + turn) + 0.020 * sinf(a * 11 + turn * 2)
            return V2(cosf(a) * out * wave, -sinf(a) * out * wave * (front > 0 ? 0.150 : 0.085) - fall * powf(front, 0.55) * (0.150 + 0.018 * sinf(a * 9 + turn) + 0.012 * sinf(a * 17))) * W
        }
        func round(_ out: Float, _ fall: Float) -> [V2] { (0..<72).map { at(Float($0) / 72 * 6.2832, out, fall) } }
        let whole = PaperPen.through(round(1, 1), closed: true), top = PaperPen.through(round(0.93, 0), closed: true)
        pen.paper(whole, -0.05)
        pen.inside(whole) {
            pen.shade(whole, from: V2(0, -0.13 * W), 0.10, to: V2(0, -0.31 * W), -0.24)
            for i in 0..<15 { let a = 0.16 + Float(i) / 14 * 2.82; pen.score(PaperPen.through([at(a, 0.93, 0), at(a + 0.02, 0.98, 0.5), at(a + 0.01, 1.02, 1.05)]), max(pen.texel * 2, 0.0045), r.range(0.4, 0.9)) }
        }
        pen.lay(top, 0.30, lift: 0.010, dark: 0.55)
        pen.inside(top) {
            for i in 0..<22 {      // its veins
                let a = (Float(i) + r.range(-0.15, 0.15)) / 22 * 6.2832
                pen.score(PaperPen.through([at(a, 0.10, 0), at(a + 0.05, 0.55, 0), at(a, 0.97, 0)]), max(pen.texel * 1.8, 0.0034), 0.55)
            }
        }
    }
    static func blossom(_ pen: PaperPen, at p: V2, size S: Float, turn: Float) {
        for i in 0..<5 {
            let a = turn + Float(i) * 1.2566, d = paperDir(a), n = V2(-d.y, d.x), c = CGMutablePath()
            c.move(to: paperPt(p))
            c.addCurve(to: paperPt(p + d * S + n * S * 0.16), control1: paperPt(p + d * S * 0.25 + n * S * 0.42), control2: paperPt(p + d * S * 0.78 + n * S * 0.52))
            c.addCurve(to: paperPt(p), control1: paperPt(p + d * S * 1.12 - n * S * 0.22), control2: paperPt(p + d * S * 0.45 - n * S * 0.30))
            c.closeSubpath()
            pen.lay(c, 0.12, lift: S * 0.09)
            pen.shade(c, from: p, -0.45, to: p + d * S * 0.6, 0.10)
        }
        pen.lay(PaperPen.circle(p, S * 0.13), -0.3, lift: S * 0.04)
    }
    /// The crown of a broad tree: clumps of leaves glued one on the other, a few crescents cut into each.
    static func crown(_ pen: PaperPen, _ r: inout Rng, at p: V2, reach R: Float, tone: Float = 0, lift: Float = 0.005, trunk: Float = 0) {
        if trunk > 0 {
            pen.paper(PaperPen.taper([p + V2(-R * 0.02, -trunk), p + V2(R * 0.03, -trunk * 0.5), p], R * 0.17, R * 0.10), tone - 0.35)
            pen.paper(PaperPen.taper([p + V2(R * 0.02, -trunk * 0.62), p + V2(R * 0.30, -R * 0.35)], R * 0.08, R * 0.05), tone - 0.35)
        }
        // clumps from the back (top and sides) to the front (low in the middle)
        let spots: [(Float, Float, Float)] = [(0, 0.60, 0.42), (-0.48, 0.38, 0.40), (0.50, 0.34, 0.42), (-0.80, -0.02, 0.34), (0.82, -0.04, 0.33), (-0.02, 0.16, 0.46), (-0.44, -0.20, 0.38), (0.42, -0.22, 0.38), (0.0, -0.34, 0.34)]
        for (x, y, q0) in spots {
            let q = q0 * R * r.range(0.90, 1.12), c = p + V2(x + r.range(-0.08, 0.08), y + r.range(-0.06, 0.06)) * R
            let clump = CGMutablePath(), k = 9, turn = r.next() * 3
            clump.addPath(PaperPen.circle(c, q * 0.84))
            for j in 0..<k {
                let a = turn + (Float(j) + r.range(-0.25, 0.25)) / Float(k) * 6.2832, s = q * r.range(0.24, 0.40)
                clump.addPath(PaperPen.circle(c + paperDir(a) * (q * 1.06 - s), s))
            }
            pen.lay(clump, tone + y * 0.26 + r.range(-0.09, 0.09), lift: lift)
            for _ in 0..<4 {
                let a = r.range(0.3, 2.8), e = c + paperDir(a) * q * r.range(0.15, 0.68)
                pen.score(PaperPen.arc(e, q * r.range(0.13, 0.22), a - 1.0, a + 1.0), max(pen.texel * 1.8, q * 0.05), 0.75)
            }
        }
    }
    /// A tall narrow tree in tiers.
    static func spire(_ pen: PaperPen, _ r: inout Rng, at p: V2, height H: Float, wide W: Float, tone: Float = 0, lift: Float = 0.004) {
        pen.paper(PaperPen.taper([p + V2(0, -H * 0.10), p + V2(0, H * 0.2)], W * 0.16, W * 0.12), tone - 0.35)
        let n = 6
        for i in 0..<n {
            let f = Float(i) / Float(n), y = p.y + H * (0.06 + 0.78 * f), w = W * 0.5 * (1 - f * 0.80), h = H * 0.30 * (1 - 0.35 * f), k = max(4, Int(7 - f * 3))
            let c = CGMutablePath()
            c.move(to: paperPt(V2(p.x, y + h)))
            c.addQuadCurve(to: paperPt(V2(p.x + w, y)), control: paperPt(V2(p.x + w * 0.35, y + h * 0.35)))
            for j in 0..<k {      // a ragged hem
                let x0 = p.x + w - 2 * w * Float(j) / Float(k), x1 = p.x + w - 2 * w * Float(j + 1) / Float(k)
                c.addQuadCurve(to: paperPt(V2(x1, y + (j == k - 1 ? 0 : h * 0.02))), control: paperPt(V2((x0 + x1) / 2, y - h * r.range(0.14, 0.26))))
            }
            c.addQuadCurve(to: paperPt(V2(p.x, y + h)), control: paperPt(V2(p.x - w * 0.35, y + h * 0.35)))
            pen.lay(c, tone + 0.18 * f + r.range(-0.08, 0.08), lift: lift)
        }
    }
}

extension PaperPen {
    /// Light along one side of a strip and dark along the other, as if it were round.
    func shadeAlong(_ p: [V2], _ w0: Float, _ w1: Float, light: Float, dark: Float) {
        for (k, off) in [(Float(1), Float(0.40)), (-1, -0.40)] {
            for (wide, a) in [(Float(0.55), Float(0.4)), (0.32, 0.6)] {
                let line = p.indices.map { i -> V2 in
                    let d = simd_normalize(p[min(p.count - 1, i + 1)] - p[max(0, i - 1)] + V2(1e-6, 0)), w = mixf(w0, w1, Float(i) / Float(p.count - 1))
                    return p[i] + V2(-d.y, d.x) * w * off
                }
                tint(PaperPen.through(line), wide * (w0 + w1) * 0.5, k > 0 ? light * a : -dark * a)
            }
        }
    }
}
