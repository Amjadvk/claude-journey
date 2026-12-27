// Clawper — the rare visitors of the Glowing Shore: a crab that hurries along the wash, a turtle that hauls itself up the
// sand, dolphins in a wave. Each is a few stiff parts of the same kind of vertex as everything on the beach
// (ShoreThings.swift), put in place anew every frame, and a handful of small lights where they stir the water.
import Metal
import simd

/// Where one part of an animal is (struct shore_Place in the shaders).
struct ShorePart { var model = M4(1); var more = V4(0, 1, 0, 0) }
/// A small light in the water or on the wet sand (struct shore_Dot): xyz where, w how wide (m); rgb, w how flat it lies 0…1.
struct ShoreDot { var at = V4(), col = V4() }
/// One leap out of the water, and all the drops it flings about (struct shore_Fling): from: where, w seconds since; speed: m/s, w how long
/// it stays in the air; more: x a number of its own, y how much water, z how high the water stands where it left, w 1 for a low roll.
struct ShoreFling { var from = V4(), speed = V4(), more = V4() }

/// What is out there right now. The places that things are at are worked out from the clock alone.
struct ShoreCast {
    var parts: [(mesh: Int, places: [ShorePart])] = []
    var dots: [ShoreDot] = []
    var flings: [ShoreFling] = []
    /// the turtle as it presses the sand: x, q and its heading; whether it is there and how deep its flippers have dug; where they dig
    var track = V4(), stroke = V4(), dug = V4()
    /// where someone stands on the sand, and how big a shadow it needs (struct shore_Look)
    var guest = V4()
}

final class ShoreLife {
    enum Mesh: Int { case crab, crabLeg, crabClaw, turtle, foreFlipper, hindFlipper, turtleHead, dolphin }
    private struct Made { let vb, ib: MTLBuffer; let count: Int }
    private var made: [Made] = []
    static let crabShell: Float = 12, turtleShell: Float = 13, turtleSkin: Float = 14, dolphinSkin: Float = 15, crabEye: Float = 16

    /// Made when the first of them turns up, or with the place.
    func make(_ gpu: GPU) {
        guard made.isEmpty else { return }
        for m in [Self.crab(), Self.crabLeg(), Self.crabClaw(), Self.turtle(), Self.flipper(0.42, 0.105), Self.flipper(0.20, 0.075), Self.turtleHead(), Self.dolphin()] {
            made.append(Made(vb: gpu.buf(m.v), ib: gpu.buf(m.i), count: m.i.count))
        }
    }
    func draw(_ e: MTLRenderCommandEncoder, _ gpu: GPU, _ cast: ShoreCast) { draw(e, gpu, cast.parts) }
    func draw(_ e: MTLRenderCommandEncoder, _ gpu: GPU, _ parts: [(mesh: Int, places: [ShorePart])]) {
        guard !parts.isEmpty else { return }
        make(gpu)
        for p in parts {
            var places = p.places
            e.setVertexBuffer(made[p.mesh].vb, offset: 0, index: 0)
            e.setVertexBytes(&places, length: MemoryLayout<ShorePart>.stride * places.count, index: 3)
            e.drawIndexedPrimitives(type: .triangle, indexCount: made[p.mesh].count, indexType: .uint32, indexBuffer: made[p.mesh].ib, indexBufferOffset: 0, instanceCount: places.count)
        }
    }

