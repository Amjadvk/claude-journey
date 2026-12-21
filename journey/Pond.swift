// Clawper — the koi pond. A rainy garden pond seen from straight above: rafts of lily pads with pink
// water lilies, koi drifting and loosely schooling, rings spreading wherever the rain lands, water
// striders, pollen and a few fallen leaves on the surface, and Clawper lying on a shallow sandy shelf
// under the water, watching the fish go over and now and then sending up a bubble.
// Ported to Metal from “Koi Pond in the Rain”, a Claude artifact by @tammy (three.js): her ripple
// simulation, two-pass water, pad / petal / koi-skin drawings and fish behaviour, with Clawper's own
// caustics, light and shadows.
// Arriving (out of the dark Space falls away into): we come down from high above the pond.
// Leaving: the camera comes down and tilts up past the trees to the bright sky (into the Meadow).
import Metal
import simd
import CoreGraphics
import ImageIO
import Foundation
import Accelerate

// ------------------------------------------------------------------ world layout (her units)
private let WATER_Y: Float = -0.35
private let FLOOR_Y: Float = -2.75
private let SKY_SPAN: Float = 44
private let SIM_N = 256
private let SIM_S: Float = 9.7                       // the ripple grid covers [-S, S]²
private let VIEW_H: Float = 4.61                     // half the view's height at the water (her 16:9 framing)
private let FOVY: Float = 40 * .pi / 180
private let CAM_D: Float = VIEW_H / tanf(FOVY / 2)   // camera height above the water
private let LW: Float = 8.2, LH: Float = 4.61        // pads and koi are laid out for a 16:9 view
private let SUN_L = simd_normalize(V3(-5, 14, -4))
private let MASK_S: Float = 26                        // the shadow mask covers [-26, 26]² (side screens too)
private let TAU: Float = 2 * .pi
private let SHELF: Float = 0.55                       // how far the sandy shelf rises under Clawper
private let MASCOT_SCALE: Float = 1.4

@inline(__always) private func clampf(_ v: Float, _ a: Float, _ b: Float) -> Float { v < a ? a : (v > b ? b : v) }
private func wrapAngle(_ a: Float) -> Float { var x = a; while x > .pi { x -= TAU }; while x < -.pi { x += TAU }; return x }
@inline(__always) private func hyp(_ x: Float, _ y: Float) -> Float { sqrtf(x * x + y * y) }

private func floorH(_ x: Float, _ z: Float, _ m: V2) -> Float {
    var h = FLOOR_Y + 0.14 * sinf(x * 0.55 + 1.3) * cosf(z * 0.47) + 0.07 * sinf(x * 1.3 + z * 1.1)
    let dx = (x - m.x) / 1.35, dz = (z - m.y) / 1.0
    h += SHELF * (1 - smooth(0.75, 2.3, sqrtf(dx * dx + dz * dz)))
    return h
}

// ------------------------------------------------------------------ GPU struct mirrors (shaders/50_pond.metal)
private struct PondU {
    var t = V4()        // x time, y light, z gust, w surface wind
    var sun = V4()      // xyz toward the sun, w caustic strength
    var sunCol = V4()   // rgb direct sun, w daylight amount 0…1
    var hemiSky = V4()  // rgb sky half of the hemisphere light, w environment strength
    var hemiGnd = V4()  // rgb ground half
    var skyTint = V4()  // rgb sky colour for the hour (light included), w seed
    var fwd = V4()      // xyz camera forward
    var proj = V4()     // x A, y B: view depth = B / (d + A)
    var mascot = V4()   // x, z, shelf top
    var misc = V4()     // x fade, y pad count, z mask half-span
}
private struct PVert { var pos: V4; var nrm: V4; var col: V4; var uv: V4 }   // pos.w pad index, nrm.w material
private struct KVert { var p: V4; var n: V4; var uv: V4 }                       // p.w part
private struct StoneI { var pos: V4; var q: V4; var col: V4 }
private struct KoiU { var model = matrix_identity_float4x4; var wave = V4(); var fin = V4(); var mat = V4(); var finCol = V4() }
private struct FinU { var a = V4(); var b = V4(); var pos = V4() }
private struct Sprite { var pos: V4; var col: V4 }
private struct Seg { var a: V4; var b: V4; var col: V4 }
private struct LeafI { var pos: V4; var col: V4 }

// ------------------------------------------------------------------ canvas: her 2D drawings, in Core Graphics
/// Draws with her canvas coordinates as they are (y down). Copied straight into a texture, a canvas point
/// (x, y) ends up at v = 1 - y/H, which is where WebGL's flipped canvas upload puts it too.
private final class Canvas {
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
    let w: Int, h: Int, gray: Bool
    let ctx: CGContext
    init(_ w: Int, _ h: Int, gray: Bool = false) {
        self.w = w; self.h = h; self.gray = gray
        if gray {
            ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        } else {
            ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: Canvas.srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        }
        ctx.setShouldAntialias(true)
        ctx.setLineCap(.round)
    }
    static func c(_ r: Float, _ g: Float, _ b: Float, _ a: Float = 1) -> CGColor {
        CGColor(colorSpace: srgb, components: [CGFloat(r / 255), CGFloat(g / 255), CGFloat(b / 255), CGFloat(max(0, min(1, a)))])!
    }
    static func hex(_ v: UInt32, _ a: Float = 1) -> CGColor { c(Float(v >> 16 & 255), Float(v >> 8 & 255), Float(v & 255), a) }
    func rect(_ x: Float, _ y: Float, _ w: Float, _ h: Float, _ col: CGColor) {
        ctx.setFillColor(col); ctx.fill(CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(w), height: CGFloat(h)))
    }
    func all(_ col: CGColor) { rect(0, 0, Float(w), Float(h), col) }
    func gradient(_ stops: [(Float, CGColor)]) -> CGGradient {
        CGGradient(colorsSpace: Canvas.srgb, colors: stops.map { $0.1 } as CFArray, locations: stops.map { CGFloat($0.0) })!
    }
    /// fillRect over `area` with a radial gradient (two circles, as canvas createRadialGradient)
    func radial(_ x0: Float, _ y0: Float, _ r0: Float, _ x1: Float, _ y1: Float, _ r1: Float, _ stops: [(Float, CGColor)],
                area: CGRect? = nil, circle: (Float, Float, Float)? = nil) {
        ctx.saveGState()
        if let (cx, cy, r) = circle {
            ctx.addEllipse(in: CGRect(x: CGFloat(cx - r), y: CGFloat(cy - r), width: CGFloat(2 * r), height: CGFloat(2 * r))); ctx.clip()
        } else { ctx.clip(to: area ?? CGRect(x: 0, y: 0, width: w, height: h)) }
        ctx.drawRadialGradient(gradient(stops), startCenter: CGPoint(x: CGFloat(x0), y: CGFloat(y0)), startRadius: CGFloat(r0),
                               endCenter: CGPoint(x: CGFloat(x1), y: CGFloat(y1)), endRadius: CGFloat(r1),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    func linear(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, _ stops: [(Float, CGColor)], _ area: CGRect) {
        ctx.saveGState(); ctx.clip(to: area)
        ctx.drawLinearGradient(gradient(stops), start: CGPoint(x: CGFloat(x0), y: CGFloat(y0)), end: CGPoint(x: CGFloat(x1), y: CGFloat(y1)),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }
    /// a soft round blob that wraps around the edges (tileable textures)
    func wrapBlob(_ S: Float, _ x: Float, _ y: Float, _ r: Float, _ rgb: (Float, Float, Float), _ a: Float) {
        for dx in [-S, 0, S] { for dy in [-S, 0, S] {
            if x + dx + r < 0 || x + dx - r > S || y + dy + r < 0 || y + dy - r > S { continue }
            radial(x + dx, y + dy, 0, x + dx, y + dy, r, [(0, Canvas.c(rgb.0, rgb.1, rgb.2, a)), (1, Canvas.c(rgb.0, rgb.1, rgb.2, 0))],
                   area: CGRect(x: CGFloat(x + dx - r), y: CGFloat(y + dy - r), width: CGFloat(2 * r), height: CGFloat(2 * r)))
        } }
    }
    func quad(_ x0: Float, _ y0: Float, _ cx: Float, _ cy: Float, _ x1: Float, _ y1: Float, _ col: CGColor, _ lw: Float) {
        ctx.setStrokeColor(col); ctx.setLineWidth(CGFloat(lw))
        ctx.beginPath(); ctx.move(to: CGPoint(x: CGFloat(x0), y: CGFloat(y0)))
        ctx.addQuadCurve(to: CGPoint(x: CGFloat(x1), y: CGFloat(y1)), control: CGPoint(x: CGFloat(cx), y: CGFloat(cy)))
        ctx.strokePath()
    }
    func line(_ x0: Float, _ y0: Float, _ x1: Float, _ y1: Float, _ col: CGColor, _ lw: Float) {
        ctx.setStrokeColor(col); ctx.setLineWidth(CGFloat(lw))
        ctx.beginPath(); ctx.move(to: CGPoint(x: CGFloat(x0), y: CGFloat(y0))); ctx.addLine(to: CGPoint(x: CGFloat(x1), y: CGFloat(y1)))
        ctx.strokePath()
    }
    func ellipse(_ x: Float, _ y: Float, _ rx: Float, _ ry: Float, _ rot: Float, _ col: CGColor) {
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(x), y: CGFloat(y)); ctx.rotate(by: CGFloat(rot))
        ctx.setFillColor(col)
        ctx.fillEllipse(in: CGRect(x: CGFloat(-rx), y: CGFloat(-ry), width: CGFloat(2 * rx), height: CGFloat(2 * ry)))
        ctx.restoreGState()
    }
    func arcStroke(_ x: Float, _ y: Float, _ r: Float, _ a0: Float, _ a1: Float, _ col: CGColor, _ lw: Float) {
        ctx.setStrokeColor(col); ctx.setLineWidth(CGFloat(lw))
        ctx.beginPath()
        ctx.addArc(center: CGPoint(x: CGFloat(x), y: CGFloat(y)), radius: CGFloat(r), startAngle: CGFloat(a0), endAngle: CGFloat(a1), clockwise: false)
        ctx.strokePath()
    }
    func wedge(_ c: Float, _ r: Float, _ a0: Float, _ a1: Float, _ col: CGColor) {
        ctx.setFillColor(col)
        ctx.beginPath(); ctx.move(to: CGPoint(x: CGFloat(c), y: CGFloat(c)))
        ctx.addArc(center: CGPoint(x: CGFloat(c), y: CGFloat(c)), radius: CGFloat(r), startAngle: CGFloat(a0), endAngle: CGFloat(a1), clockwise: false)
        ctx.closePath(); ctx.fillPath()
    }
    func texture(_ gpu: GPU, mips: Bool) -> MTLTexture {
        let fmt: MTLPixelFormat = gray ? .r8Unorm : .rgba8Unorm_srgb
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: w, height: h, mipmapped: mips)
        d.usage = .shaderRead
        let t = gpu.device.makeTexture(descriptor: d)!
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: ctx.data!, bytesPerRow: ctx.bytesPerRow)
        return t
    }
}

private func arrayTexture(_ gpu: GPU, _ canvases: [Canvas]) -> MTLTexture {
    let c0 = canvases[0]
    let d = MTLTextureDescriptor()
    d.textureType = .type2DArray
    d.pixelFormat = c0.gray ? .r8Unorm : .rgba8Unorm_srgb
    d.width = c0.w; d.height = c0.h; d.arrayLength = canvases.count
    d.mipmapLevelCount = Int(log2(Double(max(c0.w, c0.h)))) + 1
    d.usage = .shaderRead
    let t = gpu.device.makeTexture(descriptor: d)!
    for (i, c) in canvases.enumerated() {
        t.replace(region: MTLRegionMake2D(0, 0, c.w, c.h), mipmapLevel: 0, slice: i, withBytes: c.ctx.data!,
                  bytesPerRow: c.ctx.bytesPerRow, bytesPerImage: c.ctx.bytesPerRow * c.h)
    }
    return t
}

// ------------------------------------------------------------------ her drawings
private func drawFloor(_ R: inout Rng) -> Canvas {
    let S: Float = 512, g = Canvas(512, 512)
    g.all(Canvas.hex(0x2a271d))
    let cols: [(Float, Float, Float, Float)] = [(58, 54, 36, 0.55), (12, 12, 9, 0.6), (30, 46, 26, 0.5), (66, 58, 40, 0.35)]
    for i in 0..<90 {
        let c = cols[i % 4]
        g.wrapBlob(S, R.range(0, S), R.range(0, S), R.range(30, 110), (c.0, c.1, c.2), c.3)
    }
    for _ in 0..<4000 {
        let v = Float(Int(R.range(20, 90)))
        g.rect(R.range(0, S), R.range(0, S), R.range(1, 2.5), R.range(1, 2.5), Canvas.c(v + 10, v + 8, v, R.range(0.15, 0.5)))
    }
    for _ in 0..<50 {
        let x = R.range(0, S), y = R.range(0, S), a = R.range(0, TAU), l = R.range(10, 46)
        g.quad(x, y, x + cosf(a) * l * 0.5 + R.range(-6, 6), y + sinf(a) * l * 0.5 + R.range(-6, 6), x + cosf(a) * l, y + sinf(a) * l,
               Canvas.c(5, 6, 4, 0.5), 1.5)
    }
    return g
}

private func drawStone(_ R: inout Rng) -> Canvas {
    let S: Float = 256, g = Canvas(256, 256)
    g.all(Canvas.hex(0x7a7a72))
    for i in 0..<60 {
        let c: (Float, Float, Float, Float) = i % 2 == 1 ? (30, 30, 28, 0.35) : (200, 200, 190, 0.25)
        g.wrapBlob(S, R.range(0, S), R.range(0, S), R.range(10, 50), (c.0, c.1, c.2), c.3)
    }
    for _ in 0..<2500 {
        let v = Float(Int(R.range(40, 200)))
        g.rect(R.range(0, S), R.range(0, S), 1.5, 1.5, Canvas.c(v, v, v - 5, 0.25))
    }
    return g
}

