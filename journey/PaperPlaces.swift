// Clawper — what people and the weather made in Paper Valley: houses, the houseboat, lanterns, clouds, birds, the whale.
import CoreGraphics
import Foundation
import simd

enum PaperPlaces {
    // ------------------------------------------------------------------ houses
    /// What a house is made of, each from its own paper: walls, roof, and holes that tissue shines through.
    struct House {
        var at = V2()                 // the middle of its foot
        var wide: Float = 0.2, tall: Float = 0.07
        var roof: Float = 0.075       // how high the roof is
        var kind = 0                  // 0 long and low with a gable in front, 1 two floors, 2 small hut
        var windows: [CGRect] = []

        init(_ x: Float, _ y: Float, wide: Float, kind: Int) {
            at = V2(x, y); self.wide = wide; self.kind = kind
            tall = wide * (kind == 1 ? 0.62 : kind == 2 ? 0.42 : 0.30)
            roof = wide * (kind == 1 ? 0.36 : kind == 2 ? 0.46 : 0.34)
            func w(_ x: Float, _ y: Float, _ w: Float, _ h: Float) { windows.append(CGRect(x: CGFloat(at.x + (x - w / 2) * wide), y: CGFloat(at.y + y * wide), width: CGFloat(w * wide), height: CGFloat(h * wide))) }
            switch kind {
            case 0: w(-0.33, 0.085, 0.085, 0.12); w(-0.17, 0.085, 0.085, 0.12); w(0, 0, 0.11, 0.20); w(0.17, 0.085, 0.085, 0.12); w(0.33, 0.085, 0.085, 0.12)
            case 1: w(-0.24, 0.07, 0.12, 0.15); w(0, 0, 0.14, 0.23); w(0.24, 0.07, 0.12, 0.15); w(-0.25, 0.40, 0.11, 0.13); w(0, 0.40, 0.11, 0.13); w(0.25, 0.40, 0.11, 0.13)
            default: w(-0.20, 0.10, 0.17, 0.16); w(0.17, 0, 0.18, 0.28)
            }
        }
    }
    static func walls(_ pen: PaperPen, _ h: House) {
        let w = h.wide, x0 = h.at.x - w * 0.42, x1 = h.at.x + w * 0.42, y0 = h.at.y, y1 = h.at.y + h.tall + w * 0.03
        let wall = PaperPen.box(x0, y0 - w * 0.10, x1, y1)
        pen.lay(wall, 0.05, lift: w * 0.03)
        // the shade the eaves throw, and planks or plaster lines
        pen.shade(wall, from: V2(0, y1), -0.75, to: V2(0, y1 - h.tall * 0.42), 0)
        pen.paper(PaperPen.box(x0 - w * 0.03, y0 - w * 0.12, x1 + w * 0.03, y0), -0.15)      // the plinth
        for q in h.windows {
            let f = max(pen.texel * 3, w * 0.012), o = q.insetBy(dx: CGFloat(-f), dy: CGFloat(-f))
            pen.lay(CGPath(rect: o, transform: nil), 0.35, lift: w * 0.012)
            pen.cut(CGPath(rect: q, transform: nil))
            // the bars
            let bar = max(pen.texel * 2.6, w * 0.009), m = CGFloat(bar / 2)
            pen.paper(CGPath(rect: CGRect(x: q.midX - m, y: q.minY, width: m * 2, height: q.height), transform: nil), 0.2)
            if q.height < CGFloat(w * 0.19) { pen.paper(CGPath(rect: CGRect(x: q.minX, y: q.midY - m, width: q.width, height: m * 2), transform: nil), 0.2) }
        }
        if h.kind == 0 {      // posts along the verandah
            for i in 0..<6 { let x = h.at.x + (Float(i) / 5 - 0.5) * w * 0.92; pen.paper(PaperPen.box(x - w * 0.009, y0 - w * 0.05, x + w * 0.009, y1), 0.3) }
        }
    }
    /// A tiled roof: eaves that sweep up at the ends, rows of tiles pressed in, a carved board along the ridge.
    private static func slope(_ pen: PaperPen, _ x: Float, _ y: Float, _ half: Float, _ top: Float, _ h: Float) {
        let p = CGMutablePath(), sweep = h * 0.13
        p.move(to: paperPt(V2(x - half, y + sweep)))
        p.addQuadCurve(to: paperPt(V2(x - top, y + h)), control: paperPt(V2(x - half * 0.72 - top * 0.10, y + h * 0.30)))
        p.addQuadCurve(to: paperPt(V2(x + top, y + h)), control: paperPt(V2(x, y + h * 0.95)))
        p.addQuadCurve(to: paperPt(V2(x + half, y + sweep)), control: paperPt(V2(x + half * 0.72 + top * 0.10, y + h * 0.30)))
        p.addQuadCurve(to: paperPt(V2(x - half, y + sweep)), control: paperPt(V2(x, y - h * 0.10)))
        p.closeSubpath()
        pen.lay(p, 0, lift: h * 0.07)
        pen.inside(p) {
            pen.shade(PaperPen.box(x - half, y - h, x + half, y + h), from: V2(x, y), -0.20, to: V2(x, y + h), 0.28)
            let rows = max(3, Int(h / (pen.texel * 9)))
            for i in 1..<rows {
                let f = Float(i) / Float(rows), yy = y + h * f, hw = mixf(half, top, powf(f, 0.7))
                pen.score(PaperPen.through([V2(x - hw, yy + sweep * (1 - f)), V2(x, yy - h * 0.03), V2(x + hw, yy + sweep * (1 - f))]), max(pen.texel * 2, h * 0.030), 0.85)
            }
        }
        let e = max(pen.texel * 3, h * 0.055)
        pen.paper(PaperPen.taper([V2(x - top - e, y + h), V2(x, y + h * 0.985), V2(x + top + e, y + h)], e * 1.2, e * 1.2), 0.45)
        for s: Float in [-1, 1] { pen.paper(PaperPen.leaf(V2(x + s * top, y + h * 0.98), V2(x + s * (top + h * 0.10), y + h * 1.17), e * 0.7), 0.4) }
    }
    static func roof(_ pen: PaperPen, _ h: House) {
        let w = h.wide, y = h.at.y + h.tall, x = h.at.x
        if h.kind == 1 { slope(pen, x, h.at.y + h.tall * 0.50, w * 0.58, w * 0.47, w * 0.10) }      // a skirt roof between the floors
        slope(pen, x, y, w * (h.kind == 2 ? 0.62 : 0.60), w * (h.kind == 0 ? 0.36 : h.kind == 1 ? 0.24 : 0.14), h.roof)
        if h.kind == 0 {      // the gable over the door, with its fretwork
            let g = w * 0.17, b = y - w * 0.02, t = PaperPen.polygon([V2(x - g, b), V2(x, b + g * 1.20), V2(x + g, b)])
            pen.lay(t, 0.20, lift: w * 0.016)
            pen.cut(PaperPen.polygon([V2(x - g * 0.52, b + g * 0.20), V2(x, b + g * 0.84), V2(x + g * 0.52, b + g * 0.20)]))
            for i in -1...1 { pen.paper(PaperPen.box(x + Float(i) * g * 0.24 - pen.texel * 1.4, b + g * 0.1, x + Float(i) * g * 0.24 + pen.texel * 1.4, b + g * 0.9), 0.2) }
            pen.lay(PaperPen.taper([V2(x - g * 1.16, b - g * 0.12), V2(x, b + g * 1.30)], g * 0.14, g * 0.14), 0.42, lift: w * 0.008)
            pen.lay(PaperPen.taper([V2(x + g * 1.16, b - g * 0.12), V2(x, b + g * 1.30)], g * 0.14, g * 0.14), 0.42, lift: w * 0.008)
        }
    }