    // ---- shapes ------------------------------------------------------------------------------------------
    /// A closed skin through rings given by a function of (along 0…1, round 0…1).
    private static func skin(_ m: inout ShoreMesh, _ n: Int, _ k: Int, _ stuff: Float, flip: Bool = false, _ at: (Float, Float) -> V3) {
        m.sheet((0...n).map { a in (0...k).map { at(Float(a) / Float(n), Float($0) / Float(k)) } }, stuff, flip: flip)
    }
    /// The ghost crab, looking along +z, walking along x; about 9 cm across.
    static func crab() -> ShoreMesh {
        var m = ShoreMesh()
        skin(&m, 14, 24, crabShell) { a, b in
            let th = a * .pi, ph = b * 2 * .pi, r = sinf(th)
            // a rounded box, broadest in front
            let c = cosf(ph), s = sinf(ph), k = powf(powf(abs(c), 3.2) + powf(abs(s), 3.2), -1 / 3.2)
            return V3(c * k * r * (0.043 + 0.006 * s), 0.036 + cosf(th) * (cosf(th) > 0 ? 0.017 : 0.013), s * k * r * 0.034)
        }
        for s: Float in [-1, 1] {
            m.tube([V3(0.017 * s, 0.045, 0.026), V3(0.019 * s, 0.060, 0.031), V3(0.0195 * s, 0.070, 0.032)], [0.0030, 0.0026, 0.0026], sides: 6, crabShell)
            skin(&m, 6, 10, crabEye) { a, b in let th = a * .pi; return V3(0.0195 * s, 0.076, 0.032) + V3(sinf(th) * cosf(b * 2 * .pi), cosf(th) * 1.5, sinf(th) * sinf(b * 2 * .pi)) * 0.0062 }
        }
        return m
    }
    /// One leg from its hip, reaching along +x and down to the sand.
    static func crabLeg() -> ShoreMesh {
        var m = ShoreMesh()
        m.tube([V3(0, 0, 0), V3(0.024, 0.013, 0), V3(0.044, 0.018, 0), V3(0.060, 0.004, 0), V3(0.070, -0.016, 0), V3(0.076, -0.031, 0)],
               [0.0050, 0.0058, 0.0048, 0.0042, 0.0028, 0.0012], sides: 7, crabShell)
        return m
    }
    static func crabClaw() -> ShoreMesh {
        var m = ShoreMesh()
        m.tube([V3(0, 0, 0), V3(0.018, 0.004, 0.010), V3(0.026, 0.004, 0.026)], [0.005, 0.0062, 0.0055], sides: 7, crabShell)
        m.tube([V3(0.026, 0.004, 0.026), V3(0.024, 0.005, 0.036), V3(0.016, 0.005, 0.048), V3(0.007, 0.003, 0.056)], [0.006, 0.0098, 0.0074, 0.0014], sides: 8, crabShell)
        m.tube([V3(0.020, 0.012, 0.040), V3(0.012, 0.013, 0.050), V3(0.004, 0.008, 0.057)], [0.004, 0.0036, 0.0010], sides: 6, crabShell)
        return m
    }
    /// The olive ridley's shell, nearly as broad as it is long, looking along +z; 0.68 m.
    static func turtle() -> ShoreMesh {
        var m = ShoreMesh()
        func rim(_ a: Float) -> V2 {                      // heart-shaped seen from above
            let c = cosf(a), s = sinf(a)
            return V2(s * (0.30 + 0.025 * c), c * 0.34 - 0.02 * powf(max(-c, 0), 3))
        }
        skin(&m, 16, 48, turtleShell) { a, b in
            let q = rim(b * 2 * .pi), r = sinf(a * .pi / 2), h = powf(max(1 - r * r, 0), 0.62)
            return V3(q.x * r, 0.085 + 0.150 * h + 0.008 * h * cosf(q.x * r * 24), q.y * r)
        }
        // the edge, curled under, and the pale belly
        skin(&m, 5, 48, turtleSkin) { a, b in
            let q = rim(b * 2 * .pi), r = 1 - 0.75 * a * a
            return V3(q.x * r, 0.085 - 0.055 * sinf(a * .pi / 2), q.y * r)
        }
        // neck and shoulders, tail
        m.tube([V3(0, 0.085, 0.08), V3(0, 0.085, 0.18), V3(0, 0.092, 0.27), V3(0, 0.100, 0.33), V3(0, 0.106, 0.38), V3(0, 0.110, 0.43), V3(0, 0.108, 0.47)], [0.004, 0.060, 0.062, 0.053, 0.044, 0.036, 0.004], sides: 22, turtleSkin)
        m.tube([V3(0, 0.05, -0.30), V3(0, 0.035, -0.37), V3(0, 0.025, -0.42)], [0.035, 0.018, 0.004], sides: 8, turtleSkin)
        return m
    }
    static func turtleHead() -> ShoreMesh {
        var m = ShoreMesh()
        // (a little more than turtleSkin: so the shader knows it is the head)
        skin(&m, 16, 22, turtleSkin + 0.4) { a, b in
            let z = -0.055 + 0.165 * a, w = 0.052 * powf(sinf(min(1, 0.16 + a * 0.90) * .pi), 0.62), c = cosf(b * 2 * .pi), s = sinf(b * 2 * .pi)
            return V3(c * w * 0.92, s * w * (s > 0 ? 0.95 : 0.70) - 0.018 * a * a, z)
        }
        for s: Float in [-1, 1] { skin(&m, 6, 8, crabEye) { a, b in let th = a * .pi; return V3(0.0375 * s, 0.012, 0.046) + V3(cosf(th), sinf(th) * cosf(b * 2 * .pi), sinf(th) * sinf(b * 2 * .pi)) * 0.0082 } }
        return m
    }
    /// A flipper from the shoulder outward along +x, sweeping back.
    private static func flipper(_ long: Float, _ wide: Float) -> ShoreMesh {
        var m = ShoreMesh()
        skin(&m, 14, 12, turtleSkin) { a, b in
            let w = wide * powf(max(1 - powf(a, 2.6), 0.0), 0.6) * (0.62 + 0.55 * sinf(min(a * 1.7, 1) * .pi * 0.5)), th = b * 2 * .pi
            return V3(a * long, sinf(th) * (0.021 - 0.013 * a) - 0.05 * a * a, cosf(th) * w * 0.5 - long * 0.42 * powf(a, 1.8))
        }
        return m
    }
    /// A dolphin, 1.9 m, looking along +z: every ring measured above and below its axis, and across.
    static func dolphin() -> ShoreMesh {
        var m = ShoreMesh()
        let z: [Float] = [0.952, 0.940, 0.88, 0.80, 0.742, 0.705, 0.64, 0.52, 0.36, 0.15, -0.05, -0.25, -0.45, -0.62, -0.76, -0.86, -0.92]
        let top: [Float] = [-0.026, -0.012, -0.004, 0.002, 0.010, 0.046, 0.088, 0.130, 0.165, 0.186, 0.184, 0.164, 0.130, 0.094, 0.062, 0.040, 0.024]
        let low: [Float] = [-0.026, -0.040, -0.050, -0.058, -0.066, -0.076, -0.096, -0.130, -0.162, -0.182, -0.174, -0.146, -0.108, -0.074, -0.048, -0.032, -0.022]
        let wide: [Float] = [0.000, 0.012, 0.022, 0.029, 0.038, 0.058, 0.086, 0.126, 0.158, 0.177, 0.170, 0.142, 0.103, 0.066, 0.038, 0.023, 0.014]
        func through(_ a: [Float], _ f: Float) -> Float {          // smoothly through the measured rings
            let i = min(Int(f), a.count - 2), t = f - Float(i)
            func at(_ j: Int) -> Float { a[max(0, min(a.count - 1, j))] }
            let p = at(i - 1), q = at(i), u = at(i + 1), w = at(i + 2)
            return 0.5 * (2 * q + (u - p) * t + (2 * p - 5 * q + 4 * u - w) * t * t + (3 * q - p - 3 * u + w) * t * t * t)
        }
        skin(&m, 64, 28, dolphinSkin) { a, b in
            let f = a * Float(z.count - 1), th = b * 2 * .pi, u = through(top, f), l = through(low, f)
            return V3(cosf(th) * max(through(wide, f), 0), (u + l) / 2 + sinf(th) * max(u - l, 0) / 2, through(z, f))
        }
        func fin(_ root: V3, _ out: V3, _ back: V3, _ up: V3, _ chord: Float, _ span: Float, _ sweep: Float) {
            skin(&m, 14, 16, dolphinSkin) { a, b in
                let th = b * 2 * .pi, c = chord * powf(max(1 - powf(a, 1.7), 0), 0.75) * 0.5
                return root + out * (a * span) + back * (sweep * powf(a, 1.6) + cosf(th) * c) + up * (sinf(th) * 0.018 * powf(1 - a, 0.7))
            }
        }
        fin(V3(0, 0.150, -0.02), V3(0, 1, 0), V3(0, 0, -1), V3(1, 0, 0), 0.30, 0.215, 0.20)
        for s: Float in [-1, 1] {
            fin(V3(0.125 * s, -0.095, 0.40), simd_normalize(V3(s, -0.75, 0)), V3(0, 0, -1), simd_normalize(V3(0.75 * s, 1, 0)), 0.135, 0.28, 0.17)
            fin(V3(0.004 * s, 0, -0.90), V3(s, 0, 0), V3(0, 0, -1), V3(0, 1, 0), 0.19, 0.27, 0.13)
        }
        return m
    }