/// The lily pad leaf (colour and bump): forking veins from the stalk, faint pleats, a net of veinlets, blemishes.
private func drawPad(_ R: inout Rng, size PT: Int) -> (Canvas, Canvas) {
    let S = Float(PT), c = S / 2, k = S / 1024
    struct Vein { var x, y, mx, my, ex, ey, w: Float }
    var veins: [Vein] = []
    func branch(_ x: Float, _ y: Float, _ ang: Float, _ len: Float, _ w: Float, _ depth: Int) {
        let bendA = ang + R.range(-0.12, 0.12), ex = x + cosf(bendA) * len, ey = y + sinf(bendA) * len
        veins.append(Vein(x: x, y: y, mx: x + cosf(ang) * len * 0.5, my: y + sinf(ang) * len * 0.5, ex: ex, ey: ey, w: w))
        if depth > 0 {
            let sp = R.range(0.16, 0.3)
            branch(ex, ey, bendA + sp, len * R.range(0.58, 0.68), w * 0.62, depth - 1)
            branch(ex, ey, bendA - sp, len * R.range(0.58, 0.68), w * 0.62, depth - 1)
        }
    }
    let n = 17
    for i in 0..<n { branch(c, c, Float(i) / Float(n) * TAU + R.range(-0.06, 0.06), c * R.range(0.4, 0.5), 5.2 * k, 3) }
    let specks: [(Float, Float, Float, Float, Float)] = (0..<5200).map { _ in
        let a = R.range(0, TAU), r = sqrtf(R.next()) * c
        return (c + cosf(a) * r, c + sinf(a) * r, R.range(0, TAU), R.range(5, 15) * k, R.next())
    }
    let spots: [(Float, Float, Float, Float)] = (0..<38).map { _ in
        let a = R.range(0, TAU), r = R.range(0.15, 0.97) * c
        return (c + cosf(a) * r, c + sinf(a) * r, R.range(3, 16) * k, R.next())
    }
    func strokeVeins(_ g: Canvas, _ col: CGColor, _ scale: Float) {
        for v in veins { g.quad(v.x, v.y, v.mx, v.my, v.ex, v.ey, col, v.w * scale) }
    }
    func pleats(_ g: Canvas, _ light: (Float, Float, Float), _ dark: (Float, Float, Float), _ amt: Float) {
        let n = 340
        for i in 0..<n {
            let a0 = Float(i) / Float(n) * TAU
            let kk = sinf(a0 * 17 + 0.8) * 0.6 + sinf(a0 * 41 + 2.0) * 0.4
            let col = kk > 0 ? Canvas.c(light.0, light.1, light.2, kk * amt) : Canvas.c(dark.0, dark.1, dark.2, -kk * amt)
            g.wedge(c, c, a0, a0 + TAU / Float(n) + 0.004, col)
        }
    }
    // colour
    let g = Canvas(PT, PT)
    g.radial(c, c, 0, c, c, c, [(0, Canvas.hex(0x5cbd78)), (0.5, Canvas.hex(0x38a45f)), (0.9, Canvas.hex(0x27894c)), (1, Canvas.hex(0x1a6b3a))])
    for i in 0..<160 {
        let rgb: (Float, Float, Float) = i % 2 == 1 ? (0, 40, 14) : (150, 225, 120)
        g.wrapBlob(S, R.range(0, S), R.range(0, S), R.range(20, 110) * k, rgb, i % 2 == 1 ? 0.13 : 0.07)
    }
    pleats(g, (170, 235, 150), (0, 45, 18), 0.09)
    for s in specks {
        g.line(s.0, s.1, s.0 + cosf(s.2) * s.3, s.1 + sinf(s.2) * s.3, s.4 < 0.55 ? Canvas.c(190, 240, 170, 0.10) : Canvas.c(0, 45, 15, 0.12), max(1, k))
    }
    strokeVeins(g, Canvas.c(12, 70, 30, 0.30), 1.9)
    strokeVeins(g, Canvas.c(178, 232, 150, 0.62), 0.7)
    for s in spots {
        if s.3 < 0.75 { g.wrapBlob(S, s.0, s.1, s.2, (10, 55, 25), 0.5) } else { g.wrapBlob(S, s.0, s.1, s.2, (190, 230, 150), 0.35) }
        if s.3 < 0.2 { g.ellipse(s.0, s.1, s.2 * 0.3, s.2 * 0.22, s.3 * 9, Canvas.c(8, 40, 18, 0.55)) }
    }
    for _ in 0..<Int(9000 * k * k) {
        let v = R.next()
        g.rect(R.range(0, S), R.range(0, S), R.range(1, 3) * k, R.range(1, 3) * k,
               v < 0.5 ? Canvas.c(210, 250, 190, R.range(0, 0.09)) : Canvas.c(0, 35, 10, R.range(0, 0.12)))
    }
    g.radial(c, c, c * 0.86, c, c, c, [(0, Canvas.c(8, 60, 28, 0)), (1, Canvas.c(8, 60, 28, 0.5))])
    // bump
    let b = Canvas(PT, PT, gray: true)
    b.all(Canvas.hex(0x808080))
    pleats(b, (255, 255, 255), (0, 0, 0), 0.16)
    for s in specks {
        b.line(s.0, s.1, s.0 + cosf(s.2) * s.3, s.1 + sinf(s.2) * s.3, s.4 < 0.55 ? Canvas.c(255, 255, 255, 0.14) : Canvas.c(0, 0, 0, 0.16), 1.2 * k)
    }
    strokeVeins(b, Canvas.c(0, 0, 0, 0.55), 2.0)
    strokeVeins(b, Canvas.c(255, 255, 255, 0.75), 0.75)
    for s in spots { b.wrapBlob(S, s.0, s.1, s.2, (0, 0, 0), 0.4) }
    for _ in 0..<Int(9000 * k * k) {
        b.rect(R.range(0, S), R.range(0, S), 2 * k, 2 * k, R.next() < 0.5 ? Canvas.c(255, 255, 255, 0.10) : Canvas.c(0, 0, 0, 0.10))
    }
    return (g, b)
}

/// Water-lily petal: veins fanning up from the base, soft streaks and fine speckle (colour or bump).
private func drawPetal(_ R: inout Rng, data: Bool) -> Canvas {
    let W: Float = 256, H: Float = 512
    let g = Canvas(256, 512, gray: data)
    g.all(data ? Canvas.hex(0x808080) : Canvas.hex(0xffffff))
    func ln(_ x0: Float, _ x1: Float, _ col: CGColor, _ lw: Float) {
        g.ctx.setStrokeColor(col); g.ctx.setLineWidth(CGFloat(lw))
        g.ctx.beginPath(); g.ctx.move(to: CGPoint(x: CGFloat(W / 2 + (x0 - W / 2) * 0.25), y: CGFloat(H)))
        g.ctx.addCurve(to: CGPoint(x: CGFloat(x1 + (x1 - W / 2) * 0.1), y: 0), control1: CGPoint(x: CGFloat(x0), y: CGFloat(H * 0.6)),
                       control2: CGPoint(x: CGFloat(x1), y: CGFloat(H * 0.3)))
        g.ctx.strokePath()
    }
    for i in 0..<26 {
        let x = (Float(i) + 0.5) / 26 * W + R.range(-3, 3)
        if data { ln(x, x, Canvas.c(0, 0, 0, 0.5), 2.4); ln(x + 3, x + 3, Canvas.c(255, 255, 255, 0.4), 2.4) }
        else { ln(x, x, i % 3 != 0 ? Canvas.c(175, 40, 100, 0.42) : Canvas.c(150, 20, 80, 0.6), i % 3 != 0 ? 1.6 : 2.6) }
    }
    for i in 0..<40 {
        let x = R.range(0, W), y = R.range(0, H)
        let rgb: (Float, Float, Float) = data ? (i % 2 == 1 ? (255, 255, 255) : (0, 0, 0)) : (i % 2 == 1 ? (255, 255, 255) : (200, 60, 120))
        let a: Float = data ? 0.12 : 0.16
        g.linear(x - 8, 0, x + 8, 0, [(0, Canvas.c(rgb.0, rgb.1, rgb.2, 0)), (0.5, Canvas.c(rgb.0, rgb.1, rgb.2, a)), (1, Canvas.c(rgb.0, rgb.1, rgb.2, 0))],
                 CGRect(x: CGFloat(x - 8), y: CGFloat(y), width: 16, height: CGFloat(R.range(60, 220))))
    }
    for _ in 0..<2600 {
        let col = R.next() < 0.5 ? Canvas.c(255, 255, 255, R.range(0, 0.12)) : (data ? Canvas.c(0, 0, 0, R.range(0, 0.12)) : Canvas.c(150, 30, 80, R.range(0, 0.12)))
        g.rect(R.range(0, W), R.range(0, H), 1.5, R.range(1.5, 5), col)
    }
    if !data {
        g.linear(0, 0, W, 0, [(0, Canvas.c(255, 255, 255, 0.3)), (0.18, Canvas.c(255, 255, 255, 0)), (0.82, Canvas.c(255, 255, 255, 0)), (1, Canvas.c(255, 255, 255, 0.3))],
                 CGRect(x: 0, y: 0, width: 256, height: 512))
    }
    return g
}

private let KOI_KINDS = ["kohaku", "tancho", "ogon", "showa", "sanke", "asagi", "kohaku", "yamabuki", "platinum", "chagoi", "benigoi"]
private let SKIN: [String: (base: UInt32, fin: UInt32, metal: Float)] = [
    "kohaku": (0xf1ece1, 0xf6efe6, 0), "tancho": (0xf3efe7, 0xf8f4ee, 0), "sanke": (0xf0eae0, 0xf3ece2, 0),
    "showa": (0x161514, 0x8f8a84, 0), "ogon": (0xd2a045, 0xe2bc6e, 0.55), "yamabuki": (0xe2c467, 0xecd690, 0.5),
    "platinum": (0xd9dcdc, 0xe9eced, 0.55), "chagoi": (0x86603c, 0xa98660, 0), "asagi": (0x6c7f96, 0xd98a62, 0),
    "benigoi": (0xc9481b, 0xe58a5c, 0)]

private func scaleRows(_ fn: (Float, Float) -> Void) {
    var row = 0, y: Float = 4
    while y < 256 {
        var x: Float = 104 + Float(row % 2) * 5.5
        while x < 512 + 6 { fn(x, y); x += 11 }
        y += 8; row += 1
    }
}

/// One koi's skin (colour and scale bump), 512 × 256: head at the left, the back along the middle row.
private func drawKoi(_ kind: String, _ R: inout Rng) -> (Canvas, Canvas) {
    let KW: Float = 512, KH: Float = 256
    let sk = SKIN[kind]!
    let g = Canvas(512, 256)
    g.all(Canvas.hex(sk.base))
    func patch(_ col: CGColor, _ cx: Float, _ cy: Float, _ sx: Float, _ sy: Float, _ n: Int = 9) {
        for _ in 0..<n {
            g.ellipse(cx + R.range(-sx, sx) * 0.6, cy + R.range(-sy, sy) * 0.6, R.range(sx * 0.35, sx * 0.7), R.range(sy * 0.35, sy * 0.7), R.range(0, .pi), col)
        }
    }
    let red = Canvas.hex(0xc2331a), black = Canvas.hex(0x151312), white = Canvas.hex(0xefe9de)
    switch kind {
    case "kohaku":
        for cx: Float in [70, 190, 310, 420] where R.next() < 0.85 { patch(red, cx + R.range(-25, 25), 128 + R.range(-18, 18), R.range(38, 60), R.range(42, 70)) }
    case "tancho":
        g.ellipse(58, 128, 24, 30, 0, red)
    case "sanke":
        for cx: Float in [80, 230, 380] { patch(red, cx + R.range(-30, 30), 128 + R.range(-15, 15), R.range(36, 55), R.range(40, 62)) }
        for _ in 0..<7 { patch(black, R.range(130, 480), 128 + R.range(-58, 58), R.range(8, 16), R.range(8, 18), 4) }
    case "showa":
        for cx: Float in [60, 200, 330, 450] { patch(white, cx + R.range(-25, 25), 128 + R.range(-45, 45), R.range(26, 44), R.range(26, 48), 6) }
        for cx: Float in [110, 260, 400] { patch(red, cx + R.range(-25, 25), 128 + R.range(-30, 30), R.range(28, 46), R.range(30, 50), 7) }
    case "asagi":
        g.rect(96, 0, KW, 58, Canvas.hex(0xc75a2c)); g.rect(96, KH - 58, KW, 58, Canvas.hex(0xc75a2c))
        g.rect(0, 0, 98, KH, Canvas.hex(0xcdd1cf))
        g.ellipse(70, 40, 30, 22, 0, Canvas.hex(0xc75a2c)); g.ellipse(70, KH - 40, 30, 22, 0, Canvas.hex(0xc75a2c))
    default: break
    }
    if kind != "showa" && kind != "asagi" {
        g.linear(0, 0, 0, KH, [(0, Canvas.c(255, 246, 228, 0.6)), (0.26, Canvas.c(255, 246, 228, 0)), (0.74, Canvas.c(255, 246, 228, 0)), (1, Canvas.c(255, 246, 228, 0.6))],
                 CGRect(x: 0, y: 0, width: 512, height: 256))
    }
    g.linear(0, 108, 0, 148, [(0, Canvas.c(0, 0, 0, 0)), (0.5, Canvas.c(0, 0, 0, 0.10)), (1, Canvas.c(0, 0, 0, 0))], CGRect(x: 0, y: 108, width: 512, height: 40))
    let dark: Float = kind == "chagoi" ? 0.26 : (kind == "asagi" ? 0.34 : (sk.metal > 0 ? 0.2 : 0.1))
    scaleRows { x, y in
        g.arcStroke(x - 3, y, 6.2, -1.25, 1.25, Canvas.c(0, 0, 0, dark), 1.1)
        if kind == "asagi" && y > 60 && y < KH - 60 { g.arcStroke(x - 4, y, 6.2, -1.2, 1.2, Canvas.c(225, 232, 240, 0.5), 1.1) }
        else if sk.metal > 0 { g.arcStroke(x - 4.2, y, 6.2, -1.1, 1.1, Canvas.c(255, 255, 255, 0.18), 1.1) }
    }
    g.quad(98, 52, 114, 128, 98, 204, Canvas.c(0, 0, 0, 0.22), 2)
    for y: Float in [112, 144] { g.ellipse(12, y, 2.2, 2.6, 0, Canvas.c(0, 0, 0, 0.35)) }
    g.rect(0, 0, 3, KH, Canvas.c(120, 60, 50, 0.25))
    let b = Canvas(512, 256, gray: true)
    b.all(Canvas.hex(0x808080))
    scaleRows { x, y in
        b.radial(x - 5, y, 0.5, x - 3, y, 6.4, [(0, Canvas.c(255, 255, 255, 0.55)), (0.8, Canvas.c(160, 160, 160, 0.3)), (1, Canvas.c(0, 0, 0, 0.55))],
                 circle: (x - 3, y, 6.4))
    }
    return (g, b)
}

/// Fin membrane: translucent, with branching rays.
private func drawFin() -> Canvas {
    let g = Canvas(128, 128)
    g.linear(0, 128, 0, 0, [(0, Canvas.c(205, 205, 205, 0.95)), (0.3, Canvas.c(200, 200, 200, 0.6)), (0.88, Canvas.c(195, 195, 195, 0.36)), (1, Canvas.c(195, 195, 195, 0))],
             CGRect(x: 0, y: 0, width: 128, height: 128))
    for i in 0..<13 {
        let x = 5 + Float(i) * 9.8
        g.line(x, 128, x, 8, Canvas.c(255, 255, 255, 0.9), 1.8)
        g.line(x, 62, x + 4.9, 6, Canvas.c(255, 255, 255, 0.7), 1)
    }
    return g
}

