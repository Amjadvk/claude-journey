// Clawper — the real night sky: the stars, the planets and the Milky Way where they stand at this moment over your part
// of the world, worked out from the date, the time and your time zone.
// The catalogue is in StarList.swift, the drawing in shaders/04_stars.metal.
import AppKit
import Metal
import simd

typealias M3 = simd_float3x3

/// What the star shaders need to know (struct StarU in 04_stars.metal).
struct StarU {
    /// rows: from the sky's own axes (the equator and the spring point of the year 2000) to the scene's
    var x = V4(1, 0, 0, 0), y = V4(0, 1, 0, 0), z = V4(0, 0, 1, 0)
    /// x brightness, y height (radians) below which they sink into the haze, z how much they twinkle, w size
    var look = V4(1, 0.12, 1, 1)
    /// free for the place
    var more = V4()
    /// something round in front of the sky: xyz where, seen from the camera, w radius (0 none)
    var ball = V4()

    init(turn m: M3, bright: Float = 1, haze: Float = 0.12, twinkle: Float = 1, size: Float = 1) {
        x = V4(m.columns.0.x, m.columns.1.x, m.columns.2.x, 0)
        y = V4(m.columns.0.y, m.columns.1.y, m.columns.2.y, 0)
        z = V4(m.columns.0.z, m.columns.1.z, m.columns.2.z, 0)
        look = V4(bright, haze, twinkle, size)
    }
}

final class NightSky {
    private struct Star { var dir: V4; var col: V4 }          // xyz where, w magnitude; rgb colour, w a number of its own

    private let gpu: GPU
    private unowned let world: World
    private let starPSO: MTLRenderPipelineState
    private let stars: MTLBuffer
    /// the planets, in a ring of three so the one being drawn is never written to
    private let wanderers: MTLBuffer
    private var ring = 0
    let count: Int
    /// the glow of the Milky Way in galactic coordinates (see star_milky)
    let milky: MTLTexture
    private var planetsAt = -1.0
    private var planetStars = [Star](repeating: Star(dir: V4(0, 0, 1, 9), col: V4()), count: 5)

    init(gpu: GPU, world: World) throws {
        self.gpu = gpu
        self.world = world
        starPSO = try gpu.pso("star_vs", "star_fs", blend: .additive)

        // the catalogue
        var list: [Star] = []
        for word in StarList.stars.split(whereSeparator: { $0 == "|" || $0 == "\n" }) {
            let f = word.split(separator: " ")
            guard f.count == 5, let ra = Float(f[1]), let de = Float(f[2]), let mag = Float(f[3]), let bv = Float(f[4]) else { continue }
            let d = NightSky.direction(ra: ra * .pi / 12, dec: de * .pi / 180)
            list.append(Star(dir: V4(d, mag), col: V4(NightSky.colour(bv), Float(list.count) * 0.618)))
        }
        // and the many faint ones between them, more of them the fainter they are and the nearer to the Milky Way
        var rng = Rng(20261222)
        let G = NightSky.galaxy.transpose
        for i in 0..<15000 {
            let u = rng.range(0, 1)
            let mag = 4.7 + log10f(1 + u * (powf(10, 0.42 * 3.4) - 1)) / 0.42
            var l = rng.range(-Float.pi, .pi), sb = rng.range(-1, 1)
            if rng.range(0, 1) < 0.55 {
                l = rng.range(0, 1) < 0.45 ? 0.55 * (rng.range(-1, 1) + rng.range(-1, 1)) : l
                let b = -logf(max(1e-4, 1 - rng.range(0, 1))) * 0.13
                sb = sinf(min(b, 1.5)) * (rng.range(0, 1) < 0.5 ? -1 : 1)
            }
            let cb = sqrtf(max(0, 1 - sb * sb))
            let bv = rng.range(0, 1) < 0.5 ? rng.range(-0.15, 0.4) : rng.range(0.4, 1.5)
            list.append(Star(dir: V4(G * V3(cb * cosf(l), cb * sinf(l), sb), mag), col: V4(NightSky.colour(bv), Float(i) * 0.618 + 0.3)))
        }
        count = list.count
        stars = gpu.buf(list)
        wanderers = gpu.device.makeBuffer(length: MemoryLayout<Star>.stride * 5 * 3, options: .storageModeShared)!

        // the Milky Way, painted once
        milky = gpu.tex(3072, 640, .rg11b10Float, [.renderTarget, .shaderRead], .private)
        let bake = try gpu.pso("fsq_vs", "star_milky_bake_fs", format: .rg11b10Float, samples: 1, depth: false)
        gpu.once("milky way") { cmd, _ in
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = milky
            rp.colorAttachments[0].loadAction = .dontCare
            rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                e.setRenderPipelineState(bake)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
        }
    }

