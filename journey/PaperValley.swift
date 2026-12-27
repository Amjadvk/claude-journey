// Clawper — what stands in Paper Valley: which piece of paper is drawn how, hangs where in the box, and how it can move.
// Places are in art units: half the height of the screen, measured on every sheet as the resting eye sees it (x right, y up).
import CoreGraphics
import Foundation
import simd

/// The sheets of the box, front to back.
enum PaperSheet: Int, CaseIterable {
    case front, ledge, bank, palm, palmBack, near, spit, village, hill, terraces, forest, mountains, far, clouds, sky
    /// distance from the resting eye
    static let depth: [Float] = [4.0, 4.35, 4.9, 5.5, 5.85, 6.5, 7.4, 8.4, 9.5, 10.7, 12.0, 13.4, 14.9, 17.0, 19.0]
    static let behindLamp = 13
    /// the light slice after the sheets' own: what stands close before a sheet and throws its shadow on that
    static let close = 15
    var z: Float { PaperSheet.depth[rawValue] }
}

/// The kinds of paper beyond the sheets' own (which are numbered like the sheets).
enum PaperKind: Int { case plane = 13 /* (nothing else is made of that sheet's own paper) */, walls = 15, roofs, windows, boat, cloud, mist, sun, moon, moonDark, lantern, lanternGlow, star, blossom, bird, glitter, whale
    /// the back wall's colour overhead (at the horizon it is the last sheet's)
    case zenith
    static let count = 32
}

/// How a piece can move.
enum PaperMove {
    case still
    /// hinged at its pin: how far it gives (radians), and how fast it swings back (a second)
    case sway(Float, Float)
    /// on a thread this long
    case hang(Float)
    /// a cloud on its rail: art units a second
    case slide(Float)
    /// a strip of waves in its slot: how far, and seconds a turn
    case rock(V2, Float)
    case boat
    /// what the mascot sits on: it comes up a little when that is away
    case pad
    case sun, moon
    /// a bird of the flock, and which part of it: 0 body, 1 near wing, 2 far wing
    case bird(Int, Int)
    /// the rare guests: a folded plane (0 its far flight, 1 its near one), and a slice of the whale (-1 its fin)
    case plane(Int), whale(Int)
    var isMoon: Bool { if case .moon = self { return true }; return false }
}

/// One piece of paper in the box.
struct PaperPart {
    var cut = 0
    var sheet = PaperSheet.front
    /// nearer (+) or further (-) than its sheet
    var nearer: Float = 0
    var at = V2()
    var size: Float = 1, angle: Float = 0, flip = false
    var paper = 0
    /// lighter or darker than its kind
    var tone: Float = 0
    /// how solid it is to the light
    var solid: Float = 1
    var move = PaperMove.still
    /// the piece it is pinned to
    var on = -1
    /// belongs to the frame of the picture: on a tall screen it moves up into the corner; or is there for a tall screen only
    var frame = false, high = false
    /// the light slices it is lit from and throws its shadow from, when they are not its sheet's own
    var lit = -1, casts = -1
    /// how far above its middle a hanging piece is tied to its thread
    var knob: Float { 0.98 * size * (paper == PaperKind.lantern.rawValue ? 0.18 : 0.040) }
}

/// A lit window or lantern: warm light on the paper around it.
struct PaperLight { var at: V2; var z: Float; var power: Float; var on: Int = -1 }

struct PaperValley {
    var drawings: [PaperDrawing] = []
    var parts: [PaperPart] = []
    var lights: [PaperLight] = []
    let visit: Visit
    let lanterns: Bool
    /// The box is a ring of three stretches: the middle one, and one on either side of it with scenery of its own, which is only made
    /// when a wide screen or a second one will see it. Past their far ends those two meet.
    static let half: Float = 1.9, ring: Float = 11.4
    let wide: Bool
    /// 1, or -1 when the whole valley is shown the other way round
    var hand: Float { visit.r(47) < 0.5 ? -1 : 1 }
    /// How the river runs: 0 as it always did, 1 wide, with an islet in it, 2 narrow between two spits of land.
    private var river: Int { visit.pick(48, 3) }
    /// what that does to the right bank, and to the spit on the left (x of the drawing, moved)
    private func right(_ x: Float) -> Float { x + [0, 0.10, -0.10][river] * (1 - smooth(0.9, 1.9, x)) * smooth(-0.2, 0.2, x) }
    private func left(_ x: Float) -> Float { x + [0, -0.32, 0.13][river] * smooth(-1.3, -0.5, x) }
    private var stretches: [Float] { wide ? [0, 2 * PaperValley.half, -2 * PaperValley.half] : [0] }

    // ------------------------------------------------------------------ small helpers
    private mutating func draw(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, sheet: Bool = false, fine: Float = 1, pin: V2 = V2(), _ d: @escaping (PaperPen) -> Void) -> Int {
        drawings.append(PaperDrawing(box: CGRect(x: CGFloat(x0), y: CGFloat(y0), width: CGFloat(x1 - x0), height: CGFloat(y1 - y0)), pin: pin, sheet: sheet, fine: fine, draw: d))
        return drawings.count - 1
    }
    @discardableResult
    private mutating func hang(_ cut: Int, _ sheet: PaperSheet, at: V2 = V2(), angle: Float = 0, size: Float = 1, flip: Bool = false, nearer: Float = 0, paper: Int? = nil,
                               tone: Float = 0, solid: Float = 1, move: PaperMove = .still, on: Int = -1, lit: Int = -1, casts: Int = -1) -> Int {
        parts.append(PaperPart(cut: cut, sheet: sheet, nearer: nearer, at: at, size: size, angle: angle, flip: flip, paper: paper ?? sheet.rawValue, tone: tone, solid: solid, move: move, on: on, lit: lit, casts: casts))
        return parts.count - 1
    }
    /// Ground that runs on from one stretch into the next: a drawing for each, the ones beside the middle half as fine. `a` and `b` are where
    /// it begins and ends; past 5.7 it goes on at the other end of the ring. `d` draws from one x to the other.
    private mutating func land(_ sheet: PaperSheet, from a: Float = -5.7, to b: Float = 5.7, _ y0: Float, _ y1: Float, fine: Float = 1, seed: UInt64, _ d: @escaping (PaperPen, inout Rng, Float, Float) -> Void) {
        let H = PaperValley.half
        for c in stretches {
            for turn in [Float(0), PaperValley.ring] {
                let x0 = max(a, c - H + turn), x1 = min(b, c + H + turn), mid = (x0 + x1) / 2, side = c != 0
                guard x1 - x0 > 0.02 else { continue }
                // (a hair of overlap, tucked behind the middle, so no light comes through where they meet)
                let lap: Float = side ? 0.006 : 0, s = seed &+ UInt64(c == 0 ? 0 : c > 0 ? 101 : 202)
                let cut = draw(x0 - lap, y0, x1 + lap, y1, sheet: true, fine: side ? fine * 0.49 : fine, pin: V2(mid, 0)) { var q = Rng(s); d($0, &q, x0, x1) }
                hang(cut, sheet, at: V2(mid - turn, 0), nearer: side ? -0.003 : 0)
            }
        }
    }
    private static func pts(_ p: [(Float, Float)]) -> [V2] { p.map { V2($0.0, $0.1) } }
    /// A smooth line right round the box, through points from its left end (-5.7) to its right one.
    private static func around(_ p: [(Float, Float)]) -> [V2] {
        let q = pts(p), r = V2(ring, 0)
        return PaperPen.curve(q.suffix(2).map { $0 - r } + q + q.prefix(2).map { $0 + r }, 420)
    }
    /// The part of a line that a drawing from x0 to x1 needs.
    private static func within(_ line: [V2], _ x0: Float, _ x1: Float) -> [V2] {
        guard let i = line.lastIndex(where: { $0.x < x0 - 0.2 }) ?? line.indices.first, let j = line.firstIndex(where: { $0.x > x1 + 0.2 }) ?? line.indices.last, i < j else { return line }
        return Array(line[i...j])
    }
    /// Height of a line of points at x.
    private static func height(_ line: [V2], _ x: Float) -> Float {
        guard let i = line.firstIndex(where: { $0.x >= x }) else { return line.last?.y ?? 0 }
        if i == 0 { return line[0].y }
        let a = line[i - 1], b = line[i]
        return mixf(a.y, b.y, (x - a.x) / max(1e-5, b.x - a.x))
    }
    /// Ground whose edge is a row of small round bushes.
    private static func bushes(_ line: [V2], _ r: inout Rng, step: Float, high: Float, floor: Float = -3) -> CGMutablePath {
        let p = CGMutablePath()
        var x = line[0].x, y = height(line, x)
        p.move(to: paperPt(V2(x, y)))
        while x < line[line.count - 1].x {
            let w = step * r.range(0.75, 1.3), x1 = x + w, y1 = height(line, x1), h = high * r.range(0.7, 1.25)
            p.addCurve(to: paperPt(V2(x1, y1)), control1: paperPt(V2(x + w * 0.02, y + h * 1.35)), control2: paperPt(V2(x1 - w * 0.02, y1 + h * 1.35)))
            x = x1; y = y1
        }
        p.addLine(to: paperPt(V2(x, floor))); p.addLine(to: paperPt(V2(line[0].x, floor))); p.closeSubpath()
        return p
    }
    /// A clump of leaves on a far ridge.
    private static func bush(_ pen: PaperPen, _ r: inout Rng, _ c: V2, _ q: Float, _ tone: Float) {
        let p = CGMutablePath(), k = 7, turn = r.next() * 3
        p.addPath(PaperPen.circle(c, q * 0.82))
        for j in 0..<k {
            let a = turn + (Float(j) + r.range(-0.25, 0.25)) / Float(k) * 6.2832, s = q * r.range(0.28, 0.44)
            p.addPath(PaperPen.circle(c + V2(cosf(a), sinf(a) * 0.9) * (q * 1.05 - s), s))
        }
        pen.lay(p, tone, lift: q * 0.16)
        for _ in 0..<2 { let a = r.range(0.5, 2.6); pen.score(PaperPen.arc(c + paperDir(a) * q * r.range(0.2, 0.6), q * 0.2, a - 1, a + 1), max(pen.texel * 1.8, q * 0.06), 0.6) }
    }

    // ------------------------------------------------------------------ the whole valley
    init(_ visit: Visit, lanterns: Bool, moon: Float, wide: Bool) {
        self.visit = visit
        self.lanterns = lanterns
        self.wide = wide
        sky(moon)
        mountains()
        hills()
        village()
        water()
        shore()
        spit()
        palm()
        bank()
        ledge()
        front()
    }
    /// What stands on the right: 0 the tall palm, 1 a pair of palms, 2 nothing (a branch hangs in from there).
    private var tree: Int { [0, 1, 0, 2, 1][visit.pick(44, 5)] }
    /// What hangs into the top left corner: 0 a branch of peepal, 1 fern fronds, 2 banana leaves. If the branch is on the right it can't be here too.
    private var corner: Int { tree == 2 ? 1 + visit.pick(45, 2) : [0, 1, 0, 2][visit.pick(45, 4)] }
    private func rng(_ salt: Int) -> Rng { Rng(visit.seed &+ UInt64(salt) &* 0x9E37_79B9) }