// ------------------------------------------------------------------ meshes
private func computeNormals(_ p: [V3], _ idx: [UInt32]) -> [V3] {
    var n = [V3](repeating: .zero, count: p.count)
    var i = 0
    while i + 2 < idx.count {
        let a = Int(idx[i]), b = Int(idx[i + 1]), c = Int(idx[i + 2])
        let fn = simd_cross(p[b] - p[a], p[c] - p[a])
        n[a] += fn; n[b] += fn; n[c] += fn
        i += 3
    }
    return n.map { simd_length($0) > 1e-12 ? simd_normalize($0) : V3(0, 1, 0) }
}

/// three.js PlaneGeometry-style grid indices for (nx+1) × (ny+1) vertices laid out row by row.
private func gridIndices(_ nx: Int, _ ny: Int) -> [UInt32] {
    var idx: [UInt32] = []
    for iy in 0..<ny { for ix in 0..<nx {
        let a = UInt32(ix + (nx + 1) * iy), b = UInt32(ix + (nx + 1) * (iy + 1)), c = UInt32(ix + 1 + (nx + 1) * (iy + 1)), d = UInt32(ix + 1 + (nx + 1) * iy)
        idx += [a, b, d, b, c, d]
    } }
    return idx
}

/// Sphere (or part of one) as three.js SphereGeometry builds it.
private func sphereGeo(_ r: Float, _ ws: Int, _ hs: Int, thetaLen: Float = .pi) -> ([V3], [V3], [UInt32]) {
    var p: [V3] = [], n: [V3] = [], grid: [[UInt32]] = []
    var k: UInt32 = 0
    for iy in 0...hs {
        var row: [UInt32] = []
        let v = Float(iy) / Float(hs)
        for ix in 0...ws {
            let u = Float(ix) / Float(ws)
            let q = V3(-cosf(u * TAU) * sinf(v * thetaLen), cosf(v * thetaLen), sinf(u * TAU) * sinf(v * thetaLen))
            p.append(q * r); n.append(simd_length(q) > 0 ? simd_normalize(q) : V3(0, 1, 0))
            row.append(k); k += 1
        }
        grid.append(row)
    }
    var idx: [UInt32] = []
    for iy in 0..<hs { for ix in 0..<ws {
        let a = grid[iy][ix + 1], b = grid[iy][ix], c = grid[iy + 1][ix], d = grid[iy + 1][ix + 1]
        if iy != 0 { idx += [a, b, d] }
        if iy != hs - 1 || thetaLen < .pi { idx += [b, c, d] }
    } }
    return (p, n, idx)
}

/// Cylinder (open sides only plus caps) as three.js CylinderGeometry builds it, centred on the origin.
private func cylinderGeo(_ rTop: Float, _ rBot: Float, _ h: Float, _ seg: Int) -> ([V3], [V3], [UInt32]) {
    var p: [V3] = [], idx: [UInt32] = []
    let half = h / 2
    for y in 0...1 {
        let v = Float(y), r = v * (rBot - rTop) + rTop
        for x in 0...seg {
            let th = Float(x) / Float(seg) * TAU
            p.append(V3(r * sinf(th), -v * h + half, r * cosf(th)))
        }
    }
    for x in 0..<seg {
        let a = UInt32(x), b = UInt32(seg + 1 + x), c = UInt32(seg + 2 + x), d = UInt32(x + 1)
        idx += [a, b, d, b, c, d]
    }
    for (top, y, r) in [(true, half, rTop), (false, -half, rBot)] {
        let centre = UInt32(p.count)
        p.append(V3(0, y, 0))
        let start = UInt32(p.count)
        for x in 0...seg { let th = Float(x) / Float(seg) * TAU; p.append(V3(r * sinf(th), y, r * cosf(th))) }
        for x in 0..<UInt32(seg) { idx += top ? [start + x, start + x + 1, centre] : [start + x + 1, start + x, centre] }
    }
    return (p, computeNormals(p, idx), idx)
}

/// Each pad's own outline: a wavy edge, rounded lobes at the notch, the odd bite or curled rim.
private func makePadGeo(_ R: inout Rng) -> (pos: [V3], uv: [V2], col: V3, idx: [UInt32]) {
    let notch = R.range(0.05, 0.17), p1 = R.range(0, TAU), p2 = R.range(0, TAU), p3 = R.range(0, TAU), curl0 = R.range(0.2, 1.4)
    let bite = R.next() < 0.3, biteA = R.range(0.8, TAU - 0.8), biteD = R.range(0.08, 0.22), biteW = R.range(0.07, 0.16)
    let fold = R.next() < 0.3, foldA = R.range(0.6, TAU - 0.6), foldH = R.range(1.2, 2.6), tone = R.range(0.78, 1.08), warm = R.range(-0.04, 0.07)
    let NA = 84, NR = 8
    var pos: [V3] = [], uv: [V2] = [], idx: [UInt32] = []
    for i in 0...NA {
        let a = notch + Float(i) / Float(NA) * (TAU - 2 * notch)
        let dn = min(a - notch, TAU - notch - a)
        var Rr: Float = 1 + 0.028 * sinf(3 * a + p1) + 0.02 * sinf(7 * a + p2) + 0.012 * sinf(15 * a + p3) + 0.006 * sinf(31 * a + p1)
        Rr *= 1 - 0.12 * expf(-(dn * dn) / 0.03)
        if bite { let da = wrapAngle(a - biteA); Rr -= biteD * expf(-(da * da) / (biteW * biteW)) }
        var curl = curl0 * (0.5 + 0.5 * sinf(2 * a + p2))
        if fold { let da = wrapAngle(a - foldA); curl += foldH * expf(-(da * da) / 0.08) }
        for j in 0...NR {
            let rr = Float(j) / Float(NR), r = rr * Rr
            let y = powf(max(0, rr - 0.78) / 0.22, 2) * curl * 0.07 + rr * (0.016 * sinf(a * 5 + p1) + 0.010 * sinf(a * 11 + rr * 6 + p3)) + 0.008 * sinf(rr * 9 + p2)
            pos.append(V3(cosf(a) * r, y, sinf(a) * r))
            uv.append(V2(0.5 + 0.49 * cosf(a) * rr, 0.5 + 0.49 * sinf(a) * rr))
        }
    }
    for i in 0..<NA { for j in 0..<NR {
        let a = UInt32(i * (NR + 1) + j), b = a + UInt32(NR + 1)
        idx += [a, a + 1, b, b, a + 1, b + 1]
    } }
    return (pos, uv, V3(tone * (1 + warm), tone, tone * (1 - warm)), idx)
}

private func mixc(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }
private func lin3(_ h: UInt32) -> V3 { let v = lin(h); return V3(v.x, v.y, v.z) }
private let P_BASE = lin3(0xfbe0d6), P_MID = lin3(0xf877ae), P_TIP = lin3(0xe01f6c), P_EDGE = lin3(0xfa9cc4)
private let S_IN = lin3(0x6e7a46), S_TIP = lin3(0x8a6a58)
private func petalColor(_ t: Float, _ e: Float) -> V3 {
    let c = t < 0.35 ? mixc(P_BASE, P_MID, t / 0.35) : mixc(P_MID, P_TIP, powf((t - 0.35) / 0.65, 1.3))
    return mixc(c, P_EDGE, e * e * 0.25 * (1 - t))
}

private struct Geo { var p: [V3] = []; var n: [V3] = []; var uv: [V2] = []; var c: [V3] = []; var idx: [UInt32] = [] }

private func petalGeometry(_ len: Float, _ wid: Float, _ colorFn: (Float, Float) -> V3) -> Geo {
    var g = Geo()
    let nx = 8, ny = 14
    for iy in 0...ny {
        let y = 0.5 - Float(iy) / Float(ny)          // PlaneGeometry rows run top to bottom
        for ix in 0...nx {
            let u = Float(ix) / Float(nx) - 0.5, t = y + 0.5
            let w = wid * powf(sinf(.pi * min(t * 0.92 + 0.04, 1)), 0.75) * (1 - 0.35 * t * t)
            g.p.append(V3(u * 2 * w, u * u * 4 * w * 0.45 + t * t * len * 0.12, t * len))
            let cc = colorFn(t, abs(u) * 2)
            let vein = 1 - 0.05 * powf(abs(sinf(u * 38)), 3)
            g.c.append(cc * vein)
            g.uv.append(V2(u + 0.5, t))
        }
    }
    g.idx = gridIndices(nx, ny)
    g.n = computeNormals(g.p, g.idx)
    return g
}

/// three.js CatmullRomCurve3 (centripetal) point at t.
private func catmull(_ pts: [V3], _ t: Float) -> V3 {
    let l = pts.count
    let p = Float(l - 1) * t
    var ip = Int(p.rounded(.down)), w = p - Float(ip)
    if w == 0 && ip == l - 1 { ip = l - 2; w = 1 }
    let p0 = ip > 0 ? pts[ip - 1] : pts[0] * 2 - pts[1]
    let p1 = pts[ip], p2 = pts[ip + 1]
    let p3 = ip + 2 < l ? pts[ip + 2] : pts[l - 1] * 2 - pts[l - 2]
    var dt0 = powf(simd_distance_squared(p0, p1), 0.25), dt1 = powf(simd_distance_squared(p1, p2), 0.25), dt2 = powf(simd_distance_squared(p2, p3), 0.25)
    if dt1 < 1e-4 { dt1 = 1 }; if dt0 < 1e-4 { dt0 = dt1 }; if dt2 < 1e-4 { dt2 = dt1 }
    var t1 = (p1 - p0) / dt0 - (p2 - p0) / (dt0 + dt1) + (p2 - p1) / dt1
    var t2 = (p2 - p1) / dt1 - (p3 - p1) / (dt1 + dt2) + (p3 - p2) / dt2
    t1 *= dt1; t2 *= dt1
    let c2 = -3 * p1 + 3 * p2 - 2 * t1 - t2, c3 = 2 * p1 - 2 * p2 + t1 + t2
    return p1 + t1 * w + c2 * w * w + c3 * w * w * w
}

/// A tube along a curve (TubeGeometry: 14 segments, 5 sides), in world space.
private func tube(_ pts: [V3], _ radius: Float, _ seg: Int = 14, _ sides: Int = 5, into v: inout [MVert], _ idx: inout [UInt32]) {
    let P = (0...seg).map { catmull(pts, Float($0) / Float(seg)) }
    var T = (0...seg).map { i -> V3 in simd_normalize(P[min(i + 1, seg)] - P[max(i - 1, 0)]) }
    var N = abs(T[0].x) < 0.9 ? simd_normalize(simd_cross(T[0], V3(1, 0, 0))) : simd_normalize(simd_cross(T[0], V3(0, 0, 1)))
    let base = UInt32(v.count)
    for i in 0...seg {
        if i > 0 { N = simd_normalize(N - T[i] * simd_dot(N, T[i])) }
        let B = simd_cross(T[i], N)
        for k in 0...sides {
            let a = Float(k) / Float(sides) * TAU
            let n = -cosf(a) * N + sinf(a) * B
            v.append(MVert(pos: V4(P[i] + n * radius, 0), nrm: V4(n, 0)))
        }
    }
    T.removeAll()
    for i in 0..<seg { for k in 0..<sides {
        let a = base + UInt32(i * (sides + 1) + k), b = base + UInt32((i + 1) * (sides + 1) + k)
        idx += [a, b, a + 1, b, b + 1, a + 1]
    } }
}

// koi body profile: smooth curve through control points
private func profile(_ pts: [(Float, Float)]) -> (Float) -> Float {
    return { s in
        var i = 1
        while i < pts.count - 1 && s > pts[i].0 { i += 1 }
        let (x0, y0) = pts[i - 1], (x1, y1) = pts[i]
        let pa = pts[max(i - 2, 0)], pb = pts[min(i + 1, pts.count - 1)]
        let m0 = (y1 - pa.1) / (x1 - pa.0), m1 = (pb.1 - y0) / (pb.0 - x0)
        let h = x1 - x0, t = clampf((s - x0) / h, 0, 1), t2 = t * t, t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * y0 + (t3 - 2 * t2 + t) * h * m0 + (-2 * t3 + 3 * t2) * y1 + (t3 - t2) * h * m1
    }
}
private let wProf = profile([(0, 0.2), (0.03, 0.3), (0.08, 0.52), (0.14, 0.76), (0.2, 0.92), (0.28, 1), (0.36, 0.99), (0.5, 0.9), (0.65, 0.72), (0.8, 0.46), (0.92, 0.25), (1, 0.17)])
private let hProf = profile([(0, 0.2), (0.03, 0.3), (0.08, 0.52), (0.15, 0.78), (0.22, 0.93), (0.3, 1), (0.4, 0.98), (0.55, 0.86), (0.72, 0.62), (0.88, 0.43), (1, 0.37)])
private func noseCap(_ s: Float) -> Float { let k = 1 - min(s / 0.03, 1); return sqrtf(1 - k * k) }
private func bodyW(_ s: Float) -> Float { 0.228 * wProf(s) * noseCap(s) }
private func bodyH(_ s: Float) -> Float { 0.2 * hProf(s) * noseCap(s) }
private let BODY_Y: Float = 0.02
private let TAIL_U = 9, TAIL_V = 8, DORS_U = 12, DORS_V = 2

/// Meshes that never change: the koi body, fins and eyes, a stone, a floating leaf.
private final class PondStatics {
    let padTex, padBump, petalTex, petalBump, floorTex, stoneTex, finTex: MTLTexture
    let bodyVB, bodyIB, tailVB, tailIB, dorsVB, dorsIB, fanVB, fanIB, eyeVB, eyeIB, leafVB, leafIB, dropVB, dropIB: MTLBuffer
    let bodyCount, tailCount, dorsCount, fanCount, eyeCount, leafCount, dropCount: Int
    let stone: RockMesh

