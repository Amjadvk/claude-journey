// Claude Journey — stop 1: a tall-grass meadow at sunset. The mascot stands on a boulder, facing us,
// lit from behind by the low sun. Leaving: it floats up into the darkening sky. Arriving: it drifts back down.
import Foundation
import Metal
import simd

struct TVert { var pos: V4; var nrm: V4 }

enum MeadowWorld {
    static let eyeHeight: Float = 1.38
    /// the boulder: where it lies and how far it reaches
    static let rockXZ = V2(-1.0, -4.3), rockR = V2(0.86, 0.76)
    static let sunDir = simd_normalize(V3(0.30, 0.04, -1))
    static let wind = simd_normalize(V2(1, 0.25))

    static func height(_ x: Float, _ z: Float) -> Float {
        let a = 0.10 * sinf(x * 0.21 + 0.7) * sinf(z * 0.17 + 0.3)
        let b = 0.32 * (fbm(x * 0.045 + 10, z * 0.045 + 3, 3) - 0.5)
        return a + b + crown(sqrtf(x * x + z * z))
    }
    /// The meadow lies on top of a hill that falls away all round, so the country beyond it comes into view.
    static func crown(_ r: Float) -> Float {
        let s = max(r - 9, 0) / 32
        return -12 * (1 - expf(-s * s))
    }
    static var eye: V3 { V3(0, height(0, 0) + eyeHeight, 0) }
}

final class MeadowStop: Stop {
    let name = "The Meadow"
    let arrives = Channel.sky
    let leaves = Channel.up
    var pivot: Float { simd_distance(seat, MeadowWorld.eye) }
    private let gpu: GPU
    private let shared: SharedObjects
    private let skyPSO, foxPSO, starPSO: MTLRenderPipelineState
    private let life: MeadowLife
    private let lantern: MeadowLantern
    private let land: MeadowLand
    private let grass: MeadowGrass
    private let air: MeadowAir
    private let rock: MeadowRock
    private let seat: V3
    private var stance = Stance(), upSince: Float = -9          // (it stays up for a moment after a visit to a window or a hello)
    private var t: Float = 40
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()
    private var since: Float = 0
    /// the physical sky (Atmos.swift) and the volumetric clouds
    private let atmos: Atmosphere
    private let vclouds: VClouds?

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        skyPSO = try gpu.pso("fsq_vs", "meadow_sky_fs")
        starPSO = try gpu.pso("meadow_star_vs", "star_fs", blend: .additive)
        atmos = try Atmosphere(gpu: gpu)
        vclouds = shared.cloudNoise.flatMap { try? VClouds(gpu: gpu, noise: $0) }
        land = try MeadowLand(gpu: gpu)
        air = try MeadowAir(gpu: gpu)
        foxPSO = try gpu.pso("meadow_fox_vs", "meadow_fox_fs", alphaToCoverage: true)
        life = try MeadowLife(gpu: gpu)
        lantern = try MeadowLantern(gpu: gpu)

        rock = try MeadowRock(gpu: gpu)
        let spot = MeadowWorld.rockXZ + V2(0.04, 0.16), stone = rock
        seat = V3(spot.x, Stance.hip.reduce(0) { $0 + stone.ground(spot + V2($1 * 0.56, -$1 * 0.056)).h / 4 } + Stance.height * 0.56, spot.y)