    // ------------------------------------------------------------------ the houseboat
    /// `L` long, its waterline along y = 0, its bow to the right. The windows are cut out for the lamp light inside.
    static func boatHull(_ pen: PaperPen, _ L: Float) {
        let p = CGMutablePath(), h = L * 0.5
        p.move(to: paperPt(V2(-h * 1.04, L * 0.155)))
        p.addCurve(to: paperPt(V2(0, L * 0.030)), control1: paperPt(V2(-h * 0.90, L * 0.045)), control2: paperPt(V2(-h * 0.45, L * 0.030)))
        p.addCurve(to: paperPt(V2(h * 1.06, L * 0.190)), control1: paperPt(V2(h * 0.45, L * 0.030)), control2: paperPt(V2(h * 0.92, L * 0.050)))
        p.addCurve(to: paperPt(V2(h * 0.62, -L * 0.050)), control1: paperPt(V2(h * 1.00, L * 0.055)), control2: paperPt(V2(h * 0.84, -L * 0.030)))
        p.addLine(to: paperPt(V2(-h * 0.66, -L * 0.050)))
        p.addCurve(to: paperPt(V2(-h * 1.04, L * 0.155)), control1: paperPt(V2(-h * 0.86, -L * 0.030)), control2: paperPt(V2(-h * 0.99, L * 0.040)))
        p.closeSubpath()
        pen.lay(p, -0.1, lift: L * 0.012)
        pen.inside(p) {
            for y in [Float(0.012), -0.010, -0.032] { pen.score(PaperPen.through([V2(-h, L * (y + 0.085)), V2(-h * 0.5, L * (y + 0.004)), V2(h * 0.5, L * (y + 0.004)), V2(h * 1.05, L * (y + 0.12))]), max(pen.texel * 2, L * 0.006), 1) }
        }
    }
    static func boatHouse(_ pen: PaperPen, _ L: Float) {
        // the cabin's walls of woven mat, then the arched roof in overlapping lengths
        let wall = PaperPen.box(-L * 0.36, L * 0.02, L * 0.26, L * 0.15)
        pen.paper(wall, -0.1)
        pen.inside(wall) {
            for i in 0..<26 { let x = -L * 0.36 + L * 0.62 * Float(i) / 26; pen.score(PaperPen.through([V2(x, L * 0.02), V2(x + L * 0.02, L * 0.15)]), max(pen.texel * 1.8, L * 0.004), 0.5) }
            pen.shade(wall, from: V2(0, L * 0.15), -0.7, to: V2(0, L * 0.09), 0)
        }
        for i in 0..<4 {
            let x = -L * 0.275 + L * 0.145 * Float(i), q = CGRect(x: CGFloat(x - L * 0.040), y: CGFloat(L * 0.058), width: CGFloat(L * 0.080), height: CGFloat(L * 0.058))
            pen.paper(CGPath(rect: q.insetBy(dx: CGFloat(-L * 0.009), dy: CGFloat(-L * 0.009)), transform: nil), 0.35)
            pen.cut(CGPath(rect: q, transform: nil))
            pen.paper(PaperPen.box(x - max(pen.texel * 1.3, L * 0.003), L * 0.058, x + max(pen.texel * 1.3, L * 0.003), L * 0.118), 0.2)
        }
        let arches: [(Float, Float, Float)] = [(-0.27, 0.125, 0.105), (0.17, 0.120, 0.100), (-0.05, 0.150, 0.125)]
        for (x, hw, top) in arches {
            let p = CGMutablePath(), cx = L * x, w = L * hw, y0 = L * 0.128, h = L * top
            p.move(to: paperPt(V2(cx - w * 1.10, y0)))
            p.addCurve(to: paperPt(V2(cx, y0 + h)), control1: paperPt(V2(cx - w * 1.08, y0 + h * 0.62)), control2: paperPt(V2(cx - w * 0.62, y0 + h)))
            p.addCurve(to: paperPt(V2(cx + w * 1.10, y0)), control1: paperPt(V2(cx + w * 0.62, y0 + h)), control2: paperPt(V2(cx + w * 1.08, y0 + h * 0.62)))
            p.addQuadCurve(to: paperPt(V2(cx - w * 1.10, y0)), control: paperPt(V2(cx, y0 + h * 0.10)))
            p.closeSubpath()
            pen.lay(p, 0.08, lift: L * 0.012)
            pen.inside(p) {
                pen.shade(PaperPen.box(cx - w * 1.2, y0, cx + w * 1.2, y0 + h), from: V2(cx, y0 + h), 0.35, to: V2(cx, y0), -0.35)
                for i in -4...4 {      // ribs of the arch
                    let u = Float(i) / 4.4
                    pen.score(PaperPen.through([V2(cx + u * w * 1.02, y0), V2(cx + u * w * 0.84, y0 + h * 0.55), V2(cx + u * w * 0.34, y0 + h)]), max(pen.texel * 2, L * 0.0055), 0.9)
                }
                for v in [Float(0.28), 0.52, 0.74] { pen.score(PaperPen.through([V2(cx - w * 1.1, y0 + h * (v - 0.10)), V2(cx, y0 + h * v), V2(cx + w * 1.1, y0 + h * (v - 0.10))]), max(pen.texel * 1.8, L * 0.004), 0.6) }
            }
        }
        // the awning over the bow and its posts
        for x in [Float(0.29), 0.385] { pen.paper(PaperPen.box(L * x - max(pen.texel * 1.6, L * 0.004), L * 0.04, L * x + max(pen.texel * 1.6, L * 0.004), L * 0.18), 0.1) }
        pen.lay(PaperPen.ribbon(PaperPen.curve([V2(L * 0.25, L * 0.190), V2(L * 0.33, L * 0.202), V2(L * 0.42, L * 0.172)], 12)) { _ in L * 0.020 }, 0.2, lift: L * 0.008)
    }
    static func boatWindows(_ L: Float) -> CGPath {
        PaperPen.box(-L * 0.33, L * 0.05, L * 0.215, L * 0.124)
    }