    // ------------------------------------------------------------------ where things stand
    static func direction(ra: Float, dec: Float) -> V3 { V3(cosf(dec) * cosf(ra), cosf(dec) * sinf(ra), sinf(dec)) }

    /// A star's colour (light, not paint) from how much brighter it is in yellow than in blue.
    static func colour(_ bv: Float) -> V3 {
        let k: [(Float, V3)] = [(-0.3, V3(0.60, 0.73, 1.0)), (0, V3(0.76, 0.86, 1.0)), (0.35, V3(0.95, 0.97, 1.0)), (0.65, V3(1.0, 0.94, 0.82)),
                                (1.0, V3(1.0, 0.80, 0.56)), (1.5, V3(1.0, 0.63, 0.36)), (2.0, V3(1.0, 0.5, 0.26))]
        if bv <= k[0].0 { return k[0].1 }
        for i in 1..<k.count where bv < k[i].0 { return simd_mix(k[i - 1].1, k[i].1, V3(repeating: (bv - k[i - 1].0) / (k[i].0 - k[i - 1].0))) }
        return k[k.count - 1].1
    }

    /// From the equator's axes to the galaxy's (x toward its middle, z its north pole).
    static let galaxy = M3(rows: [V3(-0.0548756, -0.8734371, -0.4838350), V3(0.4941094, -0.4448296, 0.7469822), V3(-0.8676661, -0.1980764, 0.4559838)])

    /// Days since noon on 1 January 2000 (universal time).
    private var days: Double { world.now.timeIntervalSince1970 / 86400 - 10957.5 }

    /// The turn that puts the sky where it really is at this moment for somebody at `latitude` on your meridian who looks
    /// toward `facing` (degrees: 0 north, 90 east, 180 south). `hours` moves the clock on or back.
    func turn(latitude: Double, facing: Double, hours: Double = 0) -> M3 {
        let d = days + hours / 24
        let sidereal = (18.697374558 + 24.06570982441908 * d) * 15 + world.longitude
        let L = Float((sidereal.truncatingRemainder(dividingBy: 360)) * .pi / 180), ph = Float(latitude * .pi / 180), A = Float(facing * .pi / 180)
        let east = V3(-sinf(L), cosf(L), 0)
        let north = V3(-sinf(ph) * cosf(L), -sinf(ph) * sinf(L), cosf(ph))
        let up = V3(cosf(ph) * cosf(L), cosf(ph) * sinf(L), sinf(ph))
        return M3(rows: [east * cosf(A) - north * sinf(A), up, -(east * sinf(A) + north * cosf(A))]) * drift(d)
    }
    /// The bearing at which the sun comes up (`rising`) or goes down today: a place whose sun stands low in the picture faces that way.
    func sunsEdge(latitude: Double, rising: Bool) -> Double {
        let a = acos(max(-1, min(1, Double(sunAndMoon.sun.z) / cos(latitude * .pi / 180)))) * 180 / .pi
        return rising ? a : 360 - a
    }
    /// For a place that may look any way it likes: the bearing with the finest piece of the Milky Way in that part of the picture
    /// (radians right of the middle, radians up), and how bright it is there (about 1 toward the middle of the galaxy).
    func bestBearing(latitude: Double, hours: Double = 0, across: ClosedRange<Float>, up: ClosedRange<Float>) -> (bearing: Double, bright: Float) {
        var best: (bearing: Double, bright: Float) = (180, 0)
        for b in stride(from: 0.0, to: 360, by: 5) {
            let back = NightSky.galaxy * turn(latitude: latitude, facing: b, hours: hours).transpose
            var s: Float = 0
            for i in 0..<5 { for j in 0..<5 {
                let az = mixf(across.lowerBound, across.upperBound, Float(i) / 4), el = mixf(up.lowerBound, up.upperBound, Float(j) / 4)
                let g = back * V3(sinf(az) * cosf(el), sinf(el), -cosf(az) * cosf(el))
                let off = asinf(max(-1, min(1, g.z))) / 0.16, toward = 0.5 + 0.5 * g.x / max(1e-4, simd_length(V2(g.x, g.y)))
                s += expf(-off * off) * (0.2 + 0.8 * powf(toward, 1.5)) / 25
            } }
            if s > best.bright { best = (b, s) }
        }
        return best
    }
    /// How far the equator has wandered since the year 2000.
    private func drift(_ d: Double) -> M3 {
        let T = Float(d / 36525), k = Float.pi / 180
        let a = 0.6406 * T * k, b = 0.5567 * T * k
        let Rz = M3(rows: [V3(cosf(a), -sinf(a), 0), V3(sinf(a), cosf(a), 0), V3(0, 0, 1)])
        let Ry = M3(rows: [V3(cosf(b), 0, -sinf(b)), V3(0, 1, 0), V3(sinf(b), 0, cosf(b))])
        return Rz * Ry * Rz
    }

