// Clawper — the fireworks between the years (shaders/88_fireworks.metal): on 31 December the last ten seconds are counted down with ten small
// rockets over Aurora Lake, where every night's journey is at that hour, and at midnight the great ones go up. On that evening and on the next
// one the people round the meadow and along the shore let off a few of their own every five minutes.
//
// Everything follows from the time alone (World.newYear), so that every screen and every Mac shows the same rocket at the same moment, and one
// that wakes in the middle joins in where the others are. A star of a shell flies as a burning ball of powder does: thrown out fast, stopped by
// the air within a second, then sinking; what glows behind it is left hanging in the wind.
import Metal
import simd

struct FireworkShell {
    var at = V4()          // xyz where it opens, w seconds since then (below 0: it is still going up)
    var from = V4()        // xyz where it was fired, w how long it takes to go up
    var one = V4()         // rgb the colour of its stars, w how bright
    var two = V4()         // rgb what they turn into, w how far out they come (m)
    var air = V4()         // x how the air slows them (1/s), y how fast they sink (m/s), z how long they burn, w how long their trails glow (s)
    var look = V4()        // x how many, y its number, z how thick they are (m), w 0 a ball, 1 a ring, 2 a palm, 3 nothing but the rocket
}
/// A cloud of smoke, seen only while something lights it.
struct FireworkSmoke { var at = V4(), light = V4(), more = V4() }      // xyz, w its age; rgb, w how large; x its number
struct FireworkScene {
    var wind = V4()        // xyz (m/s), w how much smaller it is all drawn, so that it lies before the end of the picture's depth
    var flip = V4(1, 0, 1, 1)   // x -1: upside down about the height y; z brightness; w thinnest line (pixels)
}

final class Fireworks {
    // ------------------------------------------------------------------ what is let off, and when
    private enum Kind { case ball, trails, willow, palm, ring, tick }
    private struct Cue { var t: Float; var x: Float; var h: Float; var kind: Kind; var one: V3; var two: V3?; var size: Float = 1; var heart: V3? = nil }

    private static let gold = V3(1.0, 0.50, 0.17), amber = V3(1.0, 0.60, 0.28), silver = V3(0.86, 0.90, 1.0), red = V3(1.0, 0.13, 0.07), coral = V3(1.0, 0.28, 0.13),
                       green = V3(0.26, 0.92, 0.34), blue = V3(0.17, 0.36, 1.0), violet = V3(0.60, 0.24, 1.0), teal = V3(0.16, 0.80, 0.78)

