// The sky whale: a humpback the size of a hill that swims through the valley now and then, just above the woods and the lake
// (shaders: valley_whale_* in 84_valley_life.metal). Lengths are shares of its own length; it swims toward +x.
import Metal
import simd

/// Where it is and how it holds itself this frame.
struct CloudsWhaleU {
    var model = matrix_identity_float4x4
    var pose = V4()        // x arch of the back, y the tail's beat, w how far the fins' tips are raised (radians)
    var eye = V4()         // x how open, y z where it looks, w night
}

final class CloudsWhale {
    let vb, ib: MTLBuffer
    let count: Int
    /// the triangles of its one fin
    let fin: (first: Int, count: Int)

    private static let along: [Float] = [0, 0.004, 0.02, 0.06, 0.12, 0.20, 0.29, 0.38, 0.50, 0.62, 0.74, 0.86, 0.94, 1.0]
    private static let wide: [Float] = [0.0005, 0.017, 0.037, 0.055, 0.069, 0.082, 0.094, 0.099, 0.092, 0.073, 0.047, 0.025, 0.015, 0.001]
    private static let above: [Float] = [0.0003, 0.009, 0.018, 0.029, 0.041, 0.058, 0.077, 0.090, 0.089, 0.075, 0.053, 0.032, 0.015, 0.001]
    private static let below: [Float] = [0.0005, 0.016, 0.036, 0.060, 0.079, 0.092, 0.100, 0.100, 0.084, 0.061, 0.040, 0.027, 0.014, 0.001]
    private static func curve(_ k: [Float], _ x: Float) -> Float {
        var i = 0
        while i < along.count - 2 && x > along[i + 1] { i += 1 }
        let f = clamp01((x - along[i]) / (along[i + 1] - along[i]))
        func slope(_ j: Int) -> Float { let a = max(j - 1, 0), b = min(j + 1, k.count - 1); return (k[b] - k[a]) / (along[b] - along[a]) }
        let d = along[i + 1] - along[i], f2 = f * f, f3 = f2 * f
        return k[i] * (2 * f3 - 3 * f2 + 1) + slope(i) * d * (f3 - 2 * f2 + f) + k[i + 1] * (3 * f2 - 2 * f3) + slope(i + 1) * d * (f3 - f2)
    }
    /// where the knobs of the head sit: how far along, and the angle up from the side (radians)
    private static let knobs: [V2] = [V2(0.030, 1.57), V2(0.062, 1.57), V2(0.097, 1.57), V2(0.133, 1.57), V2(0.170, 1.57),
                                      V2(0.026, 0.95), V2(0.055, 0.86), V2(0.088, 0.94), V2(0.122, 0.84), V2(0.158, 0.92),
                                      V2(0.040, 0.42), V2(0.075, 0.36), V2(0.112, 0.44), V2(0.150, 0.38),
                                      V2(0.022, -0.40), V2(0.052, -0.47), V2(0.085, -0.42), V2(0.120, -0.50)]
    /// pos.w: part (0 body, 2 the fin, 3 flukes) * 2 + how far along (0…1); nrm.w: the angle round the body, or across a fin
    init(gpu: GPU) {
        var v: [MVert] = [], idx: [UInt32] = []
        func sheet(_ nu: Int, _ nv: Int, part: Float, _ at: (Float, Float) -> V3) {
            let base = UInt32(v.count), e: Float = 0.0015
            for j in 0...nu { for i in 0...nv {
                let a = Float(j) / Float(nu), b = Float(i) / Float(nv)
                let p = at(a, b)
                let a0 = max(0, a - e), a1 = min(1, a + e)
                var n = simd_cross(at(a, b + e) - at(a, b - e), at(a1, b) - at(a0, b))
                n = simd_length(n) < 1e-12 ? V3(1, 0, 0) : simd_normalize(n)
                if simd_dot(n, p - at(a, b + 0.5)) < 0 { n = -n }              // always outward
                v.append(MVert(pos: V4(p, part * 2 + min(part == 0 ? a * (0.62 + 0.38 * a) : a, 0.9999)), nrm: V4(n, b)))
            } }
            let row = UInt32(nv + 1)
            for j in 0..<nu { for i in 0..<nv {
                let a = base + UInt32(j) * row + UInt32(i)
                idx += [a, a + row, a + 1, a + 1, a + row, a + row + 1]
            } }
        }
        // the body: b runs round it from the keel up one side, over the back, down the other
        sheet(300, 128, part: 0) { a, b in
            let u = a * (0.62 + 0.38 * a), th = (b - 0.25) * 2 * .pi
            let c = cosf(th), s = sinf(th)
            var w = CloudsWhale.curve(CloudsWhale.wide, u), y = s > 0 ? CloudsWhale.curve(CloudsWhale.above, u) : CloudsWhale.curve(CloudsWhale.below, u)
            // the head is flat on top and full below: the lower jaw stands out past the upper one
            let head = smooth(0.30, 0.10, u)
            let flat = 1 - head * 0.24 * smooth(0.5, 1, s)
            y *= flat
            if s < 0.02 { w *= 1 + 0.10 * head * smooth(0.02, -0.25, s) }
            // the tail is taller than wide
            let r = 1 - 0.10 * powf(abs(sinf(2 * th)), 2) * (-1 + 2 * smooth(0.6, 0.9, u))
            // (it ends between the flukes)
            var p = V3(-(u - 0.45 * max(0, u - 0.9)), s * y * r, c * w * r)
            // hump and fin on the back, knuckles down to the tail
            if s > 0 {
                let top = powf(s, 10)
                let fin = smooth(0.598, 0.652, u) * (1 - smooth(0.664, 0.690, u))
                p.y += top * (0.012 * expf(-powf((u - 0.62) / 0.055, 2)) + 0.026 * fin * powf(s, 16))
                p.x -= 0.012 * fin * powf(s, 16)
                p.y += powf(s, 14) * 0.0032 * max(0, sinf((u - 0.70) * 125)) * smooth(0.69, 0.72, u) * (1 - smooth(0.90, 0.95, u))
            }
            // rounded knobs, each the size of a boulder: along the middle of the snout, down both its sides, and along the jaw
            if u < 0.24 {
                for (k, at) in CloudsWhale.knobs.enumerated() {
                    let du = (u - at.x) / 0.0095, da = (th - at.y) * w / 0.0095, da2 = (Float.pi - th - at.y) * w / 0.0095
                    let r2 = du * du + min(da * da, da2 * da2)
                    if r2 < 5 { let h = (0.0030 + 0.0012 * hash2i(Int32(k), 7)) * expf(-r2 * 1.1); p.y += h * s; p.z += h * c }
                }
            }
            return p
        }
        // the long fin: knobbly along the front, thin at the back. a runs out to the tip, b round the blade. The one on the other
        // side is the same, turned over when it is drawn.
        let first = idx.count
        sheet(64, 28, part: 2) { a, b in
            let th = b * 2 * .pi, c = cosf(th), s = sinf(th)
            let chord = 0.036 * (1 - 0.35 * a) * powf(max(0, 1 - powf(a, 5)), 0.5) + 0.010 * smooth(0.34, 0, a)
            let knob = 0.0038 * powf(abs(sinf(a * 27)), 1.5) * smooth(0.05, 0.2, a) * (1 - smooth(0.92, 1, a))
            let thick = 0.012 * (1 - 0.75 * a) * powf(max(0, 1 - powf(a, 6)), 0.5) + 0.006 * smooth(0.34, 0, a)
            let x = c * chord + (c > 0 ? knob * c : 0), sweep = -0.075 * a * a
            return V3(x + sweep, s * thick * (c > 0 ? 1 : 1 - 0.6 * -c), -a * 0.31)
        }
        fin = (first, idx.count - first)
        // the flukes: two swept wings with a notch between them and a ragged trailing edge
        sheet(96, 24, part: 3) { a, b in
            let z = (a * 2 - 1) * 0.93, k = abs(z), th = b * 2 * .pi, c = cosf(th), s = sinf(th)
            let lead = -0.075 * powf(k, 1.35) + 0.018 * (1 - k) + 0.055 * expf(-k * k * 75), trail = -0.058 - 0.052 * powf(k, 0.8) + 0.055 * powf(k, 3) + 0.020 * expf(-k * k * 260)
            let rag = 0.0034 * (vnoise(z * 23, 4.2) + 0.5 * vnoise(z * 61, 9.1)) * smooth(0.04, 0.12, k) * (1 - smooth(0.9, 1, k))
            let back = min(trail + rag, lead), mid = (lead + back) / 2, half = max(0, (lead - back) / 2) * powf(max(0, 1 - powf(k, 9)), 0.5)
            let thick = (0.0085 * (1 - 0.8 * k) + 0.0075 * expf(-k * k * 90)) * powf(max(0, 1 - powf(k, 8)), 0.5)
            return V3(mid + c * half, s * thick * (c > 0 ? 1 : 1 + 0.7 * c), z * 0.175)
        }
        vb = gpu.buf(v); ib = gpu.buf(idx); count = idx.count
    }

