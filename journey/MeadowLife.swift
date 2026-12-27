// What moves in the meadow besides the grass (shaders/24_meadow_life.metal): egrets lifting from the pond and a kite circling
// far off, butterflies and dragonflies by day, seeds on their down, midges in the last sun, dust, fireflies at night. The seeds
// a dragged window or a quick pointer shakes out of the grass are followed one by one here.
import Foundation
import Metal
import simd

private struct FlyV { var pos: V4; var uv: V4 }
private struct Flyer { var at: V4; var right: V4; var ahead: V4; var look: V4 }
struct MeadowMote { var at: V4; var look: V4 }

final class MeadowLife {
    /// How much of everything there is this hour.
    struct Level { var day: Float, dusk: Float, night: Float, dawn: Float, fine: Float, flowers: Float, wind: Float, moments: Float }
    private let gpu: GPU
    private let flyPSO, motePSO, shaftPSO: MTLRenderPipelineState
    private let mesh: MTLBuffer
    private var parts: [(first: Int, count: Int)] = []           // bird, butterfly, dragonfly
    private let drifting: MTLBuffer
    private let driftCount: Int
    /// seeds shaken loose
    private struct Seed { var p: V3; var v: V3; var age: Float; var life: Float; var own: Float; var size: Float }
    private var loose: [Seed] = []
    private var rng = Rng(5151), owed: Float = 0

    init(gpu: GPU) throws {
        self.gpu = gpu
        flyPSO = try gpu.meadowBlend("meadow_fly_vs", "meadow_fly_fs")
        motePSO = try gpu.meadowBlend("meadow_mote_vs", "meadow_mote_fs")
        shaftPSO = try gpu.meadowBlend("meadow_shaft_vs", "meadow_shaft_fs")
        var v: [FlyV] = []
        for build in [MeadowLife.bird, MeadowLife.butterfly, MeadowLife.dragonfly] {
            let m = build()
            parts.append((v.count, m.count)); v += m
        }
        mesh = gpu.buf(v)
        var r = Rng(909), m: [MeadowMote] = []
        for (kind, n, size) in [(Float(0), 26, Float(0.0085)), (1, 96, 0.0024), (2, 64, 0.052), (3, 70, 0.0042)] {
            for _ in 0..<n {
                m.append(MeadowMote(at: V4(r.next(), r.next(), r.next(), size * (0.7 + 0.6 * r.next())), look: V4(kind, r.next(), 0.5 + 0.5 * r.next(), 0)))
            }
        }
        drifting = gpu.buf(m); driftCount = m.count
    }

