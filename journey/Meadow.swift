// Claude Journey — stop 1: a tall-grass meadow at sunset. The mascot sits on a boulder, facing us,
// lit from behind by the low sun. Leaving: it floats up into the darkening sky. Arriving: it drifts back down.
import Foundation
import Metal
import simd

struct GInst { var posH: V4; var shape: V4; var look: V4 }
struct TVert { var pos: V4; var nrm: V4 }

enum MeadowWorld {
    static let eyeHeight: Float = 1.0
    static let rockXZ = V2(-1.0, -4.3)
    static let sunDir = simd_normalize(V3(0.30, 0.04, -1))
    static let wind = simd_normalize(V2(1, 0.25))

    static func height(_ x: Float, _ z: Float) -> Float {
        let a = 0.10 * sinf(x * 0.21 + 0.7) * sinf(z * 0.17 + 0.3)
        let b = 0.32 * (fbm(x * 0.045 + 10, z * 0.045 + 3, 3) - 0.5)
        return a + b
    }
    static var eye: V3 { V3(0, height(0, 0) + eyeHeight, 0) }
}

final class MeadowStop: Stop {
    let name = "The Meadow"
    let arrives = Channel.sky
    let leaves = Channel.up
    private let gpu: GPU
    private let shared: SharedObjects
    private let skyPSO, terrainPSO, grassPSO, grassOpaquePSO, foxPSO, starPSO: MTLRenderPipelineState
    private let terrainVB, terrainIB, grassVB, fliesVB, dustVB: MTLBuffer
    private let terrainCount, fliesCount, dustCount: Int
    /// level-of-detail groups: blade mesh (vb, ib, index count) + instance range
    private var lods: [(vb: MTLBuffer, ib: MTLBuffer, n: Int, first: Int, count: Int, soft: Bool)] = []
    private let rock: RockMesh
    private let rockModel: M4
    private let rockTop: Float
    private let seat: V3
    private var t: Float = 40
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()
    private var trainClock: Float = 0
    /// the physical sky (Atmos.swift) and this frame's settings for it
    private let atmos: Atmosphere
    private let vclouds: VClouds?
    private var sky = AtmosS()

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        skyPSO = try gpu.pso("fsq_vs", "meadow_sky_fs")
        atmos = try Atmosphere(gpu: gpu)
        vclouds = shared.cloudNoise.flatMap { try? VClouds(gpu: gpu, noise: $0) }
        terrainPSO = try gpu.pso("terrain_vs", "terrain_fs")
        grassPSO = try gpu.pso("grass_vs", "grass_fs", alphaToCoverage: true)
        grassOpaquePSO = try gpu.pso("grass_vs", "grass_fs")
        foxPSO = try gpu.pso("meadow_fox_vs", "meadow_fox_fs", alphaToCoverage: true)
        starPSO = try gpu.pso("meadow_star_vs", "meadow_star_fs", alphaToCoverage: true)

        // boulder: flattened on top so the mascot has somewhere to sit
        rock = buildRockMesh(gpu: gpu, subdiv: 5, seed: 3.7, rough: 0.5) { p in
            var q = p
            if q.y > 0.5 { q.y = 0.5 + (q.y - 0.5) * 0.3 }
            return q
        }
        let rx = MeadowWorld.rockXZ
        let gy = MeadowWorld.height(rx.x, rx.y)
        rockModel = translation(V3(rx.x, gy + 0.1, rx.y)) * rotY(0.5) * scaling(V3(0.8, 0.66, 0.7))
        var top: Float = -10
        for v in rock.verts where abs(v.pos.x) < 0.25 && abs(v.pos.z) < 0.25 {
            top = max(top, (rockModel * V4(v.pos.x, v.pos.y, v.pos.z, 1)).y)
        }
        rockTop = top
        seat = V3(rx.x + 0.04, top + 0.03, rx.y + 0.3)