    /// how long it is (m)
    static let long: Float = 880
    /// Its way: down behind the ridge on the right into the lake's far bay, out over the water toward us, a wide turn, and up the valley
    /// until the ridge on the left hides it. (Clear of the ground by 60 m wherever it can be seen: change it only with a look at the heights.)
    private static let way = [V3(3000, 1560, -5700), V3(2400, 1320, -5600), V3(1800, 1010, -5500), V3(1250, 840, -5200), V3(760, 900, -4600), V3(330, 980, -4080), V3(40, 1040, -4350), V3(120, 1080, -5350), V3(190, 1070, -6600), V3(20, 1010, -7700), V3(-380, 930, -8300), V3(-950, 900, -8500), V3(-1500, 880, -8600)]
    /// When we are over the lake or beyond it: from behind the great cliff further up, a turn over the river before us, and back there.
    private static let upper = [V3(2450, 1230, -9750), V3(1950, 1080, -9620), V3(1400, 960, -9400), V3(850, 920, -9000), V3(360, 940, -8450), V3(40, 980, -7850), V3(60, 1040, -7250), V3(420, 1070, -7060), V3(610, 1070, -7550), V3(570, 1040, -8250), V3(960, 1000, -8950), V3(1880, 1010, -9560), V3(2550, 1150, -9850)]
    /// p 0…1: where its middle is and which way it goes.
    static func path(_ p: Float, upper far: Bool) -> (at: V3, way: V3) {
        let way = far ? upper : Self.way, x = clamp01(p) * Float(way.count - 3), i = min(Int(x), way.count - 4), f = x - Float(i), a = way[i], b = way[i + 1], c = way[i + 2], d = way[i + 3]
        let k1 = (c - a) * 0.5, k2 = a - b * 2.5 + c * 2 - d * 0.5, k3 = (b - c) * 1.5 + (d - a) * 0.5
        return (b + (k1 + (k2 + k3 * f) * f) * f, simd_normalize(k1 + (k2 * 2 + k3 * 3 * f) * f))
    }
    /// Its minute in the valley: long slow strokes; over the lake it rolls a little to look at the balloon.
    static func pose(_ p: Float, upper far: Bool, t: Float, night: Float) -> (u: CloudsWhaleU, at: V3, way: V3) {
        let here = path(p, upper: far), ahead = path(min(1, p + 0.045), upper: far).way, look = smooth(0.22, 0.34, p) * smooth(0.60, 0.48, p)
        let f = simd_normalize(here.way + V3(0, 0.04 * sinf(t * 0.35), 0)), side0 = simd_normalize(simd_cross(f, V3(0, 1, 0))), up0 = simd_cross(side0, f)
        // it leans into its turn, and over on its side a little to see us
        let bend = simd_dot(ahead - here.way, side0), roll = 0.10 + 0.24 * look + 0.9 * bend, up = up0 * cosf(roll) + side0 * sinf(roll), side = side0 * cosf(roll) - up0 * sinf(roll)
        let at = here.at + V3(0, 16 * sinf(t * 0.23), 0)
        var u = CloudsWhaleU()
        u.model = float4x4(columns: (V4(f * long, 0), V4(up * long, 0), V4(side * long, 0), V4(at, 1))) * translation(V3(0.45, 0, 0))
        u.pose = V4(0.035 * sinf(t * 0.42 - 0.9), 0.80 * sinf(t * 0.42), 0, 0.02 + 0.16 * look + 0.10 * sinf(t * 0.42 - 1.4))
        let blink = 1 - 0.95 * smooth(0.40, 0.41, p) * smooth(0.435, 0.42, p)
        u.eye = V4(blink, mixf(-0.4, 0.35, look), mixf(-0.1, 0.35, look), night)
        return (u, at, f)
    }
}