    /// Midnight at the lake: seconds from the new year, across (-1…1) and up (0…1).
    private static let midnight: [Cue] = {
        var c: [Cue] = []
        // ten, nine, eight … one small rocket a second, each a little higher than the last
        for k in 0..<10 { c.append(Cue(t: Float(k) - 10, x: -0.92 + 0.19 * Float(k), h: 0.02 + 0.030 * Float(k), kind: .tick, one: amber, two: nil, size: 0.34)) }
        // the year begins: one great golden willow in the middle, and its two companions
        c.append(Cue(t: 0, x: 0.02, h: 0.82, kind: .willow, one: gold, two: nil, size: 1.35))
        c.append(Cue(t: 0.55, x: -0.66, h: 0.50, kind: .ball, one: red, two: silver, size: 0.95))
        c.append(Cue(t: 0.95, x: 0.72, h: 0.55, kind: .ball, one: red, two: silver, size: 0.95))
        func add(_ t: Float, _ x: Float, _ h: Float, _ k: Kind, _ one: V3, _ two: V3? = nil, _ size: Float = 1, heart: V3? = nil) {
            c.append(Cue(t: t, x: x, h: h, kind: k, one: one, two: two, size: size, heart: heart))
        }
        // then slowly, one answering the other across the lake
        add(5.2, -0.50, 0.70, .trails, coral, gold); add(7.0, 0.48, 0.62, .trails, blue, silver)
        add(9.2, -0.12, 0.44, .ball, violet, nil, 0.9, heart: amber); add(11.0, 0.70, 0.76, .ball, green, nil, 0.95, heart: silver)
        add(12.8, -0.74, 0.52, .ring, silver, nil, 0.95); add(13.3, -0.74, 0.52, .ball, red, nil, 0.45)
        add(15.4, 0.22, 0.80, .willow, gold, nil, 1.05); add(17.6, -0.40, 0.40, .ball, teal, silver, 0.8)
        add(19.4, 0.58, 0.46, .ball, coral, nil, 0.9, heart: gold); add(21.6, -0.16, 0.74, .trails, violet, coral, 1.05)
        // palms, low and wide
        add(24.2, -0.80, 0.42, .palm, gold, nil, 0.9); add(24.8, 0.78, 0.46, .palm, gold, nil, 0.9); add(26.4, -0.30, 0.60, .palm, amber, nil, 1.05); add(27.0, 0.30, 0.58, .palm, amber, nil, 1.05)
        add(29.6, 0.00, 0.80, .ball, silver, red, 1.2, heart: red)
        // colours in pairs
        add(32.0, -0.62, 0.66, .ball, blue, nil, 1, heart: amber); add(32.6, 0.60, 0.60, .ball, blue, nil, 1, heart: amber)
        add(35.0, -0.24, 0.42, .trails, green, gold, 0.85); add(36.2, 0.26, 0.72, .trails, green, gold, 0.9)
        add(38.6, -0.76, 0.74, .ball, coral, gold, 0.95); add(39.4, 0.44, 0.44, .ring, violet, nil, 0.9); add(39.9, 0.44, 0.44, .ball, silver, nil, 0.42)
        add(42.2, -0.06, 0.84, .willow, gold, nil, 1.15); add(44.6, 0.76, 0.66, .ball, red, silver, 0.95); add(45.8, -0.54, 0.46, .ball, teal, nil, 0.85, heart: coral)
        add(48.4, 0.16, 0.56, .trails, coral, amber, 0.95); add(49.8, -0.80, 0.62, .ball, violet, silver, 0.9)
        // a breath, then quicker and quicker
        add(53.6, 0.52, 0.80, .ball, silver, blue, 1.05); add(55.0, -0.36, 0.66, .ball, red, gold, 1); add(56.3, 0.08, 0.44, .palm, gold, nil, 0.85)
        add(57.5, 0.74, 0.50, .trails, amber, coral, 0.85); add(58.6, -0.72, 0.76, .trails, amber, coral, 0.9); add(59.6, 0.30, 0.68, .ball, green, nil, 0.9, heart: silver)
        add(60.6, -0.10, 0.52, .ball, violet, nil, 0.85, heart: gold); add(61.5, 0.60, 0.72, .ball, coral, silver, 0.95); add(62.4, -0.52, 0.48, .ball, blue, silver, 0.9)
        add(63.2, 0.14, 0.82, .trails, silver, gold, 1); add(64.0, -0.80, 0.56, .ball, red, nil, 0.85, heart: silver); add(64.7, 0.78, 0.58, .ball, red, nil, 0.85, heart: silver)
        // five willows, from the shores to the middle, that rain down into the lake
        add(68.0, -0.84, 0.60, .willow, gold, nil, 1.05); add(68.5, 0.84, 0.62, .willow, gold, nil, 1.05); add(69.2, -0.42, 0.76, .willow, gold, nil, 1.2); add(69.7, 0.44, 0.78, .willow, gold, nil, 1.2)
        add(70.6, 0.00, 0.90, .willow, amber, nil, 1.5)
        return c.sorted { $0.t < $1.t }
    }()
    private static let encore = midnight.filter { $0.kind != .tick }
    /// from the first small rocket's start until the last smoke is gone
    static let midnightRuns = -13.0 ... 88.0