        grass = try MeadowGrass(gpu: gpu, count: quality.blades, seat: seat)
        if GPU.isGentle { _ = shared.trees }
    }

    func step(dt: Float) { t += dt; since += dt }
    /// The real sky over the meadow: it lies where you are and looks toward the place where the sun goes down (in the morning: comes up).
    private var bearing = 270.0

    // ------------------------------------------------------------------ this visit
    /// What this visit's meadow is like: the breeze, the camera's angle, the weather (a grey drizzly
    /// day, a misty one, snow falling in a cold winter) and what is drifting down from the sky.
    private struct Look {
        var wind: Float = 0.55, gust: Float = 0.22, yaw: Float = 0
        var overcast: Float = 0, rain: Float = 0, mist: Float = 0
        var snow: Float = 0, petals: Float = 0, leaves: Float = 0
    }
    private var look = Look()
    private struct MeadowS { var a = V4(), b = V4(), c = V4(), lamp = V4(), e = V4(), f = V4() }

    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.recline, .nap, .hum, .curious])
        let hour = shared.world.hour
        bearing = shared.sky.sunsEdge(latitude: shared.world.latitude, rising: hour < 12) - 16.7      // (the sun stands that far right of the middle)
        var l = Look()
        let s = shared.world.season
        if visit.seed != 0 {
            t = 40 + visit.r(1) * 1500
            l.yaw = (visit.r(3) - 0.5) * 0.07
            let breeze = visit.r(4)
            l.wind = 0.35 + 0.6 * breeze
            l.gust = 0.15 + 0.2 * breeze
            l.mist = s.mist * (0.4 + 0.8 * visit.r(5))
            l.petals = s.petals * (0.4 + 0.6 * visit.r(6))
            l.leaves = s.leaves * (0.3 + 0.7 * visit.r(7))
            if visit.r(8) < 0.18 { l.overcast = 0.25 + 0.2 * visit.r(9) }      // a few clouds over the sun
        }
        if visit.wet > 0 {
            l.overcast = 0.55 + 0.4 * visit.wet
            l.rain = smooth(0.45, 0.9, visit.wet)
            l.mist = max(l.mist, 0.25 * visit.wet)
        }
        if visit.snowing { l.snow = 1; l.overcast = max(l.overcast, 0.6); l.rain = 0 }
        look = l
    }

    // ------------------------------------------------------------------ time of day
    /// The hour's look: weights for day / night (dusk is the rest), whether the dusk part is a dawn,
    /// the sun's height over the meadow, and morning mist.
    private struct Clock { var day, night, dusk, dawn, sunElev, mist: Float }
    private func clock() -> Clock {
        let w = shared.world
        let day = w.day
        let night = smooth(0.05, 1, w.night)          // 18:45 keeps exactly the original evening
        let dusk = max(0, 1 - day - night)
        let dawn: Float = w.morning ? 1 : 0
        let elev = 0.0383 + day * (0.08 + 0.5 * clamp01(w.sunElev))
        let mist: Float = w.morning ? (dusk * 0.9 + night * 0.4 + day * 0.35) * (1 - smooth(8.5, 10.5, w.hour)) : 0
        return Clock(day: day, night: night, dusk: dusk, dawn: dawn, sunElev: elev, mist: mist)
    }
    private func blend(_ c: Clock, dusk: V3, dawn: V3, day: V3, night: V3) -> V3 {
        (dusk + (dawn - dusk) * c.dawn) * c.dusk + day * c.day + night * c.night
    }
    private static let moonDir = simd_normalize(V3(-0.11806, 0.22811, -0.96645))   // = MEADOW_MOON in the shader

    /// The physical sky for this hour: the sun on the meadow's bearing, sinking below the horizon as night comes
    /// (the blue hour), hazier on misty mornings and grey days.
    private func skyFrame(_ ck: Clock) -> (sun: V3, aerosol: Float, look: AtmosS) {
        let oc = look.overcast
        let elev = ck.sunElev - 0.14 * ck.night
        let az = simd_normalize(V2(0.30, -1))
        let sun = V3(az.x * cosf(elev), sinf(elev), az.y * cosf(elev))
        let aerosol = 2.2 + 2.5 * ck.mist + 3.0 * oc + 0.8 * ck.day
        var a = AtmosS()
        // the painted dusk and night skies are the meadow's own look: the physical sky takes over by day and only
        // warms the dusk a little
        a.sun.w = Atmosphere.enabled ? (ck.day + 0.3 * ck.dusk) * (1 - ck.night) : 0
        a.k = V4(9.0 * (1 - 0.35 * oc), 0.18 + 0.55 * oc, 28, 0)
        a.sunT.w = 45 * (1 - 0.8 * ck.day) * (1 - oc)
        return (sun, aerosol, a)
    }

    /// what this frame's picture is drawn with, worked out once in the prepass
    private var now: View?
    /// the grass still moves from the pointer or a window
    private var swinging = false

    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        var v = view(size, phase)
        now = v
        let f = skyFrame(v.ck)
        _ = atmos.prepareSun(f.sun, aerosol: f.aerosol)
        atmos.update(cmd, sun: f.sun, aerosol: f.aerosol, look: f.look)
        if VClouds.enabled, let vc = vclouds {
            var l = VClouds.Look()
            l.light = v.sd
            l.coverage = 0.52 + 0.45 * look.overcast
            l.wind = simd_normalize(V2(0.96, 0.27))
            l.speed = 7 + 6 * look.wind
            vc.render(cmd, size: size, cam: v.cam, look: l)
        }
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        atmos.bind(c)
        air.update(c, cam: &v.cam, size: size, clouds: vclouds?.texture ?? shared.blank)
        shared.stir.bind(c)
        if CamView.primary { swinging = grass.swing(c, desk: shared.world.desk, t: t) }
        if CamView.primary {
            life.step(dt: min(since, 0.1), desk: shared.world.desk, cam: v.cam, wind: look.wind, fine: fine * v.moments)
            since = 0
        }
        v.season.f.z = swinging && CamView.primary ? 1 : 0
        now = v
        c.setBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        c.setBytes(&v.rig, length: MemoryLayout<LightRig>.stride, index: 3)
        c.setBytes(&v.season, length: MemoryLayout<MeadowS>.stride, index: 5)
        let look = v.cam.invViewProj * V4(0, 0, 1, 1), eye = v.cam.camPos
        let ahead = V3(look.x, look.y, look.z) / look.w - V3(eye.x, eye.y, eye.z)
        grass.bend(c, bearing: atan2f(ahead.x, -ahead.z), reach: atanf(size.x / size.y / v.cam.viewport.z) + 0.05)
        c.endEncoding()
    }

    // ------------------------------------------------------------------ frame
    /// The camera and key light for this frame (the cloud pass in the prepass and the main pass share it).
    private struct View {
        var cam: Cam; var ck: Clock; var night: Float; var rise: Float; var fade: Float
        var lookUp: Float; var moments: Float; var fwd: V3; var sd: V3; var keyLight: V3; var dayK: Float; var oc: Float
        var eye: V3
        var rig = LightRig(), season = MeadowS(), ambient = V3(), ambTop = V4(), ambBelow = V3()
        var fox: FoxU?, flies: Float?, birds: Float?
    }
    private func view(_ size: V2, _ phase: Phase) -> View {
        let ck = clock()
        var night: Float = 0          // travel darkness (rising into the dark / arriving from it)
        var pitch: Float = -0.03
        var rise: Float = 0
        var fade: Float = 1
        var lookUp: Float = 0
        var moments: Float = 1        // rare moments fade away once the journey moves on
        switch phase {
        case .idle: break
        case .leaving(let l):
            pitch += ease((l - 0.05) / 0.62) * 1.15
            lookUp = ease(l / 0.1)
            // the camera follows the mascot up into the sky, then it is off, up into the cloud (TripCloud)
            let mDist = simd_distance(V2(seat.x, seat.z), V2(MeadowWorld.eye.x, MeadowWorld.eye.z))
            let follow = max(0, tanf(pitch) * mDist + MeadowWorld.eye.y - seat.y - 0.25) * ease((l - 0.06) / 0.2)
            rise = follow + powf(clamp01((l - 0.49) / 0.16), 2.5) * 45
            fade = 1 - smooth(0.52, 0.58, l)
            moments = 1 - smooth(0, 0.12, l)
        case .arriving(let a):
            // by day the sky we arrive through is a soft overcast blue-grey, not the dark
            night = 0.8 * (1 - ease(a / 0.85)) * (1 - 0.75 * ck.day)
            pitch += (1 - ease(a / 0.9)) * 1.15
            rise = powf(1 - clamp01(a / 0.85), 2.0) * 22
            lookUp = 1 - ease((a - 0.75) / 0.25)
            moments = 0
        }

        let eye = MeadowWorld.eye + V3(sinf(t * 0.07) * 0.05, sinf(t * 0.053) * 0.02, 0)
        let yaw: Float = -0.12 + look.yaw + sinf(t * 0.031) * 0.012
        let fwd = dirFrom(yaw: yaw, pitch: pitch)
        let target = eye + fwd * 10
        let fovy: Float = size.x / size.y < 1.4 ? 0.85 : 0.70
        var cam = Cam()
        cam.setup(eye: eye, target: target, fovy: fovy, size: size, time: t)

        // key light: the low sun at dusk, high and hazy by day, the moon at night
        let sunAz = simd_normalize(V2(0.30, -1))
        let sunD = V3(sunAz.x * cosf(ck.sunElev), sinf(ck.sunElev), sunAz.y * cosf(ck.sunElev))
        let sd = simd_normalize(sunD + (MeadowStop.moonDir - sunD) * ck.night)
        cam.sunDir = V4(sd, night)
        let dayK = (1 - night) * (1 - night)
        let oc = look.overcast
        let keyLight = blend(ck, dusk: V3(2.5, 1.5, 0.85), dawn: V3(2.0, 1.45, 1.0), day: V3(1.25, 1.2, 1.08), night: V3(0.42, 0.52, 0.75)) * (1 - 0.65 * oc)
        cam.sunCol = V4(keyLight * dayK, oc)
        // the wind, the air and the hour, for the grass and the haze in front of everything
        cam.p0 = V4(MeadowWorld.wind.x, MeadowWorld.wind.y, look.wind, look.gust)
        cam.p1 = V4(MeadowWorld.rockXZ.x, rock.top, MeadowWorld.rockXZ.y, 1.0)
        cam.p2 = V4(0.0055 * (1 + 0.8 * oc), min(max(shared.world.moon, 0.09), 0.91), -1, min(1, max(ck.mist, look.mist)))
        cam.p3 = V4(ck.day, ck.night, ck.dawn, ck.sunElev)
        var v = View(cam: cam, ck: ck, night: night, rise: rise, fade: fade, lookUp: lookUp, moments: moments,
                     fwd: fwd, sd: sd, keyLight: keyLight, dayK: dayK, oc: oc, eye: eye)

        // rare moments
        let w = shared.world
        v.birds = ck.night < 0.6 && moments > 0.5 ? w.moment("meadow.birds", t: t, every: 360, lasts: 40, chance: 0.5, salt: 12) : nil
        if moments > 0, let p = w.moment("meadow.fox", t: t, every: 420, lasts: 24, chance: 0.5, salt: 11) { v.fox = fox(p, fade: moments, fwd: fwd) }
        v.flies = ck.day < 0.3 && moments > 0 ? w.moment("meadow.fireflies", t: t, every: 480, lasts: 36, chance: 0.55, salt: 13) : nil
        let meteors: Float? = ck.day < 0.2 && moments > 0.5 ? w.moment("meadow.meteors", t: t, every: 3600, lasts: 70, chance: 0, salt: 14) : nil
        v.cam.p2.z = meteors.map { 2 + $0 } ?? -1

        // the lights on everything that stands in the meadow
        let amb = blend(ck, dusk: V3(0.13, 0.115, 0.175), dawn: V3(0.13, 0.13, 0.18), day: V3(0.26, 0.28, 0.31), night: V3(0.036, 0.048, 0.088))
        let ambB = blend(ck, dusk: V3(0.035, 0.025, 0.015), dawn: V3(0.03, 0.025, 0.02), day: V3(0.07, 0.07, 0.05), night: V3(0.004, 0.005, 0.008))
        let key = blend(ck, dusk: V3(0.8, 0.62, 0.62), dawn: V3(0.78, 0.66, 0.66), day: V3(0.95, 0.92, 0.88), night: V3(0.30, 0.34, 0.5))
        let rimC = blend(ck, dusk: V3(2.6, 1.15, 0.5), dawn: V3(2.0, 1.2, 0.75), day: V3(0.9, 0.85, 0.75), night: V3(0.55, 0.65, 0.95)) * (1 - 0.7 * oc)
        v.ambient = amb; v.ambBelow = ambB
        v.ambTop = V4(amb, 0) * (0.25 + 0.75 * (1 - night)) + V4(0.01, 0.015, 0.03, 0) * night
        v.rig = LightRig(keyDir: V4(simd_normalize(V3(-0.5, 0.5, 0.8)), 0), keyCol: V4(key, 0) * (0.35 + 0.65 * (1 - night)),
                         rimDir: V4(sd, 0), rimCol: V4(rimC, 0) * dayK,
                         ambTop: v.ambTop, ambBot: V4(ambB, 0) * (1 - night),
                         fog: V4(meadowHaze(ck, night) * 0.5, 0.006))
        let sn = season
        var r = simd_normalize(simd_cross(V3(fwd.x, 0, fwd.z), V3(0, 1, 0)))
        if !r.x.isFinite { r = V3(1, 0, 0) }
        v.season = MeadowS(a: V4(sn.lush, sn.dry, sn.snow, oc), b: V4(sn.blossom, sn.blossomCol.x, sn.blossomCol.y, sn.blossomCol.z),
                           c: V4(sn.bare, sn.haze, sn.leaves, 0))
        v.season.e = V4(r.x, r.z, r.z, -r.x)         // right, and forward along the ground
        if let f = v.fox { v.season.f = V4(f.base.x, f.base.z, 0, f.anim.w) }
        lantern.stand(narrow: size.x < size.y)
        if sn.lanterns > 0.01 { v.season.lamp = V4(lantern.middle(t, wind: look.wind), (0.10 + 0.55 * ck.night + 0.34 * ck.dusk) * sn.lanterns) }
        return v
    }
    /// On the evenings of 31 December and 1 January the village beyond the trees lets off fireworks (see Fireworks).
    private lazy var fireBrush = try? Fireworks.Brush(gpu, "Meadow")
    private func fireworks(_ v: View) -> Fireworks.Air? {
        guard let T = shared.world.newYear, v.moments > 0.01, look.rain < 0.3 else { return nil }
        let at = v.eye + dirFrom(yaw: 0.065, pitch: 0) * 1400
        return Fireworks.evening(at: T, dark: v.ck.night, Fireworks.Site(middle: V3(at.x, 0, at.z), along: V3(170, 0, 0), low: 165, high: 285, size: 1.05, wind: V3(MeadowWorld.wind.x, 0, MeadowWorld.wind.y) * 2, shown: v.moments * v.ck.night))
    }
    /// How steeply we look down on the brow of the hill before the trees, half way up its grass.
    private static let brow: Float = {
        let way = simd_normalize(V2(-13.6, -21.5)), eye = MeadowWorld.eye
        return stride(from: Float(4), to: 20, by: 0.5).map { (MeadowWorld.height(way.x * $0, way.y * $0) + 0.30 - eye.y) / $0 }.max()!
    }()
    /// the season of today; where snow is falling, a first thin layer of it lies on what looks up
    private var season: Season { var s = shared.world.season; s.snow = max(s.snow, 0.42 * look.snow); return s }
    /// weather for what flies and drifts
    private var fine: Float { (1 - smooth(0, 0.4, look.rain)) * (1 - look.snow) }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        let v = now ?? view(size, phase)
        var cam = v.cam
        let ck = v.ck, night = v.night, rise = v.rise, fade = v.fade, lookUp = v.lookUp, moments = v.moments
        let fwd = v.fwd, sd = v.sd, keyLight = v.keyLight, dayK = v.dayK, eye = v.eye

        var rig = v.rig, ms = v.season
        let ambTop = v.ambTop, ambB = v.ambBelow, amb = v.ambient, sn = season

        // ---- opaque: boulder, mascot, trees, then the grass and the ground under it
        atmos.bind(e)
        air.bind(e)
        land.bind(e)
        e.setCullMode(.none)
        let skip = knobs.skip        // testing: leave parts out to time the rest
        func lights() {
            e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
            e.setVertexBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
            e.setVertexBytes(&ms, length: MemoryLayout<MeadowS>.stride, index: 5)
            e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
            e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
            e.setFragmentBytes(&ms, length: MemoryLayout<MeadowS>.stride, index: 4)
        }

        let settle = v.flies.map { smooth(0.22, 0.32, $0) * (1 - smooth(0.76, 0.84, $0)) } ?? 0
        var pose = mascotPose(rise: rise, lookUp: lookUp, peek: settle * moments)
        pose.fade = fade
        lights()
        let (sat, low) = settled(shared.activity(pose, plan: plan, t: t), standing: pose)
        var body = shared.lively(sat, cam: cam)
        if body.placed == nil {
            let (a, k) = plan.at(t)
            stance.plant(&body, t: t, low: low, awake: (1 - smooth(0.2, 0.6, shared.world.doze)) * (a == .nap ? 1 - k : 1), ground: rock.ground)
            body.soil = V4(0.085, 0.115, 0.034, 0)
        }
        if !skip.contains("rock") { rock.draw(e, at: body, low: low, sitting: (1 - shared.world.perch.away) * (1 - smooth(0.0, 0.5, rise))) }
        if fade > 0.01, !skip.contains("mascot") { shared.drawMascot(e, cam: &cam, pose: body, rig: &rig) }

        // ---- a few grown trees at the brow of the hill: a big broadleaf on the left with a slender one behind it, and
        // another at the right edge, clear of the sun
        if let tr = shared.trees, !skip.contains("trees") {
            func at(_ x: Float, _ z: Float) -> V3 { V3(x, MeadowWorld.height(x, z) - 0.1, z) }
            let wide = cam.viewport.x / max(cam.viewport.y, 1)             // (on a very wide screen it stands well inside the picture, not half of it at the edge)
            let list: [TreeRenderer.Tree] = [
                .init(type: 0, variant: 0, pos: at(-13.6, -21.5), height: 9.6, yaw: 0.6, phase: 0.3, fade: 1),
                .init(type: 1, variant: 1, pos: at(-27, -45), height: 16, yaw: 2.1, phase: 1.7, fade: 1),
                .init(type: 0, variant: 1, pos: at(wide > 2 ? 22 * 0.365 * wide * 0.80 : 18.2, -22.0), height: 9.0, yaw: 2.2, phase: 2.9, fade: 1),
            ]
            var u = TreeU()
            u.sunDir = V4(sd, 1 - ck.night)
            u.sunCol = V4(keyLight * dayK * 0.55, 1.1 * (1 - 0.6 * ck.day))
            u.ambTop = V4(V3(ambTop.x, ambTop.y, ambTop.z) * 1.1, atmos.frame.sun.w * 0.5)
            u.ambBot = V4(ambB * (1 - night), 0)
            u.haze = V4(meadowHaze(ck, night) * 0.5, cam.p2.x * 0.55)
            u.wind = V4(MeadowWorld.wind.x, MeadowWorld.wind.y, min(1, look.wind * 1.2), t)
            u.season = V4(sn.leaves, sn.bare, sn.blossom, sn.snow)
            u.bloom = V4(sn.blossomCol, 1)
            u.grass = V4(MeadowStop.brow, 0, 0.25 + 0.45 * max(ck.mist, look.mist), 0)
            tr.draw(e, gpu: gpu, cam: &cam, trees: list, u: &u)
        }

        // ---- the Christmas season in Kerala: a paper star lantern glowing on a bamboo pole
        lights()
        if sn.lanterns > 0.01, !skip.contains("lantern") { lantern.draw(e, t: t, wind: look.wind) }

        // ---- grass
        if !skip.contains("grass") { grass.draw(e) }
        if !skip.contains("terrain") { land.drawGround(e) }

        // ---- a fox trotting through the far grass, now and then
        if let f = v.fox { drawFox(e, f, cam: &cam, rig: &rig) }

        // ---- sky and far country behind everything, then what is too fine for hard edges: plumes and flowers
        if !skip.contains("sky") {
            var su = StarU(turn: shared.sky.turn(latitude: shared.world.latitude, facing: bearing), bright: 2.8, haze: 0.10)
            e.setRenderPipelineState(skyPSO)
            e.setDepthStencilState(gpu.depthRead)
            lights()
            e.setFragmentBytes(&su, length: MemoryLayout<StarU>.stride, index: 6)
            e.setFragmentTexture(shared.sky.milky, index: 6)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if ck.day < 0.98 || night > 0.02 {
                e.setVertexTexture(air.sky, index: MeadowAir.skyIndex); e.setVertexTexture(land.what, index: 4)
                shared.sky.draw(e, cam: &cam, u: &su, pso: starPSO)
                lights()
            }
            if let f = fireworks(v), let b = fireBrush {
                e.setFragmentTexture(land.what, index: 4)
                Fireworks.draw(e, f, b, cam: cam, bright: 1.8, thin: 0.75)
                lights()
            }
        }
        if !skip.contains("tops") { grass.drawTops(e) }

        // ---- what flies and drifts
        if !skip.contains("life") {
            let bright = MeadowLife.Level(day: ck.day * (1 - night), dusk: ck.dusk * (1 - night), night: ck.night, dawn: ck.dawn, fine: fine,
                                          flowers: (1 - sn.bare) * (1 - sn.snow), wind: look.wind, moments: moments)
            life.draw(e, t: t, level: bright, birds: v.birds, extra: v.flies.map { visitingFireflies($0, fade: moments) } ?? [])
        }

        // ---- weather drifting past: drizzle, snow, blossom petals, autumn leaves
        let haze = meadowHaze(ck, night)
        let lightC = keyLight * dayK * 0.18 + amb * 1.3
        let windV = V3(MeadowWorld.wind.x, 0, MeadowWorld.wind.y) * (0.4 + look.wind)
        let box = V4(eye + fwd * 4.5, 5)
        if look.rain > 0.01 {
            var u = FallU(box: V4(eye + fwd * 4, 5), vel: V4(windV * 1.5 + V3(0, -7.5, 0), 3),
                          col: V4(haze * 0.55 + V3(0.008, 0.009, 0.011), look.rain), extra: V4(t, 0.0022, 0, 9))
            shared.drawFall(e, cam: &cam, u: &u, count: 3500)
        }
        if look.snow > 0.01 {
            var u = FallU(box: box, vel: V4(windV * 0.5 + V3(0, -0.7, 0), 0),
                          col: V4(lightC * 1.6 + V3(0.02, 0.02, 0.025), look.snow), extra: V4(t, 0.012, 0.25, 9))
            shared.drawFall(e, cam: &cam, u: &u, count: 3000)
        }
        if look.petals > 0.01 {
            let pc = sn.blossomCol * 0.6
            var u = FallU(box: box, vel: V4(windV * 0.9 + V3(0, -0.45, 0), 1),
                          col: V4(pc * lightC * 2.2, look.petals * 0.6), extra: V4(t, 0.014, 0.35, 9))
            shared.drawFall(e, cam: &cam, u: &u, count: 500)
        }
        if look.leaves > 0.01 {
            var u = FallU(box: box, vel: V4(windV * 1.1 + V3(0, -0.6, 0), 2),
                          col: V4(V3(0.42, 0.16, 0.04) * lightC * 2.6, look.leaves * 0.9), extra: V4(t, 0.035, 0.5, 9))
            shared.drawFall(e, cam: &cam, u: &u, count: 420)
        }
    }

    private func meadowHaze(_ ck: Clock, _ night: Float) -> V3 {
        let lit = blend(ck, dusk: V3(0.42, 0.22, 0.2), dawn: V3(0.38, 0.3, 0.32), day: V3(0.42, 0.44, 0.47), night: V3(0.03, 0.04, 0.07))
        let dark = V3(0.02, 0.025, 0.05)
        return lit + (dark - lit) * night
    }

    // ------------------------------------------------------------------ moments
    private struct FoxU { var base = V4(), right = V4(), ahead = V4(), anim = V4() }

    /// The fox comes out of the deep grass on the left, stops for a few seconds with its head up, then turns and trots away
    /// over the brow. The grass reaches to the middle of its body.
    private func fox(_ p: Float, fade: Float, fwd: V3) -> FoxU? {
        func spot(_ ang: Float, _ d: Float) -> V2 { V2(sinf(ang) * d, -cosf(ang) * d) }
        let A = spot(-0.66, 9.0), B = spot(-0.47, 9.6), C = spot(-0.40, 19)
        let len1 = simd_distance(A, B), len2 = simd_distance(B, C)
        let come = simd_normalize(B - A), go = simd_normalize(C - B)
        var xz = B, walk: Float = 0, dist = len1, heading = come               // dist: metres walked, drives the gait
        if p < 0.3 {
            // steady walk, slowing to a stop
            let u = p / 0.3
            let f = (u < 0.6 ? u : 0.6 + (u - 0.6) - (u - 0.6) * (u - 0.6) / 0.8) / 0.8
            xz = A + (B - A) * f
            walk = u < 0.6 ? 1 : 1 - (u - 0.6) / 0.4
            dist = f * len1
        } else if p >= 0.58 {
            // round it goes on the spot, and off
            let u = (p - 0.58) / 0.42, turn = smooth(0, 0.16, u)
            heading = simd_normalize(come + (go - come) * turn)
            let f = (u < 0.2 ? u * u / 0.4 : 0.1 + (u - 0.2)) / 0.9
            xz = B + (C - B) * f
            walk = min(1, u / 0.12)
            dist = len1 + f * len2 + 0.25 * turn
        }
        let headUp = smooth(0.30, 0.37, p) * (1 - smooth(0.52, 0.60, p))
        let alpha = smooth(0, 0.05, p) * (1 - smooth(0.90, 1, p)) * fade
        if alpha < 0.01 { return nil }
        var r = simd_normalize(simd_cross(V3(fwd.x, 0, fwd.z), V3(0, 1, 0)))
        if !r.x.isFinite { r = V3(1, 0, 0) }
        return FoxU(base: V4(xz.x, MeadowWorld.height(xz.x, xz.y) - 0.075, xz.y, 1.0), right: V4(r, 0), ahead: V4(heading.x, 0, heading.y, 0),
                    anim: V4(dist / 0.42 * 2 * .pi, walk, headUp, alpha))
    }
    private func drawFox(_ e: MTLRenderCommandEncoder, _ fox: FoxU, cam: inout Cam, rig: inout LightRig) {
        var u = fox
        e.setRenderPipelineState(foxPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<FoxU>.stride, index: 2)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<FoxU>.stride, index: 2)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    /// A few fireflies drift in out of the grass; one settles on Claude's head for a while and one
    /// on its hand, glowing softly, then they lift off again.
    private func visitingFireflies(_ p: Float, fade: Float) -> [MeadowMote] {
        let rot = rotY(0.1)
        let top = seat + V3(0, 0.375, 0)
        var pts: [MeadowMote] = []
        let env = smooth(0, 0.08, p) * (1 - smooth(0.9, 1, p)) * fade
        for i in 0..<5 {
            let fi = Float(i)
            let h1 = hash2i(Int32(i), 901), h2 = hash2i(Int32(i), 902), h3 = hash2i(Int32(i), 903)
            let start = seat + V3(-1.3 + 2.4 * h1, 0.15 + 0.5 * h2, 0.2 + 1.3 * h3)
            var pos: V3
            var glow: Float
            var size: Float = 0.02
            if i < 2 {
                let rest4 = rot * (i == 0 ? V4(-0.15, 0.014, 0.08, 0) : V4(0.335, -0.155, 0.04, 0))
                let rest = top + V3(rest4.x, rest4.y, rest4.z)
                let away = rest + V3(-0.6 + 1.4 * h2, 1.2 + 0.4 * h1, 0.4)
                let inP = ease(clamp01(p / (0.26 + 0.04 * fi)))
                let outP = ease(clamp01((p - 0.8 - 0.03 * fi) / 0.2))
                let wig = (1 - inP) * 0.12
                pos = start + (rest - start) * inP + (away - rest) * outP
                pos += V3(sinf(t * 1.3 + fi) * wig, sinf(t * 1.7 + fi * 2) * wig, cosf(t * 1.1 + fi) * wig)
                let resting = smooth(0.25, 0.32, p) * (1 - outP)
                let blink = powf(max(0, sinf(t * 0.9 + fi * 2.4)), 4) + 0.05
                glow = blink + (1.5 + 0.45 * sinf(t * 1.2 + fi * 3) - blink) * resting
                size = 0.02 + 0.012 * resting
            } else {
                let c = seat + V3(0.1, 0.45, 0.35)
                let ang = t * (0.22 + 0.05 * fi) + fi * 2.1
                let orbit = c + V3(cosf(ang) * (0.55 + 0.2 * h1), 0.18 * sinf(t * 0.4 + fi), sinf(ang * 0.8) * 0.45)
                let k = ease(clamp01(p / 0.3))
                pos = start + (orbit - start) * k
                glow = powf(max(0, sinf(t * (0.7 + 0.3 * h2) + fi * 1.9)), 3) * 1.3 + 0.04
            }
            pts.append(MeadowMote(at: V4(pos, size * 3.6), look: V4(5, h1, glow * env * 0.8, 0)))
        }
        return pts
    }

    /// It likes to sit on its stone, its feet out in front of it: to nap, to lean back and look at the sky, or just to take in the view. It gets up
    /// to greet you, to visit a window and when it is time to go. Returns the pose and how far it has sat down, 0…1.
    private func settled(_ p: Pose, standing s: Pose) -> (Pose, Float) {
        let w = shared.world, (a, k) = plan.at(t), called = w.perch.busy || w.travelling
        if called || w.greet > 0.02 { upSince = t }
        stance.sit((t < upSince || t > upSince + 3) && (plan.sits(t) || w.doze > 0.4 || (k > 0.02 && (a == .nap || a == .recline))), t: t, hurry: called)
        let u = stance.low
        guard u > 0 else { return (p, 0) }
        var q = p
        let low = smooth(0, 1, u), lean = clamp01((s.pitch - p.pitch - 0.05) / 0.30)
        // tipped back over the rear edge of its body; on the way down or up it bends forward, and it gives a little as it touches down
        q.pitch = s.pitch + (p.pitch - s.pitch) * (1 - 0.62 * lean) * low - 0.035 * low + 0.11 * sinf(.pi * u)
        q.roll *= 1 - 0.6 * low
        q.stretch += 0.007 * sinf(t * 1.35) * low - 0.06 * sinf(.pi * clamp01((u - 0.72) / 0.28))
        // the highest stone under it carries it; the moss gives a little
        var g: Float = -10
        for x in -2...2 { for z in -1...1 { g = max(g, rock.ground(V2(seat.x + Float(x) * 0.11, seat.z + Float(z) * 0.12)).h) } }
        q.pos += (V3(seat.x, g - 0.012 + 0.30 * p.scale * sinf(max(0, -q.pitch)), seat.z) - q.pos) * low
        return (q, low)
    }

    private func mascotPose(rise: Float, lookUp: Float, peek: Float = 0) -> Pose {
        var p = Pose()
        p.scale = 0.56
        p.pos = seat + V3(0, rise, 0)
        p.yaw = 0.1 + sinf(t * 0.05) * 0.06
        p.pitch = sinf(t * 0.8) * 0.012
        p.open = eyeOpen(t)
        // look around now and then; look up at the sky when it's time to leave
        let glance = smooth(0.6, 0.9, sinf(t * 0.09)) - smooth(0.6, 0.9, sinf(t * 0.07 + 2))
        p.look = V2(glance * 0.8 + sinf(t * 0.21) * 0.15, 0.1 + 0.15 * sinf(t * 0.13))
        p.look = p.look + (V2(0, 1) - p.look) * lookUp
        // fireflies resting on its head: it peeks up at them
        p.look = p.look + (V2(0.05, 0.75) - p.look) * peek * (1 - lookUp)
        let floating = clamp01(rise / 2)
        // It stands on the stone: its weight goes slowly from one side to the other, and the body rises a little with every breath, over feet that
        // stay where they are (see Stance). Off the ground the legs dangle.
        let sway = (0.011 * sinf(t * 0.31) + 0.005 * sinf(t * 0.83 + 1)) * (1 - floating)
        p.pos += V3(sway, 0.0020 * sinf(t * 1.35) * (1 - floating) - abs(sway) * 0.15, 0.005 * sinf(t * 0.23 + 2) * (1 - floating))
        p.roll = -sway * 1.3
        for i in 0..<4 {
            let fi = Float(i)
            p.legPitch[i] = 0.15 * sinf(t * 1.6 + fi * 1.9) * floating
            p.legSwing[i] = (fi < 1.5 ? -1 : 1) * 0.06 * floating
        }
        if rise > 0.01 {
            p.roll = sinf(t * 0.6) * 0.12 * floating
            p.yaw += sinf(t * 0.3) * 0.3 * floating
        }
        return p
    }
}