        let terrain = MeadowStop.buildTerrain()
        terrainVB = gpu.buf(terrain.0); terrainIB = gpu.buf(terrain.1); terrainCount = terrain.1.count
        let eye = MeadowWorld.eye
        func dist(_ g: GInst) -> Float { simd_distance(V3(g.posH.x, g.posH.y, g.posH.z), eye) }
        let all = MeadowStop.buildGrass(count: quality.blades, seat: seat).sorted { dist($0) < dist($1) }
        // opaque blades (hidden-surface removal works) by distance band, then the soft ones:
        // out-of-focus blades right in front of the lens and the fluffy seed heads
        let soft = all.filter { dist($0) < 1.8 || $0.shape.w == 1 }
        let solid = all.filter { !(dist($0) < 1.8 || $0.shape.w == 1) }
        let grass = solid + soft
        grassVB = gpu.buf(grass)
        var start = 0
        for (segs, maxD) in [(8, Float(5)), (5, Float(15)), (3, Float(1000))] {
            var end = start
            while end < solid.count && dist(solid[end]) < maxD { end += 1 }
            let b = MeadowStop.buildBlade(segs)
            lods.append((gpu.buf(b.0), gpu.buf(b.1), b.1.count, start, end - start, false))
            start = end
        }
        let b8 = MeadowStop.buildBlade(8)
        lods.append((gpu.buf(b8.0), gpu.buf(b8.1), b8.1.count, solid.count, soft.count, true))
        let pts = MeadowStop.buildPoints()
        let flies = Array(pts.prefix(70)), dust = Array(pts.dropFirst(70))
        fliesVB = gpu.buf(flies); fliesCount = flies.count
        dustVB = gpu.buf(dust); dustCount = dust.count
    }

    func step(dt: Float) { t += dt; trainClock += dt }

    // ------------------------------------------------------------------ this visit
    /// What this visit's meadow is like: the breeze, the camera's angle, the weather (a grey drizzly
    /// day, a misty one, snow falling in a cold winter) and what is drifting down from the sky.
    private struct Look {
        var wind: Float = 0.55, gust: Float = 0.22, yaw: Float = 0
        var overcast: Float = 0, rain: Float = 0, mist: Float = 0
        var snow: Float = 0, petals: Float = 0, leaves: Float = 0
    }
    private var look = Look()
    private struct MeadowS { var a = V4(); var b = V4(); var c = V4() }

    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.recline, .nap, .hum, .curious])
        var l = Look()
        let s = shared.world.season
        if visit.seed != 0 {
            t = 40 + visit.r(1) * 1500
            trainClock = visit.r(2) * 420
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

    // ------------------------------------------------------------------ geometry
    static func buildTerrain() -> ([TVert], [UInt32]) {
        let cols = 240, rows = 150
        var v: [TVert] = []
        for j in 0..<rows {
            let s = Float(j) / Float(rows - 1)
            let z: Float = 4 - 190 * powf(s, 2.2)
            for i in 0..<cols {
                let u = Float(i) / Float(cols - 1) * 2 - 1
                let x = u * (10 + (4 - z) * 1.5)
                let y = MeadowWorld.height(x, z)
                let e: Float = 0.05
                let nx = MeadowWorld.height(x - e, z) - MeadowWorld.height(x + e, z)
                let nz = MeadowWorld.height(x, z - e) - MeadowWorld.height(x, z + e)
                v.append(TVert(pos: V4(x, y, z, 1), nrm: V4(simd_normalize(V3(nx, 2 * e, nz)), 0)))
            }
        }
        var idx: [UInt32] = []
        for j in 0..<(rows - 1) {
            for i in 0..<(cols - 1) {
                let a = UInt32(j * cols + i), b = a + 1, c = a + UInt32(cols), d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
        return (v, idx)
    }

    static func buildBlade(_ seg: Int) -> ([V2], [UInt16]) {
        var v: [V2] = []
        for i in 0..<seg {
            let y = Float(i) / Float(seg)
            v.append(V2(-0.5, y)); v.append(V2(0.5, y))
        }
        v.append(V2(0, 1))
        var idx: [UInt16] = []
        for i in 0..<(seg - 1) {
            let a = UInt16(i * 2)
            idx += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
        }
        let l = UInt16((seg - 1) * 2)
        idx += [l, l + 1, UInt16(seg * 2)]
        return (v, idx)
    }

    /// Grass grows in clumps, denser per screen area near the camera. Blades in front of the mascot
    /// are kept short enough that they never cover it.
    static func buildGrass(count: Int, seat: V3) -> [GInst] {
        var rng = Rng(0xA11CE)
        var out: [GInst] = []
        out.reserveCapacity(count)
        let eye = MeadowWorld.eye
        let rx = MeadowWorld.rockXZ
        let mDepth = eye.z - seat.z
        let legBottom = seat.y - 0.16
        let halfW: Float = 0.8
        var guardN = 0
        while out.count < count && guardN < count * 4 {
            guardN += 1
            let d: Float = 0.9 + 44 * powf(rng.next(), 1.2)
            let a = (rng.next() * 2 - 1) * 0.7
            let cx = sinf(a) * d, cz = eye.z - cosf(a) * d
            let n = 5 + Int(rng.next() * 13)
            let cr: Float = 0.05 + 0.13 * rng.next()
            let tall = fbm(cx * 0.22 + 3, cz * 0.22, 3)
            let clumpH: Float = 0.38 + 0.62 * smooth(0.3, 0.72, tall)
            let dryZone = smooth(0.55, 0.78, fbm(cx * 0.11 + 9, cz * 0.11 + 2, 3))
            let seedZone = smooth(0.42, 0.7, fbm(cx * 0.18 + 5, cz * 0.18 + 11, 3))
            for _ in 0..<n {
                let ang = rng.next() * 2 * .pi
                let rr = cr * sqrtf(-2 * logf(max(rng.next(), 1e-4))) * 0.6
                let x = cx + cosf(ang) * rr, z = cz + sinf(ang) * rr
                if z > eye.z - 0.55 { continue }
                let dx = (x - rx.x) / 0.82, dz = (z - rx.y) / 0.74
                if dx * dx + dz * dz < 0.8 { continue }
                var h = clumpH * (0.55 + 0.6 * rng.next())
                let r = rng.next()
                var type: Float = 0
                if r < 0.02 + 0.06 * seedZone { type = 1; h *= 1.22 } else if r < 0.06 + 0.16 * dryZone { type = 2 }
                let gy = MeadowWorld.height(x, z)
                let depth = eye.z - z
                if depth < mDepth + 0.35 {
                    let centre = seat.x / mDepth * depth
                    let reach = halfW * depth / mDepth + h * 0.65
                    if abs(x - centre) < reach {
                        let maxTip = eye.y + depth * ((legBottom - eye.y) / mDepth)
                        h = min(h, max(0.04, (maxTip - gy) * 0.72))
                    }
                }
                let dist = sqrtf(x * x + depth * depth)
                var width: Float = (type == 2 ? 0.0045 : 0.0055) + 0.0065 * rng.next()
                width *= min(1.7, max(1, dist / 14))
                out.append(GInst(posH: V4(x, gy, z, h),
                                 shape: V4(width, rng.next() * 2 * .pi, (rng.next() - 0.3) * 0.55, type),
                                 look: V4(rng.next(), dryZone, rng.next(), 0)))
                if out.count >= count { break }
            }
        }
        return out
    }

    static func buildPoints() -> [PtI] {
        var rng = Rng(77)
        var p: [PtI] = []
        for _ in 0..<70 {
            let x = rng.range(-6, 5), z = rng.range(-16, -1.8)
            let y = MeadowWorld.height(x, z) + rng.range(0.25, 1.3)
            p.append(PtI(pos: V4(x, y, z, 0.022), col: V4(0.9, 1.0, 0.38, 0) * 5 + V4(0, 0, 0, 0)))
        }
        for _ in 0..<380 {
            p.append(PtI(pos: V4(rng.range(-4, 4), rng.range(0.3, 2.9), -rng.range(0.8, 9.3), 0.0045), col: V4(1.0, 0.82, 0.58, 1)))
        }
        return p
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
    private static let moonDir = simd_normalize(V3(-0.12, 0.232, -0.98))   // = MEADOW_MOON in the shader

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

    /// The camera only sways a few centimetres over a minute or more (well under a tenth of a pixel a frame).
    var temporalAA: Bool { true }

    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        let f = skyFrame(clock())
        _ = atmos.prepareSun(f.sun, aerosol: f.aerosol)
        atmos.update(cmd, sun: f.sun, aerosol: f.aerosol, look: f.look)
        sky = atmos.frame
        if VClouds.enabled, let vc = vclouds {
            let v = view(size, phase)
            var l = VClouds.Look()
            l.light = v.sd
            l.coverage = 0.52 + 0.45 * look.overcast
            l.wind = simd_normalize(V2(0.96, 0.27))
            l.speed = 7 + 6 * look.wind
            vc.render(cmd, size: size, cam: v.cam, look: l)
        }
    }

    // ------------------------------------------------------------------ frame
    /// The camera and key light for this frame (the cloud pass in the prepass and the main pass share it).
    private struct View {
        var cam: Cam; var ck: Clock; var night: Float; var pitch: Float; var rise: Float; var fade: Float
        var lookUp: Float; var moments: Float; var fwd: V3; var sd: V3; var keyLight: V3; var dayK: Float; var oc: Float
        var eye: V3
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
            night = ease(l / 0.62)
            pitch += ease((l - 0.05) / 0.62) * 1.15
            lookUp = ease(l / 0.1)
            // the camera follows the mascot up into the sky, then it shoots off into the stars
            let mDist = simd_distance(V2(seat.x, seat.z), V2(MeadowWorld.eye.x, MeadowWorld.eye.z))
            let follow = max(0, tanf(pitch) * mDist + MeadowWorld.eye.y - seat.y - 0.25) * ease((l - 0.06) / 0.2)
            rise = follow + powf(clamp01((l - 0.56) / 0.2), 2.5) * 45
            fade = 1 - smooth(0.64, 0.76, l)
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
        return View(cam: cam, ck: ck, night: night, pitch: pitch, rise: rise, fade: fade, lookUp: lookUp, moments: moments,
                    fwd: fwd, sd: sd, keyLight: keyLight, dayK: dayK, oc: oc, eye: eye)
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        let v = view(size, phase)
        var cam = v.cam
        let ck = v.ck, night = v.night, rise = v.rise, fade = v.fade, lookUp = v.lookUp, moments = v.moments
        let fwd = v.fwd, sd = v.sd, keyLight = v.keyLight, dayK = v.dayK, oc = v.oc, eye = v.eye
        _ = v.pitch

        // rare moments
        let w = shared.world
        let birdsP: Float? = ck.night < 0.6 && moments > 0.5 ? w.moment("meadow.birds", t: t, every: 360, lasts: 40, chance: 0.5, salt: 12) : nil
        let foxP: Float? = moments > 0 ? w.moment("meadow.fox", t: t, every: 420, lasts: 24, chance: 0.5, salt: 11) : nil
        let fliesP: Float? = ck.day < 0.3 && moments > 0 ? w.moment("meadow.fireflies", t: t, every: 480, lasts: 36, chance: 0.55, salt: 13) : nil
        let meteorsP: Float? = ck.day < 0.2 && moments > 0.5 ? w.moment("meadow.meteors", t: t, every: 3600, lasts: 70, chance: 0, salt: 14) : nil

        cam.p0 = V4(MeadowWorld.wind.x, MeadowWorld.wind.y, look.wind, look.gust)
        cam.p1 = V4(MeadowWorld.rockXZ.x, rockTop, MeadowWorld.rockXZ.y, 1.0)
        let trainCycle: Float = 420
        let tp = (trainClock.truncatingRemainder(dividingBy: trainCycle)) / 70
        cam.p2 = V4(0.014 * (1 + 0.8 * oc), tp <= 1 ? tp : -1, meteorsP.map { 2 + $0 } ?? birdsP ?? -1, min(1, max(ck.mist, look.mist)))
        cam.p3 = V4(ck.day, ck.night, ck.dawn, ck.sunElev)

        let amb = blend(ck, dusk: V3(0.11, 0.095, 0.17), dawn: V3(0.11, 0.11, 0.17), day: V3(0.24, 0.26, 0.30), night: V3(0.03, 0.04, 0.078))
        let ambTop = V4(amb, 0) * (0.25 + 0.75 * (1 - night)) + V4(0.01, 0.015, 0.03, 0) * night
        let ambB = blend(ck, dusk: V3(0.035, 0.025, 0.015), dawn: V3(0.03, 0.025, 0.02), day: V3(0.07, 0.07, 0.05), night: V3(0.004, 0.005, 0.008))
        let key = blend(ck, dusk: V3(0.8, 0.62, 0.62), dawn: V3(0.78, 0.66, 0.66), day: V3(0.95, 0.92, 0.88), night: V3(0.30, 0.34, 0.5))
        let rimC = blend(ck, dusk: V3(2.6, 1.15, 0.5), dawn: V3(2.0, 1.2, 0.75), day: V3(0.9, 0.85, 0.75), night: V3(0.55, 0.65, 0.95)) * (1 - 0.7 * oc)
        var rig = LightRig(keyDir: V4(simd_normalize(V3(-0.5, 0.5, 0.8)), 0), keyCol: V4(key, 0) * (0.35 + 0.65 * (1 - night)),
                           rimDir: V4(sd, 0), rimCol: V4(rimC, 0) * dayK,
                           ambTop: ambTop, ambBot: V4(ambB, 0) * (1 - night),
                           fog: V4(meadowHaze(ck, night) * 0.5, 0.014))

        // ---- opaque: terrain, boulder, mascot
        atmos.bind(e)
        if let vc = vclouds { vc.bind(e) } else { e.setFragmentTexture(shared.blank, index: VClouds.texIndex) }
        e.setCullMode(.none)
        e.setRenderPipelineState(terrainPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBuffer(terrainVB, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        let sn = shared.world.season
        var ms = MeadowS(a: V4(sn.lush, sn.dry, sn.snow, oc), b: V4(sn.blossom, sn.blossomCol.x, sn.blossomCol.y, sn.blossomCol.z),
                         c: V4(sn.bare, sn.haze, 0, 0))
        e.setFragmentBytes(&ms, length: MemoryLayout<MeadowS>.stride, index: 4)
        e.drawIndexedPrimitives(type: .triangle, indexCount: terrainCount, indexType: .uint32, indexBuffer: terrainIB, indexBufferOffset: 0)

        let settle = fliesP.map { smooth(0.22, 0.32, $0) * (1 - smooth(0.76, 0.84, $0)) } ?? 0
        var pose = mascotPose(rise: rise, lookUp: lookUp, peek: settle * moments)
        pose.fade = fade
        var ru = RockU(model: rockModel, contact: V4(seat.x, seat.y, seat.z, rise > 0.3 ? 0 : 0.42), params: V4(1, 1, 1.0, 1.3))
        shared.drawRock(e, mesh: rock, cam: &cam, u: &ru, rig: &rig)
        if fade > 0.01 { shared.drawMascot(e, cam: &cam, pose: shared.activity(pose, plan: plan, t: t), rig: &rig) }

        // ---- a few grown trees standing in the meadow: a big broadleaf and a tall one on the left, a rain tree
        // out toward the sunset, a small one far off
        if let tr = shared.trees {
            func at(_ x: Float, _ z: Float) -> V3 { V3(x, MeadowWorld.height(x, z) - 0.1, z) }
            let list: [TreeRenderer.Tree] = [
                .init(type: 0, variant: 0, pos: at(-26, -42), height: 11, yaw: 0.6, phase: 0.3, fade: 1),
                .init(type: 1, variant: 1, pos: at(-35, -61), height: 12.5, yaw: 2.1, phase: 1.7, fade: 1),
                .init(type: 2, variant: 0, pos: at(25, -96), height: 9.5, yaw: 4.0, phase: 2.9, fade: 1),
                .init(type: 0, variant: 1, pos: at(44, -132), height: 8, yaw: 1.2, phase: 4.1, fade: 1),
            ]
            var u = TreeU()
            u.sunDir = V4(sd, 1 - ck.night)
            u.sunCol = V4(keyLight * dayK * 0.55, 1.1 * (1 - 0.6 * ck.day))
            u.ambTop = V4(V3(ambTop.x, ambTop.y, ambTop.z) * 1.1, sky.sun.w * 0.5)
            u.ambBot = V4(ambB * (1 - night), 0)
            u.haze = V4(meadowHaze(ck, night) * 0.5, cam.p2.x * 0.55)
            u.wind = V4(MeadowWorld.wind.x, MeadowWorld.wind.y, min(1, look.wind * 1.2), t)
            u.season = V4(sn.leaves, sn.bare, sn.blossom, sn.snow)
            u.bloom = V4(sn.blossomCol, 0)
            u.grass = V4(0, 0, 0.12 + 0.45 * max(ck.mist, look.mist), 0)
            tr.draw(e, gpu: gpu, cam: &cam, trees: list, u: &u)
        }

        let skip = ProcessInfo.processInfo.environment["JOURNEY_SKIP"] ?? ""
        // ---- grass (alpha to coverage)
        if !skip.contains("grass") {
        e.setRenderPipelineState(grassPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        e.setFragmentBytes(&ms, length: MemoryLayout<MeadowS>.stride, index: 4)
        for l in lods where l.count > 0 {
            e.setRenderPipelineState(l.soft ? grassPSO : grassOpaquePSO)
            e.setVertexBuffer(l.vb, offset: 0, index: 0)
            e.setVertexBuffer(grassVB, offset: l.first * MemoryLayout<GInst>.stride, index: 4)
            e.drawIndexedPrimitives(type: .triangle, indexCount: l.n, indexType: .uint16, indexBuffer: l.ib,
                                    indexBufferOffset: 0, instanceCount: l.count)
        }
        }

        // ---- a fox trotting through the far grass, now and then
        if let fp = foxP { drawFox(e, p: fp, fade: moments, fwd: fwd, cam: &cam, rig: &rig) }

        // ---- the Christmas season in Kerala: a paper star lantern glowing on a bamboo pole
        if sn.lanterns > 0.01 { drawStar(e, ck: ck, fwd: fwd, cam: &cam, rig: &rig) }

        // ---- sky behind everything
        if !skip.contains("sky") {
        e.setRenderPipelineState(skyPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }

        // ---- fireflies (more at night, none by day) and sunlit dust
        let flyLevel = ck.dusk * (ck.dawn > 0.5 ? 0.15 : 0.5) + ck.night
        var pc = cam
        pc.sunDir.w = max(-0.25 + 0.5 * flyLevel, night * (1 - ck.day))
        shared.drawPoints(e, buffer: fliesVB, count: fliesCount, cam: &pc)
        let dustLevel = ck.dusk * (ck.dawn > 0.5 ? 0.8 : 1) + ck.day * 0.4
        pc.sunDir.w = 1 - dustLevel * (1 - night)
        if dustLevel * (1 - night) > 0.01 { shared.drawPoints(e, buffer: dustVB, count: dustCount, cam: &pc) }
        if let fp = fliesP { drawVisitingFireflies(e, p: fp, fade: moments, cam: &cam) }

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

    private struct StarU { var base: V4; var right: V4; var info: V4 }
    /// The paper star stands to the left in the middle distance, glowing more as the light goes.
    private func drawStar(_ e: MTLRenderCommandEncoder, ck: Clock, fwd: V3, cam: inout Cam, rig: inout LightRig) {
        let xz = V2(-3.3, -8.6)
        let gy = MeadowWorld.height(xz.x, xz.y)
        var r = simd_normalize(simd_cross(V3(fwd.x, 0, fwd.z), V3(0, 1, 0)))
        if !r.x.isFinite { r = V3(1, 0, 0) }
        let glow = 0.18 + 1.1 * (ck.night + 0.6 * ck.dusk)
        var u = StarU(base: V4(xz.x, gy - 0.05, xz.y, 0), right: V4(r, 0), info: V4(glow, 1.3, 1, 0))
        e.setRenderPipelineState(starPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<StarU>.stride, index: 2)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<StarU>.stride, index: 2)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func meadowHaze(_ ck: Clock, _ night: Float) -> V3 {
        let lit = blend(ck, dusk: V3(0.42, 0.22, 0.2), dawn: V3(0.38, 0.3, 0.32), day: V3(0.42, 0.44, 0.47), night: V3(0.03, 0.04, 0.07))
        let dark = V3(0.02, 0.025, 0.05)
        return lit + (dark - lit) * night
    }

    // ------------------------------------------------------------------ moments
    private struct FoxU { var base: V4; var right: V4; var anim: V4 }

    /// The fox steps out of the grass at the left edge, stops in the open patch left of Claude with its
    /// head up for a few seconds, then trots on and away into the deeper meadow (the grass there is low
    /// enough to see it).
    private func drawFox(_ e: MTLRenderCommandEncoder, p: Float, fade: Float, fwd: V3, cam: inout Cam, rig: inout LightRig) {
        func spot(_ ang: Float, _ d: Float) -> V2 { V2(sinf(ang) * d, -cosf(ang) * d) }
        let A = spot(-0.8, 7.3), B = spot(-0.5, 7.8), C = spot(-0.42, 15.5)
        let len1 = simd_distance(A, B), len2 = simd_distance(B, C)
        var xz: V2
        var walk: Float
        var dist: Float               // metres walked, drives the gait
        if p < 0.3 {
            // steady walk, slowing to a stop
            let u = p / 0.3
            let f = (u < 0.6 ? u : 0.6 + (u - 0.6) - (u - 0.6) * (u - 0.6) / 0.8) / 0.8
            xz = A + (B - A) * f
            walk = u < 0.6 ? 1 : 1 - (u - 0.6) / 0.4
            dist = f * len1
        } else if p < 0.62 {
            xz = B
            walk = 0
            dist = len1
        } else {
            let u = (p - 0.62) / 0.38
            let f = (u < 0.2 ? u * u / 0.4 : 0.1 + (u - 0.2)) / 0.9
            xz = B + (C - B) * f
            walk = min(1, u / 0.2)
            dist = len1 + f * len2
        }
        let headUp = smooth(0.33, 0.4, p) * (1 - smooth(0.52, 0.58, p))
        let facing: Float = 1
        let alpha = smooth(0, 0.04, p) * (1 - smooth(0.9, 1, p)) * fade
        if alpha < 0.01 { return }
        let gy = MeadowWorld.height(xz.x, xz.y)
        var r = simd_normalize(simd_cross(V3(fwd.x, 0, fwd.z), V3(0, 1, 0)))
        if !r.x.isFinite { r = V3(1, 0, 0) }
        var u = FoxU(base: V4(xz.x, gy - 0.01, xz.y, 1.1), right: V4(r, facing),
                     anim: V4(dist / 0.42 * 2 * .pi, walk, headUp, alpha))
        e.setRenderPipelineState(foxPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<FoxU>.stride, index: 2)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<FoxU>.stride, index: 2)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    /// A few fireflies drift in out of the grass; two settle on Claude's head for a while, glowing
    /// softly, then lift off again.
    private func drawVisitingFireflies(_ e: MTLRenderCommandEncoder, p: Float, fade: Float, cam: inout Cam) {
        let rot = rotY(0.1)
        let top = seat + V3(0, 0.375, 0)
        var pts: [PtI] = []
        let env = smooth(0, 0.08, p) * (1 - smooth(0.9, 1, p)) * fade
        for i in 0..<5 {
            let fi = Float(i)
            let h1 = hash2i(Int32(i), 901), h2 = hash2i(Int32(i), 902), h3 = hash2i(Int32(i), 903)
            let start = seat + V3(-1.3 + 2.4 * h1, 0.15 + 0.5 * h2, 0.2 + 1.3 * h3)
            var pos: V3
            var glow: Float
            var size: Float = 0.02
            if i < 2 {
                let rest4 = rot * V4(i == 0 ? -0.12 : 0.1, 0.014, i == 0 ? 0.1 : 0.06, 0)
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
            // kind 2 points drift in x by t*0.04 and wrap; pre-compensate so they sit exactly here
            let px = pos.x - 1000 - t * 0.04
            pts.append(PtI(pos: V4(px, pos.y, pos.z, size), col: V4(V3(0.9, 1.0, 0.38) * 4.2 * glow * env, 2)))
        }
        e.setRenderPipelineState(shared.ptPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&pts, length: MemoryLayout<PtI>.stride * pts.count, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: pts.count)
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
        for i in 0..<4 {
            let fi = Float(i)
            let swing = sinf(t * 1.05 + fi * 1.4) * 0.22 + sinf(t * 0.37 + fi) * 0.08
            let sitting = 0.62 + swing
            let dangle = 0.15 * sinf(t * 1.6 + fi * 1.9)
            p.legPitch[i] = sitting + (dangle - sitting) * floating
            p.legSwing[i] = (fi < 1.5 ? -1 : 1) * 0.06 * floating
        }
        if rise > 0.01 {
            p.roll = sinf(t * 0.6) * 0.12 * floating
            p.yaw += sinf(t * 0.3) * 0.3 * floating
        }
        return p
    }
}