    // ------------------------------------------------------------------ shapes (half a wing span = 1; x right, y up, z ahead)
    private static func tube(_ rings: [(z: Float, y: Float, w: Float, h: Float)], part: Float = 0) -> [FlyV] {
        var v: [FlyV] = []
        let n = 8
        for i in 0..<(rings.count - 1) {
            func p(_ k: Int, _ j: Int) -> FlyV {
                let a = Float(k) / Float(n) * 2 * .pi, q = rings[j]
                return FlyV(pos: V4(cosf(a) * q.w, q.y + sinf(a) * q.h, q.z, part), uv: V4(0, 0, sinf(a) * q.w, 0))
            }
            for k in 0..<n { v += [p(k, i), p(k + 1, i), p(k, i + 1), p(k + 1, i), p(k + 1, i + 1), p(k, i + 1)] }
        }
        return v
    }
    /// A wing on each side from its front and back edges: (how far out, front z, back z).
    private static func wings(_ e: [(x: Float, f: Float, b: Float)], hind: Float = 0, y: Float = 0) -> [FlyV] {
        var v: [FlyV] = []
        let n = 6, last = e.last!.x
        for side in [Float(-1), 1] {
            for i in 0..<(e.count - 1) {
                func p(_ j: Int, _ k: Int) -> FlyV {
                    let c = Float(k) / Float(n), q = e[j]
                    return FlyV(pos: V4(side * q.x, y, q.f + (q.b - q.f) * c, 1), uv: V4(c, q.x / last, hind, 0))
                }
                for k in 0..<n { v += [p(i, k), p(i + 1, k), p(i, k + 1), p(i + 1, k), p(i + 1, k + 1), p(i, k + 1)] }
            }
        }
        return v
    }
    private static func bird() -> [FlyV] {
        tube([(-0.40, 0.00, 0.02, 0.008), (-0.26, 0.00, 0.075, 0.03), (-0.08, 0, 0.095, 0.085), (0.12, 0, 0.085, 0.085), (0.24, 0.02, 0.05, 0.06),
              (0.31, 0.05, 0.045, 0.05), (0.38, 0.06, 0.03, 0.03)])
            + tube([(0.37, 0.06, 0.016, 0.014), (0.53, 0.045, 0.003, 0.003)], part: 2)
            + tube([(-0.30, -0.02, 0.014, 0.010), (-0.62, -0.03, 0.010, 0.006)], part: 2)
            + wings([(0.05, 0.13, -0.20), (0.18, 0.17, -0.19), (0.34, 0.21, -0.16), (0.46, 0.22, -0.14), (0.60, 0.19, -0.15), (0.74, 0.13, -0.16),
                     (0.86, 0.05, -0.16), (0.95, -0.04, -0.15), (1.0, -0.12, -0.14)])
    }
    private static func butterfly() -> [FlyV] {
        wings([(0.02, 0.10, -0.06), (0.20, 0.42, -0.10), (0.45, 0.68, -0.06), (0.70, 0.80, 0.02), (0.88, 0.80, 0.16), (0.97, 0.72, 0.34), (1.0, 0.60, 0.48)])
            + wings([(0.02, 0.02, -0.18), (0.18, 0.04, -0.52), (0.38, 0.03, -0.70), (0.56, -0.02, -0.72), (0.70, -0.12, -0.62), (0.77, -0.26, -0.44)], hind: 1, y: -0.01)
            + tube([(-0.36, 0, 0.015, 0.015), (-0.05, 0, 0.05, 0.05), (0.16, 0, 0.055, 0.055), (0.30, 0.01, 0.03, 0.03)])
    }
    private static func dragonfly() -> [FlyV] {
        tube([(-1.02, 0, 0.014, 0.014), (-0.55, 0, 0.022, 0.022), (-0.12, 0, 0.026, 0.026), (0.0, 0.01, 0.062, 0.07), (0.20, 0.01, 0.062, 0.07), (0.27, 0, 0.03, 0.03),
              (0.30, 0, 0.055, 0.05), (0.40, 0, 0.03, 0.03)])
            + wings([(0.03, 0.16, 0.10), (0.30, 0.22, 0.05), (0.60, 0.26, 0.04), (0.86, 0.27, 0.08), (0.97, 0.25, 0.14), (1.0, 0.22, 0.18)], y: 0.05)
            + wings([(0.03, 0.05, -0.06), (0.25, 0.05, -0.17), (0.55, 0.05, -0.16), (0.80, 0.05, -0.10), (0.93, 0.03, -0.05), (0.97, 0.00, -0.02)], hind: 1, y: 0.05)
    }