    // ------------------------------------------------------------------ paper star lanterns
    /// A five-pointed lantern of coloured paper: each point folded along its middle, small windows punched all over.
    static func lantern(_ pen: PaperPen, _ R: Float) {
        func tip(_ i: Int) -> V2 { paperDir(1.5708 + Float(i) * 1.2566) * R }
        func dent(_ i: Int) -> V2 { paperDir(1.5708 + (Float(i) + 0.5) * 1.2566) * R * 0.44 }
        pen.paper(PaperPen.circle(tip(0) * 1.03, R * 0.06), 0.3)
        for i in 0..<5 {
            let t = tip(i), a = dent(i), b = dent(i - 1)
            pen.paper(PaperPen.polygon([V2(), a, t]), 0.24); pen.paper(PaperPen.polygon([V2(), t, b]), -0.24)
            pen.score(PaperPen.through([V2(), t]), R * 0.018, 0.8); pen.score(PaperPen.through([V2(), a]), R * 0.014, 0.6)
        }
        for i in 0..<5 {
            let d = simd_normalize(tip(i)), n = V2(-d.y, d.x)
            for s: Float in [-1, 1] {      // three windows on each side of every fold, smaller towards the tip
                for (u, v, k) in [(Float(0.30), Float(0.095), Float(1.0)), (0.46, 0.078, 0.82), (0.60, 0.056, 0.62)] {
                    let c = (d * u + n * s * v) * R, q = R * 0.070 * k
                    pen.cut(PaperPen.leaf(c - d * q, c + d * q, q * 0.50))
                }
            }
            let e = simd_normalize(dent(i))
            pen.cut(PaperPen.leaf(e * R * 0.14, e * R * 0.30, R * 0.030))
        }
        // the tails
        for (x, l) in [(Float(-0.62), Float(0.55)), (0.62, 0.55)] {
            let p = V2(x, -0.82) * R
            for k in -1...1 { pen.paper(PaperPen.taper([p, p + V2(Float(k) * 0.05, -l * 0.6) * R, p + V2(Float(k) * 0.07, -l) * R], R * 0.045, R * 0.035), Float(k) * 0.2) }
        }
    }

