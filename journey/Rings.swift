// Clawper — Deep Space, its second look: inside the rings of a giant planet, three metres above a sea of ice that runs to the horizon. The hour is
// where the sun stands: high behind us at noon, low over the ice in the morning and the evening, behind the planet at night.
// The ice: RingsIce.swift. The planet and the lanes: RingsPlanet.swift. Shaders: 34_rings.metal, 35_rings_ice.metal.
import Metal
import simd

/// struct RingsU in the shaders.
struct RingsU {
    var planet = V4(), globe = V4(0, 0.93, 0.24, 0.6), sun = V4(0, 1, 0, 1), light = V4(), shine = V4(), fill = V4(), ring = V4(), wave = V4()
    var toSun = matrix_identity_float4x4
    var map = V4(), side = V4(), seat = V4(), pose = V4(1, 0, 1, 0)
    var feet = (V4(), V4(), V4(), V4()), hips = (V4(), V4(), V4(), V4())
    var moon = V4(), swell = (V4(), V4(), V4())
}

final class RingsStop: Stop {
    let name = "Deep Space"
    let arrives = Channel.up
    let leaves = Channel.down
    let gravity: Float = 0.25
    var pivot: Float { simd_distance(seat, RingsStop.eye) }
    private let gpu: GPU, shared: SharedObjects
    private let ice: RingsIce, globe: RingsPlanet
    private let skyPSO, starPSO: MTLRenderPipelineState