    // ---- the back wall, what hangs before it
    private mutating func sky(_ moon: Float) {
        let wall = draw(-0.2, -0.2, 0.2, 0.2, sheet: true, fine: 0.2) { $0.paper(PaperPen.box(-9, -9, 9, 9)) }
        for x in stretches { for y in [Float(0), 3.79] { hang(wall, .sky, at: V2(x, y), size: 9.55) } }       // (the upper one is for a tall screen)
        let sun = draw(-0.15, -0.15, 0.15, 0.15) { PaperPlaces.sun($0, 0.135) }
        hang(sun, .clouds, nearer: 0.5, paper: PaperKind.sun.rawValue, solid: 0, move: .sun)
        let dark = draw(-0.12, -0.12, 0.12, 0.12) { PaperPlaces.moon($0, 0.105, moon, lit: false) }
        hang(dark, .clouds, nearer: 0.5, paper: PaperKind.moonDark.rawValue, solid: 0, move: .moon)
        let lit = draw(-0.12, -0.12, 0.12, 0.12) { PaperPlaces.moon($0, 0.105, moon, lit: true) }
        hang(lit, .clouds, nearer: 0.52, paper: PaperKind.moon.rawValue, solid: 0, move: .moon)
        var r = rng(11)
        // clouds: two or three layers of thin card, one before the other, with room for a shadow between them
        let shapes = [(Float(0.78), Float(0.235), 9, Float(-0.15)), (0.66, 0.150, 8, 0.30), (0.42, 0.105, 6, -0.25)].map { w, h, n, lean -> Int in
            let seed = r.s &+ UInt64(n)
            _ = r.next()
            return draw(-w * 0.58, -0.02, w * 0.58, h * 1.25, fine: 0.75) { var q = Rng(seed); PaperPlaces.cloud($0, &q, wide: w, high: h, puffs: n, lean: lean) }
        }
        for x in stretches { for i in 0..<4 {
            let k = r.range(0.72, 1.12), flip = r.next() < 0.5, side: Float = flip ? -1 : 1, p = PaperKind.cloud.rawValue
            let c = hang(shapes[0], .clouds, at: V2(x - 1.5 + Float(i) * 0.98 + r.range(-0.2, 0.2), [0.66, 0.46, 0.75, 0.54][x < 0 ? 3 - i : i] + r.range(-0.05, 0.05)), size: k, flip: flip, nearer: 0.2 - 0.3 * Float(i % 3), paper: p,
                         tone: -0.10, solid: 0.55, move: .slide(r.range(0.0016, 0.0034) * (i % 2 == 0 ? 1 : -1)))
            for (j, (shape, x, y)) in [(1, Float(0.10), Float(-0.030)), (2, -0.19, -0.052)].enumerated() where j == 0 || i != 1 {
                hang(shapes[shape], .clouds, at: V2(side * (x + r.range(-0.03, 0.03)), y) * k, size: k, flip: flip, nearer: 0.2 - 0.3 * Float(i % 3) + 0.10 + 0.08 * Float(j), paper: p,
                     tone: 0.02 + 0.06 * Float(j), solid: 0.9, on: c, lit: PaperSheet.far.rawValue, casts: PaperSheet.close)
            }
        } }
        // more of them for a tall screen
        for (x, y, k, flip) in [(Float(-0.86), Float(1.22), Float(0.86), false), (0.34, 1.50, 0.98, true), (-0.52, 1.86, 0.74, true), (0.52, 2.14, 0.66, false)] {
            let c = hang(shapes[0], .clouds, at: V2(x, y), size: k, flip: flip, nearer: 0.1, paper: PaperKind.cloud.rawValue, tone: -0.10, solid: 0.55, move: .slide(flip ? -0.0022 : 0.0026))
            parts[c].high = true
            for (j, (shape, dx, dy)) in [(1, Float(0.10), Float(-0.030)), (2, -0.19, -0.052)].enumerated() {
                let d = hang(shapes[shape], .clouds, at: V2(dx * (flip ? -1 : 1), dy) * k, size: k, flip: flip, nearer: 0.2 + 0.08 * Float(j), paper: PaperKind.cloud.rawValue, tone: 0.02 + 0.06 * Float(j), solid: 0.9, on: c, lit: PaperSheet.far.rawValue, casts: PaperSheet.close)
                parts[d].high = true
            }
        }
        // mist: long torn strips of tissue between the sheets
        for (i, (sheet, near, x, y, w)) in [(PaperSheet.forest, Float(0.5), Float(0.30), Float(0.045), Float(1.5)), (.mountains, 0.3, -0.55, 0.20, 1.7), (.hill, 0.35, 0.75, -0.035, 1.3)].enumerated() {
            let seed = r.s &+ UInt64(i * 13), h: Float = 0.085
            let c = draw(-w * 0.52, -h, w * 0.52, h, fine: 0.30) { var q = Rng(seed); PaperPlaces.mist($0, &q, wide: w, high: h) }
            for side in stretches { hang(c, sheet, at: V2(x * (side < 0 ? -1 : 1) + side + r.range(-0.1, 0.1), y), flip: side < 0, nearer: near, paper: PaperKind.mist.rawValue, solid: 0, move: .slide(0.0022 * (i % 2 == 0 ? 1 : -1))) }
        }
        guests()
        // folded stars on threads
        let star = draw(-0.05, -0.05, 0.05, 0.05) { PaperPlaces.star($0, 0.042) }
        for (i, x) in (stretches.flatMap { s in [Float(-1.38), -0.60, -0.40, 0.52, 1.60].map { $0 + s } }).enumerated() {
            let y = r.range(0.52, 0.86)
            hang(star, .clouds, at: V2(x + r.range(-0.1, 0.1), y), size: r.range(0.55, 1), nearer: 0.7 + 0.2 * Float(i % 2), paper: PaperKind.star.rawValue, solid: 0.25, move: .hang(1.4 - y))
        }
        for (x, y, k) in [(Float(-0.30), Float(1.12), Float(0.9)), (-0.98, 1.62, 0.8), (0.12, 1.78, 0.7), (0.64, 1.16, 1.0), (-0.06, 1.42, 0.6)] {
            let s = hang(star, .clouds, at: V2(x, y), size: k, nearer: 0.7, paper: PaperKind.star.rawValue, solid: 0.25, move: .hang(1.2))
            parts[s].high = true
        }
        // three egrets on fine wires
        let body = draw(-0.10, -0.03, 0.09, 0.03) { PaperPlaces.birdBody($0, 0.105) }, wing = draw(-0.05, -0.02, 0.04, 0.10) { PaperPlaces.birdWing($0, 0.105) }
        for i in 0..<3 {
            let k: Float = [1, 0.80, 0.66][i], z = 0.6 - 0.25 * Float(i), p = PaperKind.bird.rawValue
            hang(wing, .forest, size: k, nearer: z - 0.03, paper: p, tone: -0.3, solid: 0.3, move: .bird(i, 2))
            hang(body, .forest, size: k, nearer: z, paper: p, solid: 0.3, move: .bird(i, 0))
            hang(wing, .forest, size: k, nearer: z + 0.03, paper: p, tone: 0.1, solid: 0.3, move: .bird(i, 1))
        }
    }

    // ---- a paper plane, and a whale of eight slices on threads: most of the time they are put away
    static let whaleLong: Float = 0.92, planeLong: Float = 0.30
    private mutating func guests() {
        let L = PaperValley.whaleLong, D = PaperValley.planeLong
        let plane = draw(-D * 0.58, -D * 0.20, D * 0.56, D * 0.23) { PaperPlaces.plane($0, D) }
        hang(plane, .near, size: 0.52, nearer: 0.30, paper: PaperKind.plane.rawValue, tone: 0.1, move: .plane(0), casts: PaperSheet.close)
        hang(plane, .palm, nearer: 0.34, paper: PaperKind.plane.rawValue, move: .plane(1), casts: PaperSheet.near.rawValue)      // (from there its shadow reaches the terraces)
        let j = PaperPlaces.whaleJoints
        let eye = draw(-0.03 * L, -0.03 * L, 0.03 * L, 0.03 * L) { PaperPlaces.whaleEye($0, L) }
        for k in 0...j.count {
            let long = (k == 0 ? j[0] : k == j.count ? 0.24 : j[k] - j[k - 1]) + 0.06
            let c = draw(-long * L, -0.19 * L, 0.08 * L, 0.16 * L, fine: 0.7) { PaperPlaces.whaleSlice($0, k, L) }
            let s = hang(c, .clouds, nearer: 1.10 - 0.012 * Float(k), paper: PaperKind.whale.rawValue, solid: 0.6, move: .whale(k), lit: PaperSheet.far.rawValue)
            if k == 0 { hang(eye, .clouds, at: V2(-0.213, 0.001) * L, nearer: 1.095, paper: PaperSheet.front.rawValue, solid: 0, move: .whale(-2), on: s, lit: PaperSheet.far.rawValue) }
        }
        let fin = draw(-0.20 * L, -0.13 * L, 0.03 * L, 0.04 * L, fine: 0.7) { PaperPlaces.whaleFin($0, L) }
        hang(fin, .clouds, nearer: 1.13, paper: PaperKind.whale.rawValue, solid: 0, move: .whale(-1), lit: PaperSheet.far.rawValue)
    }