    // ---- what they do ------------------------------------------------------------------------------------
    /// A place on a line of points, moving at an even pace, with rests: `stops` are (when 0…1, x, q).
    private static func along(_ s: [V3], _ p: Float) -> (at: V2, moving: Float) {
        var i = 0
        while i < s.count - 2 && p > s[i + 1].x { i += 1 }
        let k = max(0, min(1, (p - s[i].x) / (s[i + 1].x - s[i].x))), e = k * k * (3 - 2 * k)
        let a = V2(s[i].y, s[i].z), b = V2(s[i + 1].y, s[i + 1].z)
        return (a + (b - a) * e, simd_distance(a, b) > 0.01 && k > 0 && k < 1 ? 4 * k * (1 - k) : 0)
    }
    /// `ground` gives the height of the sand (x, q), `glow` how much the sea is alight.
    static func crab(_ p: Float, lasts: Float, bed: (Float, Float) -> Float, glow: V3, into c: inout ShoreCast) {
        // out of its burrow, along the edge of the wash, and down into another one
        let way: [V3] = [V3(0, -2.65, 2.05), V3(0.08, -2.65, 2.05), V3(0.20, -1.95, 2.45), V3(0.32, -1.95, 2.45), V3(0.44, -1.60, 2.95), V3(0.54, -1.60, 2.95), V3(0.68, -2.10, 3.45), V3(0.78, -2.10, 3.45), V3(0.90, -1.62, 3.90), V3(1.0, -1.62, 3.90)]
        let out = smooth(0, 0.07, p) * (1 - smooth(0.93, 1, p))
        let size: Float = 1.55
        let now = along(way, p), soon = along(way, min(p + 0.004, 1)).at, was = along(way, max(p - 0.004, 0)).at
        var d = soon - was
        if simd_length(d) < 1e-4 { let i = way.lastIndex { $0.x <= p } ?? 0, j = min(i + 1, way.count - 1); d = V2(way[j].y - way[max(i - 1, 0)].y, way[j].z - way[max(i - 1, 0)].z) }
        d = simd_normalize(d)
        let x = now.at.x, q = now.at.y, turn = atan2f(d.y, d.x)                         // it runs sideways: its own x axis leads
        // steps: as many as the ground it has covered
        var gone: Float = 0, before = along(way, 0).at
        for k in 1...160 { let a = along(way, p * Float(k) / 160).at; gone += simd_distance(a, before); before = a }
        let gait = gone / 0.13 * 2 * .pi, busy = now.moving > 0.02 ? min(1, now.moving * 3) : 0
        let h = bed(x, q), slope = V3(bed(x + 0.05, q) - bed(x - 0.05, q), 0, bed(x, q + 0.05) - bed(x, q - 0.05)) * 10
        let up = simd_normalize(V3(-slope.x, 1, slope.z))
        let tilt = M4(simd_quatf(from: V3(0, 1, 0), to: up))
        c.guest = V4(x, h, -q, 0.115 * out)
        let base = translation(V3(x, h + 0.004 * abs(sinf(gait)) * busy - 0.006 - 0.13 * (1 - out), -q)) * tilt * rotY(turn) * scaling(V3(size, size * 0.74, size))
        c.parts.append((Mesh.crab.rawValue, [ShorePart(model: base)]))
        var legs: [ShorePart] = []
        for side: Float in [-1, 1] {
            for k in 0..<4 {
                let ph = gait + Float(k) * 0.5 * .pi * 1.0 + (side > 0 ? .pi : 0)
                let swing = sinf(ph) * 0.13 * busy, lift = max(cosf(ph), 0) * 0.17 * busy, fan = (Float(k) - 1.4) * 0.40
                legs.append(ShorePart(model: base * translation(V3(0.034 * side, 0.032, 0.020 - 0.013 * Float(k))) * rotY(side > 0 ? fan : .pi - fan) * rotZ(lift + swing)))
            }
        }
        c.parts.append((Mesh.crabLeg.rawValue, legs))
        let wave = busy > 0 ? 0 : 0.35 * max(0, sinf(p * lasts * 2.3))
        c.parts.append((Mesh.crabClaw.rawValue, [ShorePart(model: base * translation(V3(0.026, 0.034, 0.026)) * rotX(-wave) * scaling(V3(repeating: 1.15))),
                                                 ShorePart(model: base * translation(V3(-0.026, 0.034, 0.026)) * rotX(-wave * 0.6) * scaling(V3(-0.85, 0.85, 0.85)))]))
        // every foot that comes down on the wet sand leaves a spark, which goes out
        guard simd_length(glow) > 0.01 else { return }
        for k in 0..<96 {
            let ago = Float(k) * 0.030 + (p * lasts).truncatingRemainder(dividingBy: 0.030), then = p - ago / lasts
            guard then > 0 else { break }
            let a = along(way, then), b = along(way, max(then - 0.002, 0)).at
            let v = a.at - b
            guard a.moving > 0.02, simd_length(v) > 1e-4 else { continue }
            let n = Int32((p * lasts / 0.030).rounded(.down)) - Int32(k), e = simd_normalize(v), out = V2(-e.y, e.x)
            let w = a.at + out * ((n & 1 == 0 ? 0.055 : -0.055) * size + 0.02 * (hash2i(n, 5) - 0.5)) + e * (0.09 * (hash2i(n, 6) - 0.5))
            let wet = smooth(-2.3, -1.6, w.x) * (1 - smooth(1.4, 2.0, w.x)), f = expf(-ago * 1.5) * min(1, ago * 14)
            c.dots.append(ShoreDot(at: V4(w.x, bed(w.x, w.y) + 0.006, -w.y, 0.030 + 0.018 * hash2i(n, 7)), col: V4(glow * (2.6 * f * wet * (0.4 + 0.6 * hash2i(n, 8))), 1)))
        }
    }
    static func turtle(_ p: Float, lasts: Float, bed: (Float, Float) -> Float, glow: V3, into c: inout ShoreCast) {
        // out of the wash, up the sand, a rest, round, and down again a little farther along
        let way: [V2] = [V2(4.3, 5.2), V2(2.2, 3.9), V2(0.4, 3.0), V2(-1.2, 2.55), V2(-2.0, 2.75), V2(-2.05, 3.05), V2(-1.4, 3.25), V2(0.4, 3.9), V2(2.4, 5.0), V2(4.6, 6.4)]
        func path(_ s: Float) -> V2 {
            let f = max(0, min(0.9999, s)) * Float(way.count - 1), i = Int(f), t = f - Float(i)
            func g(_ j: Int) -> V2 { way[max(0, min(way.count - 1, j))] }
            let a = g(i - 1), b = g(i), d = g(i + 1), e = g(i + 2)
            let k1 = (d - a) * t, k2 = (a * 2 - b * 5 + d * 4 - e) * (t * t), k3 = (b * 3 - a - d * 3 + e) * (t * t * t)
            return (b * 2 + k1 + k2 + k3) * 0.5
        }
        let T = p * lasts, stroke: Float = 1.7                       // one heave every 1.7 s
        func pace(_ T: Float) -> Float {                              // it moves while it heaves, and lies still between
            let n = (T / stroke).rounded(.down), f = T / stroke - n, e = smooth(0.12, 0.62, f)
            let s = (n + e) * stroke / lasts
            return s < 0.50 ? s * 0.94 : (s < 0.58 ? 0.47 + (s - 0.50) * 0.30 : 0.494 + (s - 0.58) * 1.205)
        }
        func heading(_ s: Float) -> V2 { simd_normalize(path(s + 0.012) - path(s - 0.012)) }
        let s = pace(T), at = path(s), d = heading(s), f = (T / stroke).truncatingRemainder(dividingBy: 1), heave = sinf(smooth(0.10, 0.66, f) * .pi)
        let x = at.x, q = at.y, h = bed(x, q)
        let float = min(max(0, -0.10 - h), 1)                         // out in the water it swims, only its back showing
        let up = simd_normalize(V3(-(bed(x + 0.3, q) - bed(x - 0.3, q)) / 0.6, 1, (bed(x, q + 0.3) - bed(x, q - 0.3)) / 0.6))
        let base = translation(V3(x, h - 0.056 + 0.030 * heave + float * 0.6, -q)) * M4(simd_quatf(from: V3(0, 1, 0), to: up)) * rotY(atan2f(d.x, -d.y)) * rotX(-0.055 * heave)
        c.guest = V4(x, h, -q, 0.38 * smooth(2.4, 0.8, x))
        let lit = V4(0, 1.5, 0, 0)                                    // (the sea's light and the lantern's draw her out of the dark)
        c.parts.append((Mesh.turtle.rawValue, [ShorePart(model: base, more: lit)]))
        c.parts.append((Mesh.turtleHead.rawValue, [ShorePart(model: base * translation(V3(0, 0.115 - 0.03 * (1 - heave), 0.43)) * rotX(0.20 - 0.26 * heave) * rotY(0.10 * sinf(T * 0.7)), more: lit)]))
        // the fore flippers reach forward together, bite and row; the hind ones push
        let reach = f < 0.12 ? mixf(-0.2, 0.75, smooth(0, 0.12, f)) : (f < 0.66 ? mixf(0.75, -0.62, smooth(0.12, 0.66, f)) : mixf(-0.62, -0.2, smooth(0.66, 1, f)))
        let lift = f < 0.12 || f > 0.70 ? 0.20 * sinf((f < 0.12 ? 0.6 + f / 0.3 : (f - 0.70) / 0.5) * .pi * 0.8) : -0.04
        c.parts.append((Mesh.foreFlipper.rawValue, [1, -1].map { (k: Float) in
            ShorePart(model: base * translation(V3(0.20 * k, 0.085, 0.20)) * scaling(V3(k, 1, 1)) * rotY(-reach) * rotZ(lift - 0.10), more: lit) }))
        c.parts.append((Mesh.hindFlipper.rawValue, [1, -1].map { (k: Float) in
            ShorePart(model: base * translation(V3(0.19 * k, 0.060, -0.24)) * scaling(V3(k, 1, 1)) * rotY(0.55 - 0.5 * reach) * rotZ(-0.10), more: lit) }))
        if h > -0.06 { 
            // (the flippers dig in one place for the whole of a stroke, while the body is drawn past them)
            let bite = pace(((T / stroke).rounded(.down) + 0.30) * stroke), o = path(bite), way = heading(bite)
            c.track = V4(x, q, d.x, d.y); c.dug = V4(o.x, o.y, way.x, way.y)
            c.stroke = V4(1, f > 0.12 && f < 0.60 ? smooth(0.12, 0.45, f) : 0, 0, 0)
        }
        // where it pushes through the shallows the sea lights up round it
        let wet = smooth(0.2, 1.2, x) * (1 - smooth(3.6, 4.4, x))
        if wet > 0, simd_length(glow) > 0.01 {
            for k in 0..<18 {
                let a = Float(k) / 18 * 2 * .pi + 0.4 * sinf(T * 1.3 + Float(k)), r = 0.34 + 0.10 * hash2i(Int32(k), 3)
                let v = V2(x, q) + V2(cosf(a), sinf(a)) * r
                c.dots.append(ShoreDot(at: V4(v.x, max(bed(v.x, v.y), 0) + 0.02, -v.y, 0.10 + 0.08 * hash2i(Int32(k), 4)), col: V4(glow * (0.55 * wet * (0.35 + 0.65 * heave) * hash2i(Int32(k), 9)), 1)))
            }
        }
    }
}