    init(gpu: GPU) {
        var R = Rng(0x5eed_9017)
        let pad = drawPad(&R, size: 1024)
        padTex = pad.0.texture(gpu, mips: true); padBump = pad.1.texture(gpu, mips: true)
        if let dir = ProcessInfo.processInfo.environment["JOURNEY_POND_DUMP"] {     // debugging her drawings
            for (n, c) in [("pad", pad.0), ("padbump", pad.1)] {
                if let img = c.ctx.makeImage(), let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: dir + "/\(n).png") as CFURL, "public.png" as CFString, 1, nil) {
                    CGImageDestinationAddImage(d, img, nil); CGImageDestinationFinalize(d)
                }
            }
        }
        petalTex = drawPetal(&R, data: false).texture(gpu, mips: true)
        petalBump = drawPetal(&R, data: true).texture(gpu, mips: true)
        floorTex = drawFloor(&R).texture(gpu, mips: true)
        stoneTex = drawStone(&R).texture(gpu, mips: true)
        finTex = drawFin().texture(gpu, mips: true)
        if let cmd = gpu.queue.makeCommandBuffer(), let b = cmd.makeBlitCommandEncoder() {
            for t in [padTex, padBump, petalTex, petalBump, floorTex, stoneTex, finTex] { b.generateMipmaps(for: t) }
            b.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        }
        // koi body, lofted along the spine: head at +x, tail stock at -x
        var bv: [KVert] = [], bp: [V3] = [], buv: [V2] = []
        let NS = 48, NR = 16
        for i in 0...(NS + 1) {
            let closed = i > NS, s: Float = closed ? 1 : powf(Float(i) / Float(NS), 1.4)
            let x: Float = closed ? -1.02 : 1 - 2 * s, ww = closed ? 0 : bodyW(s), hh = closed ? 0 : bodyH(s)
            for j in 0...NR {
                let v = Float(j) / Float(NR), th = (v - 0.5) * TAU
                var y = cosf(th) * hh; if y < 0 { y *= 0.82 }
                bp.append(V3(x, y + BODY_Y, sinf(th) * ww)); buv.append(V2(s, v))
            }
        }
        var bi: [UInt32] = []
        for i in 0...NS { for j in 0..<NR {
            let a = UInt32(i * (NR + 1) + j), b = a + UInt32(NR + 1)
            bi += [a, b, a + 1, b, b + 1, a + 1]
        } }
        let bn = computeNormals(bp, bi)
        for k in 0..<bp.count { bv.append(KVert(p: V4(bp[k], 0), n: V4(bn[k], 0), uv: V4(buv[k].x, buv[k].y, 0, 0))) }
        bodyVB = gpu.buf(bv); bodyIB = gpu.buf(bi); bodyCount = bi.count
        // fins as parameter grids (the vertex shader poses them every frame)
        func grid(_ NU: Int, _ NV: Int, part: Float, _ uvFn: (Float, Float) -> V2, _ extra: (Float) -> Float = { _ in 0 }) -> ([KVert], [UInt32]) {
            var v: [KVert] = [], idx: [UInt32] = []
            for i in 0...NU { for j in 0...NV {
                let u = Float(i) / Float(NU), w = Float(j) / Float(NV)
                let t = uvFn(u, w)
                v.append(KVert(p: V4(u, w, extra(u), part), n: V4(0, 1, 0, 0), uv: V4(t.x, t.y, 0, 0)))
            } }
            for i in 0..<NU { for j in 0..<NV {
                let a = UInt32(i * (NV + 1) + j), b = a + UInt32(NV + 1)
                idx += [a, a + 1, b, b, a + 1, b + 1]
            } }
            return (v, idx)
        }
        let (tv, ti) = grid(TAIL_U, TAIL_V, part: 1, { u, v in V2(v, u) })
        tailVB = gpu.buf(tv); tailIB = gpu.buf(ti); tailCount = ti.count
        let (dv, di) = grid(DORS_U, DORS_V, part: 2, { u, v in V2(u, v * 0.8) }, { f in bodyH((1 - (0.3 - 0.74 * f)) * 0.5) })
        dorsVB = gpu.buf(dv); dorsIB = gpu.buf(di); dorsCount = di.count
        let (fv, fi) = grid(10, 4, part: 3, { u, rr in V2(u, rr) })
        fanVB = gpu.buf(fv); fanIB = gpu.buf(fi); fanCount = fi.count
        let eye = sphereGeo(0.03, 10, 8)
        eyeVB = gpu.buf((0..<eye.0.count).map { MVert(pos: V4(eye.0[$0], 0), nrm: V4(eye.1[$0], 0)) })
        eyeIB = gpu.buf(eye.2); eyeCount = eye.2.count
        let drop = sphereGeo(1, 12, 8, thetaLen: .pi / 2)
        dropVB = gpu.buf((0..<drop.0.count).map { MVert(pos: V4(drop.0[$0], 0), nrm: V4(drop.1[$0], 0)) })
        dropIB = gpu.buf(drop.2); dropCount = drop.2.count
        // floating leaf: two quadratic curves, fanned from the middle (rotated flat onto the water)
        var outline: [V2] = []
        func qc(_ a: V2, _ c: V2, _ b: V2) { for k in 1...8 { let t = Float(k) / 8; outline.append(a * (1 - t) * (1 - t) + c * 2 * t * (1 - t) + b * t * t) } }
        let s0 = V2(-0.5, 0)
        outline.append(s0)
        qc(s0, V2(-0.15, 0.3), V2(0.5, 0.02)); qc(V2(0.5, 0.02), V2(-0.1, -0.28), s0)
        outline.removeLast()
        var lv: [MVert] = [MVert(pos: V4(0, 0, -0.01, 0), nrm: V4(0, 1, 0, 0))], li: [UInt32] = []
        for p in outline { lv.append(MVert(pos: V4(p.x, 0, -p.y, 0), nrm: V4(0, 1, 0, 0))) }
        for k in 0..<outline.count { li += [0, UInt32(1 + k), UInt32(1 + (k + 1) % outline.count)] }
        leafVB = gpu.buf(lv); leafIB = gpu.buf(li); leafCount = li.count
        stone = buildRockMesh(gpu: gpu, subdiv: 2, seed: 0, rough: 0) { $0 }
    }
}

// ------------------------------------------------------------------ one visit's pond: layout and everything that moves
private struct Pad { var x0, z0, x, z, r, cx, cz: Float; var layer: Int; var yaw, seed, wob: Float; var wobT: Float = 0; var y: Float = 0, rx: Float = 0, ry: Float = 0, rz: Float = 0 }
private struct Koi {
    var x, z, a, size, depth, depthT, top, base, speed, phase, finPh, seed, f1, f2, droop: Float
    var turn: Float = 0, amp: Float = 0.05, sweep: Float = 0.8, burst: Float = 0, kick: Float = 0
    var mode = 0, modeUntil: Float, mouthAt: Float = 0
    var target: V4? = nil          // x, z, from, until
    var visiting = false           // the target is Clawper
    var fleeA: Float = 0, fleeUntil: Float = -1
    var feather: Float = 0, sL: Float = 0, sR: Float = 0, spread: Float = 1, wv: Float = 0.3
    var kind: Int
}
private struct RainDrop { var x: Float = 0, y: Float = 0, z: Float = 0, v: Float = 0; var alive = false }
private struct Splash { var x: Float = 0, y: Float = -999, z: Float = 0, vx: Float = 0, vy: Float = 0, vz: Float = 0, life: Float = 0 }
private struct Bubble { var x: Float = 0, y: Float = 0, z: Float = 0, s: Float = 0, v: Float = 0, ph: Float = 0; var live = false }
private struct Strider { var x, z, a, v, next: Float }
private struct FloatLeaf { var x, z, rot, spin, sx, sz: Float; var col: V3 }
private struct DropI { var p: V4; var pad: V4 }

// per-frame ring buffer layout (bytes; every offset a multiple of 256)
private let OFF_PADM = 0, MAX_PADS = 128
private let OFF_KOI = 8192
private let OFF_FIN = 9728
private let OFF_MPAD = 12288
private let OFF_MKOI = 14336
private let OFF_SPRITE = 14848, MAX_SPRITES = 800
private let OFF_BUBBLE = 40448, MAX_BUBBLES = 32
private let OFF_SEG = 41472, MAX_SEGS = 448
private let OFF_LEAF = 62976
private let FRAME_BYTES = 65536

private final class PondScene {
    let mascot: V2, mascotYaw: Float, shelfTop: Float
    var pads: [Pad] = []
    var koi: [Koi] = []
    let koiMetal: [Float], koiFin: [V3]
    let surfVB, surfIB, haloVB, haloIB, dropIB: MTLBuffer
    let surfCount, haloCount, dropCount: Int
    let stemVB, stemIB, floorVB, floorIB, stoneBuf: MTLBuffer
    let stemCount, floorCount, stoneCount: Int
    let skins, skinBumps: MTLTexture
    var R: Rng

    // ripples (her height field, on the CPU: 256² cells, fixed 1/60 s steps)
    var cur = [Float](repeating: 0, count: SIM_N * SIM_N)
    var prev = [Float](repeating: 0, count: SIM_N * SIM_N)
    let edgeDamp: [Float]
    var acc: Float = 0
    // weather
    var gust: Float = 0.3, wind: Float = 2, light: Float = 1, surfWind: Float = 0.05
    var rainK: Float = 1
    // small life
    var drops = [RainDrop](repeating: RainDrop(), count: 400)
    var spawnAcc: Float = 0
    var splashes = [Splash](repeating: Splash(), count: 500)
    var splIdx = 0
    var bubbles = [Bubble](repeating: Bubble(), count: 24)
    var nextBubble: Float = 3, nextMascotBubble: Float = 9, nextVisit: Float = 25
    var pollen: [V2] = []
    var leaves: [FloatLeaf] = []
    var striders: [Strider] = []
    var mascotLook = V2(0, 0.2)