    // ---- the far ridges: folded card, light on one side of every fold
    private static func peak(_ pen: PaperPen, _ r: inout Rng, _ top: V2, _ left: Float, _ right: Float, _ foot: Float, _ tone: Float, lift: Float) {
        // a slope is a line that keeps changing its mind
        func slope(_ to: Float) -> [V2] {
            var p = [top]
            let n = 9, d = to - top.x
            for i in 1...n {
                let u = Float(i) / Float(n)
                p.append(V2(top.x + d * u, mixf(top.y, foot, powf(u, 0.82)) + r.range(-0.016, 0.016) * (1 - u) + (i % 2 == 0 ? 0.008 : -0.008)))
            }
            return p
        }
        let l = slope(left), rr = slope(right)
        let body = PaperPen.polygon(l.reversed() + rr + [V2(right, foot - 2), V2(left, foot - 2)])
        pen.lay(body, tone, lift: lift)
        // the ridge comes down from the top, bending; everything to its right lies in shade
        var ridge = [top], x = top.x
        let h = top.y - foot
        for i in 1...6 { x += r.range(-0.05, 0.075) * h * 2; ridge.append(V2(x, top.y - h * Float(i) / 6 * 1.05)) }
        pen.inside(body) {
            let shade = PaperPen.polygon(ridge + [V2(right, foot - 1), V2(right, top.y)])
            pen.shade(shade, from: top, -0.42, to: V2(top.x, foot), -0.10)
            for i in 1..<6 {       // spurs left and right of it, each with its own little shade
                let a = ridge[i], s: Float = i % 2 == 0 ? 1 : -1, w = h * r.range(0.35, 0.7), b = a + V2(s * w, -h * r.range(0.30, 0.46)), c = a + V2(s * w * 0.42, -h * 0.5)
                pen.shade(PaperPen.polygon([a, b, c]), from: a, s > 0 ? 0.24 : -0.26, to: b, 0)
                pen.score(PaperPen.through([a, (a + b) * 0.5 + V2(0, h * 0.03), b]), max(pen.texel * 2, 0.004), 0.5)
            }
            pen.score(PaperPen.through(ridge), max(pen.texel * 2, 0.005), 0.8)
        }
    }
    private mutating func mountains() {
        var r = rng(21)
        let j = { (a: Float) -> Float in r.range(-a, a) }
        let farPeaks = [(V2(-1.62, 0.52), Float(0.55)), (V2(-0.86, 0.60 + j(0.05)), 0.60), (V2(-0.30 + j(0.06), 0.46), 0.42), (V2(0.66 + j(0.06), 0.47), 0.44), (V2(1.18, 0.60 + j(0.05)), 0.6), (V2(1.75, 0.50), 0.5),
                        (V2(2.42, 0.43), 0.50), (V2(3.08, 0.57), 0.60), (V2(3.80, 0.40), 0.42), (V2(4.52, 0.61), 0.62), (V2(5.20, 0.47), 0.50), (V2(-5.62, 0.56), 0.56), (V2(-5.02, 0.45), 0.48), (V2(-4.30, 0.50), 0.50), (V2(-3.35, 0.43), 0.46), (V2(-2.78, 0.61), 0.58), (V2(-2.20, 0.46), 0.45)]
        let nearPeaks = [(V2(-1.30 + j(0.08), 0.58 + j(0.05)), Float(0.62)), (V2(-0.62 + j(0.05), 0.37), 0.46), (V2(0.92 + j(0.05), 0.38), 0.44), (V2(1.52 + j(0.06), 0.56 + j(0.05)), 0.62), (V2(-1.9, 0.42), 0.5),
                         (V2(2.36, 0.40), 0.50), (V2(3.22, 0.36), 0.44), (V2(4.75, 0.40), 0.48), (V2(5.45, 0.53), 0.60), (V2(-5.10, 0.38), 0.48), (V2(-4.55, 0.47), 0.50), (V2(-3.05, 0.37), 0.46), (V2(-2.45, 0.50), 0.55)]
        let foothills = [(Float(-5.4), Float(0.12)), (-4.6, 0.10), (-3.8, 0.01), (-3.0, 0.06), (-2.1, 0.12), (-1.2, 0.10), (-0.4, 0.05), (0.15, 0.0), (0.7, 0.06), (1.4, 0.11), (2.1, 0.14), (2.9, 0.10), (3.8, 0.0), (4.6, 0.07), (5.3, 0.13)]
        for (peaks, sheet, foot, fine) in [(farPeaks, PaperSheet.far, Float(0.10), Float(0.6)), (nearPeaks, .mountains, 0.0, 0.75)] {
            let seed = r.s &+ UInt64(sheet.rawValue)
            // the higher ones stand further back
            let list = peaks.sorted { $0.0.y > $1.0.y }, base = PaperValley.around(foothills.map { ($0.0, foot + $0.1) })
            land(sheet, foot - 0.05, 0.75, fine: fine, seed: seed) { pen, _, x0, x1 in
                for (i, (at, w)) in list.enumerated() {
                    for turn in [-PaperValley.ring, 0, PaperValley.ring] where at.x + turn + w * 1.1 > x0 - 0.1 && at.x + turn - w * 1.1 < x1 + 0.1 {
                        // (each has its own numbers, so both drawings that show a part of it show the same mountain)
                        var q = Rng(seed &+ UInt64(i) &* 7919), top = at
                        top.x += turn
                        PaperValley.peak(pen, &q, top, top.x - w * q.range(0.85, 1.1), top.x + w * q.range(0.85, 1.1), foot, 0.14 - 0.35 * Float(i) / Float(list.count), lift: 0.012)
                    }
                }
                pen.lay(PaperPen.land(PaperValley.within(base, x0, x1)), -0.12, lift: 0.012)
            }
        }
    }

    // ---- forest, paddy steps, tea
    private mutating func hills() {
        var r = rng(31)
        let s1 = r.s, s2 = r.s &+ 5, s3 = r.s &+ 9
        // every visit's hills roll a little differently
        var lay = rng(35)
        let roll = V4(lay.range(-0.07, 0.05), lay.range(-0.06, 0.05), lay.range(-0.10, 0.06), lay.range(-0.05, 0.10))
        func bump(_ x: Float, _ at: Float, _ wide: Float) -> Float { expf(-(x - at) * (x - at) / (wide * wide)) }
        // the wooded ridges that close the valley
        let ridge = PaperValley.around([(-5.7, 0.34), (-5.2, 0.31), (-4.75, 0.22), (-4.3, 0.10), (-3.85, 0.02), (-3.4, 0.07), (-2.95, 0.21), (-2.5, 0.32), (-2.1, 0.33), (-1.6, 0.36), (-1.1, 0.40), (-0.72, 0.31), (-0.36, 0.17), (-0.08, 0.05), (0.16, -0.01), (0.42, 0.02), (0.75, 0.15), (1.1, 0.27),
                                        (1.55, 0.38), (2.1, 0.42), (2.6, 0.36), (3.1, 0.24), (3.5, 0.11), (3.9, 0.02), (4.3, 0.05), (4.75, 0.18), (5.2, 0.30)]).map { $0 + V2(0, roll.x * bump($0.x, -1.0, 0.45) + roll.y * bump($0.x, 1.2, 0.5)) }
        land(.forest, -0.12, 0.62, fine: 0.85, seed: s1) { pen, q, x0, x1 in
            let ridge = PaperValley.within(ridge, x0, x1)
            for row in 0..<4 {
                let down = Float(row) * 0.055 + (row > 0 ? 0.02 : 0)
                let line = ridge.map { V2($0.x, $0.y - down - (row > 0 ? 0.015 * sinf($0.x * 5 + Float(row) * 2) : 0)) }
                pen.lay(PaperPen.land(line), 0.10 - Float(row) * 0.10, lift: 0.008)
                var x = x0 - 0.1 + q.next() * 0.03
                while x < x1 + 0.1 {
                    let s = q.range(0.017, 0.032), y = PaperValley.height(line, x)
                    if row == 0 && q.next() < 0.13 {
                        PaperPlants.smallPalm(pen, &q, from: V2(x, y - 0.02), to: V2(x + q.range(-0.02, 0.02), y + q.range(0.05, 0.085)), reach: q.range(0.045, 0.06), fronds: 9, tone: 0.1)
                    } else { PaperValley.bush(pen, &q, V2(x, y + s * 0.35), s, 0.16 - Float(row) * 0.10 + q.range(-0.12, 0.12)) }
                    x += s * q.range(1.1, 1.8)
                }
            }
        }

        // paddy steps on the right, water standing in some of them
        let steps = PaperValley.around([(-0.3, -0.42), (-0.02, -0.20), (0.18, -0.07), (0.42, 0.02), (0.72, 0.10), (1.05, 0.19), (1.45, 0.27), (2.1, 0.31), (2.6, 0.25), (3.0, 0.14), (3.35, 0.01), (3.7, -0.13), (4.0, -0.28), (4.25, -0.45)])
        land(.terraces, from: -0.25, to: 4.2, -0.40, 0.46, seed: s2) { pen, q, x0, x1 in
            let steps = PaperValley.within(steps, x0, x1)
            for x in stride(from: max(Float(0.34), x0 + 0.04), to: min(x1 + 0.1, 3.7), by: 0.12) {      // trees along the top
                let xx = x + q.range(-0.04, 0.04), y = PaperValley.height(steps, xx)
                if q.next() < 0.42 { PaperPlants.smallPalm(pen, &q, from: V2(xx, y - 0.03), to: V2(xx + q.range(-0.05, 0.05), y + q.range(0.10, 0.16)), reach: q.range(0.075, 0.10), fronds: 10, tone: 0.05) }
                else { PaperPlants.crown(pen, &q, at: V2(xx, y + 0.055), reach: q.range(0.042, 0.062), tone: q.range(-0.1, 0.15), lift: 0.004, trunk: 0.09) }
            }
            for k in 0..<9 {
                let d = Float(k) * 0.052 + 0.0016 * Float(k * k)
                let line = steps.map { V2($0.x, $0.y - d - 0.014 * sinf($0.x * (6 + Float(k % 3)) + Float(k) * 1.9) * min(1, Float(k) * 0.4)) }
                pen.lay(PaperPen.land(line), 0.16 - 0.045 * Float(k) + (k % 2 == 0 ? 0.05 : -0.05), lift: 0.007)
                // light comes through a slit under every other wall
                if k > 0 {
                    var x = x0 + (x0 < 0 ? q.range(0.05, 0.45) : q.range(0, 0.1))
                    while x < x1 {
                        let w = q.range(0.12, 0.42), part = line.filter { $0.x >= x && $0.x <= x + w }.map { $0 + V2(0, -0.0085) }
                        if part.count > 2 { pen.slit(PaperPen.through(part), 0.0036) }
                        x += w + q.range(0.02, 0.16)
                    }
                }
            }
        }

        // the tea hill on the left: row after row of clipped bushes following the slope
        // (and another one where the ends of the ring meet)
        let crest = PaperValley.around([(-3.75, -0.45), (-3.5, -0.30), (-3.2, -0.18), (-2.8, -0.09), (-2.45, 0.0), (-2.1, 0.10), (-1.72, 0.20), (-1.32, 0.275), (-0.98, 0.25), (-0.66, 0.14), (-0.38, 0.0), (-0.14, -0.11), (0.08, -0.17), (0.26, -0.27), (0.42, -0.42)]).map { $0 + V2(0, roll.z * bump($0.x, -1.35, 0.40) + roll.w * bump($0.x, -0.62, 0.22)) }
        let second = PaperPen.curve(PaperValley.pts([(4.0, -0.50), (4.2, -0.32), (4.5, -0.13), (4.85, 0.02), (5.25, 0.13), (5.7, 0.19), (6.15, 0.16), (6.6, 0.05), (7.0, -0.09), (7.3, -0.22), (7.6, -0.45)]), 140)
        for (n, (crest, from, to, trees)) in [(crest, Float(-3.7), Float(0.42), [(Float(-1.60), Float(0.15)), (-1.18, 0.12), (-0.86, 0.14), (-0.50, 0.10), (-2.25, 0.13), (-2.72, 0.11)]), (second, 4.05, 7.55, [(5.05, 0.13), (5.42, 0.11), (6.02, 0.14), (6.42, 0.12)])].enumerated() {
            if n == 1 && !wide { continue }
            land(.hill, from: from, to: to, -0.52, 0.50, seed: s3 &+ UInt64(n)) { pen, q, x0, x1 in
                let crest = PaperValley.within(crest, x0, x1)
                for (x, h) in trees where x > x0 && x < x1 {      // shade trees on top
                    let xx = x + q.range(-0.05, 0.05), y = PaperValley.height(crest, xx)
                    PaperPlants.crown(pen, &q, at: V2(xx, y + h * 0.75), reach: h * 0.46, tone: 0.1, lift: 0.005, trunk: h * 0.85)
                }
                for k in 0..<13 {
                    let kf = Float(k), d = kf * 0.040 + 0.0011 * kf * kf
                    let line = crest.map { p -> V2 in V2(p.x, p.y - d * (1 + 0.10 * sinf(p.x * 2.6 + 0.8)) - 0.012 * sinf(p.x * 4.2 + kf * 0.7) * min(1, kf * 0.3)) }
                    let row = PaperValley.bushes(line, &q, step: 0.030 + 0.0011 * kf, high: 0.0125 + 0.0005 * kf)
                    pen.lay(row, 0.18 - 0.036 * kf + (k % 2 == 0 ? 0.05 : -0.04), lift: 0.0075)
                    pen.score(PaperPen.through(line.map { $0 + V2(0, -0.010) }), 0.004, 0.45)
                    var x = x0 + q.range(-0.1, 0.2)
                    while x < x1 - 0.12 {
                        let w = q.range(0.14, 0.5), part = line.filter { $0.x >= x && $0.x <= x + w }.map { $0 + V2(0, -0.0235) }
                        if part.count > 2 && k < 12 { pen.slit(PaperPen.through(part), 0.0042) }
                        x += w + q.range(0.03, 0.2)
                    }
                }
            }
        }
    }

