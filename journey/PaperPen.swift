// Clawper — how the sheets of Paper Valley are drawn: a small vocabulary of cut-paper shapes on top of CoreGraphics.
// A pen draws on two pages at once: what is paper and what is cut away (sharp, it becomes the outline), and how light or
// dark the paper is there (half as fine: creases, shade, and pieces glued on top of one another with a soft shadow between).
// Everything is in art units (x right, y up). A tone is -1 (dark) … 0 (the paper as it is) … 1 (light).
import CoreGraphics
import Foundation
import simd

func paperPt(_ p: V2) -> CGPoint { CGPoint(x: CGFloat(p.x), y: CGFloat(p.y)) }
func paperTurn(_ p: V2, _ a: Float) -> V2 { V2(p.x * cosf(a) - p.y * sinf(a), p.x * sinf(a) + p.y * cosf(a)) }
func paperDir(_ a: Float) -> V2 { V2(cosf(a), sinf(a)) }

final class PaperPen {
    let c: CGContext
    private let t: CGContext
    /// one texel of the finished page, in art units: nothing should be cut finer than about two of these
    let texel: Float

    init(_ c: CGContext, tone t: CGContext, texel: Float) {
        self.c = c; self.t = t; self.texel = texel
        for x in [c, t] { x.setLineCap(.round); x.setLineJoin(.round) }
    }
    private func grey(_ tone: Float) -> CGFloat { CGFloat(clamp01(0.5 + tone * 0.5)) }
    // CoreGraphics keeps the last few colours it worked out in one place for all threads, and drawings painting side by side get each
    // other's: squares of a wrong shade along a line, saw teeth along a cut. So only one paints at a time, whichever page it is.
    private static let turn = NSLock()
    private func fill(_ x: CGContext, _ p: CGPath, _ gray: CGFloat, _ alpha: CGFloat = 1) {
        x.addPath(p)
        PaperPen.turn.lock(); x.setFillColor(gray: gray, alpha: alpha); x.fillPath(); PaperPen.turn.unlock()
    }
    private func stroke(_ x: CGContext, _ p: CGPath, _ w: Float, _ gray: CGFloat, _ alpha: CGFloat = 1) {
        x.setLineWidth(CGFloat(w)); x.addPath(p)
        PaperPen.turn.lock(); x.setStrokeColor(gray: gray, alpha: alpha); x.strokePath(); PaperPen.turn.unlock()
    }

    // ------------------------------------------------------------------ paper and scissors
    /// Paper, in one tone.
    func paper(_ p: CGPath, _ tone: Float = 0) {
        fill(c, p, 1); fill(t, p, grey(tone))
    }
    /// A piece glued on top: it throws a soft little shadow, `lift` wide, on what is under it.
    func lay(_ p: CGPath, _ tone: Float = 0, lift: Float, dark: Float = 0.5) {
        var m = CGAffineTransform(translationX: CGFloat(lift * 0.35), y: CGFloat(-lift * 0.55))
        if let s = p.copy(using: &m) {
            for (w, a) in [(Float(2.6), Float(0.22)), (1.7, 0.26), (0.9, 0.34)] { stroke(t, s, w * lift, 0, CGFloat(a * dark)) }
            fill(t, s, 0, CGFloat(0.5 * dark))
        }
        paper(p, tone)
    }
    /// A piece set apart from what it overlaps by a fine cut all round.
    func part(_ p: CGPath, _ tone: Float = 0, gap: Float = 1.6) {
        slit(p, gap * 2 * texel)
        paper(p, tone)
    }
    func cut(_ p: CGPath) { fill(c, p, 0) }
    func slit(_ p: CGPath, _ w: Float) { stroke(c, p, max(w, texel * 2), 0) }
    func strip(_ p: CGPath, _ w: Float, _ tone: Float = 0) {
        stroke(c, p, max(w, texel * 3), 1); stroke(t, p, max(w, texel * 3), grey(tone))
    }