    init(gpu: GPU, seed: UInt64) {
        var R = Rng(seed ^ 0x9d2c_5680_71a3)      // a local copy while building; kept in self.R after
        mascot = V2(-2.5 + R.range(-0.9, 0.7), R.range(-0.45, 0.75))
        mascotYaw = R.range(-0.4, 0.4)
        shelfTop = floorH(mascot.x, mascot.y, mascot)
        var ed = [Float](repeating: 1, count: SIM_N * SIM_N)
        for j in 0..<SIM_N { for i in 0..<SIM_N {
            let d = min(i, j, SIM_N - 1 - i, SIM_N - 1 - j)
            ed[j * SIM_N + i] = d < 10 ? 0.9 + 0.1 * Float(d) / 10 : 1
        } }
        edgeDamp = ed
        let m = mascot
        func nearMascot(_ x: Float, _ z: Float, _ r: Float) -> Bool { hyp((x - m.x) / 1.15, z - m.y) < r + 1.45 }

        // ---- pads: loose rafts of overlapping pads, some drifting past the frame edge
        struct Placed { var x, z, r: Float; var cl, layer: Int; var cx, cz: Float; var top = false, flower = false }
        var placed: [Placed] = []
        let W = LW, H = LH
        func edgeSpot() -> (Float, Float) {
            let side = Int(R.next() * 4), r = R.range(0.75, 1.2)
            switch side {
            case 0: return (R.range(-W, W), -H - r * R.range(-0.1, 0.45))
            case 1: return (R.range(-W, W), H + r * R.range(-0.1, 0.45))
            case 2: return (-W - r * R.range(-0.1, 0.45), R.range(-H, H))
            default: return (W + r * R.range(-0.1, 0.45), R.range(-H, H))
            }
        }
        let clusters = max(5, Int((W * H * 0.2).rounded()))
        var cl = 0, tries = 0
        while cl < clusters && tries < 600 {
            tries += 1
            let onEdge = cl < Int(ceilf(Float(clusters) * 0.5))
            let (cx, cz) = onEdge ? edgeSpot() : (R.range(-W + 1.2, W - 1.2), R.range(-H + 1.2, H - 1.2))
            let r0 = R.range(0.7, 1.3)
            if placed.contains(where: { hyp($0.x - cx, $0.z - cz) < $0.r + r0 + 0.05 }) || nearMascot(cx, cz, r0) { continue }
            var mine = [Placed(x: cx, z: cz, r: r0, cl: cl, layer: 0, cx: cx, cz: cz)]
            let n = 1 + Int(R.next() * 4)
            var k = 1, guardN = 0
            while k < n && guardN < 30 {
                guardN += 1
                let pv = mine[Int(R.next() * Float(mine.count))], r = R.next() < 0.25 ? R.range(0.3, 0.5) : R.range(0.55, 1.15)
                let a = R.range(0, TAU), d = (pv.r + r) * R.range(0.6, 0.85)
                let x = pv.x + cosf(a) * d, z = pv.z + sinf(a) * d
                if abs(x) > W + r * 0.55 || abs(z) > H + r * 0.55 { continue }
                if placed.contains(where: { hyp($0.x - x, $0.z - z) < $0.r + r + 0.05 }) || nearMascot(x, z, r) { continue }
                if mine.contains(where: { hyp($0.x - x, $0.z - z) < ($0.r + r) * 0.55 }) { continue }
                mine.append(Placed(x: x, z: z, r: r, cl: cl, layer: k, cx: cx, cz: cz)); k += 1
            }
            placed += mine
            cl += 1
        }
        // more rafts out to either side, for screens beside the main one
        var outer = 0
        tries = 0
        while outer < clusters * 2 && tries < 800 {
            tries += 1
            let side: Float = outer % 2 == 0 ? 1 : -1
            let cx = side * R.range(W + 0.9, 3 * W - 0.6), cz = R.range(-H + 0.5, H - 0.5)
            let r0 = R.range(0.7, 1.3)
            if placed.contains(where: { hyp($0.x - cx, $0.z - cz) < $0.r + r0 + 0.05 }) { continue }
            var mine = [Placed(x: cx, z: cz, r: r0, cl: cl, layer: 0, cx: cx, cz: cz)]
            let n = 1 + Int(R.next() * 4)
            var k = 1, guardN = 0
            while k < n && guardN < 30 {
                guardN += 1
                let pv = mine[Int(R.next() * Float(mine.count))], r = R.next() < 0.25 ? R.range(0.3, 0.5) : R.range(0.55, 1.15)
                let a = R.range(0, TAU), d = (pv.r + r) * R.range(0.6, 0.85)
                let x = pv.x + cosf(a) * d, z = pv.z + sinf(a) * d
                if placed.contains(where: { hyp($0.x - x, $0.z - z) < $0.r + r + 0.05 }) { continue }
                if mine.contains(where: { hyp($0.x - x, $0.z - z) < ($0.r + r) * 0.55 }) { continue }
                mine.append(Placed(x: x, z: z, r: r, cl: cl, layer: k, cx: cx, cz: cz)); k += 1
            }
            placed += mine
            cl += 1; outer += 1
        }
        for i in placed.indices { placed[i].top = !placed.contains { $0.cl == placed[i].cl && $0.layer > placed[i].layer } }
        var fc = 0
        for i in placed.indices {
            let p = placed[i]
            let inside = (abs(p.x) < W - 0.4 || abs(p.x) > W + 0.6) && abs(p.z) < H - 0.4    // not cut by a screen edge
            if p.top && p.r > 0.55 && inside { placed[i].flower = fc % 2 == 0; fc += 1 }
        }
        if placed.count > MAX_PADS { placed.removeLast(placed.count - MAX_PADS) }

        var sv: [PVert] = [], si: [UInt32] = [], hv: [PVert] = [], hi: [UInt32] = [], dropsI: [DropI] = []
        var stv: [MVert] = [], sti: [UInt32] = []
        func addGeo(_ g: Geo, _ M: M4, mat: Float, pad: Int, col: V3? = nil) {
            let base = UInt32(sv.count)
            for k in 0..<g.p.count {
                let w = M * V4(g.p[k], 1), nn = M * V4(g.n[k], 0)
                let c = col ?? (k < g.c.count ? g.c[k] : V3(1, 1, 1))
                let uv = k < g.uv.count ? g.uv[k] : V2(0, 0)
                sv.append(PVert(pos: V4(w.x, w.y, w.z, Float(pad)), nrm: V4(simd_normalize(V3(nn.x, nn.y, nn.z)), mat), col: V4(c, 1), uv: V4(uv.x, uv.y, 0, 0)))
            }
            si += g.idx.map { $0 + base }
        }
        let petalGeos = [petalGeometry(0.62, 0.15, petalColor), petalGeometry(0.55, 0.14, petalColor), petalGeometry(0.46, 0.12, petalColor)]
        let sepalGeo = petalGeometry(0.58, 0.17) { t, _ in mixc(S_IN, S_TIP, t * t) }
        var stamen = Geo(); do {
            let c = cylinderGeo(0.008, 0.012, 0.13, 5)
            stamen.p = c.0.map { $0 + V3(0, 0.065, 0) }; stamen.n = c.1; stamen.idx = c.2
        }
        var carpel = Geo(); do { let c = cylinderGeo(0.06, 0.07, 0.05, 14); carpel.p = c.0; carpel.n = c.1; carpel.idx = c.2 }

        for (pi, p) in placed.enumerated() {
            let geo = makePadGeo(&R)
            // the pad itself (normals worked out after scaling, as three.js does on the scaled mesh)
            var g = Geo()
            g.p = geo.pos.map { V3($0.x * p.r, $0.y, $0.z * p.r) }; g.idx = geo.idx; g.n = computeNormals(g.p, g.idx); g.uv = geo.uv
            addGeo(g, matrix_identity_float4x4, mat: 0, pad: pi, col: geo.col)
            // dark line where the water clings to the leaf edge
            let hs = p.r * 1.04 + 0.012, hbase = UInt32(hv.count)
            for k in 0..<geo.pos.count {
                let q = geo.pos[k]
                hv.append(PVert(pos: V4(q.x * hs, q.y * 0.2 - 0.012, q.z * hs, Float(pi)), nrm: V4(0, 1, 0, 5), col: V4(0, 0, 0, 1), uv: V4(geo.uv[k].x, geo.uv[k].y, 0, 0)))
            }
            hi += geo.idx.map { $0 + hbase }
            // beads of rainwater
            for _ in 0..<Int(R.next() * 6) {
                let dr = R.range(0.015, 0.045), a = R.range(0.4, TAU - 0.4), rr = R.range(0.15, 0.7) * p.r
                dropsI.append(DropI(p: V4(cosf(a) * rr, 0.012, sinf(a) * rr, dr), pad: V4(Float(pi), 0, 0, 0)))
            }
            if p.flower {
                let fs = R.range(0.85, 1.05) * min(1, p.r + 0.3)
                let F = translation(V3(R.range(-0.2, 0.2) * p.r, 0.04, R.range(-0.2, 0.2) * p.r)) * rotY(R.range(0, TAU)) * scaling(V3(repeating: fs))
                let y0 = R.range(0, TAU)
                func ring(_ geo: Geo, _ mat: Float, _ n: Int, _ tilt: Float, _ s: Float, _ yaw0: Float, _ jit: Float) {
                    for i in 0..<n {
                        let rx = -(tilt + R.range(-jit, jit)), ry = Float(i) / Float(n) * TAU + yaw0 + R.range(-0.12, 0.12), rz = R.range(-0.08, 0.08)
                        let M = F * rotY(ry) * rotX(rx) * rotZ(rz) * scaling(V3(repeating: s * R.range(0.9, 1.08)))
                        addGeo(geo, M, mat: mat, pad: pi)
                    }
                }
                ring(sepalGeo, 2, 4, 0.12, 1.0, y0, 0.05)
                ring(petalGeos[0], 1, 9, 0.38, 1.0, y0 + 0.35, 0.1)
                ring(petalGeos[1], 1, 8, 0.72, 0.95, y0 + 0.7, 0.12)
                ring(petalGeos[2], 1, 7, 1.02, 0.9, y0 + 1.1, 0.12)
                for i in 0..<22 {
                    let a = Float(i) / 22 * TAU
                    let M = F * translation(V3(cosf(a) * 0.07, 0.03, sinf(a) * 0.07)) * rotX(sinf(a) * 0.5) * rotZ(-cosf(a) * 0.5) * scaling(V3(1, R.range(0.8, 1.2), 1))
                    addGeo(stamen, M, mat: 3, pad: pi, col: lin3(0xf5bd1f))
                }
                addGeo(carpel, F * translation(V3(0, 0.06, 0)), mat: 4, pad: pi, col: lin3(0xd9a52a))
            }
            pads.append(Pad(x0: p.x, z0: p.z, x: p.x, z: p.z, r: p.r, cx: p.cx, cz: p.cz, layer: p.layer, yaw: R.range(0, TAU), seed: Float(p.cl) * 1.7, wob: R.range(0, TAU)))
            // the stem trails off into the dark
            var dx = R.range(-1.6, 1.6), dz = R.range(-1.6, 1.6)
            if hyp(p.x + dx - m.x, p.z + dz - m.y) < 1.8 { dx = -dx; dz = -dz }
            tube([V3(p.x, WATER_Y - 0.02, p.z), V3(p.x + dx * 0.15, WATER_Y - 0.5, p.z + dz * 0.15),
                  V3(p.x + dx * 0.6, -1.7, p.z + dz * 0.6), V3(p.x + dx, floorH(p.x + dx, p.z + dz, m) - 0.05, p.z + dz)],
                 0.022 + p.r * 0.012, into: &stv, &sti)
        }
        surfVB = gpu.buf(sv); surfIB = gpu.buf(si); surfCount = si.count
        haloVB = gpu.buf(hv); haloIB = gpu.buf(hi); haloCount = hi.count
        dropIB = gpu.buf(dropsI.isEmpty ? [DropI(p: V4(), pad: V4())] : dropsI); dropCount = dropsI.count
        stemVB = gpu.buf(stv.isEmpty ? [MVert(pos: V4(), nrm: V4())] : stv); stemIB = gpu.buf(sti.isEmpty ? [0, 0, 0] : sti); stemCount = sti.count

        // ---- the pond floor, with the sandy shelf Clawper lies on
        var fv: [MVert] = [], fp: [V3] = []
        let FN = 112
        for j in 0...FN { for i in 0...FN {
            let x = -28 + 56 * Float(i) / Float(FN), z = -28 + 56 * Float(j) / Float(FN)
            fp.append(V3(x, floorH(x, z, m), z))
        } }
        let fi = gridIndices(FN, FN)
        var fn = computeNormals(fp, fi)
        fn = fn.map { $0.y < 0 ? -$0 : $0 }
        for k in 0..<fp.count { fv.append(MVert(pos: V4(fp[k], 0), nrm: V4(fn[k], 0))) }
        floorVB = gpu.buf(fv); floorIB = gpu.buf(fi); floorCount = fi.count

        // ---- stones scattered on the floor (none on the shelf)
        var stones: [StoneI] = []
        var guardS = 0
        while stones.count < 640 && guardS < 4000 {
            guardS += 1
            let x = R.next() < 0.5 ? R.range(-11, 11) : R.range(-26, 26), z = R.range(-11, 11), s = powf(R.next(), 2.2) * 0.34 + 0.06
            if hyp((x - m.x) / 1.35, z - m.y) < 1.9 { continue }
            let q = simd_quatf(rotX(R.range(0, 3)) * rotY(R.range(0, 3)) * rotZ(R.range(0, 3)))
            // HSL (in sRGB) to linear, as three.js setHSL does
            let hh = R.range(0.07, 0.16), ss = R.range(0.04, 0.14), ll = R.range(0.12, 0.34)
            func hsl(_ n: Float) -> Float {
                let k = (n + hh * 12).truncatingRemainder(dividingBy: 12), a = ss * min(ll, 1 - ll)
                let c = ll - a * max(-1, min(k - 3, 9 - k, 1))
                return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
            }
            stones.append(StoneI(pos: V4(x, floorH(x, z, m) + s * 0.2, z, s), q: V4(q.imag, q.real), col: V4(hsl(0), hsl(8), hsl(4), 1)))
        }
        stoneBuf = gpu.buf(stones); stoneCount = stones.count

        // ---- koi
        var skinC: [Canvas] = [], bumpC: [Canvas] = [], metal: [Float] = [], finC: [V3] = []
        for (i, kind) in KOI_KINDS.enumerated() {
            let (c, b) = drawKoi(kind, &R)
            skinC.append(c); bumpC.append(b)
            let sk = SKIN[kind]!
            metal.append(sk.metal); finC.append(lin3(sk.fin))
            let size: Float = i == 9 ? 1.55 : (i > 6 && i < 9 ? R.range(0.62, 0.75) : R.range(0.92, 1.32))
            let depth = R.range(-1.6, -0.9)
            let base = R.range(0.42, 0.7) * (0.75 + 0.25 * size)
            koi.append(Koi(x: R.range(-LW + 1.5, LW - 1.5), z: R.range(-LH + 1.5, LH - 1.5), a: R.range(-.pi, .pi), size: size, depth: depth, depthT: depth,
                           top: WATER_Y - 0.27 * size - 0.04, base: base, speed: base * 0.6, phase: R.range(0, TAU), finPh: R.range(0, TAU),
                           seed: R.range(0, 100), f1: R.range(0.6, 1.4), f2: R.range(0.6, 1.4), droop: R.range(0.5, 0.8) * (R.next() < 0.5 ? -1 : 1),
                           modeUntil: R.range(2, 14), kind: i))
        }
        koiMetal = metal; koiFin = finC
        skins = arrayTexture(gpu, skinC); skinBumps = arrayTexture(gpu, bumpC)
        if let cmd = gpu.queue.makeCommandBuffer(), let b = cmd.makeBlitCommandEncoder() {
            b.generateMipmaps(for: skins); b.generateMipmaps(for: skinBumps); b.endEncoding(); cmd.commit(); cmd.waitUntilCompleted()
        }

        // ---- pollen in streaks, fallen leaves, water striders
        let streaks = (0..<9).map { _ in (R.range(-LW, LW), R.range(-LH, LH), R.range(0, .pi)) }
        for i in 0..<260 {
            let (sx, sz, sa) = streaks[i % streaks.count], d = R.range(-1.6, 1.6), w = R.range(-0.25, 0.25)
            pollen.append(V2(sx + cosf(sa) * d - sinf(sa) * w, sz + sinf(sa) * d + cosf(sa) * w))
        }
        for c: UInt32 in [0x8a6a2a, 0x6e4a22, 0x9a8a3a, 0x7a5a30, 0x5c4a2a, 0xa8823a, 0x6b6a34] {
            let s = R.range(0.16, 0.3)
            leaves.append(FloatLeaf(x: R.range(-LW, LW), z: R.range(-LH, LH), rot: R.range(0, TAU), spin: R.range(-0.08, 0.08), sx: s, sz: s * R.range(0.7, 1.1), col: lin3(c)))
        }
        self.R = R
        for _ in 0..<5 {
            var x: Float = 0, z: Float = 0, n = 0
            repeat { x = R.range(-LW + 0.5, LW - 0.5); z = R.range(-LH + 0.5, LH - 0.5); n += 1 } while padAt(x, z) != nil && n < 30
            striders.append(Strider(x: x, z: z, a: R.range(0, TAU), v: 0, next: R.range(0, 3)))
        }
        self.R = R
    }

    func padAt(_ x: Float, _ z: Float) -> Int? {
        for (i, p) in pads.enumerated() where hyp(p.x - x, p.z - z) < p.r * 0.93 { return i }
        return nil
    }

    // ---- ripples
    func disturb(_ x: Float, _ z: Float, _ amp: Float, _ rad: Float) {
        let N = SIM_N
        let gi = (x / (2 * SIM_S) + 0.5) * Float(N), gj = (0.5 - z / (2 * SIM_S)) * Float(N)
        let r = Int(ceilf(rad * 2.2)), ci = Int(gi.rounded()), cj = Int(gj.rounded())
        for dj in -r...r { for di in -r...r {
            let i = ci + di, j = cj + dj
            if i < 1 || j < 1 || i >= N - 1 || j >= N - 1 { continue }
            let d2 = (Float(i) - gi) * (Float(i) - gi) + (Float(j) - gj) * (Float(j) - gj)
            cur[j * N + i] += amp * expf(-d2 / (rad * rad))
        } }
    }
    func sampleH(_ x: Float, _ z: Float) -> V3 {
        let N = SIM_N
        let i = Int(((x / (2 * SIM_S) + 0.5) * Float(N)).rounded()), j = Int(((0.5 - z / (2 * SIM_S)) * Float(N)).rounded())
        if i < 1 || j < 1 || i >= N - 1 || j >= N - 1 { return V3(0, 0, 0) }
        let idx = j * N + i
        return V3(cur[idx], cur[idx + 1] - cur[idx - 1], -(cur[idx + N] - cur[idx - N]))
    }
    func simStep() {
        let N = SIM_N, C2: Float = 0.3, DAMP: Float = 0.987
        cur.withUnsafeBufferPointer { c in
            edgeDamp.withUnsafeBufferPointer { e in
                prev.withUnsafeMutableBufferPointer { p in
                    for j in 1..<(N - 1) {
                        let row = j * N
                        for i in 1..<(N - 1) {
                            let idx = row + i, h = c[idx]
                            let lap = c[idx - 1] + c[idx + 1] + c[idx - N] + c[idx + N] - 4 * h
                            p[idx] = (h + (h - p[idx]) * DAMP + C2 * lap) * e[idx]
                        }
                    }
                }
            }
        }
        swap(&cur, &prev)
    }

    // ---- small life
    func splash(_ x: Float, _ y: Float, _ z: Float, _ n: Int, _ power: Float = 1) {
        for _ in 0..<n {
            let a = R.range(0, TAU), h = R.range(0.3, 1) * power
            splashes[splIdx] = Splash(x: x, y: y, z: z, vx: cosf(a) * h * 0.8, vy: R.range(1.2, 2.2) * power, vz: sinf(a) * h * 0.8,
                                      life: R.range(0.18, 0.35) * (power > 1 ? 1.8 : 1))
            splIdx = (splIdx + 1) % splashes.count
        }
    }
    func spawnBubble(_ x: Float, _ z: Float, _ y: Float) {
        guard let i = bubbles.firstIndex(where: { !$0.live }) else { return }
        let s = R.range(0.014, 0.04)
        bubbles[i] = Bubble(x: x, y: y, z: z, s: s, v: 0.7 + s * 22, ph: R.range(0, TAU), live: true)
    }
    var mascotTop: Float { shelfTop + 0.6 * MASCOT_SCALE }
    /// how far a fish over Clawper must keep above it (0 = not over it)
    func overMascot(_ x: Float, _ z: Float, _ reach: Float) -> Float {
        let d = hyp((x - mascot.x) / 1.25, z - mascot.y)
        return 1 - smooth(reach * 0.55, reach, d)
    }