    // ------------------------------------------------------------------ sky
    /// One layer of a cloud, cut from thin white card with round scissors strokes: `w` wide, standing on y = 0. `puffs` round heads
    /// in a row, the highest `h` high; each has a line pressed in just inside its edge.
    static func cloud(_ pen: PaperPen, _ r: inout Rng, wide w: Float, high h: Float, puffs n: Int, lean: Float) {
        var heads: [(at: V2, q: Float)] = []
        for i in 0..<n {
            let u = (Float(i) + 0.5) / Float(n) * 2 - 1, e = powf(max(0, 1 - (u - lean) * (u - lean) * 0.80), 1.3) * (i % 2 == 0 ? 1 : r.range(0.66, 0.84))
            let q = w / Float(n) * (0.52 + 0.34 * e) * r.range(0.92, 1.10)
            heads.append((V2(u * (w * 0.5 - q * 0.62), q + (i == 0 || i == n - 1 ? 0 : max(0, h * e - q * 2))), q))
        }
        for (c, q) in heads { pen.paper(PaperPen.box(c.x - q * 0.86, c.y > q * 1.01 ? 0 : q * 0.5, c.x + q * 0.86, c.y), 0) }
        pen.paper(PaperPen.box(heads[0].at.x, 0, heads[n - 1].at.x, heads.map(\.at.y).min() ?? 0), 0)
        for (c, q) in heads { pen.paper(PaperPen.circle(c, q), 0) }
        pen.shade(PaperPen.box(-w, -h, w, h * 2), from: V2(0, h), 0.10, to: V2(0, 0), -0.16)
        for (c, q) in heads where c.y > q * 1.2 { pen.score(PaperPen.arc(c, q * 0.80, 0.55, 2.75), max(pen.texel * 2.4, q * 0.045), 0.40) }
    }
    /// A long torn band of mist.
    static func mist(_ pen: PaperPen, _ r: inout Rng, wide w: Float, high h: Float) {
        let k = r.next() * 6
        let line = (0...40).map { i -> V2 in V2(w * (Float(i) / 40 - 0.5), h * 0.22 * sinf(Float(i) * 0.42 + k) + h * 0.12 * sinf(Float(i) * 1.1 + k * 2)) }
        pen.paper(PaperPen.ribbon(line) { u in h * powf(max(0, sinf(.pi * u)), 0.6) * (0.8 + 0.2 * sinf(u * 21 + k)) }, -0.5)
        for i in 1..<12 { let q = line[i * 40 / 12]; pen.smudge(q, h * r.range(0.35, 0.6), 0.35) }
    }
    /// The sun: a disc in a ring of cut rays.
    static func sun(_ pen: PaperPen, _ R: Float) {
        pen.paper(PaperPen.circle(V2(), R), 0)
        let n = 36
        for i in 0..<n {
            let d = paperDir((Float(i) + 0.5) / Float(n) * 6.2832), long: Float = i % 2 == 0 ? 0.93 : 0.86
            pen.cut(PaperPen.leaf(d * R * 0.70, d * R * long, R * 0.034, belly: 0.62))
        }
        pen.score(PaperPen.circle(V2(), R * 0.655), R * 0.018, 0.9)
        pen.shade(PaperPen.circle(V2(), R * 0.655), from: V2(-0.4, 0.5) * R, 0.35, to: V2(0.4, -0.5) * R, -0.1)
    }
    /// The moon as it is tonight: `age` 0 new … 0.5 full … 1. The dark side stays on as a thin darker disc.
    static func moonLit(_ R: Float, _ age: Float) -> CGPath {
        let full = 1 - abs(age * 2 - 1), k = 1 - 2 * full, s: Float = age < 0.5 ? 1 : -1      // waxing: lit on the right
        let p = CGMutablePath(), m = 40
        for i in 0...m { let a = Float.pi * (0.5 - Float(i) / Float(m)), q = V2(cosf(a) * s, sinf(a)) * R; if i == 0 { p.move(to: paperPt(q)) } else { p.addLine(to: paperPt(q)) } }
        for i in 0...m { let a = Float.pi * (Float(i) / Float(m) - 0.5); p.addLine(to: paperPt(V2(cosf(a) * s * k, sinf(a)) * R)) }
        p.closeSubpath()
        return p
    }
    static func moon(_ pen: PaperPen, _ R: Float, _ age: Float, lit: Bool) {
        if !lit { pen.paper(PaperPen.circle(V2(), R), -0.1) } else { pen.lay(moonLit(R * 0.995, age), 0.1, lift: R * 0.03) }
        let inner = lit ? moonLit(R * 0.995, age) : PaperPen.circle(V2(), R)
        pen.inside(inner) {      // its seas, pressed in and rubbed grey
            for (x, y, q) in [(Float(-0.30), Float(0.34), Float(0.30)), (0.18, 0.42, 0.19), (0.38, 0.10, 0.22), (-0.42, -0.10, 0.20), (0.10, -0.46, 0.13), (-0.16, -0.38, 0.10), (0.52, -0.28, 0.10)] {
                pen.smudge(V2(x, y) * R, q * R * 1.2, -0.38)
                pen.score(PaperPen.arc(V2(x, y) * R, q * R * 0.86, 0.6, 3.4), R * 0.016, 0.55)
            }
        }
    }
    /// A hanging paper star: five points, each folded.
    static func star(_ pen: PaperPen, _ R: Float) {
        for i in 0..<5 {
            let t = paperDir(1.5708 + Float(i) * 1.2566) * R, a = paperDir(1.5708 + (Float(i) + 0.5) * 1.2566) * R * 0.42, b = paperDir(1.5708 + (Float(i) - 0.5) * 1.2566) * R * 0.42
            pen.paper(PaperPen.polygon([V2(), a, t]), 0.45); pen.paper(PaperPen.polygon([V2(), t, b]), -0.35)
        }
    }