    // ------------------------------------------------------------------ where they are
    private func flyer(_ kind: Float, _ own: Float, at p: V3, heading d: V3, span: Float, flap: Float, late: Float, bank: Float = 0, show: Float) -> Flyer {
        let f = simd_normalize(d + V3(1e-4, 0, 0)), r0 = simd_normalize(simd_cross(f, V3(0, 1, 0)))
        let r = simd_normalize(r0 + V3(0, 1, 0) * bank)
        return Flyer(at: V4(p, span), right: V4(r, flap), ahead: V4(f, late), look: V4(kind, own, show, 0))
    }
    /// The flock leaves the pond and crosses the valley, p = 0…1.
    private func egrets(_ p: Float, t: Float, show: Float) -> [Flyer] {
        func way(_ s: Float) -> V3 {
            // low before the dark woods, where white birds show, and up into the sky only at the end
            let a = V3(44, -13.5, -150), b = V3(18, -2.8, -52), c = V3(-2, 1.9, -27), d = V3(-28, 8, -20), u = 1 - s
            return a * (u * u * u) + b * (3 * u * u * s) + c * (3 * u * s * s) + d * (s * s * s)
        }
        return (0..<11).map { i in
            let fi = Float(i), h = hash2i(Int32(i), 801), g = hash2i(Int32(i), 802)
            // one after the other, then in a loose slanting line
            let s = clamp01(p * 1.16 - 0.012 * fi - 0.02 * h), rank = Float((i + 1) / 2) * (i % 2 == 0 ? 1 : -0.6)
            let here = way(s), next = way(min(1, s + 0.01)) + V3(-0.01, 0, 0)
            let d = simd_normalize(next - here), r = simd_normalize(simd_cross(d, V3(0, 1, 0)))
            let q = here + r * rank * (1.6 + 0.4 * h) + V3(0, (g - 0.5) * 2.4 + 0.35 * sinf(t * 0.6 + fi), 0) - d * 1.1 * fi
            // hard beats while they climb, easy ones with a glide between later on
            let beat = t * (9.5 - 2.6 * smooth(0.1, 0.4, s) + h) + fi * 2.1, glide = smooth(0.55, 0.9, sinf(t * 0.45 + fi * 0.9)) * smooth(0.35, 0.6, s)
            let up = (0.10 + 0.62 * sinf(beat)) * (1 - glide) + 0.10 * glide
            return flyer(0, h, at: q, heading: d, span: 0.66, flap: up, late: -0.42 * cosf(beat) * (1 - glide) - 0.08, show: show * smooth(0, 0.03, s) * (1 - smooth(0.96, 1, s)))
        }
    }
    private func kite(_ t: Float, show: Float) -> Flyer {
        let a = t * 0.16, c = V3(6 + 16 * sinf(t * 0.011), 15 + 1.5 * sinf(t * 0.05), -88)
        let p = c + V3(cosf(a) * 13, 0.8 * sinf(a * 0.7), sinf(a) * 13), d = V3(-sinf(a), 0.02, cosf(a))
        let lazy = smooth(0.93, 1, sinf(t * 0.21)) * sinf(t * 5.5) * 0.35
        return flyer(1, 0.3, at: p, heading: d, span: 0.95, flap: 0.13 + lazy, late: 0.08 - 0.5 * lazy, bank: 0.30, show: show)
    }
    private func butterfly(_ i: Int, t: Float, show: Float) -> Flyer {
        let fi = Float(i), h = hash2i(Int32(i), 811), g = hash2i(Int32(i), 812), k = hash2i(Int32(i), 813)
        func at(_ t: Float) -> V3 {
            let x = (h < 0.35 ? -3.9 + 3.0 * h : 0.6 + 4.0 * (h - 0.35)) + 0.7 * sinf(t * 0.13 + fi * 2.1) + 0.34 * sinf(t * 0.71 + fi) + 0.10 * sinf(t * 2.3 + fi * 3)
            let z = -2.9 - 3.6 * g + 0.6 * sinf(t * 0.11 + fi * 1.3) + 0.25 * cosf(t * 0.57 + fi * 2)
            let y = 0.60 + 0.22 * k + 0.16 * sinf(t * 0.37 + fi) + 0.055 * sinf(t * 3.1 + fi * 1.7) + 0.03 * sinf(t * 5.3 + fi)
            return V3(x, MeadowWorld.height(x, z) + y, z)
        }
        let p = at(t), d = at(t + 0.12) - p
        // bursts of beats, short glides on open wings
        let rest = smooth(0.55, 0.85, sinf(t * 1.3 + fi * 2.7)), beat = t * 34 + fi * 5
        return flyer(2, (h * 3.7).truncatingRemainder(dividingBy: 1), at: p, heading: V3(d.x, 0.35 * simd_length(V2(d.x, d.z)), d.z), span: 0.030 + 0.008 * k,
                     flap: (0.45 + 0.85 * sinf(beat)) * (1 - rest) + 0.28 * rest, late: 0, bank: 0.3 * sinf(t * 1.1 + fi), show: show)
    }
    private func dragonfly(_ i: Int, t: Float, show: Float) -> Flyer {
        let fi = Float(i)
        func stop(_ n: Int32) -> V3 {
            let a = hash2i(n, 821 + Int32(i) * 7), b = hash2i(n, 822 + Int32(i) * 7), c = hash2i(n, 823 + Int32(i) * 7)
            var x = -2.4 + 5.2 * a
            let z = -2.7 - 3.0 * b, face = MeadowWorld.rockXZ.x / MeadowWorld.rockXZ.y
            if abs(x / z - face) < 0.17 { x -= z * 0.36 }          // (never before the mascot's face)
            return V3(x, MeadowWorld.height(x, z) + 0.72 + 0.45 * c, z)
        }
        // hangs in one place, darts to the next
        let u = t / 3.4 + fi * 0.37, n = Int32(u.rounded(.down)), f = u - Float(n), go = smooth(0.80, 1.0, f)
        let a = stop(n), b = stop(n + 1), p = a + (b - a) * go + V3(0.015 * sinf(t * 2.7 + fi), 0.02 * sinf(t * 3.9 + fi), 0.015 * cosf(t * 2.2))
        let was = a - stop(n - 1), will = b - a, d = was + (will - was) * smooth(0.60, 0.80, f)
        return flyer(3, Float(i % 2), at: p, heading: V3(d.x, 0, d.z), span: 0.045, flap: 0.10 + 0.05 * sinf(t * 90), late: 0, show: show)
    }