    func update(dt: Float, t: Float) {
        // weather: gusts drive the rain, the breeze on the water and the light
        gust = 0.5 + 0.5 * sinf(t * 0.13 + sinf(t * 0.031) * 2.2)
        wind = 1.0 + 2.6 * gust
        light = 0.86 + 0.2 * sinf(t * 0.045 + 1.0) * sinf(t * 0.021) + 0.06 * sinf(t * 0.3)
        surfWind = 0.028 + 0.06 * gust
        updateRain(dt); updateSplashes(dt)
        updateKoi(dt, t)
        updateBubbles(dt, t); updateStriders(dt, t); updateDrift(dt, t)
        acc += dt
        var steps = 0
        while acc >= 1.0 / 60 && steps < 3 { simStep(); acc -= 1.0 / 60; steps += 1 }
        if steps == 3 { acc = 0 }
        // pads ride the swell together and tug gently on their stems
        for i in pads.indices {
            var p = pads[i]
            let h = sampleH(p.cx, p.cz)
            p.x = p.x0 + 0.06 * sinf(t * 0.13 + p.seed) + 0.025 * gust
            p.z = p.z0 + 0.06 * cosf(t * 0.11 + p.seed * 1.3)
            p.wobT *= expf(-3 * dt)
            p.y = WATER_Y + 0.05 + Float(p.layer) * 0.016 + clampf(h.x * 0.03, -0.02, 0.02) + sinf(t * 0.8 + p.seed) * 0.005
            p.rx = clampf(h.z * 0.05, -0.006, 0.006) + p.wobT * 0.012 * sinf(t * 16 + p.wob)
            p.rz = clampf(-h.y * 0.05, -0.006, 0.006) + p.wobT * 0.012 * cosf(t * 14 + p.wob)
            p.ry = p.yaw + 0.05 * sinf(t * 0.09 + p.seed * 2)
            pads[i] = p
        }
        // Clawper follows whichever fish is passing over, otherwise gazes up at the rain
        let fm = V3(mascot.x, mascotTop, mascot.y)
        var best: Float = 3.2, look = V2(0.15 * sinf(t * 0.07), 0.55 + 0.25 * sinf(t * 0.05))
        for k in koi {
            let d = hyp(k.x - fm.x, k.z - fm.z)
            if d < best {
                best = d
                let dx = k.x - fm.x, dz = -(k.z - fm.z)
                let c = cosf(-mascotYaw), s = sinf(-mascotYaw)
                look = V2(clampf((dx * c - dz * s) / 1.6, -1, 1), clampf((dx * s + dz * c) / 1.6, -1, 1))
            }
        }
        mascotLook += (look - mascotLook) * min(1, dt * 2.5)
        // now and then a little bubble from Clawper drifts up and rings the surface
        if t > nextMascotBubble {
            nextMascotBubble = t + R.range(10, 24)
            for _ in 0..<(1 + Int(R.next() * 2)) {
                spawnBubble(mascot.x + R.range(-0.12, 0.12), mascot.y - 0.25 * MASCOT_SCALE + R.range(-0.1, 0.1), mascotTop + 0.05)
            }
        }
    }

    func updateKoi(_ dt: Float, _ t: Float) {
        // every so often one fish swims over to see Clawper
        if t > nextVisit {
            nextVisit = t + R.range(35, 70)
            let i = Int(R.next() * Float(koi.count))
            koi[i].target = V4(mascot.x + R.range(-0.4, 0.4), mascot.y + R.range(-0.3, 0.3), t, t + R.range(8, 12))
            koi[i].visiting = true
        }
        for i in koi.indices {
            var k = koi[i]
            if t > k.modeUntil {
                if k.mode != 0 { k.mode = 0; k.modeUntil = t + R.range(6, 18) }
                else {
                    let r = R.next()
                    if r < 0.3 { k.mode = 1; k.modeUntil = t + R.range(3, 8) }
                    else if r < 0.5 { k.mode = 2; k.modeUntil = t + R.range(4, 6.5); k.mouthAt = 0 }
                    else { k.modeUntil = t + R.range(5, 14) }
                }
            }
            var turn = sinf(t * 0.23 * k.f1 + k.seed) * 0.45 + sinf(t * 0.61 * k.f2 + k.seed * 2) * 0.28 + k.kick
            var want = k.base * (0.45 + 0.75 * powf(0.5 + 0.5 * sinf(t * 0.19 * k.f2 + k.seed * 3), 2))
            k.depthT = min(k.top - 0.1, -1.35 + 0.55 * sinf(t * 0.05 * k.f1 + k.seed))
            if k.mode == 1 { want = 0.04; turn *= 0.35 }
            if k.mode == 2 {
                k.depthT = k.top; want = k.base * 0.35
                if k.depth > k.top - 0.06 && t > k.mouthAt {
                    let hx = k.x + cosf(k.a) * k.size * 0.95, hz = k.z - sinf(k.a) * k.size * 0.95
                    if padAt(hx, hz) == nil { disturb(hx, hz, -0.55, 1.2); spawnBubble(hx, hz, WATER_Y - 0.12) }
                    k.mouthAt = t + R.range(0.9, 1.8)
                }
            }
            // stay in frame
            let over = max(abs(k.x) - (LW - 2.0), abs(k.z) - (LH - 1.8))
            if over > 0 {
                turn += clampf(wrapAngle(atan2f(k.z, -k.x) - k.a) * 3, -2.5, 2.5) * clampf(over / 1.2, 0, 1.6)
                if k.mode == 1 { want = k.base * 0.4 }
            }
            // loose schooling: drift toward neighbours' heading and company, but keep personal space
            var ax: Float = 0, az: Float = 0, cxs: Float = 0, czs: Float = 0, nn = 0
            for j in koi.indices where j != i {
                let o = koi[j]
                let dx = o.x - k.x, dz = o.z - k.z, dd = hyp(dx, dz)
                if dd < 3.4 { ax += cosf(o.a); az += sinf(o.a); cxs += dx; czs += dz; nn += 1 }
                let space = 0.75 * (k.size + o.size)
                if dd < space && abs(o.depth - k.depth) < 0.4 { turn += clampf(wrapAngle(atan2f(dz, -dx) - k.a), -1, 1) * (space - dd) * 1.6 }
            }
            if nn > 0 && k.mode == 0 {
                turn += wrapAngle(atan2f(az, ax) - k.a) * 0.22
                turn += clampf(wrapAngle(atan2f(-czs, cxs) - k.a), -1, 1) * 0.12
            }
            // curiosity: come and see (now and then, Clawper)
            var maxTurn = 0.5 + 1.9 * k.speed
            if let tg = k.target, t > tg.w { k.target = nil; k.visiting = false }
            if let tg = k.target, t > tg.z {
                let dx = tg.x - k.x, dz = tg.y - k.z, dd = hyp(dx, dz)
                let hover = k.visiting ? mascotTop + 0.3 + 0.2 * k.size : k.top - 0.05
                if dd > 1.0 * k.size { turn += clampf(wrapAngle(atan2f(-dz, dx) - k.a) * 2.4, -2.4, 2.4); want = k.base * (k.visiting ? 1.2 : 1.9); k.depthT = k.visiting ? hover : k.top - 0.2 }
                else { want = k.base * (k.visiting ? 0.25 : 0.45); k.depthT = hover }
                if k.mode != 0 { k.mode = 0; k.modeUntil = t + 6 }
            }
            // startle: snap round and dart away
            if t < k.fleeUntil { turn = clampf(wrapAngle(k.fleeA - k.a) * 9, -9, 9); maxTurn = 9; want = k.base * 1.5; k.depthT = -1.9 }
            want += k.burst; k.burst *= expf(-2.6 * dt); k.kick *= expf(-4 * dt)
            // keep clear of Clawper lying on the shelf
            let above = mascotTop + 0.16 + 0.2 * k.size
            let near = overMascot(k.x, k.z, 2.4 + k.size * 0.6)
            if near > 0 { k.depthT = min(max(k.depthT, mixf(k.depthT, above + 0.1, near)), k.top - 0.02) }
            // ----- move
            k.turn += (clampf(turn, -maxTurn, maxTurn) - k.turn) * min(1, dt * (t < k.fleeUntil ? 12 : 3))
            k.a = wrapAngle(k.a + k.turn * dt)
            let effort = clampf((want - k.speed) / k.base, 0, 1.5)
            k.speed += (want - k.speed) * min(1, dt * (want > k.speed ? 2.2 : 0.55))
            k.x += cosf(k.a) * k.speed * dt
            k.z -= sinf(k.a) * k.speed * dt
            k.depth += (k.depthT - k.depth) * min(1, dt * 0.55)
            if overMascot(k.x, k.z, 1.5 + k.size * 0.5) > 0.01 { k.depth = max(k.depth, above) }
            // ----- body wave: travels head to tail, grows with effort
            let sf = clampf(k.speed / (k.base * 1.3), 0, 1.4)
            k.phase += dt * (1.6 + 4.2 * sf / sqrtf(k.size) + 5 * effort)
            k.amp += (min(0.045 + 0.085 * sf + 0.13 * min(effort, 1.2) + 0.02 * abs(k.turn), 0.27) - k.amp) * min(1, dt * 5)
            k.finPh += dt * (2.6 + 3.2 * sf + 4 * effort)
            // paired fins: tucked back when moving fast, spread and sculling when hovering, flared to brake into a turn
            let slow = 1 - min(sf, 1)
            let scull = sinf(k.finPh) * (0.14 + 0.3 * slow)
            k.feather = cosf(k.finPh) * (0.1 + 0.22 * slow)
            k.sweep += (mixf(0.1, 0.62, min(sf * 1.1, 1)) - k.sweep) * min(1, dt * 3)
            k.sL = clampf(k.sweep + scull - k.turn * 0.22, -0.15, 0.85)
            k.sR = clampf(k.sweep - scull + k.turn * 0.22, -0.15, 0.85)
            k.spread = mixf(1.12, 0.72, min(sf, 1)); k.wv = 0.22 + 0.2 * slow
            koi[i] = k
        }
    }

    func updateRain(_ dt: Float) {
        let rate = (0.45 + 3.4 * powf(gust, 2.4)) * rainK * 3      // about 1–2 drops a second per screen, more as a gust passes
        spawnAcc += rate * dt
        for i in drops.indices {
            var d = drops[i]
            if !d.alive && spawnAcc >= 1 {
                d = RainDrop(x: R.range(-3 * LW - 2.5, 3 * LW), y: R.range(18, 24), z: R.range(-LH, LH), v: R.range(17, 24), alive: true)
                spawnAcc -= 1
            }
            if !d.alive { drops[i] = d; continue }
            d.y -= d.v * dt; d.x += wind * dt
            if d.y <= WATER_Y {
                if let p = padAt(d.x, d.z) { splash(d.x, WATER_Y + 0.1, d.z, 3, 0.7); pads[p].wobT = 1 }
                else {
                    disturb(d.x, d.z, -R.range(0.6, 1.2), 1.5)
                    splash(d.x, WATER_Y, d.z, 5)
                    for j in koi.indices where koi[j].depth > koi[j].top - 0.3 && hyp(koi[j].x - d.x, koi[j].z - d.z) < 0.8 {
                        koi[j].burst += koi[j].base * 1.1; koi[j].kick = R.range(-2, 2)
                    }
                }
                d.alive = false
            }
            drops[i] = d
        }
        spawnAcc = min(spawnAcc, 5)
    }
    func updateSplashes(_ dt: Float) {
        for i in splashes.indices where splashes[i].life > 0 {
            var s = splashes[i]
            s.life -= dt
            if s.life <= 0 { s.y = -999 } else { s.vy -= 9.8 * dt; s.x += s.vx * dt; s.y += s.vy * dt; s.z += s.vz * dt }
            splashes[i] = s
        }
    }
    func updateBubbles(_ dt: Float, _ t: Float) {
        if t > nextBubble {
            nextBubble = t + R.range(2.5, 7)
            let x = R.range(-LW, LW), z = R.range(-LH, LH)
            if overMascot(x, z, 1.6) == 0 {
                for _ in 0..<(1 + Int(R.next() * 3)) { spawnBubble(x + R.range(-0.1, 0.1), z + R.range(-0.1, 0.1), floorH(x, z, mascot) + R.range(0.05, 0.5)) }
            }
        }
        for i in bubbles.indices where bubbles[i].live {
            var b = bubbles[i]
            b.y += b.v * dt; b.x += sinf(t * 7 + b.ph) * 0.05 * dt
            if b.y >= WATER_Y - 0.02 { b.live = false; if padAt(b.x, b.z) == nil { disturb(b.x, b.z, 0.3, 0.9) } }
            bubbles[i] = b
        }
    }
    func drift(_ p: inout V2, _ dt: Float, _ t: Float, _ k: Float) {   // slow surface current + wind, nudged by passing ripples
        let h = sampleH(p.x, p.y)
        p.x += (0.012 * wind + 0.03 * sinf(p.y * 0.7 + t * 0.1) - h.y * 2.5) * dt * k
        p.y += (0.03 * cosf(p.x * 0.6 + t * 0.08) - h.z * 2.5) * dt * k
        let W = LW + 0.6, H = LH + 0.6
        if p.x > W { p.x -= 2 * W }; if p.x < -W { p.x += 2 * W }; if p.y > H { p.y -= 2 * H }; if p.y < -H { p.y += 2 * H }
    }
    func updateDrift(_ dt: Float, _ t: Float) {
        for i in pollen.indices { drift(&pollen[i], dt, t, 1) }
        for i in leaves.indices {
            var p = V2(leaves[i].x, leaves[i].z)
            drift(&p, dt, t, 0.8)
            leaves[i].x = p.x; leaves[i].z = p.y; leaves[i].rot += leaves[i].spin * dt
        }
    }
    func updateStriders(_ dt: Float, _ t: Float) {
        for i in striders.indices {
            var s = striders[i]
            if t > s.next {                    // a quick stroke, then a long glide to a stop
                s.next = t + (R.next() < 0.3 ? R.range(0.25, 0.5) : R.range(0.8, 3.2))
                s.a += R.range(-1.3, 1.3)
                if abs(s.x) > LW - 0.6 || abs(s.z) > LH - 0.6 { s.a = atan2f(s.z, -s.x) + R.range(-0.5, 0.5) }
                s.v = R.range(1.4, 2.8)
                disturb(s.x, s.z, -0.1, 0.8)
            }
            let nx = s.x + cosf(s.a) * s.v * dt, nz = s.z - sinf(s.a) * s.v * dt
            if padAt(nx, nz) != nil { s.a += .pi + R.range(-0.6, 0.6); s.v *= 0.5 } else { s.x = nx; s.z = nz }
            s.v *= expf(-4.5 * dt)
            striders[i] = s
        }
    }