    // ------------------------------------------------------------------ birds
    /// An egret in flight, seen from the side, flying to the right: body and legs, without its wings.
    static func birdBody(_ pen: PaperPen, _ S: Float) {
        let p = CGMutablePath()
        p.move(to: paperPt(V2(0.70, 0.055) * S))                                                                     // the bill
        p.addLine(to: paperPt(V2(0.47, 0.115) * S))
        p.addCurve(to: paperPt(V2(0.30, 0.055) * S), control1: paperPt(V2(0.42, 0.16) * S), control2: paperPt(V2(0.34, 0.13) * S))
        p.addCurve(to: paperPt(V2(-0.28, 0.02) * S), control1: paperPt(V2(0.18, 0.10) * S), control2: paperPt(V2(-0.12, 0.08) * S))
        p.addLine(to: paperPt(V2(-0.52, -0.015) * S)); p.addLine(to: paperPt(V2(-0.42, -0.045) * S))                  // the tail
        p.addCurve(to: paperPt(V2(0.26, -0.045) * S), control1: paperPt(V2(-0.20, -0.10) * S), control2: paperPt(V2(0.10, -0.12) * S))
        p.addCurve(to: paperPt(V2(0.46, 0.055) * S), control1: paperPt(V2(0.36, -0.01) * S), control2: paperPt(V2(0.38, 0.05) * S))
        p.closeSubpath()
        pen.strip(PaperPen.through([V2(-0.30, -0.03) * S, V2(-0.62, -0.055) * S, V2(-0.86, -0.045) * S]), S * 0.020, -0.4)
        pen.paper(p, 0.1)
        pen.shade(p, from: V2(0, 0.08) * S, 0.2, to: V2(0, -0.10) * S, -0.5)
    }
    /// One wing, hinged at 0,0, reaching up and back.
    static func birdWing(_ pen: PaperPen, _ S: Float) {
        let p = CGMutablePath()
        p.move(to: paperPt(V2(0.17, -0.02) * S))
        p.addCurve(to: paperPt(V2(-0.06, 0.78) * S), control1: paperPt(V2(0.22, 0.26) * S), control2: paperPt(V2(0.12, 0.60) * S))
        // fingers along the trailing edge
        let q: [V2] = [V2(-0.13, 0.60), V2(-0.19, 0.66), V2(-0.21, 0.48), V2(-0.27, 0.52), V2(-0.27, 0.36), V2(-0.33, 0.38), V2(-0.30, 0.24), V2(-0.36, 0.24), V2(-0.30, 0.12)]
        for v in q { p.addLine(to: paperPt(v * S)) }
        p.addQuadCurve(to: paperPt(V2(-0.16, -0.03) * S), control: paperPt(V2(-0.26, 0.02) * S))
        p.closeSubpath()
        pen.paper(p, 0)
        pen.inside(p) {
            pen.shade(p, from: V2(0.12, 0.3) * S, 0.25, to: V2(-0.28, 0.3) * S, -0.35)
            for i in 0..<5 { let f = Float(i) / 4; pen.score(PaperPen.through([V2(0.06, 0.10 + 0.40 * f) * S, V2(-0.36 + 0.10 * f, 0.18 + 0.50 * f) * S]), max(pen.texel * 1.8, S * 0.016), 0.7) }
        }
    }