    // ---- the village on the right bank, and a second one further along
    private mutating func village() {
        var r = rng(41)
        let seed = r.s
        let bank = PaperPen.curve(PaperValley.pts([(0.02, -0.62), (0.12, -0.30), (0.21, -0.185), (0.33, -0.142), (0.56, -0.118), (0.80, -0.085), (1.05, -0.045), (1.35, -0.010), (2.1, 0.06), (2.5, 0.058), (2.9, 0.022), (3.2, -0.035), (3.48, -0.095), (3.70, -0.142), (3.85, -0.190), (3.95, -0.32), (4.02, -0.62)]).map { V2(right($0.x), $0.y) }, 210)
        func y(_ x: Float) -> Float { PaperValley.height(bank, x) }
        func house(_ x: Float, _ up: Float, _ w: Float, _ kind: Int) -> PaperPlaces.House { let x = right(x); return PaperPlaces.House(x, y(x) + up, wide: w, kind: kind) }
        var houses = [house(0.395, 0.012, 0.115, 2), house(0.605, 0.006, 0.235, 0), house(0.835, 0.020, 0.135, 1), house(1.045, 0.006, 0.205, 0), house(1.255, 0.014, 0.115, 2), house(1.46, 0.006, 0.20, 0)]
        if visit.pick(42, 2) == 1 { houses[1] = house(0.635, 0.006, 0.235, 0); houses[2] = house(0.845, 0.012, 0.12, 2); houses[3] = house(1.04, 0.018, 0.15, 1) }
        if tree < 2 { houses.removeLast(2) }      // (the palms' own ground: nothing stands behind their fronds)
        let palms = [(Float(0.49), Float(0.20), Float(0.105)), (0.735, 0.235, 0.115), (0.935, 0.20, 0.10), (1.17, 0.22, 0.115), (1.36, 0.19, 0.10), (1.60, 0.21, 0.11), (2.12, 0.20, 0.105), (2.36, 0.23, 0.115), (2.66, 0.20, 0.10), (2.93, 0.22, 0.11), (3.24, 0.20, 0.105), (3.46, 0.17, 0.09)]
        let stairs = right(0.50)
        land(.village, from: -0.1, to: 4.05, -0.60, 0.26, seed: seed) { pen, q, x0, x1 in
            let bank = PaperValley.within(bank, x0, x1), from = max(x0, stairs - 0.20), to = min(x1 - 0.05, 3.72)
            for (x, up, s) in palms where x > x0 && x < x1 {
                PaperPlants.smallPalm(pen, &q, from: V2(x, y(x) - 0.02), to: V2(x + q.range(-0.045, 0.045), y(x) + up), reach: s, fronds: 11, tone: -0.05)
            }
            for x in stride(from: from, to: to, by: 0.10) { let xx = x + q.range(-0.03, 0.03); PaperValley.bush(pen, &q, V2(xx, y(xx) + 0.016), q.range(0.022, 0.036), q.range(-0.15, 0.1)) }
            // garden beds stepping down to the river, each edge clipped into a hedge, light coming through between them
            for k in 0..<8 {
                let kf = Float(k), line = bank.map { p -> V2 in V2(p.x, p.y - kf * 0.046 - 0.0025 * kf * kf - 0.012 * sinf(p.x * 6 + kf * 1.7) * min(1, kf) - 0.05 * kf * smooth(0.5, 1.9, p.x) * 0.35) }
                if k > 0 && k % 2 == 1 { pen.lay(PaperValley.bushes(line, &q, step: 0.026 + 0.003 * kf, high: 0.012 + 0.0012 * kf), 0.24 - 0.08 * kf, lift: 0.012, dark: 0.8) } else { pen.lay(PaperPen.land(line), 0.10 - 0.08 * kf, lift: 0.013, dark: 0.8) }
                if k == 1 || k == 4 {      // a bed of young plants, row behind row
                    for row in 0..<3 {
                        var x: Float = max(stairs - 0.08, x0 + 0.01) + 0.02 * Float(row)
                        while x < x1 - 0.02 && x < 3.62 {
                            let y = PaperValley.height(line, x) - 0.014 - 0.0105 * Float(row)
                            for z: Float in [-1, 1] { pen.lay(PaperPen.leaf(V2(x, y), V2(x + z * 0.0085, y + 0.0105), 0.0028), 0.42 - 0.05 * kf, lift: 0.0022) }
                            x += 0.026
                        }
                    }
                }
                for _ in 0..<10 { let x = q.range(from, to); PaperPlants.grass(pen, &q, at: V2(x, PaperValley.height(line, x)), height: q.range(0.022, 0.042), blades: 5, wide: 0.005, tone: 0.12 - 0.07 * kf) }
                if k == 2 || k == 5 {      // trees standing between the beds
                    for x in k == 2 ? [Float(0.80), 1.20, 1.52, 1.78, 2.20, 2.58, 2.86, 3.30] : [1.02, 1.42, 1.68, 2.05, 2.42, 2.74, 3.10] where x > x0 && x < x1 {
                        let xx = x + q.range(-0.04, 0.04), y = PaperValley.height(line, xx)
                        if q.next() < 0.5 { PaperPlants.smallPalm(pen, &q, from: V2(xx, y - 0.03), to: V2(xx + q.range(-0.05, 0.03), y + q.range(0.12, 0.17)), reach: q.range(0.085, 0.105), fronds: 11, tone: -0.22 - 0.05 * kf) }
                        else { PaperPlants.crown(pen, &q, at: V2(xx, y + 0.062), reach: q.range(0.050, 0.070), tone: -0.12 - 0.05 * kf, lift: 0.005, trunk: 0.09) }
                    }
                }
            }
            for i in 0..<9 {      // steps down to the water
                let f = Float(i) / 8, w = 0.034 + 0.030 * f, p = x0 < 1 ? V2(stairs - 0.10 * f, y(stairs) - 0.012 - 0.115 * f) : V2(3.38 + 0.10 * f, y(3.38) - 0.012 - 0.115 * f)
                pen.lay(PaperPen.box(p.x - w, p.y - 0.010, p.x + w, p.y), 0.34 - 0.2 * f, lift: 0.005)
            }
        }
        var streets = [(houses, Float(0.95), Float(1))]
        if wide { streets.append(([house(2.27, 0.008, 0.20, 0), house(2.50, 0.014, 0.115, 2), house(2.75, 0.008, 0.235, 0)], 2.85, 0.6)) }
        for (list, mid, fine) in streets {
            let x0 = mid - 0.67, x1 = mid + 0.67, at = V2(mid, 0)
            let walls = draw(x0, -0.26, x1, 0.16, fine: fine, pin: at) { pen in for h in list { PaperPlaces.walls(pen, h) } }
            hang(walls, .village, at: at, nearer: 0.05, paper: PaperKind.walls.rawValue, solid: 0.9, lit: PaperSheet.close, casts: PaperSheet.close)
            let roofs = draw(x0, -0.22, x1, 0.24, fine: fine, pin: at) { pen in for h in list { PaperPlaces.roof(pen, h) } }
            hang(roofs, .village, at: at, nearer: 0.09, paper: PaperKind.roofs.rawValue, lit: PaperSheet.close, casts: PaperSheet.close)
            // tissue behind the windows
            let glass = draw(x0, -0.26, x1, 0.16, fine: 0.5 * fine, pin: at) { pen in
                for h in list { for w in h.windows { pen.paper(CGPath(rect: w.insetBy(dx: -0.006, dy: -0.006), transform: nil), 0.1); pen.smudge(V2(Float(w.midX), Float(w.minY)), Float(w.height) * 0.9, 0.5) } }
            }
            hang(glass, .village, at: at, nearer: 0.03, paper: PaperKind.windows.rawValue, solid: 0)
            for h in list { lights.append(PaperLight(at: h.at + V2(0, h.tall * 0.4), z: PaperSheet.village.z - 0.4, power: h.wide * -13)) }
        }
    }

