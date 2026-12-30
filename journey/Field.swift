// Clawper — the Forgotten Field: a paddy field nobody has worked for years, and an old racing car sunk into it.
import Foundation
import Metal
import simd

/// Where everything stands, in metres: the ground at y = 0, the car near the middle, the eye south of it.
enum FieldPlan {
    /// The car's own space: x from the nose (below 0) to the tail, y up from the ground it once stood on, z to its left side, 0 midway between the wheels.
    static let carAt = V3(0, -0.13, 0)
    static let carYaw: Float = 0.8475
    static let carRoll: Float = 0.022, carPitch: Float = 0.026
    static let eye = V3(0, 1.93, 6.15)
    /// where we look from and to: the car stands in the middle of the picture, the hills over it. (`eye` is where the field was laid out and its jungle painted from.)
    static let camera = V3(0, 1.58, 6.35)
    static let target = V3(-0.30, 0.35, 0)
    static let fovy: Float = 0.65
    static let car: M4 = {
        func m(_ q: simd_quatf) -> M4 { M4(q) }
        var t = matrix_identity_float4x4; t.columns.3 = V4(carAt, 1)
        return t * m(simd_quatf(angle: carYaw, axis: V3(0, 1, 0))) * m(simd_quatf(angle: carPitch, axis: V3(0, 0, 1))) * m(simd_quatf(angle: carRoll, axis: V3(1, 0, 0)))
    }()
    static func world(_ p: V3) -> V3 { let q = car * V4(p, 1); return V3(q.x, q.y, q.z) }
    /// where the mascot sits on the bonnet, in the car's space
    static let seat = V3(-1.42, 0.80, 0.47)
    static let mascot: Float = 0.48
}

/// What every shader of the field may ask for (buffer 5): see the helpers at the top of 86_field.metal.
struct FieldU {
    var shadow = matrix_identity_float4x4   // world -> shadow map (x, y in -1…1, z 0…1)
    var sun = V4()      // toward the key light (the sun, at night the moon), w how much of a night it is, 0…1
    var sunCol = V4()   // its light, w how overcast it is, 0…1
    var up = V4()       // light from the sky on what faces up, w wetness 0…1
    var down = V4()     // light back from the ground, w snow 0…1
    var air = V4()      // mist: how thick, how high (m), w seconds
    var wind = V4()     // direction x, z, strength 0…1, gust
    var moon = V4()     // toward tonight's moon, w its light in the sky 0…1
    var lamp = V4()     // x how bright the car's one open lamp burns 0…1, yzw where it is
    var hours = V4()    // x how dark the night sky is, y how much of a dawn it is, z a trip looks up into a clear sky, w how yellow the season is (all 0…1)
    var seat = V4()     // where the mascot sits, w whether it does 0…1
    var glow = V4()     // xz toward the sun below the horizon, w how much of its afterglow is in the sky 0…1
    var calm = V4()     // x how strong the veils of mist are (little of them left by ten o'clock), y how far the mascot has sat down, z how steadily the car's lamp burns (it flickers, its lid does not) 0…1
    var car = V4(FieldPlan.carAt.x, FieldPlan.carAt.z, cosf(FieldPlan.carYaw), sinf(FieldPlan.carYaw))     // where the car stands, the way it is turned
    var gust = V4()     // x how far a gust has come along the wind (m), y how strong it is (0: a pause), z its speed (m/s), w how much still counts of what a stroke has laid over (0: nothing)
    var beam = V4()     // a gap in the clouds lets the sun through on a patch of the field: xy how far its pattern has drifted, z how bright (0: none)
}

final class FieldStop: Stop {
    let name = "Forgotten Field"
    let arrives = Channel.sky
    let leaves = Channel.sky
    var pivot: Float { simd_distance(FieldPlan.world(FieldPlan.seat), eye) }