/// One wave as the shaders work it out (shore_table), as far as someone who swims in it needs to know.
struct ShoreSwell {
    let w: V4                                       // when it breaks at q = 0 (s), how high (m), its own number, how high its wash runs (m)
    private var seed: Float { w.z * 97 }
    /// how much later than at q = 0 it breaks there
    func late(_ q: Float) -> Float {
        19 * (1 - expf(-max(q, -8) / 75)) + (vnoise(q * 0.16 + seed, seed) - 0.5) * 1.5 + (vnoise(q * 0.55 + seed * 1.7, seed + 9) - 0.5) * 0.10
    }
    /// at a place along the shore and a time: how long ago it broke there, where its crest is (x), how high it stands (m)
    func at(_ q: Float, _ t: Float) -> (age: Float, crest: Float, high: Float) {
        let age = t - w.x - late(q)
        return (age, 6.2 - 2.2 * age + (age < 0 ? 0.045 : 0.10) * age * age,
                w.y * (0.80 + 0.42 * vnoise(q * 0.11 + seed * 0.3, seed + 4)) * mixf(0.17, 1, smooth(-9.5, -1, age)))
    }
    /// how high the crest itself is there while the wave stands (shore_grid: no crest is level)
    func top(_ q: Float, _ t: Float) -> Float {
        at(q, t).high * (0.97 + 0.20 * (vnoise(q * 0.62 + w.w * 90, 2) - 0.5) + 0.10 * (vnoise(q * 1.9 + w.w * 90, 5) - 0.5))
    }
}