    /// Writes this frame's instance data into a ring buffer slot. Returns the counts drawn.
    func write(_ buf: MTLBuffer) -> (sprites: Int, bubbles: Int, rain: Int, segs: Int) {
        let base = buf.contents()
        let pm = (base + OFF_PADM).bindMemory(to: M4.self, capacity: MAX_PADS)
        for (i, p) in pads.enumerated() { pm[i] = translation(V3(p.x, p.y, p.z)) * rotX(p.rx) * rotY(p.ry) * rotZ(p.rz) }
        let ku = (base + OFF_KOI).bindMemory(to: KoiU.self, capacity: 16)
        let fu = (base + OFF_FIN).bindMemory(to: FinU.self, capacity: 64)
        let mk = (base + OFF_MKOI).bindMemory(to: V4.self, capacity: 32)
        for (i, k) in koi.enumerated() {
            let bend = clampf(-k.turn * 0.085, -0.26, 0.26), ampN = clampf(k.amp / 0.14, 0.25, 1.4)
            func off(_ x0: Float) -> Float { let tt = (1 - x0) * 0.5; return k.amp * (0.16 + 0.84 * powf(tt, 1.7)) * sinf(k.phase - 5.2 * tt) + bend * tt * tt }
            let model = translation(V3(k.x, k.depth, k.z)) * rotY(k.a) * rotX(clampf(-k.turn * 0.1, -0.3, 0.3)) * scaling(V3(repeating: k.size))
            let metal = koiMetal[k.kind]
            ku[i] = KoiU(model: model, wave: V4(k.amp, k.phase, bend, ampN), fin: V4(k.finPh, k.droop, k.turn, Float(k.kind)),
                         mat: V4(metal, metal > 0 ? 0.34 : 0.46, metal > 0 ? 1.0 : 0.55, off(0.81)), finCol: V4(koiFin[k.kind], 0))
            let fp = k.finPh, zo = off(0.52), zo2 = off(-0.08), fi = Float(i)
            fu[i * 4 + 0] = FinU(a: V4(fp, k.wv, k.spread + 0.12 * sinf(fp), 0.54), b: V4(0.28 + k.feather, -k.sL, 1, fi), pos: V4(0.52, -0.05, 0.185 + zo, 0))
            fu[i * 4 + 1] = FinU(a: V4(fp + .pi, k.wv, k.spread - 0.12 * sinf(fp), 0.54), b: V4(-0.28 + k.feather, k.sR, -1, fi), pos: V4(0.52, -0.05, -0.185 + zo, 0))
            fu[i * 4 + 2] = FinU(a: V4(fp * 0.8 + 1.5, k.wv * 0.8, k.spread, 0.32), b: V4(0.5, -(k.sL * 0.5 + 0.45 + 0.12 * sinf(fp * 0.8)), 1, fi), pos: V4(-0.08, -0.1, 0.12 + zo2, 0))
            fu[i * 4 + 3] = FinU(a: V4(fp * 0.8 + 4.6, k.wv * 0.8, k.spread, 0.32), b: V4(-0.5, k.sR * 0.5 + 0.45 - 0.12 * sinf(fp * 0.8), -1, fi), pos: V4(-0.08, -0.1, -0.12 + zo2, 0))
            mk[i * 2] = V4(k.x, k.z, k.a, k.size); mk[i * 2 + 1] = V4(k.depth, 0, 0, 0)
        }
        let mp = (base + OFF_MPAD).bindMemory(to: V4.self, capacity: MAX_PADS)
        for (i, p) in pads.enumerated() { mp[i] = V4(p.x, p.z, p.r * 0.95, 0) }
        // sprites: splashes and pollen
        let sp = (base + OFF_SPRITE).bindMemory(to: Sprite.self, capacity: MAX_SPRITES)
        var ns = 0
        let splC = lin(0xe8eff4), polC = lin(0xc9cf9a)
        for s in splashes where s.life > 0 && ns < MAX_SPRITES { sp[ns] = Sprite(pos: V4(s.x, s.y, s.z, 0.05), col: V4(splC.x, splC.y, splC.z, 0.8)); ns += 1 }
        for p in pollen where ns < MAX_SPRITES { sp[ns] = Sprite(pos: V4(p.x, WATER_Y + 0.006, p.y, 0.028), col: V4(polC.x, polC.y, polC.z, 0.55)); ns += 1 }
        let bp = (base + OFF_BUBBLE).bindMemory(to: Sprite.self, capacity: MAX_BUBBLES)
        var nb = 0
        let bubC = lin(0x9fb4b0)
        for b in bubbles where b.live && nb < MAX_BUBBLES { bp[nb] = Sprite(pos: V4(b.x, b.y, b.z, b.s), col: V4(bubC.x, bubC.y, bubC.z, 0.55)); nb += 1 }
        // line segments: rain streaks, then the striders' legs
        let sg = (base + OFF_SEG).bindMemory(to: Seg.self, capacity: MAX_SEGS)
        var ng = 0
        let rainC = lin(0xdfe7ee)
        for d in drops where d.alive && ng < MAX_SEGS - 40 {
            sg[ng] = Seg(a: V4(d.x, d.y, d.z, 1), b: V4(d.x - wind * 0.025, d.y + 0.45, d.z, 0.4), col: V4(rainC.x, rainC.y, rainC.z, 0.3)); ng += 1
        }
        let nRain = ng
        let legs: [(V2, V2)] = [(V2(0.01, 0), V2(0.075, 0.07)), (V2(0.01, 0), V2(0.075, -0.07)), (V2(-0.01, 0), V2(-0.085, 0.06)), (V2(-0.01, 0), V2(-0.085, -0.06)),
                                (V2(0.03, 0), V2(0.06, 0.02)), (V2(0.03, 0), V2(0.06, -0.02)), (V2(-0.035, 0), V2(0.04, 0))]
        let stC = lin(0x14110b)
        for s in striders {
            let c = cosf(s.a), sn = sinf(s.a)
            func w(_ p: V2) -> V3 { V3(s.x + p.x * c + p.y * sn, WATER_Y + 0.008, s.z - p.x * sn + p.y * c) }
            for (a, b) in legs where ng < MAX_SEGS { sg[ng] = Seg(a: V4(w(a), 1), b: V4(w(b), 1), col: V4(stC.x, stC.y, stC.z, 1)); ng += 1 }
        }
        let lf = (base + OFF_LEAF).bindMemory(to: SIMD4<Float>.self, capacity: 24)
        for (i, l) in leaves.enumerated() {
            lf[i * 3] = V4(l.x, WATER_Y + 0.012, l.z, l.rot); lf[i * 3 + 1] = V4(l.col, 1); lf[i * 3 + 2] = V4(l.sx, l.sz, 0, 0)
        }
        return (ns, nb, nRain, ng)
    }
}

// ------------------------------------------------------------------ the place
final class PondStop: Stop {
    let name = "Koi Pond"
    let arrives = Channel.down
    let leaves = Channel.sky
    var viewYawLimit: Float { 0.4 }
    /// on 5K-class screens, render a little under full size (the water hides it)
    var bigScreenScale: Double { 0.85 }
    private let gpu: GPU
    private let shared: SharedObjects
    private let skyPSO, maskPSO, floorPSO, stonePSO, stemPSO, koiPSO, finPSO, fanPSO, eyePSO, bubblePSO, mascotPSO1: MTLRenderPipelineState
    private let waterPSO, padPSO, haloPSO, dropPSO, leafPSO, spritePSO, segPSO, bgPSO: MTLRenderPipelineState
    private let skyTex, maskTex: MTLTexture
    private let simTex: [MTLTexture]
    private let frames: [MTLBuffer]
    private var slot = 0
    private var counts = (sprites: 0, bubbles: 0, rain: 0, segs: 0)
    private var under: [String: (color: MTLTexture, depth: MTLTexture)] = [:]
    private var frameNo = 0, skyFrame = -1
    private var t: Float = 60
    private var visitSeed: UInt64 = 1