    // ------------------------------------------------------------------ rare guests
    /// A dart folded from a sheet of paper, `L` long, flying to the right, seen a little from below: keel, far wing, near wing.
    static func plane(_ pen: PaperPen, _ L: Float) {
        func q(_ x: Float, _ y: Float) -> V2 { V2(x, y) * L }
        pen.paper(PaperPen.polygon([q(0.52, 0), q(-0.44, 0.20), q(-0.38, 0.03)]), -0.12)
        pen.paper(PaperPen.polygon([q(0.52, 0), q(-0.40, 0.02), q(-0.47, -0.17)]), -0.55)
        let near = PaperPen.polygon([q(0.52, 0), q(-0.36, 0.055), q(-0.54, -0.075)])
        pen.lay(near, 0.45, lift: L * 0.012)
        pen.inside(near) { pen.shade(near, from: q(0.2, 0.05), 0.2, to: q(-0.5, -0.06), -0.25) }
        pen.score(PaperPen.through([q(0.50, 0), q(-0.44, 0.0)]), L * 0.010, 0.6)
    }
    /// Half the whale's height along it: `u` 0 at its snout … 1 where the tail begins.
    private static func whaleSide(_ u: Float) -> (top: Float, low: Float) {
        let b = powf(max(0, sinf(.pi * powf(min(1, u * 0.94 + 0.012), 0.60))), 0.80)
        return (0.115 * b + 0.012, 0.150 * b * (1 - 0.35 * smooth(0.35, 0.9, u)) + 0.012)
    }
    static let whaleJoints: [Float] = [0.30, 0.44, 0.56, 0.67, 0.77, 0.86, 0.94]
    /// One slice of the whale from joint k-1 back to joint k and a little under the next; its pin is at its front joint. k 0 is the head.
    static func whaleSlice(_ pen: PaperPen, _ k: Int, _ L: Float) {
        let j = whaleJoints, front = k == 0 ? 0 : j[k - 1], back = k == j.count ? 1.0 : j[k]
        func at(_ u: Float, _ y: Float) -> V2 { V2(-(u - front), y) * L }
        let from = k == 0 ? 0 : front - 0.035, to = back + 0.012
        var up: [V2] = [], low: [V2] = []
        for i in 0...16 { let u = mixf(from, to, Float(i) / 16), s = whaleSide(u); up.append(at(u, s.top)); low.append(at(u, -s.low)) }
        let body = PaperPen.through(up)
        if k == 0 { for p in PaperPen.curve([up[16], V2(up[16].x - 0.030 * L, -0.01 * L), low[16]], 10) { body.addLine(to: paperPt(p)) } }
        else { for p in PaperPen.curve([up[16], V2(up[16].x - 0.022 * L, 0), low[16]], 10) { body.addLine(to: paperPt(p)) } }
        for p in low.reversed() { body.addLine(to: paperPt(p)) }
        if k == 0 {      // the blunt round snout, its lower jaw a little ahead
            let a = low[0], b = up[0]
            body.addCurve(to: paperPt(b), control1: paperPt(a + V2(0.052, 0.004) * L), control2: paperPt(b + V2(0.058, -0.012) * L))
        }
        body.closeSubpath()
        pen.paper(body, k % 2 == 0 ? 0.04 : -0.10)
        pen.inside(body) {
            pen.shade(PaperPen.box(-L, -L, L, L), from: V2(0, 0.12 * L), 0.22, to: V2(0, -0.02 * L), -0.12)
            // the pale belly, with its long folds
            let belly = PaperPen.through([at(-0.08, -0.034)] + (0...20).map { i -> V2 in let u = Float(i) / 20; return at(u, -whaleSide(u).low * mixf(0.30, 1.0, powf(u, 1.6)) + (u < 0.3 ? 0.02 * (0.3 - u) : 0)) })
            belly.addLine(to: paperPt(at(1, -1))); belly.addLine(to: paperPt(at(-0.08, -1))); belly.closeSubpath()
            pen.lay(belly, 0.62, lift: L * 0.006)
            for r in 1..<6 {
                let f = Float(r) / 6
                pen.score(PaperPen.through((0...16).map { i -> V2 in let u = Float(i) / 16 * 0.62; return at(u, -whaleSide(u).low * mixf(0.34 + 0.4 * u, 1, f)) }), max(pen.texel * 2.2, L * 0.0035), 0.9)
            }
            pen.shade(PaperPen.box(-L, -L, L, L), from: at(back - 0.05, 0), 0, to: at(back + 0.02, 0), -0.35)
        }
        if k == 0 {
            pen.score(PaperPen.through([at(-0.040, -0.012), at(0.0, -0.024), at(0.08, -0.050), at(0.17, -0.046), at(0.225, -0.030)]), L * 0.006, 1.3)      // the mouth
            pen.lay(PaperPen.leaf(at(0.236, -0.004), at(0.190, -0.004), L * 0.017, bow: 0.10), 0.35, lift: L * 0.003)      // its lids, and the hole its eye looks through
            pen.cut(PaperPen.circle(at(0.213, 0.001), L * 0.0098))
            pen.score(PaperPen.arc(at(0.213, -0.002), L * 0.024, 0.5, 2.6), L * 0.005, 1)
            for i in 0..<9 { pen.cut(PaperPen.circle(at(0.05 + 0.022 * Float(i), 0.030 + 0.030 * sinf(Float(i) * 0.5)), L * 0.0038)) }      // pricked with a needle
        } else if k > 1 && k < j.count {
            for i in 0..<4 { pen.cut(PaperPen.leaf(at(front + 0.02 + 0.022 * Float(i), 0.035 - 0.004 * Float(k)), at(front + 0.032 + 0.022 * Float(i), 0.030 - 0.004 * Float(k)), L * 0.0045)) }
        }
        if k == 4 { pen.paper(PaperPen.leaf(at(front, whaleSide(front).top * 0.8), at(front + 0.085, whaleSide(front).top + 0.030), L * 0.014, bow: 0.1), -0.1) }
        if k == j.count {      // the flukes
            for s: Float in [1, -1] {
                let f = CGMutablePath(), a = at(0.965, 0)
                f.move(to: paperPt(a + V2(0.03, 0.008 * s) * L))
                f.addCurve(to: paperPt(a + V2(-0.145, 0.120 * s) * L), control1: paperPt(a + V2(-0.03, 0.02 * s) * L), control2: paperPt(a + V2(-0.07, 0.105 * s) * L))
                f.addCurve(to: paperPt(a + V2(-0.052, 0.0) * L), control1: paperPt(a + V2(-0.10, 0.085 * s) * L), control2: paperPt(a + V2(-0.085, 0.02 * s) * L))
                f.closeSubpath()
                pen.paper(f, s > 0 ? 0.12 : -0.22)
                pen.score(PaperPen.through([a, a + V2(-0.06, 0.048 * s) * L, a + V2(-0.125, 0.105 * s) * L]), L * 0.004, 0.7)
            }
        }
    }
    /// The eye, on a piece of dark paper behind the head, a speck of light in it.
    static func whaleEye(_ pen: PaperPen, _ L: Float) {
        pen.paper(PaperPen.circle(V2(), L * 0.017), -0.7)
        pen.paper(PaperPen.circle(V2(0.0028, 0.0034) * L, L * 0.0026), 1)
    }
    static func whaleFin(_ pen: PaperPen, _ L: Float) {
        let f = PaperPen.leaf(V2(0, 0), V2(-0.175, -0.085) * L, L * 0.026, bow: -0.16, belly: 0.45)
        pen.lay(f, 0.18, lift: L * 0.006)
        pen.score(PaperPen.through([V2(-0.01, -0.004) * L, V2(-0.09, -0.030) * L, V2(-0.16, -0.074) * L]), L * 0.004, 0.8)
    }