/// Three dolphins that ride one wave. They swim in the glassy face just ahead of the place where it breaks, passing each other;
/// two shoot out over its back as the lip comes down behind them, the third rolls over and is gone.
struct ShorePod {
    let swell: ShoreSwell
    static let trail = 64, past: Float = 1.7        // how much of where each has been is kept: so many places, over so many seconds
    static let count = 3
    private struct Ride { let from, to, q0, q1, v0, v1, high, sway, beat: Float; let leap: V3? }
    /// Times: seconds since the wave broke at `mark`. A leap: how fast along the shore, up, and out to sea (m/s). (Seen from the beach they
    /// must stay between the fishing net and the right edge of the picture, under the bright part of the Milky Way.)
    private static let mark: Float = 6.9
    private static let rides = [
        Ride(from: -3.8, to: -0.34, q0: 3.6, q1: 6.6, v0: 0.5, v1: 2.6, high: 0.60, sway: 0.6, beat: 1.45, leap: V3(2.35, 5.3, 0.8)),
        Ride(from: -2.1, to: 0.34, q0: 0.4, q1: 5.8, v0: 2.1, v1: 3.0, high: 0.30, sway: 2.2, beat: 1.75, leap: V3(2.0, 4.1, 0.9)),
        Ride(from: -1.5, to: 1.50, q0: -1.4, q1: 8.3, v0: 2.6, v1: 3.1, high: 0.55, sway: 4.2, beat: 1.60, leap: nil)]
    static let begins: Float = -7.4, ends: Float = 7.6
    /// Before and after, out in the bay, their backs break the surface: when, where (x, q), and how fast (along the shore, up, out to sea).
    private static let rolls: [(k: Int, when: Float, from: V2, v: V3)] = [
        (0, -7.0, V2(17.8, 9.6), V3(0.8, 3.0, -3.6)), (1, -6.3, V2(17.2, 8.0), V3(0.8, 2.7, -3.6)), (0, -5.5, V2(14.6, 8.4), V3(0.8, 2.6, -3.6)),
        (0, 2.7, V2(8.6, 12.6), V3(3.4, 3.8, 0.6)), (1, 3.3, V2(9.4, 11.6), V3(3.5, 3.5, 0.8)), (0, 4.2, V2(9.8, 17.6), V3(3.4, 3.2, 1.2)), (2, 4.6, V2(9.6, 13.2), V3(3.5, 3.4, 1.0)), (1, 5.3, V2(11.8, 18.6), V3(3.3, 2.9, 1.4))]