    // ---- the river: strips of waves, one behind the other, with slits that let the light through
    /// `shore`: where the strip ends on its right (or its left), from the waterline down; the light behind it stops there too.
    private static func beyond(_ shore: [V2], _ aside: Float, left: Bool = false) -> CGMutablePath {
        let out: Float = left ? -1 : 1, far = 9 * out, first = V2(shore[0].x - 0.03 * out + aside, shore[0].y + 0.05)
        let p = PaperPen.through([first] + shore.map { $0 + V2(aside, 0) })
        for q in [V2(shore[shore.count - 1].x + aside, -3), V2(far, -3), V2(far, 3), V2(first.x, 3)] { p.addLine(to: paperPt(q)) }
        p.closeSubpath()
        return p
    }
    private static func waves(_ pen: PaperPen, _ r: inout Rng, _ s: Strip) {
        let p = CGMutablePath(), y = s.y, high = s.high
        // they come out even: a strip begins and ends in the trough between two waves, where the next one carries on
        var row: [V2] = [], sum: Float = 0
        while sum < s.x1 - s.x0 { row.append(V2(s.long * r.range(0.82, 1.2), high * r.range(0.75, 1.2))); sum += row[row.count - 1].x }
        let k = (s.x1 - s.x0) / sum
        var x = s.x0 - row[row.count - 1].x * k
        p.move(to: paperPt(V2(x, y)))
        for v in [row[row.count - 1]] + row + [row[0]] {      // each wave leans a little to the right, its tip curling over
            let w = v.x * k, h = v.y
            p.addCurve(to: paperPt(V2(x + w * 0.66, y + h)), control1: paperPt(V2(x + w * 0.24, y - h * 0.10)), control2: paperPt(V2(x + w * 0.46, y + h * 0.92)))
            p.addCurve(to: paperPt(V2(x + w, y)), control1: paperPt(V2(x + w * 0.76, y + h * 0.86)), control2: paperPt(V2(x + w * 0.80, y + h * 0.02)))
            x += w
        }
        p.addLine(to: paperPt(V2(x, -3))); p.addLine(to: paperPt(V2(s.x0 - 1, -3))); p.addLine(to: paperPt(V2(s.x0 - 1, y))); p.closeSubpath()
        pen.paper(p, 0.05)
        pen.inside(p) {
            pen.shade(PaperPen.box(s.x0 - 1, y - s.deep, s.x1 + 1, y + high), from: V2(0, y + high), 0.30, to: V2(0, y - s.deep), -0.30)
            var yy = y - high * 0.75
            while yy > y - s.deep {      // lens-shaped slits, longer and further apart lower down
                // (where a strip ends in the open its rows end raggedly: that shows while the sheets come up)
                let f = (y - yy) / s.deep, end = !s.shore.isEmpty ? shoreX(s.shore, yy) - s.long * 0.35 : s.goesOn.1 ? s.x1 - 0.004 : s.x1 - r.range(0.02, 0.24)
                var xx = !s.left.isEmpty ? shoreX(s.left, yy) + s.long * r.range(0.35, 0.6) : s.x0 + (s.goesOn.0 ? r.range(0.004, 0.05) : r.range(0.02, 0.24))
                while xx < s.x1 {
                    let w = s.long * r.range(0.35, 1.1) * (0.8 + 0.7 * f), t = high * (0.16 + 0.12 * f) * r.range(0.8, 1.2)
                    if r.next() > 0.16 && xx + w < end { pen.cut(PaperPen.leaf(V2(xx, yy), V2(xx + w, yy + high * r.range(-0.10, 0.10)), max(t, pen.texel * 1.3), bow: r.range(-0.03, 0.05), belly: 0.5)) }
                    xx += w + s.long * r.range(0.18, 0.6)
                }
                yy -= high * (0.62 + 0.5 * f)
            }
        }
        if !s.shore.isEmpty { pen.cut(beyond(s.shore, 0)) }
        if !s.left.isEmpty { pen.cut(beyond(s.left, 0, left: true)) }
    }
    /// The shore's x at height y.
    private static func shoreX(_ s: [V2], _ y: Float) -> Float {
        guard let i = s.firstIndex(where: { $0.y <= y }) else { return s[s.count - 1].x }
        guard i > 0 else { return s[0].x }
        let a = s[i - 1], b = s[i]
        return mixf(a.x, b.x, (a.y - y) / max(1e-5, a.y - b.y))
    }
    /// `goesOn`: whether another strip carries on from it on its left and on its right
    private struct Strip { var sheet: PaperSheet, near: Float, y: Float, x0: Float, x1: Float, long: Float, high: Float, deep: Float, shore: [V2] = [], left: [V2] = [], goesOn = (false, false) }
    private mutating func water() {
        var r = rng(51)
        let H = PaperValley.half, E = PaperValley.ring / 2, pts = PaperValley.pts
        var strips = [
            Strip(sheet: .terraces, near: 0.5, y: -0.060, x0: -0.34, x1: 0.62, long: 0.040, high: 0.0070, deep: 0.10),
            Strip(sheet: .village, near: 0.5, y: -0.165, x0: -0.50, x1: 0.86, long: 0.055, high: 0.0100, deep: 0.19, shore: pts([(0.29, -0.165), (0.345, -0.195), (0.46, -0.225), (0.59, -0.262), (0.68, -0.305), (0.80, -0.358)])),
            Strip(sheet: .spit, near: 0.35, y: -0.285, x0: -H, x1: 1.25, long: 0.075, high: 0.0140, deep: 0.21, shore: pts([(0.62, -0.285), (0.72, -0.315), (0.86, -0.350), (1.00, -0.392), (1.10, -0.435), (1.23, -0.497)]), goesOn: (true, false)),
            Strip(sheet: .near, near: 0.0, y: -0.400, x0: -H, x1: 1.70, long: 0.100, high: 0.0185, deep: 0.21, shore: pts([(1.05, -0.400), (1.17, -0.445), (1.34, -0.485), (1.50, -0.530), (1.62, -0.571), (1.69, -0.612)]), goesOn: (true, false)),
            Strip(sheet: .palmBack, near: 0.0, y: -0.535, x0: -H, x1: H, long: 0.128, high: 0.0240, deep: 0.19, goesOn: (true, true)),
            Strip(sheet: .bank, near: 0.25, y: -0.680, x0: -H, x1: H, long: 0.160, high: 0.0300, deep: 0.21, goesOn: (true, true))]
        for i in 0..<4 { strips[i].shore = strips[i].shore.map { V2(right($0.x), $0.y) } }
        strips[1].x1 += 0.12
        let middle = strips
        if wide {      // the river comes round behind the second village and opens into a bay on the other side
            func more(_ i: Int, _ x0: Float, _ x1: Float, shore: [(Float, Float)] = [], left: [(Float, Float)] = [], _ goesOn: (Bool, Bool) = (false, false)) {
                var s = middle[i]
                s.x0 = x0; s.x1 = x1; s.shore = pts(shore); s.left = pts(left); s.goesOn = goesOn
                strips.append(s)
            }
            more(0, 3.55, 4.75); more(0, -4.55, -3.05)
            more(1, 3.30, 5.00, shore: [(4.60, -0.165), (4.66, -0.195), (4.76, -0.225), (4.86, -0.262), (4.93, -0.305), (4.98, -0.358)], left: [(3.80, -0.165), (3.75, -0.195), (3.64, -0.225), (3.52, -0.262), (3.44, -0.305), (3.32, -0.358)])
            more(1, -4.55, -2.95, shore: [(-3.42, -0.165), (-3.36, -0.195), (-3.25, -0.225), (-3.13, -0.262), (-3.05, -0.305), (-2.97, -0.358)], left: [(-4.08, -0.165), (-4.14, -0.195), (-4.24, -0.225), (-4.36, -0.262), (-4.44, -0.305), (-4.52, -0.358)])
            more(2, 2.86, E, left: [(3.56, -0.285), (3.45, -0.315), (3.30, -0.350), (3.14, -0.392), (3.02, -0.435), (2.88, -0.497)], (false, true)); more(2, -E, -H, (true, true))
            more(3, 2.30, E, left: [(3.10, -0.400), (2.95, -0.445), (2.76, -0.485), (2.58, -0.530), (2.42, -0.571), (2.32, -0.612)], (false, true)); more(3, -E, -H, (true, true))
            for i in 4...5 { more(i, H, E, (true, true)); more(i, -E, -H, (true, true)) }
        }
        for (i, s) in strips.enumerated() {
            let seed = r.s &+ UInt64(i * 7), side = i >= middle.count, fine: Float = side ? 0.49 : 1, at = V2((s.x0 + s.x1) / 2, 0)
            let row = Float(middle.firstIndex { $0.sheet == s.sheet } ?? 0), near = side ? s.near - 0.003 : s.near
            let c = draw(s.x0 - (side ? 0.006 : 0), s.y - s.deep, s.x1 + (side ? 0.006 : 0), s.y + s.high * 1.4, sheet: true, fine: fine, pin: at) { pen in var q = Rng(seed); PaperValley.waves(pen, &q, s) }
            hang(c, s.sheet, at: at, nearer: near, tone: 0.1, move: .rock(V2(0.0045 + 0.0016 * row, 0.0016 + 0.0007 * row), 7.5 + Float(Int(row) % 3) * 1.6))
            // the light on the water: tissue behind the slits
            let t = draw(s.x0 + (s.goesOn.0 ? 0 : 0.02), s.y - s.deep, s.x1 - (s.goesOn.1 ? 0 : 0.02), s.y - s.high * 0.4, sheet: true, fine: 0.2, pin: at) { pen in
                pen.paper(PaperPen.box(-9, -9, 9, 9))
                if !s.shore.isEmpty { pen.cut(PaperValley.beyond(s.shore, -0.02 - s.long * 0.35)) }
                if !s.left.isEmpty { pen.cut(PaperValley.beyond(s.left, 0.02 + s.long * 0.35, left: true)) }
            }
            hang(t, s.sheet, at: at, nearer: near - 0.12, paper: PaperKind.glitter.rawValue, solid: 0)
        }
        // the houseboat
        let L: Float = 0.40
        let hull = draw(-L * 0.6, -L * 0.07, L * 0.6, L * 0.22) { PaperPlaces.boatHull($0, L) }, house = draw(-L * 0.45, -0.02, L * 0.48, L * 0.30) { PaperPlaces.boatHouse($0, L) }
        let glass = draw(-L * 0.4, 0, L * 0.3, L * 0.15, fine: 0.5) { $0.paper(PaperPlaces.boatWindows(L), 0) }
        let boat = hang(hull, .spit, nearer: 0.62, paper: PaperKind.boat.rawValue, tone: -0.35, move: .boat, lit: PaperSheet.close, casts: PaperSheet.close)
        hang(house, .spit, nearer: 0.58, paper: PaperKind.boat.rawValue, on: boat, lit: PaperSheet.close, casts: PaperSheet.close)
        hang(glass, .spit, nearer: 0.56, paper: PaperKind.windows.rawValue, solid: 0, on: boat)
        lights.append(PaperLight(at: V2(-0.02, 0.05), z: PaperSheet.spit.z - 0.9, power: 0.8, on: boat))
    }