    /// A shore fishing net on its long poles, its stones hanging behind, drawn from the foot of its posts at 0,0 (reaching to the left).
    static func net(_ pen: PaperPen, _ S: Float) {
        func q(_ x: Float, _ y: Float) -> V2 { V2(x, y) * S }
        let w = max(pen.texel * 3.4, S * 0.014)
        let hub = q(-0.62, 0.92), corners = [q(-1.18, 0.38), q(-0.86, 0.24), q(-0.16, 0.30), q(-0.42, 0.44)]
        // the net sags between the four bent poles
        let sag = CGMutablePath(), low = q(-0.66, 0.10)
        sag.move(to: paperPt(corners[0])); sag.addQuadCurve(to: paperPt(corners[2]), control: paperPt(low))
        sag.addQuadCurve(to: paperPt(corners[0]), control: paperPt(q(-0.60, 0.40))); sag.closeSubpath()
        for i in 0...15 {
            let u = Float(i) / 15, a = mixf(corners[0].x, corners[2].x, u), y0 = mixf(corners[0].y, corners[2].y, u), d = 4 * u * (1 - u)
            pen.strip(PaperPen.through([V2(a, y0 + 0.035 * d * S), V2(a - 0.01 * S, y0 - 0.115 * d * S)]), pen.texel * 2.2, 0.1)
        }
        for k in 0...4 {
            let v = Float(k) / 4
            pen.strip(PaperPen.through((0...12).map { i -> V2 in let u = Float(i) / 12, d = 4 * u * (1 - u); return V2(mixf(corners[0].x, corners[2].x, u), mixf(corners[0].y, corners[2].y, u) + mixf(0.035, -0.115, v) * d * S) }), pen.texel * (k == 0 || k == 4 ? 3.2 : 2.2), 0.1)
        }
        for c in corners { pen.paper(PaperPen.taper(PaperPen.curve([hub, (hub + c) * 0.5 + q(c.x < hub.x ? -0.07 : 0.07, 0.10), c], 14), w * 1.1, w * 0.7), 0.05) }
        // the beam it all hangs from, its two legs, the ropes and the stones
        pen.paper(PaperPen.taper([q(0.46, 0.20), q(0.0, 0.52), hub], w * 2.0, w * 1.3), -0.05)
        pen.paper(PaperPen.taper([q(-0.10, 0.0), q(0.0, 0.54)], w * 1.7, w * 1.4), -0.15); pen.paper(PaperPen.taper([q(0.11, 0.0), q(0.0, 0.54)], w * 1.7, w * 1.4), 0.05)
        pen.strip(PaperPen.through([hub, q(0.0, 0.86), q(0.42, 0.24)]), pen.texel * 2.6, 0.1)
        pen.paper(PaperPen.taper([q(0.0, 0.52), q(0.0, 0.88)], w * 1.3, w), 0.1)
        for (x, y, l) in [(Float(0.40), Float(0.24), Float(0.13)), (0.33, 0.29, 0.20), (0.26, 0.335, 0.16)] {
            pen.strip(PaperPen.through([q(x, y), q(x, y - l)]), pen.texel * 2.2, 0.1)
            pen.paper(PaperPen.circle(q(x, y - l), S * 0.030), 0.1)
        }
        pen.paper(PaperPen.box(-0.22 * S, -0.03 * S, 0.24 * S, 0.012 * S), 0.2)      // the planks one stands on
    }
}