    /// seconds since the wave broke at `mark`
    func clock(_ t: Float) -> Float { t - swell.w.x - swell.late(Self.mark) }

    struct Pose { var q: Float = 0, y: Float = 0, x: Float = 0, up: Float = 0, roll: Float = 0, seen: Float = 0, flies: Float = 0; var way = V3() }
    /// Where one was at `s` on its clock, in the wave as it is at `t` (what it stirred is carried along by the wave).
    private func place(_ k: Int, _ s: Float, _ t: Float) -> Pose {
        let r = Self.rides[k], f = (s - r.from) / (r.to - r.from), long = r.to - r.from
        var p = Pose()
        let u = min(f, 1), u2 = u * u, u3 = u2 * u
        p.q = r.q0 * (2 * u3 - 3 * u2 + 1) + r.v0 * long * (u3 - 2 * u2 + u) + r.q1 * (3 * u2 - 2 * u3) + r.v1 * long * (u3 - u2)
        let w = swell.at(p.q, t)
        p.x = w.crest + 0.20 * w.high + (k == 1 ? 0.10 : 0)
        p.y = w.high * (r.high + 0.11 * sinf(1.5 * s + r.sway))
        p.seen = smooth(r.from, r.from + 1.3, s)
        if let v = r.leap {
            // it gathers way, and goes up through the back of the wave
            let run: Float = 0.50, g = max(0, min(1, 1 + (s - r.to) / run)), top = 0.86 * w.high
            let h = p.y * (2 * g * g * g - 3 * g * g + 1) + top * (3 * g * g - 2 * g * g * g) + v.y * run * (g * g * g - g * g)
            if g > 0 { p.y = h; p.x += 0.32 * w.high * g * g * (3 - 2 * g) }
        } else {
            p.seen *= 1 - smooth(r.to - 0.55, r.to, s)
            p.roll = 2.5 * smooth(-0.6, 0.35, s) + 0.6 * smooth(0.5, 1.4, s)
        }
        return p
    }
    /// Where one is now: in the wave or in the air over it, and how it lies.
    func pose(_ k: Int, _ t: Float) -> Pose {
        let r = Self.rides[k], s = clock(t)
        guard let v = r.leap, s > r.to else {
            var p = place(k, s, t)
            let a = place(k, s - 0.04, t - 0.04), b = place(k, s + 0.04, t + 0.04)
            // (it goes along the shore; that the wave carries it in shows less in how it lies)
            p.way = simd_normalize(V3((b.x - a.x) * 0.12 + 0.02, b.y - a.y, -max(b.q - a.q, 0.20)))
            return p
        }
        let from = place(k, r.to, t - (s - r.to)), u = s - r.to
        var p = from
        p.q += v.x * u; p.x += v.z * u; p.y += v.y * u - 4.9 * u * u
        p.way = simd_normalize(V3(v.z, v.y - 9.8 * u, -v.x))
        p.roll = (k == 1 ? 1.1 : -0.5) * smooth(0.15, 1.0, u)
        p.flies = u
        return p
    }
    func model(_ p: Pose) -> M4 {
        translation(V3(p.x, p.y, -p.q)) * rotY(atan2f(p.way.x, p.way.z)) * rotX(-asinf(p.way.y)) * rotZ(p.roll)
    }
    func beat(_ k: Int, _ t: Float) -> Float { Self.rides[k].beat * 2 * .pi * clock(t) }