    /// What a village lets off: seven or eight, the last one a willow. `k`: which of the evening's.
    private static func village(_ k: Int32) -> [Cue] {
        func r(_ i: Int32) -> Float { hash2i(k &* 131 &+ 7, 900 + i) }
        let colours: [(V3, V3?)] = [(red, silver), (green, nil), (gold, coral), (blue, silver), (coral, amber), (violet, nil), (silver, red), (teal, nil)]
        let n = 6 + Int32(r(0) * 2.99), first = Int32(r(1) * 8)
        var t: Float = 4
        return (0..<n).map { i in
            let last = i == n - 1, c = colours[Int((first + i * 3) % 8)], w = r(10 + i)
            t += last ? 3.2 : mixf(1.1, 3.6, r(20 + i))
            return Cue(t: t, x: last ? 0.2 * (r(30 + i) - 0.5) : 2 * r(30 + i) - 1, h: last ? 0.85 : mixf(0.25, 0.8, r(40 + i)), kind: last ? .willow : w < 0.56 ? .ball : w < 0.92 ? .trails : .palm,
                       one: last || (w >= 0.92) ? gold : c.0, two: last ? nil : c.1, size: last ? 1.1 : mixf(0.65, 0.95, r(50 + i)))
        }
    }

    // ------------------------------------------------------------------ where
    /// The ground they are fired from: its middle, which way is along it (as long as half of it), how high they go, how large they are.
    struct Site { var middle: V3, along: V3, low: Float, high: Float, size: Float, wind = V3(1.6, 0, 0.4), shown: Float = 1 }
    /// what is in the air this moment, and its light: rgb all of it together (1: one large shell at its brightest), and where that comes from
    struct Air { var shells: [FireworkShell], smoke: [FireworkSmoke], light: V3, from: V3, site: Site }

    /// The great ones at midnight over the lake. `late`: for whoever was away then, on another day and without the countdown.
    static func midnight(at T: Double, late: Bool = false, _ site: Site) -> Air? {
        guard midnightRuns.contains(T) else { return nil }
        return air(late ? encore : midnight, Float(T), site, salt: 0)
    }
    /// The villages' own: every five minutes of both evenings, every minute in the first quarter of an hour of the year.
    static func evening(at T: Double, dark: Float, _ site: Site) -> Air? {
        let late = T >= -6 * 3600 && T < 1800, next = T > 17 * 3600 && T < 23 * 3600
        guard late || next, dark > 0.55 else { return nil }
        let every: Double = T >= 0 && T < 900 ? 60 : 300, k = (T / every).rounded(.down)
        return air(village(Int32(k)), Float(T - k * every), site, salt: Int32(k))
    }

    private static func air(_ cues: [Cue], _ now: Float, _ s: Site, salt: Int32) -> Air? {
        var out: [FireworkShell] = [], smoke: [FireworkSmoke] = [], light = V3(), at = V3(), much: Float = 0
        for (i, c) in cues.enumerated() {
            let seed = Float(i) * 7.3 + Float(((salt % 97) + 97) % 97), up = (c.kind == .tick ? 1.5 : 2.1 + 0.6 * c.h), age = now - c.t
            guard age > -up, age < 13 else { continue }
            let open = s.middle + s.along * c.x + V3(0, mixf(s.low, s.high, c.h), 0), lean = (hash2i(Int32(i), 951 &+ salt) - 0.5) * 0.10
            let from = s.middle + s.along * (c.x * 0.86 + lean), z = c.size * s.size
            var f = FireworkShell(at: V4(open, age), from: V4(from, up))
            func shell(_ n: Float, _ far: Float, _ k: Float, _ burn: Float, _ trail: Float, _ wide: Float, _ kind: Float, _ strength: Float) {
                f.one = V4(c.one, strength); f.two = V4(c.two ?? c.one, far * z)
                f.air = V4(k, 9.8 / k * min(1, 0.5 + 0.5 * z), burn * (0.86 + 0.14 * z), trail); f.look = V4(n, seed, wide * (0.55 + 0.45 * z), kind)
            }
            switch c.kind {
            case .ball: shell(118, 62, 2.1, 1.75, 0.13, 0.62, 0, 1)
            case .trails: shell(104, 70, 1.75, 2.1, 0.62, 0.46, 0, 0.72)
            case .willow: shell(112, 76, 1.30, 4.4, 1.75, 0.42, 0, 0.62)
            case .palm: shell(15, 80, 1.25, 2.3, 0.95, 1.25, 2, 1.1)
            case .ring: shell(44, 60, 2.0, 1.8, 0.16, 0.62, 1, 1.1)
            case .tick: shell(22, 62, 2.6, 0.75, 0.10, 0.62, 0, 0.9)
            }
            if age < f.air.z * 1.15 + f.air.w * 2.5 { out.append(f) }
            if let h = c.heart, age < 2.4 {
                var g = f
                g.one = V4(h, 1); g.two = V4(h, 26 * z); g.look.x = 34; g.look.y = seed + 3.1; g.air.w = 0.10
                out.append(g)
            }
            if age > 0 {
                let a = f.air, body = (1 - smooth(a.z * 0.75, a.z * 1.05, age)) * expf(-age * 0.55), glow = (0.55 * expf(-age / 0.14) + body) * c.size * c.size * f.one.w
                light += c.one * glow; at += open * glow; much += glow
                if age > 0.15, c.kind != .tick { smoke.append(FireworkSmoke(at: V4(open + s.wind * age + V3(0, -1.2 * age, 0), age), light: V4(0, 0, 0, z), more: V4(seed, 0, 0, 0))) }
            }
        }
        guard !out.isEmpty || !smoke.isEmpty else { return nil }
        // the smoke of one is lit by the others round it
        for i in smoke.indices {
            var l = V3()
            for f in out where f.at.w > 0 {
                let d = simd_distance(V3(f.at.x, f.at.y, f.at.z), V3(smoke[i].at.x, smoke[i].at.y, smoke[i].at.z)) / (90 * s.size), a = f.at.w
                l += V3(f.one.x, f.one.y, f.one.z) * ((expf(-a / 0.2) + 0.5 * expf(-a * 0.9)) * f.one.w / (1 + d * d * 2.2))
            }
            smoke[i].light = V4(l, smoke[i].light.w)
        }
        return Air(shells: out, smoke: smoke, light: light * s.shown, from: much > 0 ? at / much : s.middle + V3(0, s.high, 0), site: s)
    }