    // ---- on the far shore: a big fishing net on poles, and reeds where the land meets the water
    private mutating func shore() {
        var r = rng(56)
        let S: Float = 0.27
        let net = draw(-S * 1.26, -S * 0.06, S * 0.50, S * 0.98) { PaperPlaces.net($0, S) }
        for (x, y, flip) in [(right(0.80), Float(-0.338), false), (3.36, -0.332, true), (-2.93, -0.300, false)] where wide || abs(x) < 2 {
            hang(net, .spit, at: V2(x, y), flip: flip, nearer: 0.30, tone: -0.95, move: .sway(0.006, 0.7), lit: PaperSheet.close, casts: PaperSheet.close)
        }
        let seed = r.s
        let reeds = draw(-0.09, -0.02, 0.09, 0.15) { pen in
            var q = Rng(seed)
            PaperPlants.grass(pen, &q, at: V2(0, 0), height: 0.12, blades: 9, wide: 0.0085, lean: 0.05)
            for x in [Float(-0.018), 0.012, 0.030] {      // bulrushes
                let t = V2(x * 2.1, 0.115 + q.range(-0.015, 0.02))
                pen.strip(PaperPen.through([V2(x, 0), V2(x * 1.4, 0.06), t]), 0.0034, 0)
                pen.paper(PaperPen.lobe(t + V2(0, -0.022), t + V2(0.001, 0.004), 0.0042), -0.3)
            }
        }
        for (sheet, near, x, y, k) in [(PaperSheet.village, Float(0.52), Float(0.385), Float(-0.212), Float(0.42)), (.spit, 0.37, 0.735, -0.325, 0.60), (.spit, 0.37, 0.985, -0.398, 0.66), (.spit, 0.37, 1.04, -0.412, 0.5),
                                       (.near, 0.02, 1.21, -0.462, 0.82), (.near, 0.02, 1.40, -0.505, 0.92), (.near, 0.02, 1.47, -0.528, 0.7),
                                       (.spit, 0.37, 3.46, -0.320, 0.62), (.spit, 0.37, 3.20, -0.380, 0.55), (.near, 0.02, 2.90, -0.460, 0.85), (.near, 0.02, 2.68, -0.508, 0.94), (.near, 0.02, 2.60, -0.528, 0.7), (.village, 0.52, 4.66, -0.200, 0.42), (.village, 0.52, -3.32, -0.212, 0.44)] where wide || abs(x) < PaperValley.half {
            hang(reeds, sheet, at: V2(x < 2 ? right(x) : x, y), size: k, flip: r.next() < 0.5, nearer: near, tone: r.range(-0.12, 0.05), move: .sway(0.035, r.range(1.0, 1.6)), lit: PaperSheet.close, casts: PaperSheet.close)
        }
    }

    // ---- the spit of land on the left with its leaning palms
    private mutating func spit() {
        var r = rng(61)
        let seed = r.s
        let line = PaperPen.curve(PaperValley.pts([(-3.36, -0.62), (-3.32, -0.44), (-3.22, -0.345), (-3.0, -0.275), (-2.7, -0.215), (-2.4, -0.175), (-2.1, -0.16), (-1.5, -0.20), (-0.95, -0.245), (-0.55, -0.275), (-0.25, -0.30), (-0.05, -0.335), (0.045, -0.385), (0.075, -0.45), (0.08, -0.6)]).map { V2(left($0.x), $0.y) }, 170)
        let tip = left(0)
        land(.spit, from: -3.5, to: 0.26, -0.60, -0.05, seed: seed) { pen, q, x0, x1 in
            let line = PaperValley.within(line, x0, x1), low = max(-3.05, x0 + 0.1)
            for x in stride(from: low, to: min(-0.45, x1 - 0.02), by: 0.13) { let xx = x + q.range(-0.04, 0.04); PaperValley.bush(pen, &q, V2(xx, PaperValley.height(line, xx) + 0.02), q.range(0.03, 0.05), q.range(-0.1, 0.1)) }
            for k in 0..<4 {
                let l = line.map { V2($0.x - Float(k) * 0.05, $0.y - Float(k) * 0.055) }
                pen.lay(PaperPen.land(l), 0.08 - 0.12 * Float(k), lift: 0.009)
                for _ in 0..<24 { let x = q.range(low, min(tip, x1) - Float(k) * 0.05); PaperPlants.grass(pen, &q, at: V2(x, PaperValley.height(l, x)), height: q.range(0.03, 0.055), blades: 6, wide: 0.0055, tone: 0.08 - 0.1 * Float(k)) }
            }
        }
        if wide || river == 1 {      // a low islet, seen from more than one side
            let shore = PaperPen.curve(PaperValley.pts([(-0.50, -0.70), (-0.48, -0.42), (-0.36, -0.335), (-0.12, -0.300), (0.14, -0.296), (0.34, -0.330), (0.45, -0.42), (0.47, -0.70)]), 50)
            let isle = draw(-0.52, -0.60, 0.50, -0.20, sheet: true, fine: 0.6) { pen in
                var q = Rng(seed &+ 77)
                for x in stride(from: Float(-0.34), to: 0.34, by: 0.11) { let xx = x + q.range(-0.03, 0.03); PaperValley.bush(pen, &q, V2(xx, PaperValley.height(shore, xx) + 0.016), q.range(0.026, 0.044), q.range(-0.1, 0.1)) }
                for k in 0..<3 {
                    let l = shore.map { V2($0.x, $0.y - Float(k) * 0.05) }
                    pen.lay(PaperPen.land(l), 0.08 - 0.12 * Float(k), lift: 0.009)
                    for _ in 0..<12 { let x = q.range(-0.42, 0.40); PaperPlants.grass(pen, &q, at: V2(x, PaperValley.height(l, x)), height: q.range(0.03, 0.05), blades: 6, wide: 0.0055, tone: 0.08 - 0.1 * Float(k)) }
                }
            }
            if river == 1 { hang(isle, .spit, at: V2(0.13, -0.075), size: 0.60, nearer: 0.01) }
            if wide { hang(isle, .spit, at: V2(4.86, 0.055), nearer: 0.01); hang(isle, .spit, at: V2(-4.72, 0.045), flip: true, nearer: 0.01) }
        }
        // rooted in the sand, leaning out over the water
        let groves: [[(Float, V2, Float)]] = [[(-0.36, V2(-0.03, 0.40), 0.185), (-0.25, V2(0.13, 0.52), 0.215), (-0.12, V2(0.15, 0.33), 0.165)],
                                              [(-0.30, V2(0.24, 0.36), 0.180), (-0.16, V2(0.06, 0.58), 0.225)],
                                              [(-0.46, V2(-0.05, 0.50), 0.200), (-0.31, V2(0.05, 0.31), 0.150), (-0.20, V2(0.10, 0.62), 0.205), (-0.08, V2(0.16, 0.37), 0.160)]]
        for (i, (x, top, reach)) in groves[visit.pick(43, 3)].enumerated() {
            let t = top * r.range(0.94, 1.08), s = r.s &+ UInt64(i)
            let c = draw(-0.26, -0.06, 0.42, t.y + reach * 1.05) { pen in var q = Rng(s); PaperPlants.smallPalm(pen, &q, from: V2(0, -0.05), to: t, reach: reach, fronds: 13, wide: 0.013) }
            let x = left(x)
            hang(c, .spit, at: V2(x, PaperValley.height(line, x) - 0.01), nearer: -0.05 + 0.04 * Float(i), tone: -0.08, move: .sway(0.011, 0.9 + 0.13 * Float(i)))
            if river == 1, i < 2 { hang(c, .spit, at: V2(0.08 + 0.11 * Float(i), -0.262), size: 0.62 - 0.14 * Float(i), flip: i == 0, nearer: 0.03, tone: -0.02, move: .sway(0.013, 1.0 + 0.2 * Float(i))) }
            guard wide else { continue }      // the same trees lean the other way further along
            for (at, k) in [(V2(4.62 + 0.17 * Float(i), -0.255), Float(0.94 - 0.10 * Float(i))), (V2(-2.42 - 0.20 * Float(i), PaperValley.height(line, -2.42 - 0.20 * Float(i)) - 0.01), 0.90), (V2(-4.86 + 0.16 * Float(i), -0.260), 0.80)] where i < 2 || at.x > 0 {
                hang(c, .spit, at: at, size: k, flip: at.x < 0, nearer: 0.02 + 0.04 * Float(i), tone: -0.08, move: .sway(0.011, 0.86 + 0.15 * Float(i)))
            }
        }
    }

    // ---- the tall coconut palm on the right
    private mutating func palm() {
        var r = rng(71)
        let seed = r.s
        let ground = PaperPen.curve(PaperValley.pts([(0.62, -1.15), (0.80, -0.96), (1.05, -0.80), (1.32, -0.70), (1.62, -0.625), (2.1, -0.55), (2.5, -0.535), (2.9, -0.60), (3.25, -0.74), (3.5, -0.92), (3.7, -1.15)]), 110)
        land(.palm, from: 0.62, to: 3.65, -1.0, -0.40, seed: seed) { pen, q, x0, x1 in
            let ground = PaperValley.within(ground, x0, x1)
            for k in 0..<3 {
                let l = ground.map { V2($0.x, $0.y - Float(k) * 0.085) }
                pen.lay(PaperPen.land(l), 0.05 - 0.13 * Float(k), lift: 0.011)
                for _ in 0..<16 { let x = q.range(max(0.8, x0), min(3.45, x1)); PaperPlants.grass(pen, &q, at: V2(x, PaperValley.height(l, x)), height: q.range(0.05, 0.10), blades: 7, wide: 0.0085, tone: 0.05 - 0.1 * Float(k)) }
            }
        }
        // one tall palm, or a pair further out that leaves the valley open; on some visits a branch hangs in there instead (front)
        typealias Stand = (foot: V2, size: Float, flip: Bool)
        var stands: [Stand] = [[(V2(1.82, -0.67), 1, false)], [(V2(1.78, -0.68), 0.95, false), (V2(1.90, -0.70), 0.62, false)], []][tree]
        if wide { stands += [(V2(3.20, -0.74), 0.94, true), (V2(-5.12, -0.66), 0.88, true)] }
        guard !stands.isEmpty else { return }
        let top = [V2(-0.34, 1.31), V2(-0.28, 1.30), V2(-0.34, 1.22)][tree] + V2(r.range(-0.05, 0.05), r.range(-0.05, 0.04))      // the crown, from the foot
        let trunk = draw(-0.62, -0.05, 0.10, top.y + 0.04) { pen in
            var q = Rng(seed &+ 3)
            PaperPlants.palmTrunk(pen, &q, [V2(0.02, -0.06), V2(0.0, 0.10), V2(top.x * 0.18, top.y * 0.36), V2(top.x * 0.55, top.y * 0.72), top], 0.066, 0.034, rings: 34)
        }
        var fronds: [Int] = []
        for i in 0..<3 {
            let s = r.s &+ UInt64(i * 31), L = [Float(0.64), 0.60, 0.56][i], bend = [Float(1.05), 1.35, 0.75][i]
            fronds.append(draw(-0.02, -0.52, L * 1.03, 0.17) { pen in var q = Rng(s); PaperPlants.palmFrond(pen, &q, length: L, droop: bend, leaf: L * 0.275, pairs: 27, wide: 0.0076) })
        }
        let nuts = draw(-0.07, -0.08, 0.07, 0.04) { pen in var q = Rng(5); PaperPlants.coconuts(pen, &q, at: V2(), size: 0.034) }
        for (n, stand) in stands.enumerated() {
            let t = hang(trunk, .palm, at: stand.foot, size: stand.size, flip: stand.flip, nearer: -0.06 * Float(n), move: .sway(0.004, 0.62)), top = top * V2(stand.flip ? -stand.size : stand.size, stand.size)
            // an older ring behind, a younger one in front; the straight-up ones stand between
            let back: [Float] = [1.75, 0.95, 0.42, 0.02, -0.42, -1.0, 2.35, 2.85, 3.25, 3.62, 4.15], front: [Float] = [1.30, 0.70, 0.20, -0.22, -0.70, 2.05, 2.62, 3.05, 3.44, 3.90]
            for (ring, sheet) in [(back, PaperSheet.palmBack), (front, .palm)] {
                for (i, a0) in ring.enumerated() {
                    let a = a0 + r.range(-0.07, 0.07), left = cosf(a) < 0, k = r.range(0.90, 1.06) * (sinf(a) < -0.5 ? 0.80 : 1)
                    if stand.size < 0.7, sheet == .palmBack, i % 2 == 0 { continue }      // the small one is thinner: fronds over fronds cost the most here
                    hang(fronds[(i + ring.count) % 3], sheet, at: top, angle: left ? a - .pi : a, size: k * stand.size, flip: left, nearer: 0.02 + 0.006 * Float(i) - 0.10 * Float(n), tone: r.range(-0.12, 0.12) + (ring.count == 11 ? -0.05 : 0.08),
                         move: .sway(0.035, r.range(1.0, 1.5)), on: t)
                }
            }
            hang(nuts, .palm, at: top, size: stand.size, nearer: 0.10 - 0.10 * Float(n), tone: -0.1, on: t)
        }
    }