    // ------------------------------------------------------------------ tone only
    /// A crease: a dark line with a light one beside it.
    func score(_ p: CGPath, _ w: Float, _ strength: Float = 1) {
        stroke(t, p, w, 0, CGFloat(0.42 * strength))
        var m = CGAffineTransform(translationX: CGFloat(-w * 0.45), y: CGFloat(w * 0.75))
        if let s = p.copy(using: &m) { stroke(t, s, w * 0.7, 1, CGFloat(0.34 * strength)) }
    }
    /// Shade that runs from one tone at `a` to another at `b`, over part of what is there.
    func shade(_ p: CGPath, from a: V2, _ ta: Float, to b: V2, _ tb: Float, strength: Float = 1) {
        t.saveGState(); t.addPath(p); t.clip()
        let k = CGFloat(strength)
        func side(_ x: Float) -> CGFloat { min(1, CGFloat(abs(x))) * k }
        let cols = [CGColor(gray: ta < 0 ? 0 : 1, alpha: side(ta)), CGColor(gray: tb < 0 ? 0 : 1, alpha: side(tb))]
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: cols as CFArray, locations: [0, 1]) {
            PaperPen.turn.lock(); defer { PaperPen.turn.unlock() }
            t.drawLinearGradient(g, start: paperPt(a), end: paperPt(b), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
        t.restoreGState()
    }
    /// A see-through stroke of light or dark.
    func tint(_ p: CGPath, _ w: Float, _ tone: Float) {
        stroke(t, p, w, tone < 0 ? 0 : 1, CGFloat(min(1, abs(tone))))
    }
    /// A soft round spot of shade.
    func smudge(_ at: V2, _ r: Float, _ tone: Float) {
        let cols = [CGColor(gray: tone < 0 ? 0 : 1, alpha: CGFloat(abs(tone))), CGColor(gray: tone < 0 ? 0 : 1, alpha: 0)]
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceGray(), colors: cols as CFArray, locations: [0, 1]) {
            PaperPen.turn.lock(); defer { PaperPen.turn.unlock() }
            t.drawRadialGradient(g, startCenter: paperPt(at), startRadius: 0, endCenter: paperPt(at), endRadius: CGFloat(r), options: [])
        }
    }

    // ------------------------------------------------------------------ moving the paper under the pen
    func at(_ p: V2, turn: Float = 0, size: Float = 1, flip: Bool = false, _ body: () -> Void) {
        for x in [c, t] {
            x.saveGState()
            x.translateBy(x: CGFloat(p.x), y: CGFloat(p.y)); x.rotate(by: CGFloat(turn)); x.scaleBy(x: CGFloat(flip ? -size : size), y: CGFloat(size))
        }
        body()
        for x in [c, t] { x.restoreGState() }
    }
    func inside(_ p: CGPath, _ body: () -> Void) {
        for x in [c, t] { x.saveGState(); x.addPath(p); x.clip() }
        body()
        for x in [c, t] { x.restoreGState() }
    }