    // ------------------------------------------------------------------ drawing
    /// What draws them in one kind of picture; `hidden`: the place's own shader that knows what stands before them ("" for none).
    struct Brush {
        let spark, glow, smoke: MTLRenderPipelineState
        init(_ gpu: GPU, _ hidden: String = "", format: MTLPixelFormat = GPU.hdr, samples: Int = GPU.samples, depth: Bool = true) throws {
            func p(_ what: String) throws -> MTLRenderPipelineState {
                try gpu.pso("fire_\(what)_vs", "fire_\(what)\(hidden)_fs", format: format, samples: samples, depth: depth, blend: .additive)
            }
            spark = try p("spark"); glow = try p("glow"); smoke = try p("smoke")
        }
    }

    /// (The caller has set the depth test; the place's textures stay bound.) `mirrored`: upside down about that height.
    static func draw(_ e: MTLRenderCommandEncoder, _ air: Air, _ b: Brush, cam: Cam, bright: Float = 1, thin: Float = 0.75, mirrored: Float? = nil, soft: Bool = true) {
        let s = air.site, eye = V3(cam.camPos.x, cam.camPos.y, cam.camPos.z), far = simd_distance(eye, s.middle)
        var c = cam, sc = FireworkScene(wind: V4(s.wind, 100 / far), flip: V4(mirrored == nil ? 1 : -1, mirrored ?? 0, bright * s.shown, thin))
        guard sc.flip.z > 0.001 else { return }
        e.setCullMode(.none)
        e.setVertexBytes(&c, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&c, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&sc, length: MemoryLayout<FireworkScene>.stride, index: 21)
        if soft, !air.smoke.isEmpty {
            var m = Array(air.smoke.suffix(60))
            e.setRenderPipelineState(b.smoke)
            e.setVertexBytes(&m, length: MemoryLayout<FireworkSmoke>.stride * m.count, index: 20)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: m.count * 4)
        }
        if soft {
            e.setRenderPipelineState(b.glow)
            for var f in air.shells where f.at.w > 0 && f.at.w < f.air.z {
                e.setVertexBytes(&f, length: MemoryLayout<FireworkShell>.stride, index: 20)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }
        e.setRenderPipelineState(b.spark)
        for var f in air.shells {
            e.setVertexBytes(&f, length: MemoryLayout<FireworkShell>.stride, index: 20)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 30, instanceCount: f.at.w < 0 ? 1 : Int(f.look.x))
        }
    }
}