    // ---- the bank behind the mascot, on the left: a banana plant and ferns
    private mutating func bank() {
        var r = rng(81)
        let seed = r.s
        let line = PaperPen.curve(PaperValley.pts([(-3.68, -1.05), (-3.48, -0.74), (-3.22, -0.50), (-2.95, -0.33), (-2.62, -0.195), (-2.35, -0.115), (-2.1, -0.08), (-1.7, -0.13), (-1.38, -0.21), (-1.12, -0.33), (-0.92, -0.47), (-0.70, -0.66), (-0.5, -0.9)]), 120)
        // (and a headland where the ends of the ring meet)
        let head = PaperPen.curve(PaperValley.pts([(4.34, -1.05), (4.52, -0.80), (4.78, -0.58), (5.08, -0.42), (5.42, -0.33), (5.8, -0.31), (6.15, -0.37), (6.45, -0.50), (6.70, -0.72), (6.92, -1.05)]), 90)
        for (n, (line, from, to)) in [(line, Float(-3.55), Float(-0.55)), (head, 4.4, 6.85)].enumerated() where n == 0 || wide {
            land(.bank, from: from, to: to, -0.75, 0.0, seed: seed &+ UInt64(n * 5)) { pen, q, x0, x1 in
                let line = PaperValley.within(line, x0, x1), low = x0 + (x0 == from ? 0.3 : 0.05), high = x1 - (x1 == to ? 0.3 : 0)
                for k in 0..<3 {
                    let l = line.map { V2($0.x - Float(k) * 0.04, $0.y - Float(k) * 0.08) }
                    pen.lay(PaperPen.land(l), 0.05 - 0.12 * Float(k), lift: 0.011)
                    for _ in 0..<14 { let x = q.range(low, high); PaperPlants.grass(pen, &q, at: V2(x, PaperValley.height(l, x)), height: q.range(0.05, 0.10), blades: 7, wide: 0.0085, tone: 0.05 - 0.1 * Float(k)) }
                }
            }
        }
        var leaves: [Int] = []
        for i in 0..<2 { let s = r.s &+ UInt64(i * 17), L = [Float(0.78), 0.62][i]; leaves.append(draw(-0.02, -0.46, L * 1.01, 0.14) { pen in var q = Rng(s); PaperPlants.bananaLeaf(pen, &q, length: L, droop: 0.95 + 0.3 * Float(i), wide: L * 0.135, tears: 11) }) }
        for (root, list) in [(V2(-1.50, -0.20), [Float(1.95), 1.05, 2.55, 0.62, 1.50]), (V2(5.20, -0.42), [2.05, 1.20, 2.62, 0.75, 1.62])] where root.x < 0 || wide { for (i, a) in list.enumerated() {
            let left = cosf(a) < 0
            hang(leaves[i % 2], .bank, at: root + V2(0.02 * Float(i - 2), 0.02), angle: left ? a - .pi : a, size: r.range(0.92, 1.08), flip: left, nearer: 0.02 + 0.012 * Float(i), tone: r.range(-0.1, 0.1), move: .sway(0.03, r.range(0.8, 1.1)))
        } }
        let fern = draw(-0.02, -0.40, 0.62, 0.16) { pen in var q = Rng(seed &+ 9); PaperPlants.fern(pen, &q, length: 0.60, droop: 1.05, spread: 0.145, pairs: 21) }
        for root in [V2(-1.17, -0.33), V2(-2.86, -0.32), V2(4.82, -0.56), V2(-5.02, -0.52)] where root.x == -1.17 || wide { for (i, a) in [Float(2.5), 0.45, 1.95, 0.95, 1.4].enumerated() {
            let left = cosf(a) < 0
            hang(fern, .bank, at: root, angle: left ? a - .pi : a, size: r.range(0.72, 0.95), flip: left, nearer: 0.10 + 0.01 * Float(i), tone: r.range(-0.08, 0.12), move: .sway(0.03, r.range(1.1, 1.5)))
        } }
    }

    // ---- the first sheet, with the mascot's seat
    /// where the mascot sits (the middle of its bottom)
    static let seat = V2(-0.62, -0.440)
    private mutating func ledge() {
        var r = rng(91)
        let seed = r.s
        let crest = PaperValley.around([(-5.5, -0.50), (-5.0, -0.57), (-4.5, -0.72), (-4.0, -0.80), (-3.5, -0.74), (-3.0, -0.56), (-2.55, -0.36), (-2.1, -0.24), (-1.6, -0.30), (-1.2, -0.385), (-0.93, -0.428), (-0.62, -0.436), (-0.34, -0.445), (-0.10, -0.50), (0.18, -0.605), (0.52, -0.735), (0.90, -0.825), (1.25, -0.84), (1.6, -0.79),
                                        (2.1, -0.70), (2.6, -0.615), (3.05, -0.60), (3.5, -0.68), (4.0, -0.79), (4.5, -0.79), (5.0, -0.67), (5.5, -0.53)])
        land(.ledge, -1.0, -0.13, seed: seed) { pen, q, x0, x1 in
            let crest = PaperValley.within(crest, x0, x1)
            func tufts(_ line: [V2], _ n: Int, _ h: ClosedRange<Float>, _ tone: Float, clear: Bool) {
                for _ in 0..<n {
                    let x = q.range(x0 + 0.05, x1 - 0.05)
                    if clear && x > -0.94 && x < -0.30 { continue }       // the mascot sits here
                    PaperPlants.grass(pen, &q, at: V2(x, PaperValley.height(line, x)), height: q.range(h.lowerBound, h.upperBound), blades: 7, wide: 0.0095, tone: tone)
                }
            }
            tufts(crest, 46, 0.045...0.115, 0.05, clear: true)
            for x in [Float(-0.90), -0.33, -0.27] where x > x0 && x < x1 { PaperPlants.grass(pen, &q, at: V2(x, PaperValley.height(crest, x)), height: 0.045, blades: 5, wide: 0.0085, tone: 0.05) }
            pen.lay(PaperPen.land(crest), 0.06, lift: 0.012)
            for k in 1..<5 {      // what grows in front of it, sheet on sheet
                let kf = Float(k), l = crest.map { V2($0.x, $0.y - 0.105 * kf - 0.03 * sinf($0.x * (2.4 + 0.5 * kf) + kf * 1.7)) }
                tufts(l, 40, 0.05...0.12, 0.10 - 0.11 * kf, clear: false)
                pen.lay(PaperPen.land(l), 0.06 - 0.10 * kf, lift: 0.024, dark: 0.75)
                // fallen leaves and stems pressed into the card
                for _ in 0..<26 {
                    let x = q.range(x0 + 0.05, x1 - 0.05), p = V2(x, PaperValley.height(l, x) - q.range(0.02, 0.09)), a = q.range(-0.5, 0.5) + (q.next() < 0.5 ? 0 : .pi), n = 4, long = q.range(0.05, 0.09)
                    let stem = [p, p + paperTurn(V2(long * 0.5, long * 0.06), a), p + paperTurn(V2(long, 0), a)]
                    pen.score(PaperPen.through(stem), 0.0036, 0.7)
                    for i in 0..<n { for z: Float in [-1, 1] { let c = PaperPen.along(PaperPen.curve(stem, 12), (Float(i) + 0.7) / Float(n)); let leaf = PaperPen.leaf(c.at, c.at + paperTurn(c.dir, z * 0.8) * long * 0.30, long * 0.055); pen.score(leaf, 0.0030, 0.6) } }
                }
            }
        }
        // a leaf over the edge for the mascot to sit on, and a little grass before its corners
        let s0 = r.s &+ 3, pad = draw(-0.36, -0.13, 0.36, 0.05) { pen in var q = Rng(s0); PaperPlants.pad(pen, &q, wide: 0.315) }
        hang(pad, .ledge, at: PaperValley.seat, nearer: 0.06, paper: PaperSheet.bank.rawValue, solid: 0.30, move: .pad, lit: PaperSheet.front.rawValue, casts: PaperSheet.front.rawValue)
        let blades = draw(-0.06, -0.02, 0.06, 0.11) { pen in var q = Rng(s0 &+ 1); PaperPlants.grass(pen, &q, at: V2(0, -0.01), height: 0.078, blades: 8, wide: 0.0085, lean: 0.02) }
        for (x, y, k) in [(Float(-0.300), Float(-0.050), Float(0.95)), (0.305, -0.055, 0.72)] {
            hang(blades, .ledge, at: PaperValley.seat + V2(x, y), size: k, flip: x > 0, nearer: 0.48, tone: 0.10, solid: 0, move: .sway(0.05, 1.3))
        }
        // frangipani fallen on the edge
        let flower = draw(-0.05, -0.05, 0.05, 0.05) { PaperPlants.blossom($0, at: V2(), size: 0.040, turn: 0.4) }
        for (x, y, k, a) in [(Float(-0.245), Float(-0.455), Float(0.80), Float(0.3)), (-0.175, -0.492, 0.62, 1.1), (-0.985, -0.418, 0.70, 0.8), (3.22, -0.625, 0.80, 0.5), (3.31, -0.655, 0.60, 1.2), (-5.05, -0.565, 0.78, 0.2), (-2.72, -0.44, 0.66, 0.9)] where wide || abs(x) < PaperValley.half {
            hang(flower, .ledge, at: V2(x, y), angle: a, size: k, nearer: 0.06, paper: PaperKind.blossom.rawValue)
        }
        // taro below the edge, each leaf nodding on its stalk
        let s1 = r.s &+ 7, taro = draw(-0.13, -0.17, 0.13, 0.13) { pen in var q = Rng(s1); PaperPlants.taro(pen, &q, size: 0.24) }
        for from in wide ? [V2(), V2(3.02, 0.03), V2(-4.02, -0.02)] : [V2()] { for (i, (x, y, k, a)) in [(Float(0.02), Float(-0.735), Float(1.00), Float(0.42)), (-0.17, -0.80, 1.12, -0.30), (0.22, -0.835, 0.92, 0.75), (-0.02, -0.90, 1.18, 0.10), (-0.36, -0.90, 0.95, -0.62), (0.42, -0.93, 0.86, 0.52)].enumerated() {
            hang(taro, .ledge, at: V2(x, y) + from, angle: a + r.range(-0.12, 0.12), size: k, nearer: 0.08 + 0.022 * Float(i), tone: -0.06 - 0.08 * Float(i % 3), move: .sway(0.035, r.range(0.8, 1.3)))
        } }
        for (x, y, k, a) in [(Float(0.115), Float(-0.79), Float(0.95), Float(0.2)), (-0.085, -0.835, 0.75, 0.9), (0.30, -0.90, 0.8, 1.7), (3.14, -0.76, 0.9, 0.6), (2.92, -0.83, 0.7, 0.1), (-3.92, -0.82, 0.92, 1.0), (-4.16, -0.88, 0.76, 0.3)] where wide || abs(x) < PaperValley.half {
            hang(flower, .ledge, at: V2(x, y), angle: a, size: k, nearer: 0.225, paper: PaperKind.blossom.rawValue, tone: -0.1)
        }
    }