    // ------------------------------------------------------------------ each frame
    /// Moves the loose seeds, and shakes new ones out where a window or the pointer passes over the grass.
    func step(dt: Float, desk: Desk, cam: Cam, wind: Float, fine: Float) {
        guard dt > 0 else { return }
        let air = V3(MeadowWorld.wind.x, 0, MeadowWorld.wind.y) * (0.25 + 0.75 * wind)
        for i in loose.indices {
            loose[i].v += (air + V3(0, 0.03, 0) - loose[i].v) * min(1, dt * 1.1)
            loose[i].p += (loose[i].v + V3(sinf(loose[i].age * 2 + loose[i].own * 40), 0.6 * sinf(loose[i].age * 1.6 + loose[i].own * 9), 0) * 0.07) * dt
            loose[i].age += dt
        }
        loose.removeAll { $0.age > $0.life }
        guard desk.alive, fine > 0.05 else { owed = 0; return }
        var places: [(at: V2, v: V2)] = []
        for w in desk.windows where w.moving > 0.3 && simd_length(w.vel) > 0.25 {
            // off the edge that goes ahead, and along the bottom
            let x = w.vel.x > 0 ? w.rect.z : w.rect.x
            places.append(rng.next() < 0.6 ? (V2(x, w.rect.y + w.height * rng.next()), w.vel) : (V2(w.rect.x + w.width * rng.next(), w.rect.w), w.vel))
        }
        if desk.over > 0.5, simd_length(desk.pointerVel) > 0.5 { places.append((desk.pointer + V2(rng.next() - 0.5, rng.next() - 0.5) * 0.06, desk.pointerVel * 0.6)) }
        guard !places.isEmpty else { return }
        let s = places[min(places.count - 1, Int(rng.next() * Float(places.count)))]
        owed += dt * 26 * min(1, simd_length(s.v)) * fine
        while owed > 1 {
            owed -= 1
            guard loose.count < 60 else { break }
            let a = cam.invViewProj * V4(s.at.x * 2 - 1, 1 - s.at.y * 2, 0.5, 1), eye = V3(cam.camPos.x, cam.camPos.y, cam.camPos.z)
            let d = simd_normalize(V3(a.x, a.y, a.z) / a.w - eye), top = eye.y - 0.92            // where it meets the tops of the grass
            guard d.y < -0.05 else { continue }
            let k = min((top - eye.y) / d.y, 9)
            let right = simd_normalize(simd_cross(d, V3(0, 1, 0)))
            loose.append(Seed(p: eye + d * k * (0.95 + 0.1 * rng.next()), v: right * s.v.x * 0.55 + V3(0, 0.30 + 0.35 * rng.next() - 0.15 * s.v.y, 0),
                              age: 0, life: 3.5 + 3 * rng.next(), own: rng.next(), size: 0.0075 * (0.7 + 0.6 * rng.next())))
        }
    }