    /// The five planets the eye can see, from their orbits (JPL's approximate elements for 1800–2050).
    private func movePlanets() {
        let d = days
        guard abs(d - planetsAt) > 1.0 / 1440 else { return }
        planetsAt = d
        let T = d / 36525, k = Double.pi / 180
        func place(_ e: [Double]) -> SIMD3<Double> {
            let a = e[0] + e[1] * T, ec = e[2] + e[3] * T, I = (e[4] + e[5] * T) * k
            let l = e[6] + e[7] * T, w = e[8] + e[9] * T, n = e[10] + e[11] * T
            let M = (l - w).remainder(dividingBy: 360) * k
            var E = M + ec * sin(M)
            for _ in 0..<8 { E -= (E - ec * sin(E) - M) / (1 - ec * cos(E)) }
            let x = a * (cos(E) - ec), y = a * (1 - ec * ec).squareRoot() * sin(E)
            let p = (w - n) * k, o = n * k
            return SIMD3((cos(p) * cos(o) - sin(p) * sin(o) * cos(I)) * x + (-sin(p) * cos(o) - cos(p) * sin(o) * cos(I)) * y,
                         (cos(p) * sin(o) + sin(p) * cos(o) * cos(I)) * x + (-sin(p) * sin(o) + cos(p) * cos(o) * cos(I)) * y,
                         sin(p) * sin(I) * x + cos(p) * sin(I) * y)
        }
        let earth = place([1.00000261, 0.00000562, 0.01671123, -0.00004392, -0.00001531, -0.01294668, 100.46457166, 35999.37244981, 102.93768193, 0.32327364, 0, 0])
        let orbits: [[Double]] = [
            [0.38709927, 0.00000037, 0.20563593, 0.00001906, 7.00497902, -0.00594749, 252.25032350, 149472.67411175, 77.45779628, 0.16047689, 48.33076593, -0.12534081],
            [0.72333566, 0.00000390, 0.00677672, -0.00004107, 3.39467605, -0.00078890, 181.97909950, 58517.81538729, 131.60246718, 0.00268329, 76.67984255, -0.27769418],
            [1.52371034, 0.00001847, 0.09339410, 0.00007882, 1.84969142, -0.00813131, -4.55343205, 19140.30268499, -23.94362959, 0.44441088, 49.55953891, -0.29257343],
            [5.20288700, -0.00011607, 0.04838624, -0.00013253, 1.30439695, -0.00183714, 34.39644051, 3034.74612775, 14.72847983, 0.21252668, 100.47390909, 0.20469106],
            [9.53667594, -0.00125060, 0.05386179, -0.00050991, 2.48599187, 0.00193609, 49.95424423, 1222.49362201, 92.59887831, -0.41897216, 113.66242448, -0.28867794]]
        let tint = [V3(1.0, 0.86, 0.70), V3(1.0, 0.97, 0.88), V3(1.0, 0.60, 0.36), V3(1.0, 0.93, 0.80), V3(1.0, 0.87, 0.64)]
        let ob = 23.43928 * k
        for (i, o) in orbits.enumerated() {
            let s = place(o), g = s - earth
            let r = simd_length(s), dist = simd_length(g)
            let ph = acos(max(-1, min(1, simd_dot(s, g) / (r * dist)))) / k      // how much of its night side we see
            let far = 5 * log10(r * dist), q = ph / 100
            let mag = [-0.42 + 3.80 * q - 2.73 * q * q + 2.0 * q * q * q, -4.40 + 0.09 * q + 2.39 * q * q - 0.65 * q * q * q,
                       -1.52 + 0.016 * ph, -9.40 + 0.005 * ph, -8.88 - 0.35][i] + far
            let v = SIMD3(g.x, g.y * cos(ob) - g.z * sin(ob), g.y * sin(ob) + g.z * cos(ob)) / dist
            planetStars[i] = Star(dir: V4(Float(v.x), Float(v.y), Float(v.z), Float(mag)), col: V4(tint[i], -1))      // -1: planets do not twinkle
        }
        ring = (ring + 1) % 3
        (wanderers.contents() + MemoryLayout<Star>.stride * 5 * ring).copyMemory(from: planetStars, byteCount: MemoryLayout<Star>.stride * 5)
    }
    /// The sun and the moon (directions in the sky's own axes; right to about a third of a degree), and how much of the moon
    /// is lit, 0…1.
    var sunAndMoon: (sun: V3, moon: V3, lit: Float) {
        let T = days / 36525, k = Double.pi / 180
        func s(_ a: Double, _ b: Double) -> Double { sin((a + b * T) * k) }
        let ml = 218.32 + 481267.881 * T + 6.29 * s(135.0, 477198.87) - 1.27 * s(259.3, -413335.36) + 0.66 * s(235.7, 890534.22)
            + 0.21 * s(269.9, 954397.74) - 0.19 * s(357.5, 35999.05) - 0.11 * s(186.5, 966404.03)
        let mb = 5.13 * s(93.3, 483202.02) + 0.28 * s(228.2, 960400.89) - 0.28 * s(318.3, 6003.15) - 0.17 * s(217.6, -407332.21)
        let sl = 280.460 + 36000.770 * T + 1.915 * s(357.528, 35999.05) + 0.020 * s(715.056, 71998.1)
        func dir(_ l0: Double, _ b: Double) -> V3 {
            let l = (l0 - 1.397 * T).truncatingRemainder(dividingBy: 360) * k, b = b * k, o = 23.43928 * k
            let x = cos(b) * cos(l), y = cos(b) * sin(l), z = sin(b)
            return V3(Float(x), Float(y * cos(o) - z * sin(o)), Float(y * sin(o) + z * cos(o)))
        }
        let sun = dir(sl, 0), moon = dir(ml, mb)
        return (sun, moon, (1 - simd_dot(sun, moon)) / 2)
    }