    /// The bodies in the wave, and for each where it has been: x, y, q in the wave of now, and how strongly it stirred the water there.
    /// `leaving`: 0…1 while one is on its way out through the crest.
    func swimming(_ t: Float) -> (bodies: [ShorePart], trails: [V4], leaving: Float) {
        var bodies: [ShorePart] = [], trails: [V4] = [], leaving: Float = 0
        let s = clock(t)
        for k in 0..<Self.count {
            let r = Self.rides[k], p = pose(k, t)
            // (what has come out above the crest is drawn in the air, by `leaping`; the rest follows at once)
            if p.seen > 0, p.flies < 0.24 { bodies.append(ShorePart(model: model(p), more: V4(swell.top(p.q, t) - 0.02, p.seen * (1 - smooth(0.10, 0.24, p.flies)), beat(k, t), 1))) }
            if r.leap != nil { leaving = max(leaving, smooth(-0.45, -0.25, s - r.to) * (1 - smooth(0.24, 0.5, s - r.to))) }
            for n in 0..<Self.trail {
                let ago = Float(n) / Float(Self.trail - 1) * Self.past, then = s - ago
                let a = place(k, min(then, r.to), t)
                trails.append(V4(a.x, a.y, a.q, then > r.from && then < r.to ? a.seen : 0))
            }
        }
        return (bodies, trails, leaving)
    }