    private let gpu: GPU, shared: SharedObjects, atmos: Atmosphere, car: FieldCar
    private let ground: FieldGround, plants: FieldPlants, jungle: FieldJungle, air: FieldAir, strokes: FieldStrokes, life: FieldLife
    private let skyPSO, starPSO, bodyShadowPSO, seatPSO: MTLRenderPipelineState
    private let shade: MTLTexture
    private var shadeFor = V4()

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu; self.shared = shared
        atmos = try Atmosphere(gpu: gpu)
        car = try FieldCar(gpu: gpu, quality: quality); bonnet = FieldStop.heights(car)
        air = try FieldAir(gpu: gpu)
        ground = try FieldGround(gpu: gpu)
        plants = try FieldPlants(gpu: gpu, quality: quality)
        jungle = try FieldJungle(gpu: gpu)
        strokes = try FieldStrokes(gpu: gpu)
        life = try FieldLife(gpu: gpu, car: car)
        skyPSO = try gpu.pso("fsq_vs", "field_sky_fs")
        starPSO = try gpu.pso("star_vs", "star_fs", blend: .additive)
        bodyShadowPSO = try FieldCar.shadowPipeline(gpu, "mascot_vs")
        seatPSO = try gpu.pso("field_seat_vs", "field_seat_fs", blend: .over)
        shade = gpu.tex(2048, 2048, .depth32Float, [.shaderRead, .renderTarget], .private)
        let (v, i) = FieldStop.underSeat(car)
        seatVB = gpu.buf(v); seatIB = gpu.buf(i); seatCount = i.count
    }

    // ------------------------------------------------------------------ a visit
    private var t: Float = 60, visit = Visit(), plan = ActivityPlan(), stance = Stance(), upSince: Float = -9
    private var eye = FieldPlan.camera, facing = 110.0
    private var breeze: Float = 0.12
    /// how closed the sky is by day, unless it rains: mostly it is
    private var lid: Float = 0.90

    func step(dt: Float) { t += dt; strokes.step(dt: dt) }

    /// Gusts cross the field one at a time, from the far left toward us, with long pauses between them: how far this one has come, how strong it is, how fast.
    private func gust() -> V3 {
        let every: Float = 44, k = floorf(t / every), i = Int32(k), at = t - k * every - 10 * hash2i(i, 301), speed = 3.8 + 1.0 * hash2i(i, 302)
        let from: Float = -84, come = from + at * speed
        return at < 0 || come > 62 ? V3(0, 0, speed) : V3(come, (0.62 + 0.38 * hash2i(i, 303)) * mixf(0.70, 1, smooth(0.05, 0.25, breeze)), speed)
    }

    func prepare(_ v: Visit) {
        visit = v
        plan = ActivityPlan(seed: v.seed, options: [.nap, .hum, .curious])
        stance = Stance(); now = nil; shadeFor = V4()
        t = 60 + v.r(1) * 900
        // it looks toward where the sun comes up behind the palms on the left, after noon toward where it goes down behind the wing
        let morning = shared.world.hour < 12.6
        facing = shared.sky.sunsEdge(latitude: shared.world.latitude, rising: morning) + Double(morning ? 0.34 : -0.27) * 180 / .pi
        eye = FieldPlan.camera
        breeze = 0.12; lid = 0.90
        guard v.seed != 0 else { return }
        eye += V3((v.r(2) - 0.5) * 0.7, -0.08 + 0.22 * v.r(3), (v.r(4) - 0.5) * 0.6)
        breeze = 0.05 + 0.20 * v.r(5); lid = 0.62 + 0.36 * v.r(6)
    }

    // ------------------------------------------------------------------ the hour
    /// Where the sun stands at an hour, right of straight ahead (radians): it comes up behind the palms on the left, is high on the left side by noon, and goes down behind the wing.
    private static let way: [(h: Float, az: Float)] = [(0, 0), (3.5, -0.34), (7.2, -0.34), (9.2, -0.62), (12.5, -1.15), (15, -0.50), (17, 0.20), (18.2, 0.27), (21, 0.27), (24, 0)]
    private static func bearing(_ hour: Float) -> Float {
        let k = way, i = max(0, min(k.count - 2, (k.firstIndex { $0.h > hour } ?? k.count - 1) - 1))
        return mixf(k[i].az, k[i + 1].az, smooth(k[i].h, k[i + 1].h, hour))
    }
    /// tonight's moon hangs on the right, over the gap in the trees
    private static let moonAt = dirFrom(yaw: 0.325, pitch: 0.118)

    /// This moment's view and light, worked out once in the prepass.
    private struct View { var cam = Cam(), u = FieldU(), rig = LightRig(), body = Pose(), flies: Float = 0, star = StarU(turn: matrix_identity_float3x3), moon = V4(), look = AtmosS(), sky = V3(0, 1, 0), aerosol: Float = 2.5, night: Float = 0 }
    private var now: View?

    private func view(_ size: V2, _ phase: Phase) -> View {
        var v = View()
        let w = shared.world, h = w.hour, s = w.season, wet = visit.wet
        // ---- where we look
        let home = simd_normalize(FieldPlan.target - eye), yaw = atan2f(home.x, -home.z)
        var pitch = asinf(home.y), up: Float = 0
        switch phase {
        case .idle: break
        case .arriving(let a): up = 1 - ease(a / 0.95)
        case .leaving(let l): up = ease(l / 0.66)
        }
        let from = eye + V3(sinf(t * 0.043) * 0.03, sinf(t * 0.031) * 0.012, 0), aspect = size.x / size.y
        pitch += up * 1.22 + 0.13 * smooth(1.3, 0.6, aspect)      // (an upright screen: rather more sky than the bare ground at our feet)
        // (a narrow screen keeps the whole car: it sees more of the sky and of the green in front)
        let fovy = 2 * atanf(max(tanf(FieldPlan.fovy / 2), 0.405 / aspect))
        v.cam.setup(eye: from, target: from + dirFrom(yaw: yaw, pitch: pitch) * 10, fovy: fovy, size: size, time: t, near: 0.10, far: 900)

        // ---- the light
        let e = w.sunElev, day = w.day, night = w.night, dusk = w.dusk, dawn = smooth(3, 6, h) * (1 - smooth(7.5, 10, h))
        let rain = smooth(0.05, 0.75, wet), grey = max(rain * 0.95, visit.snowing ? 0.7 : 0, lid * smooth(7.0, 10.0, h) * (1 - smooth(15.2, 17.4, h)))
        // (the sun lingers at the horizon: here dusk and dawn last as long as in the other places)
        let az = FieldStop.bearing(h), se = e > 0 ? e : max(-0.40, mixf(e * 0.30, e, smooth(-0.12, -0.34, e)))
        v.sky = V3(sinf(az) * cosf(se), sinf(se), -cosf(az) * cosf(se))
        v.aerosol = 2.2 + 0.9 * dawn + 0.5 * dusk + 1.2 * s.haze
        let open = 1 + 0.25 * smooth(0.30, 0.02, e) + 1.6 * smooth(0.03, -0.12, se)          // (the eye opens as it gets dark)
        // (with the low sun in the picture less light is let in: no white skies)
        let exposure = mixf(mixf(5.6, 3.9, smooth(0.04, 0.20, e)), 6.0, smooth(0.40, 0.92, e))
        v.look = AtmosS(sun: V4(0, 0, 0, 1), k: V4(exposure * open * (1 - 0.18 * smooth(0, 0.25, up)), 0.12, 1, 0), sunT: V4(1, 1, 1, 1))
        let raw = atmos.prepareSun(v.sky, aerosol: v.aerosol), sunLight = simd_mix(raw, V3(1.10, 0.96, 0.78) * simd_dot(raw, V3(0.30, 0.50, 0.20)), V3(repeating: 0.35)), full = (1 - cosf(w.moon * 2 * .pi)) / 2
        let bySun = sunLight * mixf(2.1, 2.7, day) * smooth(-0.030, 0.045, se), byMoon = V3(0.27, 0.34, 0.46) * (0.35 + 0.90 * full) * smooth(-0.17, -0.32, e)
        let moonlit = e < -0.16
        let key = moonlit ? FieldStop.moonAt : simd_normalize(V3(v.sky.x, max(v.sky.y, 0.035), v.sky.z)), col = (moonlit ? byMoon : bySun) * (1 - 0.97 * grey)
        func hours(_ dusk_: V3, _ dawn_: V3, _ day_: V3, _ night_: V3) -> V3 { simd_mix(dusk_, dawn_, V3(repeating: h < 12.5 && h > 3 ? 1 : 0)) * dusk + day_ * day + night_ * night }
        let above = hours(V3(0.440, 0.490, 0.570), V3(0.460, 0.520, 0.570), simd_mix(V3(0.500, 0.600, 0.660), V3(0.755, 0.780, 0.722), V3(repeating: grey)), V3(0.150, 0.190, 0.250) * (0.98 + 0.30 * full)) * (1 + 0.10 * grey) * (1 - 0.24 * rain * day + 0.35 * rain * night)
        // (from below comes what the field throws back: by a low sun it is the brightest thing round the car)
        let below = hours(V3(0.120, 0.125, 0.105), V3(0.125, 0.135, 0.105), V3(0.085, 0.098, 0.050), V3(0.034, 0.047, 0.050)) + col * V3(0.150, 0.185, 0.085)

        // ---- the air: mist lies on the field from before dawn until the sun has eaten it
        let early = smooth(1.5, 5.2, h) * (1 - smooth(7.6, 10.6, h)), late = max(smooth(17.6, 20, h), 1 - smooth(0, 3, h))
        // (a wet visit without falling drops is the hour after the rain: it steams)
        let after = smooth(0.30, 0.38, wet) * (1 - smooth(0.50, 0.70, wet)) * (visit.snowing ? 0 : 1)
        let mist = 0.20 + 0.18 * (1 - day) + 1.05 * early + 0.30 * late + 0.35 * s.mist * (0.4 + 0.6 * early) + 0.75 * rain + 0.55 * after + 0.10 * grey + 0.25 * s.haze
        var u = FieldU()
        u.sun = V4(key, night); u.sunCol = V4(col, grey); u.up = V4(above, max(wet, 0.35 * early)); u.down = V4(below, max(s.snow, visit.snowing ? 0.7 : 0))
        u.air = V4(mist, 2.2 + 0.9 * early, 0, t); u.wind = V4(0.80, 0.60, min(1, breeze + 0.35 * rain), 0); u.gust = V4(gust(), strokes.much)
        u.moon = V4(FieldStop.moonAt, full * night * (1 - grey)); u.hours = V4(smooth(-0.02, -0.26, e) * (1 - 0.6 * grey), dawn, smooth(0.15, 0.8, up), clamp01(max(s.dry, 0.8 * s.leaves)))

        // now and then the lid opens somewhere over the field for half a minute
        u.beam = V4(-t * 0.0046, t * 0.0021, day * smooth(0.45, 0.8, grey) * (1 - rain) * (visit.snowing ? 0 : 1) * smooth(0.25, 0.85, sinf(t * 0.037 + 1.2)), 0)
        u.calm.x = min(1.15, 1.05 * early + 0.42 * late * (1 - early) + 0.25 * s.mist * early + 0.55 * rain + 0.50 * after)
        u.glow = V4(sinf(az), 0, -cosf(az), smooth(-0.38, -0.14, e) * smooth(0.05, -0.10, e) * (1 - 0.9 * grey))

        // ---- who comes by
        life.start()
        let light = w.day, cold = visit.snowing || s.snow > 0.2, frog = cold ? nil : w.moment("field.frog", t: t, every: 130, lasts: 12, chance: 0.55, salt: 82).map { (life.frog($0 * 12), smooth(0.9, 1.3, $0 * 12) * smooth(11.9, 11.2, $0 * 12)) }
        if e > -0.03, !cold {
            if let p = w.moment("field.egret", t: t, every: 190, lasts: 40, chance: 0.6, salt: 81) { life.egret(p * 40, onWing: visit.r(40) < 0.6) }
            if let p = w.moment("field.buffalo", t: t, every: 420, lasts: 70, chance: 0.6, salt: 83) { life.buffalo(p * 70) }
        }
        life.small(t, much: smooth(0.35, 0.8, light) * (1 - smooth(0.25, 0.45, wet)) * (cold ? 0 : 1), seed: Int32(visit.r(41) * 900))
        v.flies = smooth(-0.10, -0.20, e) * (1 - rain) * (cold ? 0 : 1 - 0.8 * s.bare)
        if e < -0.12, let p = w.moment("field.lamp", t: t, every: 600, lasts: 26, chance: 1, salt: 84) {
            let (a, b) = FieldStop.oldLamp(p * 26); let at = FieldPlan.world(V3(-2.12, 0.57, -0.575)); u.lamp = V4(a, at.x, at.y, at.z); u.calm.z = b
        }

        // ---- who sits there
        v.body = settled(v.cam, up: up, sees: frog)
        u.seat = V4(v.body.pos, v.body.placed == nil ? 1 - w.perch.away : 0); u.calm.y = smooth(0, 1, stance.low)

        // ---- the light's own view of everything within 3.2 m of the car
        let at = V3(0.3, 0.5, 0), r: Float = 3.2
        u.shadow = M4(columns: (V4(1 / r, 0, 0, 0), V4(0, 1 / r, 0, 0), V4(0, 0, -1 / 20, 0), V4(0, 0, 0, 1))) * lookAt(at + key * 10, at)
        v.u = u; v.night = night
        v.cam.sunDir = u.sun; v.cam.sunCol = u.sunCol

        // the mascot has its own light: something bright in front of it on the left, the sun as an edge from behind
        let front = simd_normalize(V3(-0.52, 0.55, 0.78))
        let face = hours(V3(0.50, 0.44, 0.47), V3(0.52, 0.49, 0.48), V3(0.90, 0.88, 0.84), V3(0.165, 0.200, 0.275)) * (1 - 0.30 * grey) * (1 - 0.15 * rain)
        let ahead = smooth(0.2, -0.6, key.z), rim = hours(V3(1.9, 1.0, 0.52), V3(1.7, 1.12, 0.70), V3(0.80, 0.78, 0.68), V3(0.24, 0.30, 0.44) * (0.5 + 0.7 * full)) * (1 - 0.75 * grey) * mixf(0.45, 1, ahead)
        // (the edge light walks over from the sun to the moon while neither gives any)
        let edge = simd_mix(v.sky, FieldStop.moonAt, V3(repeating: smooth(-0.09, -0.23, e)))
        v.rig = LightRig(keyDir: V4(front, 0), keyCol: V4(face, 0), rimDir: V4(simd_normalize(V3(edge.x, max(edge.y, 0.12), min(edge.z, -0.25))), 0), rimCol: V4(rim, 0), ambTop: V4(above * 0.85, 0), ambBot: V4(below * 1.3, 0), fog: V4(0, 0, 0, 0))

        // ---- the night sky as it stands over you now
        v.star = StarU(turn: shared.sky.turn(latitude: w.latitude, facing: facing), bright: 2.1 * u.hours.x * (1 - 0.8 * u.glow.w) * (1 - 0.95 * grey), haze: 0.17)
        v.moon = V4(w.moon, night * smooth(0.80, 0.25, grey), 0, 0)
        return v
    }

    /// The car's one lamp that still has some life in it, `s` seconds after its lid began to rise: how far it is up and how bright it would burn, and how much of that it does.
    private static func oldLamp(_ s: Float) -> (Float, Float) {
        // the lid sticks once on its way up; the light comes hesitantly, holds, sinks and goes out before the lid is down
        let up = 0.30 * smooth(0.6, 2.0, s) + 0.62 * smooth(2.9, 5.0, s) + 0.04 * sinf(s * 0.9) * smooth(5, 8, s), down = 1 - 0.40 * smooth(16, 21, s) - 0.60 * smooth(22, 25.6, s)
        func gap(_ t: Float, _ w: Float) -> Float { 1 - expf(-powf((s - t) / w, 2)) }
        let burns = smooth(2.2, 2.35, s) * gap(2.75, 0.22) * gap(3.6, 0.10) * gap(9.4, 0.07) * gap(9.7, 0.05) * gap(17.8, 0.16) * gap(20.3, 0.09) * gap(20.9, 0.20) * smooth(23.4, 22.2, s)
        return (max(0, up * down), burns * (0.93 + 0.07 * sinf(s * 23) * sinf(s * 7.1)))
    }

    // ------------------------------------------------------------------ the mascot
    /// The bonnet's height over (x, z) of the car's own space, every 2 cm: its skin costs too much to be worked out dozens of times for every picture.
    private static let grid = (from: V2(-2.10, -0.80), step: Float(0.02), nx: 55, nz: 81)
    private let bonnet: [Float]
    private static func heights(_ car: FieldCar) -> [Float] {
        (0..<grid.nx * grid.nz).map { car.skin(grid.from.x + Float($0 % grid.nx) * grid.step, grid.from.y + Float($0 / grid.nx) * grid.step)?.y ?? FieldPlan.seat.y }
    }
    private static let back = FieldPlan.car.inverse, seatY = FieldPlan.world(FieldPlan.seat).y
    /// The car's skin under a spot of the world: its height there. Beside the bonnet: the height of its nearest edge.
    private func skin(_ p: V2) -> Float {
        let q = FieldStop.back * V4(p.x, FieldStop.seatY, p.y, 1), g = FieldStop.grid
        let x = max(-2.10, min(-1.02, q.x)), z = max(-0.80, min(0.80, q.z)), u = (x - g.from.x) / g.step, v = (z - g.from.y) / g.step
        let i = min(g.nx - 2, max(0, Int(u))), j = min(g.nz - 2, max(0, Int(v))), k = i + j * g.nx, a = u - Float(i), b = v - Float(j)
        return FieldPlan.world(V3(x, mixf(mixf(bonnet[k], bonnet[k + 1], a), mixf(bonnet[k + g.nx], bonnet[k + g.nx + 1], a), b), z)).y
    }
    /// It sits on the bonnet, its legs down the slope in front of it, and looks out over the green. It gets up only to greet you or to go to a window.
    private func settled(_ cam: Cam, up: Float, sees: (at: V3, much: Float)?) -> Pose {
        let w = shared.world
        func ground(_ p: V2) -> (h: Float, soil: Float) { (skin(p), 0) }
        let seat = FieldPlan.world(FieldPlan.seat), at = V2(seat.x, seat.z)
        var p = Pose()
        p.scale = FieldPlan.mascot
        let s = p.scale, glance = smooth(0.6, 0.9, sinf(t * 0.09)) - smooth(0.6, 0.9, sinf(t * 0.07 + 2))
        p.yaw = FieldStop.turned + 0.04 * sinf(t * 0.05)
        p.open = eyeOpen(t)
        p.look = V2(glance * 0.8 + 0.15 * sinf(t * 0.21) + 0.25, 0.05 + 0.15 * sinf(t * 0.13))
        p.look += (V2(0.1, 0.9) - p.look) * smooth(0, 0.25, up)
        if let f = sees { p.look += (V2(max(-1, min(1, (f.at.x - seat.x) * 2.4)), -0.45) - p.look) * f.much }        // (its eyes follow the frog)
        p.pos = V3(at.x, Stance.hip.reduce(Float(0)) { $0 + skin(at + V2(cosf(p.yaw), -sinf(p.yaw)) * ($1 * s)) / 4 } + Stance.height * s, at.y)
        p.roll = -0.012 * sinf(t * 0.31)
        var q = shared.activity(p, plan: plan, t: t)
        let called = w.perch.busy || w.travelling
        if w.greet > 0.02 { upSince = t }
        stance.sit(t < upSince || t > upSince + 3, t: t, hurry: w.perch.busy)
        let low = smooth(0, 1, stance.low)
        if low > 0 {
            // down on the metal, as steep as the bonnet is there
            let e: Float = 0.10, n = simd_normalize(V3(skin(at - V2(e, 0)) - skin(at + V2(e, 0)), 2 * e, skin(at - V2(0, e)) - skin(at + V2(0, e))))
            let l = V3(n.x * cosf(q.yaw) - n.z * sinf(q.yaw), n.y, n.x * sinf(q.yaw) + n.z * cosf(q.yaw))
            q.pitch = q.pitch * (1 - 0.4 * low) + (atan2f(l.z, l.y) * 0.95 - 0.02) * low + 0.11 * sinf(.pi * stance.low)
            q.roll += -atan2f(l.x, l.y) * 0.9 * low
            q.stretch += 0.007 * sinf(t * 1.35) * low
            q.pos += (V3(at.x, skin(at) - 0.028, at.y) - q.pos) * low
        }
        var body = shared.lively(q, cam: cam)
        if body.placed == nil {
            let (a, k) = plan.at(t)
            stance.plant(&body, t: t, low: low, awake: (called ? 0.3 : 1) * (1 - smooth(0.2, 0.6, w.doze)) * (a == .nap ? 1 - k : 1), ground: ground)
        }
        return body
    }
    private static let turned: Float = -0.30

    private let seatVB, seatIB: MTLBuffer, seatCount: Int
    /// The shade under it: a small sheet that follows the bonnet, darkest along the edge of the body and under the legs.
    private static func underSeat(_ car: FieldCar) -> ([(V4, V4)], [UInt32]) {
        let n = 72, s = FieldPlan.mascot, seat = FieldPlan.world(FieldPlan.seat), back = FieldPlan.car.inverse
        var v: [(V4, V4)] = [], i: [UInt32] = []
        for j in 0...n { for k in 0...n {
            // in the mascot's own directions (body widths): x to its left, z out in front of it
            let x = (Float(k) / Float(n) * 2 - 1) * 0.95, z = Float(j) / Float(n) * 1.75 - 0.75
            let w = V3(seat.x + (x * cosf(turned) + z * sinf(turned)) * s, seat.y, seat.z + (-x * sinf(turned) + z * cosf(turned)) * s), q = back * V4(w, 1)
            let cx = max(-2.12, min(-1.0, q.x)), cz = max(-0.82, min(0.82, q.z)), on = car.skin(cx, cz), at = FieldPlan.world(V3(cx, (on?.y ?? 0.6) + 0.003, cz))
            let box = simd_length(V2(max(0, abs(x) - 0.44), max(0, abs(z) - 0.20)))
            var legs: Float = 9
            for l in Stance.hip { legs = min(legs, simd_length(V2(x - l, max(0, z - 0.42))) - 0.07) }
            if z < 0 { legs = 9 }
            let gone = simd_distance(V2(cx, cz), V2(q.x, q.z)) > 0.02 || on == nil
            let dark = 0.62 * expf(-powf(box / 0.055, 2)) + 0.34 * smooth(0.40, 0, box) + 0.60 * smooth(0.08, -0.05, legs)
            // (standing, each foot has its own, and the body only dims what lies between them)
            var foot: Float = 9
            for l in Stance.hip { foot = min(foot, simd_length(V2(x - l * 1.04, z - 0.012)) - 0.075) }
            let stand = 0.66 * smooth(0.075, -0.01, foot) + 0.26 * smooth(0.30, 0, box)
            v.append((V4(at, gone ? 0 : min(0.86, dark)), V4(gone ? 0 : stand, 0, 0, 0)))
        } }
        for j in 0..<UInt32(n) { for k in 0..<UInt32(n) { let a = j * UInt32(n + 1) + k, b = a + UInt32(n + 1); i += [a, a + 1, b, a + 1, b + 1, b] } }
        return (v, i)
    }

    // ------------------------------------------------------------------ drawing
    /// which parts of the field a screen looks at: 0 ahead, 1 to the left, 2 to the right
    private var parts: [Int] { CamView.screensX == 0 ? [0] : CamView.screensX < 0 ? [0, 1] : [0, 2] }

    private func common(_ e: MTLRenderCommandEncoder, _ v: inout View, _ cam: inout Cam) {
        atmos.bind(e)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1); e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&v.rig, length: MemoryLayout<LightRig>.stride, index: 3); e.setFragmentBytes(&v.rig, length: MemoryLayout<LightRig>.stride, index: 3)
        e.setVertexBytes(&v.u, length: MemoryLayout<FieldU>.stride, index: 5); e.setFragmentBytes(&v.u, length: MemoryLayout<FieldU>.stride, index: 5)
        e.setVertexTexture(shade, index: 5); e.setFragmentTexture(shade, index: 5); e.setFragmentTexture(air.vapour, index: 7); e.setVertexTexture(air.vapour, index: 7)
        e.setVertexTexture(strokes.track, index: 9)
        e.setCullMode(.none); e.setDepthStencilState(gpu.depthWrite)
    }
    /// The sky, the stars in it, and the trees that stand before it.
    private func behind(_ e: MTLRenderCommandEncoder, _ v: inout View, _ cam: inout Cam) {
        let skip = knobs.skip
        if !skip.contains("sky") {
            e.setRenderPipelineState(skyPSO); e.setDepthStencilState(gpu.depthRead)
            e.setFragmentBytes(&v.star, length: MemoryLayout<StarU>.stride, index: 6); e.setFragmentBytes(&v.moon, length: 16, index: 7); e.setFragmentTexture(shared.sky.milky, index: 6); e.setFragmentTexture(air.hills, index: 8)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if v.star.look.x > 0.02 { shared.sky.draw(e, cam: &cam, u: &v.star, pso: starPSO); common(e, &v, &cam) }
        }
        if !skip.contains("trees") { jungle.draw(e) }
    }

    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        if CamView.primary { strokes.update(cmd, stir: shared.stir) }
        var v = view(size, phase)
        atmos.update(cmd, sun: v.sky, aerosol: v.aerosol, look: v.look)
        let there = v.body.placed == nil && shared.world.perch.away < 0.5
        // ---- shadows: drawn again only when the light has moved or the mascot has got up
        let mark = V4(v.u.sun.x, v.u.sun.y, v.u.sun.z, (there ? 1 + v.body.pos.y : 0) + v.u.lamp.x)
        if simd_distance(mark, shadeFor) > 2e-4 {
            shadeFor = mark
            let rp = MTLRenderPassDescriptor()
            rp.depthAttachment.texture = shade; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.clearDepth = 1; rp.depthAttachment.storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                e.setDepthStencilState(gpu.depthWrite); e.setCullMode(.none); e.setDepthBias(2, slopeScale: 2.5, clamp: 0.01)
                e.setVertexBytes(&v.u, length: MemoryLayout<FieldU>.stride, index: 5)
                car.drawShadow(e)
                if there { var from = v.cam, rig = v.rig; from.viewProj = v.u.shadow; shared.drawMascot(e, cam: &from, pose: v.body, rig: &rig, pso: bodyShadowPSO, dressed: false) }
                e.endEncoding()
            }
        }
        now = v
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        var v = now ?? view(size, phase), cam = v.cam
        let skip = knobs.skip
        common(e, &v, &cam)
        if !skip.contains("car") { car.draw(e) }
        if !skip.contains("mascot") { shared.drawMascot(e, cam: &cam, pose: v.body, rig: &v.rig) }
        common(e, &v, &cam)
        if !skip.contains("plants") { plants.draw(e, parts: parts) }
        if !skip.contains("ground") { ground.draw(e, grain: air.grain) }
        if v.u.seat.w > 0.01, !skip.contains("car") {
            e.setRenderPipelineState(seatPSO); e.setDepthStencilState(gpu.depthRead); e.setVertexBuffer(seatVB, offset: 0, index: 0)
            e.drawIndexedPrimitives(type: .triangle, indexCount: seatCount, indexType: .uint32, indexBuffer: seatIB, indexBufferOffset: 0)
        }
        if !skip.contains("life") { life.draw(e) }
        behind(e, &v, &cam)
        if !skip.contains("life") { life.drawClear(e); life.drawFireflies(e, much: v.flies); if v.u.lamp.x > 0 { life.drawLamp(e) } }
        if v.u.up.w > 0.25, shared.world.desk.alive { common(e, &v, &cam); strokes.drawDrops(e) }

        // ---- what falls
        let rain = smooth(0.45, 0.9, visit.wet) * (visit.snowing ? 0 : 1), box = V4(eye + V3(0, 0.2, -4.2), 5), wind = V3(v.u.wind.x, 0, v.u.wind.y) * (0.4 + v.u.wind.z), light = V3(v.u.up.x, v.u.up.y, v.u.up.z)
        if rain > 0.01 {
            var f = FallU(box: box, vel: V4(wind * 1.2 + V3(0, -7.5, 0), 3), col: V4(light * 0.85, rain), extra: V4(t, 0.0022, 0, 9))
            shared.drawFall(e, cam: &cam, u: &f, count: 3200)
        }
        if visit.snowing {
            var f = FallU(box: box, vel: V4(wind * 0.5 + V3(0, -0.7, 0), 0), col: V4(light * 1.7, 1), extra: V4(t, 0.012, 0.25, 9))
            shared.drawFall(e, cam: &cam, u: &f, count: 2600)
        }
    }
}
