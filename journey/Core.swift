// Claude Journey — shared math, noise and GPU-struct mirrors.
import Foundation
import simd

typealias V4 = SIMD4<Float>
typealias V3 = SIMD3<Float>
typealias V2 = SIMD2<Float>
typealias M4 = simd_float4x4

// ------------------------------------------------------------------ rng + noise (CPU side)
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
    mutating func range(_ a: Float, _ b: Float) -> Float { a + (b - a) * next() }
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
@inline(__always) func hash3i(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
    var h = hmix(UInt32(bitPattern: x) &* 0x8da6b343 ^ 0x51ed27)
    h = hmix(h ^ (UInt32(bitPattern: y) &* 0xd8163841))
    h = hmix(h ^ (UInt32(bitPattern: z) &* 0xcb1ab31f))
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
    return s / (1 - powf(0.5, Float(oct)))
}
func vnoise3(_ p: V3) -> Float {
    let fl = p.rounded(.down)
    let f = p - fl
    let u = f * f * (V3(repeating: 3) - 2 * f)
    let x = Int32(fl.x), y = Int32(fl.y), z = Int32(fl.z)
    func h(_ a: Int32, _ b: Int32, _ c: Int32) -> Float { hash3i(x + a, y + b, z + c) }
    let x00 = h(0, 0, 0) + (h(1, 0, 0) - h(0, 0, 0)) * u.x
    let x10 = h(0, 1, 0) + (h(1, 1, 0) - h(0, 1, 0)) * u.x
    let x01 = h(0, 0, 1) + (h(1, 0, 1) - h(0, 0, 1)) * u.x
    let x11 = h(0, 1, 1) + (h(1, 1, 1) - h(0, 1, 1)) * u.x
    let y0 = x00 + (x10 - x00) * u.y
    let y1 = x01 + (x11 - x01) * u.y
    return y0 + (y1 - y0) * u.z
}
func fbm3(_ p: V3, _ oct: Int = 4) -> Float {
    var s: Float = 0, a: Float = 0.5, q = p
    for _ in 0..<oct { s += a * vnoise3(q); q = q * 2.02 + V3(11.3, 7.1, 3.7); a *= 0.5 }
    return s / (1 - powf(0.5, Float(oct)))
}
func smooth(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
    let t = min(1, max(0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)
}
func ease(_ x: Float) -> Float { smooth(0, 1, x) }
func clamp01(_ x: Float) -> Float { min(1, max(0, x)) }
func mixf(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }

/// sRGB hex → linear RGB.
func lin(_ hex: UInt32, _ k: Float = 1) -> V4 {
    func ch(_ v: UInt32) -> Float {
        let c = Float(v & 0xff) / 255
        return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }
    return V4(ch(hex >> 16) * k, ch(hex >> 8) * k, ch(hex) * k, 0)
}

// ------------------------------------------------------------------ matrices (Metal clip space, z 0..1)
func perspective(fovy: Float, aspect: Float, near: Float, far: Float) -> M4 {
    let y = 1 / tanf(fovy * 0.5), x = y / aspect, z = far / (near - far)
    return M4(columns: (V4(x, 0, 0, 0), V4(0, y, 0, 0), V4(0, 0, z, -1), V4(0, 0, z * near, 0)))
}
func lookAt(_ eye: V3, _ target: V3, _ up: V3 = V3(0, 1, 0)) -> M4 {
    let f = simd_normalize(target - eye)
    let s = simd_normalize(simd_cross(f, up))
    let u = simd_cross(s, f)
    return M4(columns: (
        V4(s.x, u.x, -f.x, 0), V4(s.y, u.y, -f.y, 0), V4(s.z, u.z, -f.z, 0),
        V4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)))
}
func translation(_ t: V3) -> M4 { var m = matrix_identity_float4x4; m.columns.3 = V4(t, 1); return m }
func scaling(_ s: V3) -> M4 { M4(diagonal: V4(s, 1)) }
func rotX(_ a: Float) -> M4 { M4(simd_quatf(angle: a, axis: V3(1, 0, 0))) }
func rotY(_ a: Float) -> M4 { M4(simd_quatf(angle: a, axis: V3(0, 1, 0))) }
func rotZ(_ a: Float) -> M4 { M4(simd_quatf(angle: a, axis: V3(0, 0, 1))) }
func rotAxis(_ a: Float, _ axis: V3) -> M4 { M4(simd_quatf(angle: a, axis: simd_normalize(axis))) }

/// Direction from yaw (around y, 0 = -z) and pitch (up positive).
func dirFrom(yaw: Float, pitch: Float) -> V3 {
    V3(sinf(yaw) * cosf(pitch), sinf(pitch), -cosf(yaw) * cosf(pitch))
}

// ------------------------------------------------------------------ GPU struct mirrors (see shaders/00_common.metal)
struct Cam {
    var viewProj = matrix_identity_float4x4
    var invViewProj = matrix_identity_float4x4
    var camPos = V4()      // xyz eye, w time
    var viewport = V4()    // w, h, projY, radians per pixel
    var sunDir = V4()      // xyz toward light, w night
    var sunCol = V4()
    var p0 = V4(), p1 = V4(), p2 = V4(), p3 = V4()

    /// Fills the matrices and viewport for a camera looking from eye to target.
    mutating func setup(eye: V3, target: V3, fovy: Float, size: V2, time: Float, near: Float = 0.05, far: Float = 600) {
        let proj = perspective(fovy: fovy, aspect: size.x / size.y, near: near, far: far)
        // secondary screens turn the same camera to look further around the world (see CamView)
        var tgt = target
        if CamView.screensX != 0 || CamView.screensY != 0 {
            let hfov = 2 * atanf(tanf(fovy * 0.5) * size.x / size.y)
            let yaw = max(-CamView.yawLimit, min(CamView.yawLimit, CamView.screensX * hfov))
            let pitch = max(-0.6, min(0.6, CamView.screensY * fovy))
            var f = simd_quatf(angle: -yaw, axis: V3(0, 1, 0)).act(target - eye)
            let r = simd_normalize(simd_cross(f, V3(0, 1, 0)))
            f = simd_quatf(angle: pitch, axis: r).act(f)
            tgt = eye + f
        }
        viewProj = proj * lookAt(eye, tgt)
        if CamView.jitter != V2(0, 0) {
            var j = matrix_identity_float4x4
            j.columns.3 = V4(CamView.jitter.x, CamView.jitter.y, 0, 1)
            viewProj = j * viewProj
        }
        invViewProj = viewProj.inverse
        camPos = V4(eye, time)
        let projY = 1 / tanf(fovy * 0.5)
        viewport = V4(size.x, size.y, projY, 2 / (projY * size.y))
    }
}

struct LightRig {
    var keyDir = V4(), keyCol = V4(), rimDir = V4(), rimCol = V4(), ambTop = V4(), ambBot = V4(), fog = V4()
}