    /// Light that spreads on the water where something came down, in patches, and goes out: never where the body itself still is.
    private func patches(_ at: V3, _ f: Float, _ n: Int, _ seed: Int32, inner: Float, _ light: V3, into c: inout ShoreCast) {
        for j in 0..<n {
            let i = Int32(j) + seed, an = (Float(j) + hash2i(i, 1)) / Float(n) * 2 * .pi * 3, far = inner + (0.25 + 0.95 * hash2i(i, 2)) * (1 - expf(-1.6 * f))
            c.dots.append(ShoreDot(at: V4(at.x + cosf(an) * far, 0.05, at.z + sinf(an) * far, (0.14 + 0.20 * hash2i(i, 3)) * (1 + 0.9 * f)),
                                   col: V4(light * (0.4 + 1.2 * hash2i(i, 4) * hash2i(i, 4)), 1)))
        }
    }

    /// The leaps: bodies in the air, and the water they fling about (shore_fling_vs).
    func leaping(_ t: Float, glow: V3, into c: inout ShoreCast) {
        var bodies: [ShorePart] = []
        let s = clock(t)
        for k in 0..<Self.count {
            guard let v = Self.rides[k].leap else { continue }
            let u = s - Self.rides[k].to, start = pose(k, t - u + 0.0001), air = (v.y + sqrtf(v.y * v.y + 19.6 * (start.y - 0.05))) / 9.8
            guard u > -0.4, u < 3.4 else { continue }
            if u > -0.3, u < air + 0.35 {
                let p = pose(k, t), arch = 0.05 + 0.23 * smooth(0, 0.45, u)
                // (as it leaves, what is still below the crest is seen in the wave)
                bodies.append(ShorePart(model: model(p), more: V4(arch, u < 0.34 ? swell.top(p.q, t) - 0.12 : -9, beat(k, t) * 0.5, 0.35)))
            }
            c.flings.append(ShoreFling(from: V4(start.x, start.y, -start.q, u), speed: V4(v.z, v.y, -v.x, air), more: V4(Float(k + 1), k == 0 ? 1 : 0.8, swell.top(start.q, t - u) - 0.04, 0)))
            let f = u - air
            if f > 0.04, f < 2.4 {
                patches(V3(start.x + v.z * air, 0, -start.q - v.x * air), f, 22, Int32(500 * k), inner: 0.10, glow * (0.62 * smooth(0.04, 0.2, f) * expf(-f * 1.7)), into: &c)
            }
        }
        // the low rolls, before and after: a back that shines, and the water it parts
        for (n, r) in Self.rolls.enumerated() {
            let u = s - r.when, air = r.v.y / 4.9
            guard u > -0.35, u < air + 1.6 else { continue }
            func roll(_ u: Float) -> V3 { V3(r.from.x + r.v.z * u, -0.10 + r.v.y * u - 4.9 * u * u, -r.from.y - r.v.x * u) }
            if u < air + 0.35 {
                let at = roll(u), way = simd_normalize(V3(r.v.z, r.v.y - 9.8 * u, -r.v.x))
                bodies.append(ShorePart(model: translation(at) * rotY(atan2f(way.x, way.z)) * rotX(-asinf(way.y)), more: V4(0.22, -9, beat(r.k, t) * 0.5, 0.3)))
            }
            let start = roll(0.04)
            c.flings.append(ShoreFling(from: V4(start, u - 0.04), speed: V4(r.v.z, r.v.y - 0.4, -r.v.x, air - 0.04), more: V4(Float(n + 11), 0.55, 0.03, 1)))
            for (when, much) in [(Float(0.04), Float(0.6)), (air, 1)] where u > when && u < when + 1.7 {
                let f = u - when, at = roll(when)
                patches(V3(at.x + r.v.z * 0.12, 0, at.z - r.v.x * 0.12), f, 10, Int32(100 * n + (when > 0.1 ? 3000 : 2500)), inner: 0.30, glow * (0.5 * much * smooth(0, 0.10, f) * expf(-f * 2.2)), into: &c)
            }
        }
        if !bodies.isEmpty { c.parts.append((ShoreLife.Mesh.dolphin.rawValue, bodies)) }
    }
}