    // ------------------------------------------------------------------ curves
    /// A smooth line through all the points.
    static func through(_ p: [V2], closed: Bool = false) -> CGMutablePath {
        let path = CGMutablePath()
        guard p.count > 1 else { return path }
        path.move(to: paperPt(p[0]))
        run(path, p, closed: closed)
        if closed { path.closeSubpath() }
        return path
    }
    private static func run(_ path: CGMutablePath, _ p: [V2], closed: Bool = false) {
        let n = p.count
        func at(_ i: Int) -> V2 { closed ? p[(i % n + n) % n] : p[max(0, min(n - 1, i))] }
        for i in 0..<(closed ? n : n - 1) {
            let a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2)
            path.addCurve(to: paperPt(c), control1: paperPt(b + (c - a) / 6), control2: paperPt(c - (d - b) / 6))
        }
    }
    static func polygon(_ p: [V2]) -> CGMutablePath {
        let path = CGMutablePath()
        path.addLines(between: p.map(paperPt)); path.closeSubpath()
        return path
    }
    static func box(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float) -> CGPath {
        CGPath(rect: CGRect(x: CGFloat(x0), y: CGFloat(y0), width: CGFloat(x1 - x0), height: CGFloat(y1 - y0)), transform: nil)
    }
    /// Ground: everything below a smooth line through the points.
    static func land(_ p: [V2], floor: Float = -3) -> CGMutablePath {
        let path = through(p)
        path.addLine(to: CGPoint(x: CGFloat(p[p.count - 1].x), y: CGFloat(floor)))
        path.addLine(to: CGPoint(x: CGFloat(p[0].x), y: CGFloat(floor)))
        path.closeSubpath()
        return path
    }
    /// A leaf from a to b, `w` wide on each side, its middle bent aside by `bow` (share of its length).
    static func leaf(_ a: V2, _ b: V2, _ w: Float, bow: Float = 0, belly: Float = 0.4) -> CGMutablePath {
        let d = b - a, l = simd_length(d), n = V2(-d.y, d.x) / max(l, 1e-6)
        let m = a + d * belly + n * (bow * l)
        let p = CGMutablePath()
        p.move(to: paperPt(a))
        p.addCurve(to: paperPt(b), control1: paperPt(a + (m - a) * 0.75 + n * w * 1.25), control2: paperPt(m + (b - m) * 0.45 + n * w * 1.05))
        p.addCurve(to: paperPt(a), control1: paperPt(m + (b - m) * 0.45 - n * w * 1.05), control2: paperPt(a + (m - a) * 0.75 - n * w * 1.25))
        p.closeSubpath()
        return p
    }
    /// A round-ended lobe from a to b.
    static func lobe(_ a: V2, _ b: V2, _ w: Float) -> CGMutablePath {
        let d = b - a, n = V2(-d.y, d.x) / max(simd_length(d), 1e-6), t = b + d * 0.06
        let p = CGMutablePath()
        p.move(to: paperPt(a + n * w * 0.75))
        p.addCurve(to: paperPt(t), control1: paperPt(a + d * 0.5 + n * w * 1.15), control2: paperPt(b + n * w * 0.95 + d * 0.04))
        p.addCurve(to: paperPt(a - n * w * 0.75), control1: paperPt(b - n * w * 0.95 + d * 0.04), control2: paperPt(a + d * 0.5 - n * w * 1.15))
        p.closeSubpath()
        return p
    }
    /// A strip along the points, as wide at each as `w` says (0…1 along it).
    static func ribbon(_ p: [V2], _ w: (Float) -> Float) -> CGMutablePath {
        guard p.count > 1 else { return CGMutablePath() }
        var l: [V2] = [], r: [V2] = []
        for i in p.indices {
            let d = simd_normalize(p[min(p.count - 1, i + 1)] - p[max(0, i - 1)] + V2(1e-6, 0)), n = V2(-d.y, d.x), h = w(Float(i) / Float(p.count - 1)) * 0.5
            l.append(p[i] + n * h); r.append(p[i] - n * h)
        }
        let path = through(l), back = r.reversed() as [V2]
        path.addLine(to: paperPt(back[0]))
        run(path, back)
        path.closeSubpath()
        return path
    }
    /// A strip along the points that gets thinner: `w0` wide at the start, `w1` at the end.
    static func taper(_ p: [V2], _ w0: Float, _ w1: Float) -> CGMutablePath { ribbon(p) { mixf(w0, w1, $0) } }
    static func circle(_ c: V2, _ r: Float) -> CGPath { CGPath(ellipseIn: CGRect(x: CGFloat(c.x - r), y: CGFloat(c.y - r), width: CGFloat(r * 2), height: CGFloat(r * 2)), transform: nil) }
    static func arc(_ c: V2, _ r: Float, _ from: Float, _ to: Float) -> CGMutablePath {
        let p = CGMutablePath()
        p.addArc(center: paperPt(c), radius: CGFloat(r), startAngle: CGFloat(from), endAngle: CGFloat(to), clockwise: to < from)
        return p
    }
    /// Many points along a smooth line through a few.
    static func curve(_ p: [V2], _ n: Int) -> [V2] {
        func at(_ i: Int) -> V2 { p[max(0, min(p.count - 1, i))] }
        return (0...n).map { k in
            let x = Float(k) / Float(n) * Float(p.count - 1), i = min(p.count - 2, Int(x)), f = x - Float(i)
            let a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2)
            let l = b * 2 + (c - a) * f
            let q = (a * 2 - b * 5 + c * 4 - d) * (f * f) + (b * 3 - c * 3 + d - a) * (f * f * f)
            return (l + q) * 0.5
        }
    }
    /// The point and direction at `s` (0…1) along a line of points.
    static func along(_ p: [V2], _ s: Float) -> (at: V2, dir: V2) {
        let k = max(0, min(Float(p.count - 1) - 0.001, s * Float(p.count - 1))), i = Int(k)
        return (p[i] + (p[i + 1] - p[i]) * (k - Float(i)), simd_normalize(p[min(p.count - 1, i + 2)] - p[max(0, i - 1)] + V2(1e-7, 0)))
    }
}