    // ---- nearest of all: leaves round the edge of the picture
    private mutating func front() {
        var r = rng(101)
        let s = r.s
        let lady = draw(-0.02, -0.52, 0.98, 0.26) { pen in var q = Rng(s); PaperPlants.fern(pen, &q, length: 0.96, droop: 0.95, spread: 0.225, pairs: 24) }
        let sword = draw(-0.02, -0.52, 0.92, 0.22) { pen in var q = Rng(s &+ 3); PaperPlants.swordFern(pen, &q, length: 0.90, droop: 1.0, spread: 0.165, pairs: 29) }
        let split = draw(-0.46, -0.27, 0.46, 0.27) { pen in var q = Rng(s &+ 5); PaperPlants.monstera(pen, &q, size: 0.44) }
        let long = draw(-0.02, -0.48, 0.84, 0.16) { pen in var q = Rng(s &+ 7); PaperPlants.bananaLeaf(pen, &q, length: 0.82, droop: 1.0, wide: 0.115, tears: 10) }
        func leaf(_ me: inout PaperValley, _ c: Int, _ p: V2, _ a: Float, _ k: Float, _ z: Float, _ tone: Float = 0) {
            let left = cosf(a) < 0
            let i = me.hang(c, .front, at: p, angle: left ? a - .pi : a, size: k, flip: left, nearer: z, tone: tone + r.range(-0.06, 0.06), move: .sway(0.028, r.range(0.7, 1.1)))
            me.parts[i].frame = p.y > 0
        }
        // bottom left
        for (i, a) in [Float(2.45), 1.95, 0.30, 1.50, 0.68, 1.08].enumerated() { leaf(&self, i % 2 == 0 ? lady : sword, V2(-1.62 + 0.03 * Float(i), -1.10), a, r.range(0.80, 0.98), 0.01 * Float(i)) }
        leaf(&self, split, V2(-1.02, -0.93), 0.95, 0.92, 0.09, 0.08); leaf(&self, split, V2(-0.72, -1.02), 0.42, 0.78, 0.11, -0.05)
        // bottom right
        for (i, a) in [Float(0.95), 1.50, 2.62, 2.05].enumerated() { leaf(&self, i % 2 == 0 ? long : lady, V2(1.60 + 0.03 * Float(i), -1.16), a, r.range(0.76, 0.92), 0.01 * Float(i)) }
        leaf(&self, split, V2(1.10, -0.98), 2.2, 0.86, 0.09, 0.08); leaf(&self, sword, V2(0.86, -1.14), 2.45, 0.62, 0.06)

        if wide {      // and where the other screens' corners are; on a very wide one they stand in for the edge of the picture
            for (x, list) in [(Float(5.62), [Float(2.55), 2.05, 1.55, 1.05, 0.55]), (-2.62, [2.35, 1.15, 1.75]), (2.72, [0.62, 1.95, 1.25])] {
                for (i, a) in list.enumerated() { leaf(&self, [lady, sword, long][(i + (x > 5 ? 0 : 2)) % 3], V2(x + 0.03 * Float(i), -1.14), a, r.range(0.74, 0.92), 0.01 * Float(i)) }
            }
            for (x, a) in [(Float(4.90), Float(2.2)), (-5.05, 0.9), (2.28, 0.8), (-2.30, 2.0)] { leaf(&self, split, V2(x, -0.99), a, 0.84, 0.09, 0.04) }
            for (i, a) in [Float(-0.20), -2.95, -0.62, -2.52, -1.10, -2.06, -1.57].enumerated() { leaf(&self, corner == 2 ? sword : i % 2 == 0 ? long : lady, V2(5.66 + 0.01 * Float(i), 1.08), a, [1.0, 0.96, 0.92, 0.90, 0.80, 0.78, 0.66][i], 0.01 * Float(i)) }
            // the plant in the middle's corner goes on to the other side
            if corner > 0 { for (i, a) in [Float(-3.02), -2.60, -2.18, -1.80].enumerated() { leaf(&self, corner == 2 ? long : i % 2 == 0 ? sword : lady, V2(-1.94 - 0.02 * Float(i), 1.08), a, [0.98, 0.94, 0.82, 0.68][i], 0.05 + 0.01 * Float(i)) } }
        }
        // what hangs into the top left corner
        if corner == 1 { for (i, a) in [Float(-0.16), -1.45, -0.50, -1.12, -0.80].enumerated() { leaf(&self, i % 2 == 0 ? lady : sword, V2(-1.86 + 0.02 * Float(i), 1.07), a, [0.92, 0.66, 0.96, 0.72, 0.88][i], 0.01 * Float(i)) } }
        if corner == 2 { for (i, a) in [Float(-0.08), -1.30, -0.42, -0.86].enumerated() { leaf(&self, long, V2(-1.90 + 0.02 * Float(i), 1.08), a, [1.10, 0.74, 1.04, 0.86][i], 0.012 * Float(i)) } }
        // a branch of peepal over the top left corner or the right one, every leaf on its own stalk
        let twigs: [[V2]] = [[V2(-2.42, 1.22), V2(-2.10, 1.00), V2(-1.90, 0.905), V2(-1.62, 0.865), V2(-1.28, 0.90), V2(-0.98, 0.855), V2(-0.74, 0.80)], [V2(-1.50, 0.872), V2(-1.34, 0.80), V2(-1.16, 0.765), V2(-1.02, 0.70)], [V2(-1.22, 0.893), V2(-1.02, 0.95), V2(-0.80, 0.965)], [V2(-1.74, 0.875), V2(-1.64, 0.79), V2(-1.52, 0.72)]]
        let branch = draw(-2.40, 0.64, -0.70, 1.20, pin: V2(-1.95, 0.90)) { pen in      // (it comes down from above the picture)
            for (i, t) in twigs.enumerated() { let p = PaperPen.curve(t, 40); pen.lay(PaperPen.taper(p, i == 0 ? 0.034 : 0.015, 0.006), 0.1, lift: 0.006); pen.shadeAlong(p, i == 0 ? 0.034 : 0.015, 0.006, light: 0.3, dark: 0.4) }
        }
        let right = tree == 2, side: Float = right ? -1 : 1
        let b = corner == 0 || right ? hang(branch, .front, at: V2(-1.95 * side, 0.90), flip: right, move: .sway(0.004, 0.5)) : -1
        if b >= 0 { parts[b].frame = true }
        let kinds = [Float(-0.5), 0.5].map { t in draw(-0.10, -0.38, 0.10, 0.02) { PaperPlants.peepal($0, size: 0.215, twist: t) } }
        var n = 0
        for (i, t) in twigs.enumerated() where b >= 0 {
            let p = PaperPen.curve(t, 40), count = [8, 5, 4, 4][i]
            for k in 0..<count {
                let u = (Float(k) + 0.9) / Float(count) * (i == 0 ? 0.62 : 1) + (i == 0 ? 0.40 : 0), q = PaperPen.along(p, min(1, u))
                hang(kinds[n % 2], .front, at: (q.at - V2(-1.95, 0.90)) * V2(side, 1), angle: r.range(-0.42, 0.42), size: r.range(0.62, 1.0), nearer: 0.02 + 0.008 * Float(n % 5), tone: r.range(-0.15, 0.15), move: .sway(0.10, r.range(1.5, 2.3)), on: b)
                parts[parts.count - 1].frame = true
                n += 1
            }
        }
        guard lanterns else { return }
        // December: star lanterns
        let star = draw(-0.20, -0.30, 0.20, 0.20) { PaperPlaces.lantern($0, 0.175) }, inside = draw(-0.20, -0.20, 0.20, 0.20, fine: 0.5) { pen in
            let q = (0..<10).map { i in paperDir(1.5708 + Float(i) * 0.62832) * 0.175 * (i % 2 == 0 ? 0.93 : 0.41) }
            pen.paper(PaperPen.polygon(q), 0); pen.smudge(V2(), 0.10, 0.9)
        }
        // below the branch, or beside the leaves that hang lower: never behind any of them
        let rows: [[(Float, Float, Float)]] = corner == 0 ? [[(-1.04, 0.19, 1), (-0.68, 0.28, 0.60), (-1.38, 0.15, 0.62)], [(-0.98, 0.17, 1.08), (-0.46, 0.46, 0.62)], [(-1.46, 0.20, 0.62), (-1.17, 0.09, 0.76), (-0.86, 0.23, 0.62), (-0.48, 0.44, 0.50)]]
            : [[(-0.80, 0.32, 1), (-0.48, 0.54, 0.60), (-1.13, 0.07, 0.62)], [(-0.72, 0.34, 1.08), (-1.08, 0.08, 0.66)], [(-0.92, 0.24, 0.76), (-0.64, 0.45, 0.62), (-0.40, 0.55, 0.46), (-1.24, 0.04, 0.60)]]
        let beside: [(Float, Float, Float)] = wide ? [(4.30, 0.50, 0.62), (4.58, 0.28, 0.94), (4.86, 0.46, 0.66), (-4.20, 0.46, 0.70), (-3.90, 0.26, 0.92)] : []
        for (i, (x, y, k)) in (rows[visit.pick(46, 3)] + beside).enumerated() {
            let l = hang(star, .bank, at: V2(x, y), size: k, nearer: 0.30 + 0.1 * Float(i % 4), paper: PaperKind.lantern.rawValue, move: .hang(1.3 - y), lit: PaperSheet.ledge.rawValue, casts: PaperSheet.close)
            hang(inside, .bank, size: k, nearer: 0.294 + 0.1 * Float(i % 4), paper: PaperKind.lanternGlow.rawValue, solid: 0, on: l)
            lights.append(PaperLight(at: V2(), z: PaperSheet.bank.z - 0.5, power: k * 0.9, on: l))
        }
    }
}