    /// (The caller has bound the camera, the lights, the season, the sky and the air.) `birds`: how far the egrets have got.
    func draw(_ e: MTLRenderCommandEncoder, t: Float, level l: Level, birds: Float?, extra: [MeadowMote]) {
        e.setDepthStencilState(gpu.depthRead)
        e.setCullMode(.none)
        // the low sun in the air over the field (the overcast has already dimmed the sun itself)
        var beams = V4(0.15 * l.dusk * l.dusk * (1 - 0.4 * l.dawn) * l.fine, 0, 0, 0)
        if beams.x > 0.002 {
            e.setRenderPipelineState(shaftPSO)
            e.setVertexBytes(&beams, length: 16, index: 2)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 2 * 97, instanceCount: 40)
        }
        let bright = clamp01(l.day + l.dusk) * l.fine
        var flying: [[Flyer]] = [[], [], []]
        if let p = birds { flying[0] += egrets(p, t: t, show: l.moments) }
        if bright > 0.05 {
            flying[0].append(kite(t, show: bright * l.moments))
            let n = Int((6 * l.flowers).rounded()), insects = clamp01(l.day * 1.4 + 0.5 * l.dusk * (1 - l.dawn)) * l.fine * l.moments
            if insects > 0.05 {
                for i in 0..<n { flying[1].append(butterfly(i, t: t, show: insects)) }
                for i in 0..<(l.flowers > 0.3 ? 2 : 0) { flying[2].append(dragonfly(i, t: t, show: insects)) }
            }
        }
        e.setRenderPipelineState(flyPSO)
        e.setVertexBuffer(mesh, offset: 0, index: 0)
        for (i, f) in flying.enumerated() where !f.isEmpty {
            e.setVertexBytes(f, length: MemoryLayout<Flyer>.stride * f.count, index: 2)
            e.drawPrimitives(type: .triangle, vertexStart: parts[i].first, vertexCount: parts[i].count, instanceCount: f.count)
        }
        // what drifts
        var u = V4((0.45 * l.day + 0.9 * l.dusk) * l.fine * l.flowers, l.dusk * (1 - 0.7 * l.dawn) * l.fine, smooth(0.25, 0.9, l.night) * l.fine * l.moments * l.flowers, (0.4 * l.day + l.dusk) * l.fine)
        e.setRenderPipelineState(motePSO)
        e.setVertexBytes(&u, length: 16, index: 2)
        e.setVertexBuffer(drifting, offset: 0, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: driftCount)
        let more = extra + loose.map { MeadowMote(at: V4($0.p, $0.size), look: V4(4, $0.own, smooth(0, 0.5, $0.age) * smooth(0, 1.2, $0.life - $0.age), $0.age * 0.6)) }
        if !more.isEmpty {
            e.setVertexBytes(more, length: MemoryLayout<MeadowMote>.stride * min(more.count, 120), index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: min(more.count, 120))
        }
    }
}