    private var statics: PondStatics?
    private var scene: PondScene?
    private var building: DispatchGroup?
    private var built: (PondStatics, PondScene, Float)?
    private let lock = NSLock()
    private var simGrad = [Float](repeating: 0, count: SIM_N * SIM_N * 2)
    /// profiling: letters of the passes to leave out (u under, k koi, p pads, s sprites, y sky)
    private let skip = ProcessInfo.processInfo.environment["JOURNEY_POND_SKIP"] ?? ""

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        func blended(_ vs: String, _ fs: String, samples: Int, keepAlpha: Bool = false, depth: Bool = true) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            guard let v = gpu.lib.makeFunction(name: vs), let f = gpu.lib.makeFunction(name: fs) else {
                throw JourneyError(description: "missing shader \(vs)/\(fs)")
            }
            d.vertexFunction = v; d.fragmentFunction = f
            d.colorAttachments[0].pixelFormat = GPU.hdr
            if depth { d.depthAttachmentPixelFormat = GPU.depthFmt }
            d.rasterSampleCount = samples
            let c = d.colorAttachments[0]!
            c.isBlendingEnabled = true
            c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
            c.sourceRGBBlendFactor = .sourceAlpha; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.sourceAlphaBlendFactor = keepAlpha ? .zero : .one; c.destinationAlphaBlendFactor = keepAlpha ? .one : .oneMinusSourceAlpha
            return try gpu.device.makeRenderPipelineState(descriptor: d)
        }
        skyPSO = try gpu.pso("fsq_vs", "pond_sky_fs", samples: 1, depth: false)
        maskPSO = try gpu.pso("fsq_vs", "pond_mask_fs", format: .rg8Unorm, samples: 1, depth: false)
        floorPSO = try gpu.pso("pond_floor_vs", "pond_floor_fs", samples: 1)
        stonePSO = try gpu.pso("pond_stone_vs", "pond_stone_fs", samples: 1)
        stemPSO = try gpu.pso("pond_floor_vs", "pond_stem_fs", samples: 1)
        koiPSO = try gpu.pso("pond_koi_vs", "pond_koi_fs", samples: 1)
        finPSO = try blended("pond_koi_vs", "pond_fin_fs", samples: 1, keepAlpha: true)
        fanPSO = try blended("pond_fan_vs", "pond_fin_fs", samples: 1, keepAlpha: true)
        eyePSO = try gpu.pso("pond_eye_vs", "pond_eye_fs", samples: 1)
        bubblePSO = try blended("pond_sprite_vs", "pond_bubble_fs", samples: 1, keepAlpha: true)
        mascotPSO1 = try gpu.pso("mascot_vs", "mascot_fs", samples: 1)
        waterPSO = try gpu.pso("pond_water_vs", "pond_water_fs")
        padPSO = try gpu.pso("pond_pad_vs", "pond_pad_fs")
        haloPSO = try blended("pond_pad_vs", "pond_halo_fs", samples: GPU.samples)
        dropPSO = try blended("pond_drop_vs", "pond_drop_fs", samples: GPU.samples)
        leafPSO = try gpu.pso("pond_leaf_vs", "pond_leaf_fs")
        spritePSO = try blended("pond_sprite_vs", "pond_sprite_fs", samples: GPU.samples)
        segPSO = try blended("pond_seg_vs", "pond_seg_fs", samples: GPU.samples)
        bgPSO = try gpu.pso("fsq_vs", "pond_bg_fs")
        skyTex = gpu.tex(512, 512, GPU.hdr, [.renderTarget, .shaderRead], .private)
        maskTex = gpu.tex(512, 512, .rg8Unorm, [.renderTarget, .shaderRead], .private)
        simTex = (0..<3).map { _ in gpu.tex(SIM_N, SIM_N, .rg16Float, .shaderRead, .shared) }
        frames = (0..<3).map { _ in gpu.device.makeBuffer(length: FRAME_BYTES, options: .storageModeShared)! }
    }

    // ---- building a visit's pond (her drawings take a moment, so off the render thread)
    func prepare(_ visit: Visit) {
        visitSeed = visit.seed ^ 0x6b6f_6900
        let t0 = 30 + 200 * visit.r(7101)
        let seed = visitSeed, have = statics
        let g = DispatchGroup()
        g.enter()
        building = g
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { g.leave(); return }
            let st = have ?? PondStatics(gpu: self.gpu)
            let sc = PondScene(gpu: self.gpu, seed: seed)
            // a few seconds of life before we see it, so the rain has already left rings and the fish are swimming
            var tt = t0
            for _ in 0..<150 { sc.update(dt: 1.0 / 30, t: tt); tt += 1.0 / 30 }
            self.lock.lock(); self.built = (st, sc, tt); self.lock.unlock()
            g.leave()
        }
    }
    /// Takes up a finished build; with `wait`, blocks until it is done.
    @discardableResult private func ready(wait: Bool) -> Bool {
        if let g = building {
            if wait { g.wait() } else if g.wait(timeout: .now()) != .success { return scene != nil }
            building = nil
            lock.lock()
            if let b = built { statics = b.0; scene = b.1; t = b.2; built = nil; upload(b.1) }
            lock.unlock()
        }
        return scene != nil
    }

    func step(dt: Float) {
        frameNo += 1
        guard ready(wait: false), let sc = scene else { return }
        t += dt
        sc.update(dt: min(dt, 0.05), t: t)
        upload(sc)
    }

    private func upload(_ sc: PondScene) {
        slot = (slot + 1) % 3
        counts = sc.write(frames[slot])
        // ripple slopes for the water shader (her ×3, clamped)
        let N = SIM_N
        sc.cur.withUnsafeBufferPointer { c in
            simGrad.withUnsafeMutableBufferPointer { g in
                for j in 1..<(N - 1) {
                    for i in 1..<(N - 1) {
                        let idx = j * N + i
                        g[idx * 2] = clampf((c[idx + 1] - c[idx - 1]) * 3, -8, 8)
                        g[idx * 2 + 1] = clampf(-(c[idx + N] - c[idx - N]) * 3, -8, 8)
                    }
                }
            }
        }
        var half = [UInt16](repeating: 0, count: N * N * 2)
        simGrad.withUnsafeMutableBytes { src in
            half.withUnsafeMutableBytes { dst in
                var s = vImage_Buffer(data: src.baseAddress, height: 1, width: vImagePixelCount(N * N * 2), rowBytes: N * N * 8)
                var d = vImage_Buffer(data: dst.baseAddress, height: 1, width: vImagePixelCount(N * N * 2), rowBytes: N * N * 4)
                vImageConvert_PlanarFtoPlanar16F(&s, &d, 0)
                simTex[slot].replace(region: MTLRegionMake2D(0, 0, N, N), mipmapLevel: 0, withBytes: dst.baseAddress!, bytesPerRow: N * 4)
            }
        }
    }

    // ---- camera, light and the hour
    private struct View { var cam = Cam(); var u = PondU(); var rig = LightRig(); var fade: Float = 1; var tilted = false }

    private func view(size: V2, phase: Phase, sc: PondScene) -> View {
        var v = View()
        let aspect = size.x / size.y
        let halfH = 9.4 / sqrtf(1 + aspect * aspect)        // her framing: a fixed diagonal at the water
        let d = halfH / tanf(FOVY / 2)
        var eye = V3(0, WATER_Y + d, 0)
        var pitch: Float = -.pi / 2
        var rainK: Float = 1
        switch phase {
        case .idle: break
        case .arriving(let a):
            // down out of the dark, from high above the pond
            let k = ease(clamp01(a))
            eye.y = WATER_Y + d * mixf(2.3, 1, k)
            v.fade = smooth(0.0, 0.55, a)
        case .leaving(let l):
            // the camera tilts up from the water, past the trees, to the bright sky
            let k = ease(clamp01(l / 0.8))
            pitch = mixf(-.pi / 2, 0.95, k)
            eye += V3(0, 1.5 * k, 3.0 * k)
            rainK = 1 - 0.7 * k
            v.tilted = k > 0.02
        }
        sc.rainK = rainK
        // secondary screens look further across the pond
        eye.x += max(-1.5, min(1.5, CamView.screensX)) * 2 * halfH * aspect
        eye.z -= max(-1.5, min(1.5, CamView.screensY)) * 2 * halfH
        let fwd = V3(0, sinf(pitch), -cosf(pitch)), up = V3(0, cosf(pitch), sinf(pitch))
        let near: Float = 0.1, far: Float = 220
        let proj = perspective(fovy: FOVY, aspect: aspect, near: near, far: far)
        v.cam.viewProj = proj * lookAt(eye, eye + fwd, up)
        v.cam.invViewProj = v.cam.viewProj.inverse
        v.cam.camPos = V4(eye, t)
        let projY = 1 / tanf(FOVY / 2)
        v.cam.viewport = V4(size.x, size.y, projY, 2 / (projY * size.y))

        // her overcast daylight, carried through the hour
        let w = shared.world
        let day = w.day, dusk = w.dusk, night = w.night
        let light = sc.light
        let dayAmt = day + 0.5 * dusk + 0.07 * night
        let sunC = lin3(0xfff1de) * day + V3(1.0, 0.62, 0.36) * 0.55 * dusk + V3(0.55, 0.65, 0.9) * 0.06 * night
        let amb = day + 0.45 * dusk + 0.08 * night
        let duskCol = w.morning ? V3(0.92, 0.80, 0.80) : V3(1.0, 0.72, 0.66)   // rosy, not brown
        let ambTint = V3(1, 1, 1) * day + duskCol * 0.45 * dusk + V3(0.6, 0.7, 1.0) * 0.08 * night
        let skyTint = V3(1, 1, 1) * day + duskCol * 0.55 * dusk + V3(0.10, 0.13, 0.22) * night
        var u = PondU()
        u.t = V4(t, light, sc.gust, sc.surfWind)
        u.sun = V4(SUN_L, day + 0.4 * dusk + 0.05 * night)
        u.sunCol = V4(sunC * 1.9 * light, dayAmt)
        u.hemiSky = V4(lin3(0xd3dde6) * ambTint * 1.5 * light, 0.7 * amb)
        u.hemiGnd = V4(lin3(0x18211a) * ambTint * 1.5 * light, 0)
        u.skyTint = V4(skyTint * light, Float(visitSeed % 50))
        u.fwd = V4(fwd, near)
        u.proj = V4(far / (near - far), far * near / (near - far), 0, 0)
        u.mascot = V4(sc.mascot.x, sc.mascot.y, sc.shelfTop, 0)
        u.misc = V4(v.fade, Float(sc.pads.count), MASK_S, 0)
        v.u = u
        // Clawper's felt under the same light
        let pi: Float = .pi
        let hemiS = V3(u.hemiSky.x, u.hemiSky.y, u.hemiSky.z), hemiG = V3(u.hemiGnd.x, u.hemiGnd.y, u.hemiGnd.z)
        v.rig = LightRig(keyDir: V4(SUN_L, 0), keyCol: V4(sunC * 1.9 * light / pi * 0.8, 0),
                         rimDir: V4(0, 1, 0, 0), rimCol: V4(0, 0, 0, 0),
                         ambTop: V4(hemiS / pi + V3(1.15, 1.2, 1.25) * 0.7 * amb * 0.3, 0),
                         ambBot: V4(hemiG / pi + V3(0.02, 0.03, 0.025) * 0.7 * amb, 0), fog: V4(0, 0, 0, 0))
        return v
    }

    private func targets(_ size: V2) -> (color: MTLTexture, depth: MTLTexture) {
        let w = Int(size.x), h = Int(size.y), key = "\(w)x\(h)"
        if let t = under[key] { return t }
        if under.count > 3 { under.removeAll() }
        let t = (gpu.tex(w, h, GPU.hdr, [.renderTarget, .shaderRead], .private),
                 gpu.tex(w, h, GPU.depthFmt, [.renderTarget, .shaderRead], .private))
        under[key] = t
        return t
    }

    // ---- pass 1: sky, shadows, then everything under the surface
    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        guard ready(wait: true), let sc = scene, let st = statics else { return }
        var v = view(size: size, phase: phase, sc: sc)
        let fb = frames[slot]
        if skyFrame != frameNo && !(skip.contains("y") && skyFrame >= 0) {
            skyFrame = frameNo
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = skyTex
            rp.colorAttachments[0].loadAction = .dontCare
            rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                e.setRenderPipelineState(skyPSO)
                e.setFragmentBytes(&v.u, length: MemoryLayout<PondU>.stride, index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
            let mp = MTLRenderPassDescriptor()
            mp.colorAttachments[0].texture = maskTex
            mp.colorAttachments[0].loadAction = .dontCare
            mp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: mp) {
                e.setRenderPipelineState(maskPSO)
                e.setFragmentBytes(&v.u, length: MemoryLayout<PondU>.stride, index: 0)
                e.setFragmentBuffer(fb, offset: OFF_MPAD, index: 1)
                e.setFragmentBuffer(fb, offset: OFF_MKOI, index: 2)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
        }
        let tg = targets(size)
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = tg.color
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0.003, green: 0.008, blue: 0.006, alpha: 1)
        rp.colorAttachments[0].storeAction = .store
        rp.depthAttachment.texture = tg.depth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 1
        rp.depthAttachment.storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setFrontFacing(.counterClockwise)      // as three.js: her meshes' two sides shade the way she built them
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&v.u, length: MemoryLayout<PondU>.stride, index: 2)
        e.setFragmentBytes(&v.u, length: MemoryLayout<PondU>.stride, index: 2)
        if !skip.contains("u") {
        // floor and stones
        e.setRenderPipelineState(floorPSO)
        e.setVertexBuffer(sc.floorVB, offset: 0, index: 0)
        e.setFragmentTexture(st.floorTex, index: 0)
        e.setFragmentTexture(skyTex, index: 1)
        e.setFragmentTexture(maskTex, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: sc.floorCount, indexType: .uint32, indexBuffer: sc.floorIB, indexBufferOffset: 0)
        e.setRenderPipelineState(stonePSO)
        e.setVertexBuffer(st.stone.vb, offset: 0, index: 0)
        e.setVertexBuffer(sc.stoneBuf, offset: 0, index: 3)
        e.setFragmentTexture(st.stoneTex, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: st.stone.count, indexType: .uint32, indexBuffer: st.stone.ib,
                                indexBufferOffset: 0, instanceCount: sc.stoneCount)
        if sc.stemCount > 0 {
            e.setRenderPipelineState(stemPSO)
            e.setVertexBuffer(sc.stemVB, offset: 0, index: 0)
            e.drawIndexedPrimitives(type: .triangle, indexCount: sc.stemCount, indexType: .uint32, indexBuffer: sc.stemIB, indexBufferOffset: 0)
        }
        // Clawper, lying on its back on the sandy shelf, watching the fish go over
        var pose = Pose()
        pose.lying = true
        pose.scale = MASCOT_SCALE
        pose.yaw = sc.mascotYaw
        pose.pitch = -.pi / 2 + 0.015 * sinf(t * 0.85)                       // breathing
        pose.roll = 0.02 * sinf(t * 0.23)
        let centre = V3(sc.mascot.x, sc.shelfTop + 0.3 * MASCOT_SCALE, sc.mascot.y)
        let off = rotY(pose.yaw) * rotX(-.pi / 2) * V4(0, 0.33 * MASCOT_SCALE, 0, 0)
        pose.pos = centre - V3(off.x, off.y, off.z)
        pose.open = eyeOpen(t)
        pose.look = sc.mascotLook
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 0.12 + 0.08 * sinf(t * 0.5 + fi * 1.7)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * (0.1 + 0.05 * sinf(t * 0.37 + fi))
        }
        pose.caustic = 0.5 * v.u.sun.w
        shared.drawMascot(e, cam: &v.cam, pose: pose, rig: &v.rig, pso: mascotPSO1)
        }
        if !skip.contains("k") {
        // koi: bodies, then the eyes, then the fins (translucent membranes)
        e.setCullMode(.none)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&v.u, length: MemoryLayout<PondU>.stride, index: 2)
        e.setFragmentBytes(&v.u, length: MemoryLayout<PondU>.stride, index: 2)
        let nk = sc.koi.count
        e.setRenderPipelineState(koiPSO)
        e.setVertexBuffer(st.bodyVB, offset: 0, index: 0)
        e.setVertexBuffer(fb, offset: OFF_KOI, index: 3)
        e.setFragmentBuffer(fb, offset: OFF_KOI, index: 3)
        e.setFragmentTexture(sc.skins, index: 0)
        e.setFragmentTexture(sc.skinBumps, index: 1)
        e.setFragmentTexture(skyTex, index: 2)
        e.setFragmentTexture(maskTex, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: st.bodyCount, indexType: .uint32, indexBuffer: st.bodyIB, indexBufferOffset: 0, instanceCount: nk)
        e.setRenderPipelineState(eyePSO)
        e.setVertexBuffer(st.eyeVB, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: st.eyeCount, indexType: .uint32, indexBuffer: st.eyeIB, indexBufferOffset: 0, instanceCount: nk * 2)
        e.setRenderPipelineState(finPSO)
        e.setFragmentTexture(st.finTex, index: 0)
        e.setVertexBuffer(st.tailVB, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: st.tailCount, indexType: .uint32, indexBuffer: st.tailIB, indexBufferOffset: 0, instanceCount: nk)
        e.setVertexBuffer(st.dorsVB, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: st.dorsCount, indexType: .uint32, indexBuffer: st.dorsIB, indexBufferOffset: 0, instanceCount: nk)
        e.setRenderPipelineState(fanPSO)
        e.setVertexBuffer(st.fanVB, offset: 0, index: 0)
        e.setVertexBuffer(fb, offset: OFF_FIN, index: 4)
        e.drawIndexedPrimitives(type: .triangle, indexCount: st.fanCount, indexType: .uint32, indexBuffer: st.fanIB, indexBufferOffset: 0, instanceCount: nk * 4)
        }
        // bubbles rising
        if counts.bubbles > 0 {
            e.setRenderPipelineState(bubblePSO)
            e.setDepthStencilState(gpu.depthRead)
            e.setVertexBuffer(fb, offset: OFF_BUBBLE, index: 3)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: counts.bubbles)
        }
        e.endEncoding()
    }

    // ---- pass 2: the surface itself, pads and flowers, rain
    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        guard let sc = scene, let st = statics else { return }
        var v = view(size: size, phase: phase, sc: sc)
        let tg = targets(size)
        let fb = frames[slot]
        e.setCullMode(.none)
        e.setFrontFacing(.counterClockwise)
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&v.u, length: MemoryLayout<PondU>.stride, index: 2)
        e.setFragmentBytes(&v.u, length: MemoryLayout<PondU>.stride, index: 2)
        // water
        e.setRenderPipelineState(waterPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setFragmentTexture(simTex[slot], index: 0)
        e.setFragmentTexture(tg.color, index: 1)
        e.setFragmentTexture(tg.depth, index: 2)
        e.setFragmentTexture(skyTex, index: 3)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
        if !skip.contains("p") {
        // the dark line where the water clings to each leaf, drawn first so the leaf covers it (her renderOrder -1)
        e.setDepthStencilState(gpu.depthRead)
        e.setRenderPipelineState(haloPSO)
        e.setVertexBuffer(sc.haloVB, offset: 0, index: 0)
        e.setVertexBuffer(fb, offset: OFF_PADM, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: sc.haloCount, indexType: .uint32, indexBuffer: sc.haloIB, indexBufferOffset: 0)
        e.setDepthStencilState(gpu.depthWrite)
        // lily pads and water lilies
        e.setRenderPipelineState(padPSO)
        e.setVertexBuffer(sc.surfVB, offset: 0, index: 0)
        e.setVertexBuffer(fb, offset: OFF_PADM, index: 3)
        e.setFragmentTexture(st.padTex, index: 0)
        e.setFragmentTexture(st.padBump, index: 1)
        e.setFragmentTexture(st.petalTex, index: 2)
        e.setFragmentTexture(st.petalBump, index: 3)
        e.setFragmentTexture(skyTex, index: 4)
        if !skip.contains("f") { e.drawIndexedPrimitives(type: .triangle, indexCount: sc.surfCount, indexType: .uint32, indexBuffer: sc.surfIB, indexBufferOffset: 0) }
        // fallen leaves drifting
        if !skip.contains("l") {
        e.setRenderPipelineState(leafPSO)
        e.setVertexBuffer(st.leafVB, offset: 0, index: 0)
        e.setVertexBuffer(fb, offset: OFF_LEAF, index: 3)
        e.setFragmentTexture(skyTex, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: st.leafCount, indexType: .uint32, indexBuffer: st.leafIB, indexBufferOffset: 0, instanceCount: sc.leaves.count)
        }
        // beads of rain on the pads
        e.setDepthStencilState(gpu.depthRead)
        if sc.dropCount > 0 && !skip.contains("d") {
            e.setRenderPipelineState(dropPSO)
            e.setVertexBuffer(st.dropVB, offset: 0, index: 0)
            e.setVertexBuffer(fb, offset: OFF_PADM, index: 3)      // the leaves rebound slot 3; the beads ride on the pads
            e.setVertexBuffer(sc.dropIB, offset: 0, index: 4)
            e.drawIndexedPrimitives(type: .triangle, indexCount: st.dropCount, indexType: .uint32, indexBuffer: st.dropIB, indexBufferOffset: 0, instanceCount: sc.dropCount)
        }
        }
        e.setDepthStencilState(gpu.depthRead)
        if v.tilted {
            e.setRenderPipelineState(bgPSO)
            e.setFragmentTexture(skyTex, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        // splashes and pollen, then rain streaks and the striders' legs
        e.setVertexBuffer(fb, offset: OFF_SPRITE, index: 3)
        if counts.sprites > 0 && !skip.contains("s") {
            e.setRenderPipelineState(spritePSO)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: counts.sprites)
        }
        if counts.segs > 0 && !skip.contains("s") {
            e.setRenderPipelineState(segPSO)
            e.setVertexBuffer(fb, offset: OFF_SEG, index: 3)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: counts.segs)
        }
    }
}