    /// The turn that brings one part of the sky (hours, degrees) to the direction `at` of the scene, tilted by `roll`: for
    /// places out in space.
    static func turn(ra: Float, dec: Float, to at: V3, roll: Float) -> M3 {
        let T = direction(ra: ra * .pi / 12, dec: dec * .pi / 180)
        let east = simd_normalize(simd_cross(V3(0, 0, 1), T)), north = simd_cross(T, east)
        let f = simd_normalize(at), r0 = simd_normalize(simd_cross(f, V3(0, 1, 0))), u0 = simd_cross(r0, f)
        let r = r0 * cosf(roll) + u0 * sinf(roll), u = u0 * cosf(roll) - r0 * sinf(roll)
        func outer(_ a: V3, _ b: V3) -> M3 { M3(columns: (a * b.x, a * b.y, a * b.z)) }
        return outer(f, T) - outer(r, east) + outer(u, north)
    }
    /// parts of the sky worth looking at (hours, degrees): Orion, the middle of the galaxy, the Swan, the Southern Cross,
    /// Cassiopeia, the Great Bear, the Lion, the Pleiades, Andromeda
    static let sights: [V2] = [V2(5.5, 1), V2(17.3, -33), V2(19.8, 38), V2(12.3, -58), V2(1.3, 56), V2(12.2, 55), V2(10.6, 17), V2(4.3, 21), V2(0.4, 27)]

    // ------------------------------------------------------------------ drawing
    /// The stars and planets (after the background, tested against depth). A place with hills or water in its background
    /// gives its own pipeline, whose vertex function hides those behind them (see aurora_star_vs); `copies` 2 for a mirror image.
    func draw(_ e: MTLRenderCommandEncoder, cam: inout Cam, u: inout StarU, pso: MTLRenderPipelineState? = nil, copies: Int = 1) {
        movePlanets()
        e.setRenderPipelineState(pso ?? starPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setCullMode(.none)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<StarU>.stride, index: 2)
        e.setVertexBuffer(stars, offset: 0, index: 0)
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: count, instanceCount: copies)
        e.setVertexBuffer(wanderers, offset: MemoryLayout<Star>.stride * 5 * ring, index: 0)
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: 5, instanceCount: copies)
    }
}