    /// our height above the rings, and where the boulder stands
    private static let eye = V3(0, 2.7, 0), spot = V2(-1.24, -5.15), high: Float = 2.28          // (the seat, above the rings)
    /// from us to the planet's middle (m)
    private static let far: Float = 170
    private var seat = V3(-1.2, 1.7, -4.7)

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu; self.shared = shared
        ice = try RingsIce(gpu: gpu, quality: quality)
        globe = try RingsPlanet(gpu: gpu, quality: quality)
        skyPSO = try gpu.pso("fsq_vs", "rings_sky_fs")
        starPSO = try gpu.pso("rings_star_vs", "star_fs", blend: .additive)
    }

    // ------------------------------------------------------------------ a visit
    private var visit = Visit(), plan = ActivityPlan(), stance = Stance()
    private var t: Float = 100, upSince: Float = -9
    private var bearing: Float = 0.576, big: Float = 0.506            // the planet: how far off the middle, how large (radians)
    private var part = RingsPlanet.Part.dense, gap: (from: Float, wide: Float) = (24, 12)
    private var turn = 0.0 as Float, stars = matrix_identity_float3x3
    private var middle: V3 { V3(sinf(bearing), 0, -cosf(bearing)) * RingsStop.far }
    private var radius: Float { RingsStop.far * sinf(big) }

    func prepare(_ v: Visit) {
        visit = v
        plan = ActivityPlan(seed: v.seed, options: [.nap, .hum, .curious])
        t = 60 + v.r(1) * 600
        stance = Stance()
        // The planet stands right of the middle: its edge never cuts through the one who sits there.
        big = 0.38 + 0.16 * v.r(5)
        bearing = big + 0.03 + 0.07 * v.r(6)
        part = [.dense, .edge, .thin, .dense, .edge][v.pick(7, 5)]
        gap = part == .edge ? (9 + 4 * v.r(8), 13 + 8 * v.r(9)) : (30 + 14 * v.r(8), 9 + 6 * v.r(9))
        turn = v.r(10)
        let s = NightSky.sights[Int(v.r(11) * 8.99)]
        stars = NightSky.turn(ra: s.x, dec: s.y, to: V3(-0.35, 0.22, -1), roll: (v.r(12) - 0.5) * 1.2)
        let q = rotY(0.22) * V4(RingsIce.place.x, 0, RingsIce.place.z, 1)
        seat = V3(RingsStop.spot.x + q.x, RingsStop.high, RingsStop.spot.y + q.z)
        make(v)
        now = nil
    }
    /// The lanes, the ice and the planet of a visit take a tenth of a second and more: they are made on a thread of their own while the trip is on its
    /// way here. Until they are done nothing else touches them; a picture that needs them waits (at launch).
    private func make(_ v: Visit) {
        let g = DispatchGroup(), before = making, gentle = shared.world.travelling || seen
        let at = RingsStop.spot, c = V2(middle.x, middle.z), inner = radius * 1.22, part = part, gap = gap
        making = g; seen = true
        DispatchQueue.global(qos: .userInitiated).async(group: g) { [gpu, ice, globe] in
            before?.wait()
            globe.lay(v, inner: inner, outer: RingsStop.far * 1.16, ours: RingsStop.far, part: part, gap: gap)
            ice.carve(seed: UInt64(v.pick(13, 4)))
            ice.strew(seed: v.seed, middle: c, clear: (at, 1.75), open: [(at + V2(-0.2, 2.6), 0.9)]) { globe.packed($0, ours: RingsStop.far) }
            globe.paint(v, gentle: gentle)
            gpu.settle()
        }
    }
    private var making: DispatchGroup?, seen = false
    var settled: Bool { making.map { $0.wait(timeout: .now()) == .success } ?? true }
    private func rockModel(_ lift: Float) -> M4 { translation(V3(RingsStop.spot.x, RingsStop.high - ice.top + lift, RingsStop.spot.y)) * rotY(0.22) }

    func step(dt: Float) {
        t += dt
        guard settled else { return }
        let desk = shared.world.desk, f = frame(desk.aspect), k = tanf(f.fovy / 2), d = dirFrom(yaw: f.yaw, pitch: f.pitch)
        let right = simd_normalize(simd_cross(d, V3(0, 1, 0))), up = simd_cross(right, d)
        ice.touch.step(dt: dt, desk: desk) { p in
            let w = d + right * ((2 * p.x - 1) * k * desk.aspect) + up * ((1 - 2 * p.y) * k), far = RingsStop.eye.y / max(-w.y, 1e-4)
            return far < 30 ? V2(RingsStop.eye.x + w.x * far, RingsStop.eye.z + w.z * far) : nil
        }
    }
    /// how we look at it at rest: a narrow screen sees more up and down, and turns a little to the one who sits there
    private func frame(_ aspect: Float) -> (yaw: Float, pitch: Float, fovy: Float) {
        let narrow = smooth(1.5, 0.6, aspect)
        return (-0.10 * narrow, -0.045, mixf(0.85, 1.16, narrow))
    }

    // ------------------------------------------------------------------ the sun
    /// hour, how far the sun stands from the planet's middle, how high above the rings (degrees)
    private static let way: [(h: Float, apart: Float, up: Float)] = [
        (0, 5, 8), (4.4, 12, 8), (5.4, 24, 6), (6.6, 94, 10), (8.2, 110, 17), (10.2, 128, 27), (12.5, 152, 35), (15, 130, 28), (17, 112, 17), (18.4, 95, 10), (19.2, 64, 6), (20, 25, 6), (21.4, 12, 8), (24, 5, 8)]
    private func sunAt(_ hour: Float) -> (dir: V3, apart: Float) {
        let k = RingsStop.way, i = max(0, min(k.count - 2, (k.firstIndex { $0.h > hour } ?? k.count - 1) - 1))
        func slope(_ i: Int, _ f: (Int) -> Float) -> Float {          // (never past the next value: the sun doesn't turn round on its way)
            let i = i == k.count - 1 ? 0 : i, a = i == 0 ? k.count - 2 : i - 1
            let l = (f(i) - f(a)) / (i == 0 ? 24 - k[a].h : k[i].h - k[a].h), r = (f(i + 1) - f(i)) / (k[i + 1].h - k[i].h)
            return l * r <= 0 ? 0 : 2 * l * r / (l + r)
        }
        func at(_ f: (Int) -> Float) -> Float {
            let w = k[i + 1].h - k[i].h, x = (hour - k[i].h) / w, x2 = x * x, x3 = x2 * x
            return f(i) * (2 * x3 - 3 * x2 + 1) + slope(i, f) * w * (x3 - 2 * x2 + x) + f(i + 1) * (3 * x2 - 2 * x3) + slope(i + 1, f) * w * (x3 - x2)
        }
        let apart = at { k[$0].apart }, up = at { k[$0].up } * .pi / 180
        return (dirFrom(yaw: bearing - apart * .pi / 180, pitch: up), apart * .pi / 180)
    }

    // ------------------------------------------------------------------ this moment
    private struct View { var cam = Cam(), u = RingsU(), rig = LightRig(), body = Pose(), night: Float = 0, rock = matrix_identity_float4x4 }
    private var now: View?

    /// how high the ripples lift something at our own distance from the planet
    private func ripple() -> V4 { V4(0.08, 2 * .pi / 11, t * 2 * .pi / 46, gap.from) }

    private func view(_ size: V2, _ phase: Phase) -> View {
        var v = View()
        var tilt: Float = 0, dim: Float = 1
        switch phase {
        case .idle: break
        case .arriving(let a): tilt = (1 - ease((a - 0.31) / 0.67)) * 0.62             // out of the stars down to the ice
        case .leaving(let l):
            tilt = -ease(l / 0.7) * 0.6
            dim = 1 - 0.94 * smooth(0.10, 0.58, l)
        }
        let f = frame(size.x / size.y)
        let eye = RingsStop.eye + V3(sinf(t * 0.031) * 0.07, sinf(t * 0.043) * 0.03, 0)
        let look = eye + dirFrom(yaw: f.yaw + sinf(t * 0.017) * 0.006, pitch: f.pitch + tilt) * 10
        v.cam.setup(eye: eye, target: look, fovy: f.fovy, size: size, time: t, near: 0.08, far: 1000)

        // the light: the sun as far as the planet leaves it to us, the planet's own light, and that of all the ice round us
        let hour = shared.world.hour, (L, apart) = sunAt(hour)
        let behind = smooth(big + 0.02, big - 0.12, apart), full = (1 - cosf(apart)) / 2, low = smooth(0.40, 0.10, asinf(L.y))
        v.night = behind
        var u = RingsU()
        u.planet = V4(middle, radius)
        u.globe = V4(turn - t * 0.00012, 0.93, 0.25, 0.55 * (1 - behind))
        u.sun = V4(L, dim)
        u.light = V4(simd_mix(V3(0.94, 0.895, 0.83), V3(2.00, 1.62, 1.22), V3(repeating: low)), behind)         // (the eye opens a little as less of it reaches us)
        u.shine = V4(V3(0.115, 0.098, 0.076) * powf(full, 1.4) + V3(0.045, 0.037, 0.028) * low * (1 - behind), full)
        u.fill = V4(simd_mix(V3(0.032, 0.040, 0.050) * (1 + 0.3 * low), V3(0.066, 0.080, 0.096), V3(repeating: behind)), behind)
        u.ring = V4(globe.inner, globe.outer, RingsStop.far, mixf(0.98, 0.66, low))
        u.wave = ripple()
        u.swell = ice.touch.swells
        // the boulder rides the ripples
        let lift = wave(0, u)
        v.rock = rockModel(lift)

        // the mascot
        let (body, _) = settled(v.cam, lift: lift, model: v.rock)
        v.body = body
        let k = body.placed == nil ? 1 - shared.world.perch.away : 0
        u.seat = V4(body.pos, k)
        u.pose = V4(cosf(body.yaw), sinf(body.yaw), body.scale, lift)
        func hip(_ i: Int) -> V4 { body.model * V4(Stance.hip[i], Stance.hipUp, 0, 1) }
        func foot(_ i: Int) -> V4 {
            let a = body.legPitch[i], b = body.legSwing[i], l = Stance.reach * body.legLong[i] - 0.03
            let f = body.model * V4(Stance.hip[i] + l * cosf(a) * sinf(b), Stance.hipUp - l * cosf(a) * cosf(b), l * sinf(a), 1)
            return V4(f.x, f.y, f.z, 0.064 * body.scale)
        }
        u.feet = (foot(0), foot(1), foot(2), foot(3)); u.hips = (hip(0), hip(1), hip(2), hip(3))

        // in the dark the light comes from where the sun still shines on the rings, far out to the side
        u.side = V4(simd_normalize(V3(-0.86, 0.34, 0.30)), behind)

        // the sun's own view of the ice near us, for the shadows
        if behind < 0.999 {
            let reach: Float = 13, deep: Float = 40, heart = V3(0.6, 0.4, -9.5)
            let r = simd_normalize(simd_cross(V3(0, 1, 0), L)), up = simd_cross(L, r)
            // (moved in whole dots, so that no edge crawls)
            let dots = Float(ice.shades.width), dot = 2 * reach / dots, x = (simd_dot(heart, r) / dot).rounded() * dot, y = (simd_dot(heart, up) / dot).rounded() * dot, z = simd_dot(heart, L)
            u.toSun = M4(columns: (V4(r.x / reach, up.x / reach, -L.x / deep, 0), V4(r.y / reach, up.y / reach, -L.y / deep, 0), V4(r.z / reach, up.z / reach, -L.z / deep, 0),
                                   V4(-x / reach, -y / reach, 0.5 + z / deep, 1)))
            u.map = V4(1 / dots, deep, reach, 0)
        }
        // rare: a comet; a small moon that passes before the planet, its round shadow on the clouds
        let w = shared.world
        v.cam.p3 = V4(w.moment("space.comet", t: t, every: 400, lasts: 28, chance: 0.5, salt: 21) ?? -1, -1, 0, 0)
        if let p = w.moment("space.transit", t: t, every: 540, lasts: 40, chance: 0.5, salt: 22) {
            let to = simd_normalize(V3(-middle.x, 0, -middle.z)), across = V3(-to.z, 0, to.x), a = p * 3.9 - 1.95
            u.moon = V4(middle + (to * cosf(a) + across * sinf(a) + V3(0, 0.27, 0)) * radius * 1.10, radius * 0.030)
        }
        v.u = u
        v.rig = rig(L, behind: behind, full: full, low: low, dim: dim, u)
        return v
    }
    private func wave(_ off: Float, _ u: RingsU) -> Float {
        let d = off + u.wave.w, env = d < 0 ? 0 : (1 - expf(-d * 0.6)) * expf(-d * 0.035)
        return sinf(u.wave.y * off - u.wave.z) * u.wave.x * env
    }

    /// It sits at the edge of its boulder, its legs in front of it, and looks out over the ice. It gets up only to greet you.
    private func settled(_ cam: Cam, lift: Float, model: M4) -> (Pose, Float) {
        let w = shared.world, back = model.inverse
        func ground(_ at: V2) -> (h: Float, soil: Float) {
            let q = back * V4(at.x, 0, at.y, 1)
            return (max(ice.height(V2(q.x, q.z)), ice.top - 0.06) + RingsStop.high - ice.top + lift, 0.006)
        }
        var p = Pose()
        p.scale = 0.80
        let s = p.scale, glance = smooth(0.6, 0.9, sinf(t * 0.09)) - smooth(0.6, 0.9, sinf(t * 0.07 + 2))
        p.yaw = 0.32 + 0.05 * sinf(t * 0.05)
        p.open = eyeOpen(t)
        p.look = V2(glance * 0.8 + 0.15 * sinf(t * 0.21), 0.12 + 0.15 * sinf(t * 0.13))
        let stand = Stance.hip.reduce(Float(0)) { $0 + ground(V2(seat.x + $1 * s, seat.z)).h / 4 } + Stance.height * s
        p.pos = V3(seat.x, stand, seat.z)
        p.roll = -0.012 * sinf(t * 0.31)
        var q = shared.activity(p, plan: plan, t: t)
        let called = w.perch.busy || w.travelling
        if w.greet > 0.02 { upSince = t }
        stance.sit(t < upSince || t > upSince + 3, t: t, hurry: called)
        let low = smooth(0, 1, stance.low)
        if low > 0 {
            var g: Float = -10
            for x in -2...2 { for z in -1...1 { g = max(g, ground(V2(seat.x + Float(x) * 0.17, seat.z + Float(z) * 0.11)).h) } }
            q.pitch = q.pitch * (1 - 0.3 * low) - 0.05 * low + 0.11 * sinf(.pi * stance.low)
            q.stretch += 0.007 * sinf(t * 1.35) * low
            q.pos += (V3(seat.x, g - 0.040 + 0.30 * s * sinf(max(0, -q.pitch)), seat.z) - q.pos) * low
        }
        var body = shared.lively(q, cam: cam)
        if body.placed == nil {
            let (a, k) = plan.at(t)
            let awake = (1 - smooth(0.2, 0.6, w.doze)) * (a == .nap ? 1 - k : 1)
            stance.plant(&body, t: t, low: low, awake: awake, ground: ground)
            // its legs hang over the edge, and swing a little, each in its own time
            if low > 0 {
                var over = body
                Stance.sitting(&over, t: t, reach: 0.42, rise: -0.13, awake: awake)
                for i in 0..<4 {
                    let swing = 0.05 * sinf(t * 0.9 + Float(i) * 1.7) * smooth(0.2, 0.9, sinf(t * 0.13 + 1)) * awake
                    body.legPitch[i] = mixf(body.legPitch[i], over.legPitch[i] + swing, low); body.legLong[i] = mixf(body.legLong[i], over.legLong[i], low)
                    body.ground[i].w *= 1 - low
                }
            }
        }
        return (body, low)
    }

    /// The light on the mascot: the sun on its side or its face, the planet's from the other side, the ice from below.
    private func rig(_ L: V3, behind: Float, full: Float, low: Float, dim: Float, _ u: RingsU) -> LightRig {
        let sun = simd_mix(V3(0.94, 0.895, 0.83), V3(1.18, 0.95, 0.70), V3(repeating: low)) * (1 - behind), ahead = smooth(0.25, -0.75, L.z)       // 1: the sun stands in front of us, and he has his back to it
        var r = LightRig()
        let round = simd_normalize(simd_mix(L, V3(L.x * 0.9 - 0.25, 0.45, 0.62), V3(repeating: 0.75 * ahead)))
        let dark = simd_normalize(V3(-0.55, 0.50, 0.65))
        r.keyDir = V4(simd_normalize(simd_mix(round, dark, V3(repeating: behind))), 0)
        r.keyCol = V4((sun * mixf(1.25, 0.56, ahead) + V3(0.30, 0.30, 0.34) * behind) * dim, 0)
        r.rimDir = V4(L, 0)
        r.rimCol = V4((sun * V3(1.15, 0.85, 0.58) * ahead + V3(0.26, 0.17, 0.11) * behind) * dim, 0)
        r.ambTop = V4((V3(0.05, 0.05, 0.055) + V3(0.05, 0.045, 0.04) * full + V3(0.05, 0.055, 0.07) * behind) * dim, 0)
        r.ambBot = V4((sun * 0.26 + V3(0.07, 0.075, 0.09) * behind) * dim, 0)
        return r
    }

    // ------------------------------------------------------------------ drawing
    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        making?.wait(); making = nil
        var v = view(size, phase)
        var sunCam = Cam(), rig = v.rig
        sunCam.viewProj = v.u.toSun
        let body = v.body, there = body.placed == nil && v.u.seat.w > 0.5
        let off = simd_distance(RingsStop.spot, V2(middle.x, middle.z)) - RingsStop.far, dust: Float = globe.packed(off, ours: RingsStop.far) > 0.22 ? 0 : -99
        ice.prepass(cmd, cam: v.cam, u: &v.u, t: t, rock: v.rock, dust: dust, lanes: globe.lanes) { e, pso in
            if there { shared.drawMascot(e, cam: &sunCam, pose: body, rig: &rig, pso: pso, dressed: false) }
        }
        now = v
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        var v = now ?? view(size, phase)
        func lights() {
            e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
            e.setFragmentBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
            e.setFragmentBytes(&v.u, length: MemoryLayout<RingsU>.stride, index: 2)
        }
        let skip = knobs.skip
        shared.drawMascot(e, cam: &v.cam, pose: v.body, rig: &v.rig)
        lights()
        ice.drawBoulder(e, lanes: globe.lanes)
        if !skip.contains("ice") { ice.drawPieces(e, lanes: globe.lanes) }

        var su = StarU(turn: stars, bright: mixf(0.22, 1.4, v.night), haze: 0, twinkle: 0)
        e.setRenderPipelineState(skyPSO)
        e.setDepthStencilState(gpu.depthRead)
        lights()
        e.setFragmentBytes(&su, length: MemoryLayout<StarU>.stride, index: 3)
        for (i, x) in [globe.clouds, globe.lanes, shared.sky.milky, ice.gravel, ice.shades].enumerated() { e.setFragmentTexture(x, index: i) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.setVertexBytes(&v.u, length: MemoryLayout<RingsU>.stride, index: 3)
        e.setVertexTexture(globe.lanes, index: 0)
        shared.sky.draw(e, cam: &v.cam, u: &su, pso: starPSO)
    }
}
