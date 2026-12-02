// Procedural geometry for the meadow (mirrors src/main.js).
import simd

typealias V4 = SIMD4<Float>
typealias V3 = SIMD3<Float>
typealias V2 = SIMD2<Float>

// ------------------------------------------------------------------ rng + noise
struct Rng {
    var s: UInt64
    init(_ seed: UInt64) { s = seed }
    mutating func next() -> Float {
        s &+= 0x9E37_79B9_7F4A_7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Float(z >> 40) / Float(1 << 24)
    }
}

@inline(__always) func hmix(_ x: UInt32) -> UInt32 {
    var h = x
    h ^= h >> 16; h = h &* 0x7feb352d; h ^= h >> 15; h = h &* 0x846ca68b; h ^= h >> 16
    return h
}
@inline(__always) func hash2i(_ x: Int32, _ y: Int32) -> Float {
    var h = hmix(UInt32(bitPattern: x) &* 0x8da6b343 &+ 0x68e31da4)
    h = hmix(h ^ (UInt32(bitPattern: y) &* 0xd8163841))
    return Float(h) * (1.0 / 4294967296.0)
}
func vnoise(_ x: Float, _ y: Float) -> Float {
    let fx0 = x.rounded(.down), fy0 = y.rounded(.down)
    let ix = Int32(fx0), iy = Int32(fy0)
    let fx = x - fx0, fy = y - fy0
    let ux = fx * fx * (3 - 2 * fx), uy = fy * fy * (3 - 2 * fy)
    let a = hash2i(ix, iy), b = hash2i(ix + 1, iy), c = hash2i(ix, iy + 1), d = hash2i(ix + 1, iy + 1)
    return a + (b - a) * ux + (c - a) * uy + (a - b - c + d) * ux * uy
}
func fbm(_ x: Float, _ y: Float, _ oct: Int = 4) -> Float {
    var s: Float = 0, a: Float = 0.5, f: Float = 1
    for _ in 0..<oct { s += a * vnoise(x * f, y * f); f *= 2.03; a *= 0.5 }
    return s
}
func smooth(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = min(1, max(0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)
}

/// sRGB hex → linear RGB (what three.js does to colour literals).
func lin(_ hex: UInt32, _ w: Float = 1) -> V4 {
    func ch(_ v: UInt32) -> Float {
        let c = Float(v & 0xff) / 255
        return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }
    return V4(ch(hex >> 16), ch(hex >> 8), ch(hex), w)
}

// ------------------------------------------------------------------ world constants
enum World {
    static let knoll = V2(-1.75, 4.3)
    static let waterY: Float = -1.15
    static let fogDensity: Float = 0.022
    static let moonDir = simd_normalize(V3(0.36, 0.2, -1))
    static let glowDir = simd_normalize(V3(-1, 0, -0.55))
    static let windDir = simd_normalize(V2(1, 0.3))
    static let mascotYaw: Float = 0.5
    static let mascotScale: Float = 0.6

    static func terrainHeight(_ x: Float, _ z: Float) -> Float {
        var h = 0.45 * fbm(x * 0.07 + 10, z * 0.07 + 3) + 0.12 * vnoise(x * 0.35, z * 0.35)
        let dx = x - knoll.x, dz = z - knoll.y
        h += 0.75 * expf(-(dx * dx + dz * dz) / (2 * 2.4 * 2.4))
        h -= 1.95 * smooth(-3, -15, z)
        h += (0.6 + 1.6 * fbm(x * 0.05, 7.0)) * smooth(-32, -60, z)
        return h
    }
    static var knollY: Float { terrainHeight(knoll.x, knoll.y) }
    static var rockTop: Float { knollY + 0.42 }
    static var fwd: V3 { V3(sinf(mascotYaw), 0, cosf(mascotYaw)) }
    static var right: V3 { V3(cosf(mascotYaw), 0, -sinf(mascotYaw)) }
    static var mascotPos: V3 { V3(knoll.x, rockTop, knoll.y) + fwd * 0.58 }
    static var lanternPos: V3 { V3(knoll.x, rockTop, knoll.y) + right * 0.5 + fwd * -0.05 }
}

// ------------------------------------------------------------------ meshes
struct Mesh<V> { var verts: [V] = []; var idx: [UInt32] = [] }

struct TerrV { var pos: V4; var nrm: V4 }
struct RidgeV { var pos: V4; var top: V4; var bottom: V4 }
struct LitV { var pos: V4; var nrm: V4; var col: V4 }
struct GrassI { var offset: V4; var params: V4 }

func buildTerrain() -> Mesh<TerrV> {
    let W: Float = 220, D: Float = 130
    let SX = 260, SZ = 170
    var m = Mesh<TerrV>()
    m.verts.reserveCapacity((SX + 1) * (SZ + 1))
    let z0: Float = 14, x0: Float = -W / 2
    let e: Float = 0.2
    for j in 0...SZ {
        let z = z0 - D * Float(j) / Float(SZ)
        for i in 0...SX {
            let x = x0 + W * Float(i) / Float(SX)
            let h = World.terrainHeight(x, z)
            let hx = World.terrainHeight(x + e, z) - World.terrainHeight(x - e, z)
            let hz = World.terrainHeight(x, z + e) - World.terrainHeight(x, z - e)
            let n = simd_normalize(V3(-hx, 2 * e, -hz))
            m.verts.append(TerrV(pos: V4(x, h, z, 1), nrm: V4(n, 0)))
        }
    }
    let row = UInt32(SX + 1)
    for j in 0..<UInt32(SZ) {
        for i in 0..<UInt32(SX) {
            let a = j * row + i
            m.idx += [a, a + row, a + 1, a + 1, a + row, a + row + 1]
        }
    }
    return m
}

func buildRidges() -> Mesh<RidgeV> {
    var m = Mesh<RidgeV>()
    let layers: [(Float, Float, Float, Float, Float, UInt32, UInt32, Float)] = [
        (-420, -4, 95, 0.0045, 3.3, 0x6f95ad, 0x86a9ba, 0.85),
        (-290, -5, 62, 0.0065, 9.1, 0x4d7892, 0x739cb0, 0.8),
        (-190, -6, 36, 0.010, 21.7, 0x30566f, 0x5b8499, 0.75),
        (-120, -6, 16, 0.017, 41.2, 0x1c3a4f, 0x47718a, 0.7),
    ]
    for (z, baseY, amp, freq, seed, top, bottom, mist) in layers {
        let N = 260
        let X0: Float = -420, X1: Float = 420
        let start = UInt32(m.verts.count)
        let topC = lin(top, mist), botC = lin(bottom)
        for i in 0...N {
            let x = X0 + (X1 - X0) * Float(i) / Float(N)
            let n = fbm(x * freq + seed, seed * 1.7, 5)
            let peak = powf(max(n - 0.18, 0) / 0.62, 1.9) * amp
            m.verts.append(RidgeV(pos: V4(x, baseY - 30, z, baseY), top: topC, bottom: botC))
            m.verts.append(RidgeV(pos: V4(x, baseY + peak, z, baseY), top: topC, bottom: botC))
            if i < N {
                let a = start + UInt32(i * 2)
                m.idx += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
            }
        }
    }
    return m
}

func buildBlade() -> Mesh<V4> {
    let SEG = 5
    var m = Mesh<V4>()
    for i in 0..<SEG {
        let y = Float(i) / Float(SEG)
        let w = 0.5 * (1 - powf(y, 1.35))
        m.verts.append(V4(-w, y, 0, 1)); m.verts.append(V4(w, y, 0, 1))
    }
    m.verts.append(V4(0, 1, 0, 1))
    for i in 0..<(SEG - 1) {
        let a = UInt32(i * 2)
        m.idx += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
    }
    let last = UInt32((SEG - 1) * 2)
    m.idx += [last, last + 1, UInt32(SEG * 2)]
    return m
}

func buildGrass(count: Int, rng: inout Rng) -> [GrassI] {
    var out: [GrassI] = []
    out.reserveCapacity(count)
    let k = World.knoll
    var guardN = 0
    while out.count < count && guardN < count * 6 {
        guardN += 1
        let u = rng.next()
        let z = 8.4 - 22.5 * powf(u, 0.82)
        let halfW = 3.5 + (9.2 - z) * 0.48
        let x = (rng.next() * 2 - 1) * halfW
        let h = World.terrainHeight(x, z)
        if h < World.waterY + 0.25 { continue }
        let dk = hypotf(x - k.x, z - k.y)
        if dk < 0.72 { continue }
        let patch = fbm(x * 0.18 + 4, z * 0.18, 3)
        let thin = vnoise(x * 0.6, z * 0.6)
        if thin < 0.12 && rng.next() < 0.45 { continue }
        var tall = (0.2 + 0.5 * patch * patch + rng.next() * 0.14) * (z > 5 ? 0.75 : 1)
        if dk < 2.2 { tall *= 0.75 }
        let width = 0.028 + rng.next() * 0.03
        let ang = rng.next() * .pi * 2
        out.append(GrassI(offset: V4(x, h - 0.02, z, 0), params: V4(tall, width, ang, rng.next())))
    }
    return out
}

// Rounded box: subdivided cube, each vertex pushed onto a rounded shell.
func addRoundedBox(_ m: inout Mesh<LitV>, size: V3, radius r: Float, center: V3, color: V4, part: Float, emissive: Float, seg: Int = 6) {
    let h = size * 0.5
    let inner = h - V3(repeating: r)
    let faces: [(V3, V3, V3)] = [ // normal, u, v
        (V3(1, 0, 0), V3(0, 0, -1), V3(0, 1, 0)), (V3(-1, 0, 0), V3(0, 0, 1), V3(0, 1, 0)),
        (V3(0, 1, 0), V3(1, 0, 0), V3(0, 0, -1)), (V3(0, -1, 0), V3(1, 0, 0), V3(0, 0, 1)),
        (V3(0, 0, 1), V3(1, 0, 0), V3(0, 1, 0)), (V3(0, 0, -1), V3(-1, 0, 0), V3(0, 1, 0)),
    ]
    for (n, u, v) in faces {
        let base = UInt32(m.verts.count)
        for j in 0...seg {
            for i in 0...seg {
                let a = Float(i) / Float(seg) * 2 - 1, b = Float(j) / Float(seg) * 2 - 1
                let p = (n + u * a + v * b) * h
                let q = simd_clamp(p, -inner, inner)
                var nn = p - q
                let l = simd_length(nn)
                nn = l > 1e-6 ? nn / l : n
                let pos = q + nn * r + center
                m.verts.append(LitV(pos: V4(pos, part), nrm: V4(nn, emissive), col: color))
            }
        }
        let row = UInt32(seg + 1)
        for j in 0..<UInt32(seg) {
            for i in 0..<UInt32(seg) {
                let a = base + j * row + i
                m.idx += [a, a + 1, a + row, a + 1, a + row + 1, a + row]
            }
        }
    }
}

enum MascotDims {
    static let W: Float = 1.0, H: Float = 0.66, D: Float = 0.6
    static let legX: [Float] = [-0.37, -0.13, 0.13, 0.37]
    static let hipY: Float = 0.03, hipZ: Float = 0.16
    static var eyeY: Float { H * 0.58 }
}

func buildMascot() -> Mesh<LitV> {
    var m = Mesh<LitV>()
    let coral = lin(0xD97757, 0)
    let dark = lin(0x1b1411, 0)
    let W = MascotDims.W, H = MascotDims.H, D = MascotDims.D
    addRoundedBox(&m, size: V3(W, H, D), radius: 0.05, center: V3(0, H / 2, 0), color: coral, part: 0, emissive: 0.22, seg: 8)
    for (k, sx) in [Float(-1), 1].enumerated() {
        addRoundedBox(&m, size: V3(0.085, 0.17, 0.04), radius: 0.015, center: V3(sx * 0.2, MascotDims.eyeY, D / 2 + 0.005), color: dark, part: Float(7 + k), emissive: 0, seg: 3)
        addRoundedBox(&m, size: V3(0.17, 0.2, 0.26), radius: 0.035, center: V3(sx * (W / 2 + 0.07), H * 0.42, 0.02), color: coral, part: Float(1 + k), emissive: 0.22, seg: 4)
    }
    for (i, lx) in MascotDims.legX.enumerated() {
        addRoundedBox(&m, size: V3(0.12, 0.26, 0.13), radius: 0.03, center: V3(lx, MascotDims.hipY - 0.13, MascotDims.hipZ), color: coral, part: Float(3 + i), emissive: 0.22, seg: 4)
    }
    return m
}

// Flat-shaded mossy boulder, built in world space.
func buildRock() -> Mesh<LitV> {
    var m = Mesh<LitV>()
    let rT: Float = 0.62, rB: Float = 0.8, hgt: Float = 0.9
    let radial = 11, hs = 3
    func jitter(_ p: V3) -> V3 {
        let a = atan2f(p.z, p.x)
        let r = 1 + 0.12 * sinf(a * 3 + 1.3) + 0.07 * sinf(a * 7 + p.y * 4)
        return V3(p.x * r, p.y + (p.y > 0.4 ? 0.04 * sinf(a * 5) : 0), p.z * r * 0.85)
    }
    var rings: [[V3]] = []
    for j in 0...hs {
        let t = Float(j) / Float(hs)
        let y = hgt / 2 - t * hgt
        let r = rT + (rB - rT) * t
        rings.append((0...radial).map { i in
            let a = Float(i) / Float(radial) * 2 * .pi
            return jitter(V3(r * sinf(a), y, r * cosf(a)))
        })
    }
    var tris: [(V3, V3, V3)] = []
    for j in 0..<hs {
        for i in 0..<radial {
            let a = rings[j][i], b = rings[j + 1][i], c = rings[j + 1][i + 1], d = rings[j][i + 1]
            tris.append((a, b, d)); tris.append((b, c, d))
        }
    }
    let topC = jitter(V3(0, hgt / 2, 0))
    for i in 0..<radial { tris.append((topC, rings[0][i], rings[0][i + 1])) }

    let base = lin(0x3b4a52, 0), moss = V4(0.12, 0.26, 0.22, 0)
    let ry: Float = 0.4
    let rot = simd_float3x3(simd_quatf(angle: ry, axis: V3(0, 1, 0)))
    let origin = V3(World.knoll.x, World.rockTop - 0.45, World.knoll.y)
    for (a, b, c) in tris {
        var n = simd_normalize(simd_cross(b - a, c - a))
        let cen = (a + b + c) / 3
        if simd_dot(n, cen - V3(0, cen.y * 0.3, 0)) < 0 { n = -n }
        let wn = rot * n
        for p in [a, b, c] {
            let mo = smooth(0.15, 0.45, p.y + 0.08 * sinf(p.x * 9) * sinf(p.z * 7))
            let col = simd_mix(base, moss, V4(repeating: mo * 0.8))
            let wp = rot * p + origin
            m.idx.append(UInt32(m.verts.count))
            m.verts.append(LitV(pos: V4(wp, 9), nrm: V4(wn, 0), col: col))
        }
    }
    return m
}

func buildLantern() -> Mesh<LitV> {
    var m = Mesh<LitV>()
    let frame = lin(0x1f1c19, 0)
    let glass = lin(0xffcf96, 1)
    addRoundedBox(&m, size: V3(0.16, 0.03, 0.16), radius: 0.008, center: V3(0, 0.015, 0), color: frame, part: 0, emissive: 0, seg: 2)
    addRoundedBox(&m, size: V3(0.11, 0.18, 0.11), radius: 0.01, center: V3(0, 0.12, 0), color: glass, part: 0, emissive: 0, seg: 2)
    for (dx, dz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(Float, Float)] {
        addRoundedBox(&m, size: V3(0.018, 0.2, 0.018), radius: 0.004, center: V3(dx * 0.058, 0.12, dz * 0.058), color: frame, part: 0, emissive: 0, seg: 1)
    }
    // pyramid cap
    let apex = V3(0, 0.29, 0)
    let c: [V3] = [V3(-0.085, 0.21, -0.085), V3(0.085, 0.21, -0.085), V3(0.085, 0.21, 0.085), V3(-0.085, 0.21, 0.085)]
    for i in 0..<4 {
        let a = c[i], b = c[(i + 1) % 4]
        var n = simd_normalize(simd_cross(b - a, apex - a))
        if simd_dot(n, (a + b) * 0.5) < 0 { n = -n }
        for p in [a, b, apex] {
            m.idx.append(UInt32(m.verts.count))
            m.verts.append(LitV(pos: V4(p, 0), nrm: V4(n, 0), col: frame))
        }
    }
    // ring handle
    let R: Float = 0.035, r: Float = 0.008
    let base = UInt32(m.verts.count)
    let S = 14, T = 6
    for i in 0...S {
        let u = Float(i) / Float(S) * 2 * .pi
        for j in 0...T {
            let v = Float(j) / Float(T) * 2 * .pi
            let n = V3(cosf(u) * cosf(v), sinf(u) * cosf(v), sinf(v))
            let p = V3(cosf(u) * R, sinf(u) * R + 0.325, 0) + n * r
            m.verts.append(LitV(pos: V4(p, 0), nrm: V4(n, 0), col: frame))
        }
    }
    let row = UInt32(T + 1)
    for i in 0..<UInt32(S) {
        for j in 0..<UInt32(T) {
            let a = base + i * row + j
            m.idx += [a, a + row, a + 1, a + 1, a + row, a + row + 1]
        }
    }
    // move to world
    let o = World.lanternPos
    for i in 0..<m.verts.count { m.verts[i].pos += V4(o, 0) }
    return m
}

func buildFireflies(rng: inout Rng) -> [V4] {
    (0..<46).map { _ in
        let near = rng.next() < 0.5
        let x = near ? World.knoll.x + (rng.next() - 0.5) * 5 : (rng.next() - 0.5) * 22
        let z = near ? World.knoll.y + (rng.next() - 0.5) * 4 : 4 - rng.next() * 14
        let y = World.terrainHeight(x, z) + 0.3 + rng.next() * 0.9
        return V4(x, y, z, rng.next())
    }
}
func buildMotes(rng: inout Rng) -> [V4] {
    (0..<260).map { _ in V4((rng.next() - 0.5) * 30, rng.next() * 4 - 0.3, 6 - rng.next() * 20, rng.next()) }
}

func buildMist() -> [V4] {
    let y = World.waterY + 0.22
    return [V4(-120, y, -10, 1), V4(120, y, -10, 1), V4(-120, y, -50, 1), V4(120, y, -50, 1)]
}

func buildWater() -> [V4] {
    let y = World.waterY
    let x0: Float = -130, x1: Float = 130, z0: Float = -6, z1: Float = -66
    return [V4(x0, y, z0, 1), V4(x1, y, z0, 1), V4(x0, y, z1, 1), V4(x1, y, z1, 1)]
}
