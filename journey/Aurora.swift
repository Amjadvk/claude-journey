// Clawper — Aurora Lake. Polar night on a still lake in the far north: Claude sits in a small wooden boat under a lantern,
// and a river of green light comes up from behind the fells, folds and goes out over its head. Snowy hills, a dark forest, a
// cabin with one warm window, and the lake that holds it all a second time. The stars, planets, Milky Way and the moon are the real
// ones of this minute. It is always night here, whatever the clock says.
// Arriving (from darkness): eyes getting used to the dark; the lights first, then the rest.
// Leaving (to a starry sky): the camera tilts up along the lights, which fade, to the dark stars.
// AuroraLights.swift the lights, AuroraLand.swift the land, AuroraBoat.swift the boat; shaders 70 to 74.
import Metal
import simd

/// The same as aurora_U in shaders/70_aurora.metal (what each part means is written there).
struct AuroraU {
    var sky = matrix_identity_float4x4
    var light = V4(), tone = V4(), moon = V4(), moonSun = V4(), moonLight = V4(), boat = V4(), lamp = V4(), sit = V4(), drift = V4(), air = V4(), smoke = V4()
}
private struct AuroraBoatU { var model: M4; var hang: M4; var info = V4() }
private struct AuroraMeteor { var from: V4; var to: V4; var look: V4 }

final class AuroraStop: Stop {
    let name = "Aurora Lake"
    let arrives = Channel.dark
    let leaves = Channel.sky
    let alwaysNight = true   // polar night: by day its stars go out over the next place's morning
    var pivot: Float { 4.3 }
    private let gpu: GPU
    private let shared: SharedObjects
    private let bgPSO, boatPSO, glowPSO, starPSO, meteorPSO, smokePSO, seatedPSO: MTLRenderPipelineState
    private let lights: AuroraLights
    private let boat: AuroraBoat
    private lazy var land = try? AuroraLand(gpu: gpu, quality: quality)
    private var ready = false
    private let quality: Quality
    private var t: Float = 30
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()
    /// the lights' own clock: faster when they dance
    private var clock: Double = 200
    private var surge: Float = 0, front: Float = 0
    /// what the bright shooting star that is falling now is drawn from (0 none)
    private var meteorSeed: Int32 = 0

    private static let boatScale: Float = 0.8
    // ---- the sky: the lake lies in the far north on your own meridian and looks south
    private static let latitude = 68.4, facing = 172.0

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        self.quality = quality
        bgPSO = try gpu.pso("fsq_vs", "aurora_bg_fs")
        boatPSO = try gpu.pso("aurora_boat_vs", "aurora_boat_fs")
        glowPSO = try gpu.pso("aurora_glow_vs", "aurora_glow_fs", blend: .additive)
        starPSO = try gpu.pso("aurora_star_vs", "star_fs", blend: .additive)
        meteorPSO = try gpu.pso("aurora_meteor_vs", "aurora_meteor_fs", blend: .additive)
        seatedPSO = try gpu.pso("aurora_mascot_vs", "mascot_fs")
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = gpu.lib.makeFunction(name: "aurora_smoke_vs")
        d.fragmentFunction = gpu.lib.makeFunction(name: "aurora_smoke_fs")
        d.colorAttachments[0].pixelFormat = GPU.hdr
        d.colorAttachments[0].isBlendingEnabled = true
        d.colorAttachments[0].sourceRGBBlendFactor = .one
        d.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        d.depthAttachmentPixelFormat = GPU.depthFmt
        d.rasterSampleCount = GPU.samples
        smokePSO = try gpu.device.makeRenderPipelineState(descriptor: d)
        lights = try AuroraLights(gpu: gpu, quality: quality)
        lights.arrange(0, flip: false, seed: 0)
        boat = AuroraBoat(gpu: gpu)
        if GPU.isGentle { _ = land; ready = true }           // built ahead of a visit: with everything
    }

    /// Each visit: another arrangement of the lights, a stronger or fainter display, the boat turned a little differently, and
    /// some nights a pink hem or more violet in the tops. The rare corona turns them deep red.
    private var strength: Float = 1, pink: Float = 0.34, violet: Float = 1, turned: Float = 0
    func prepare(_ visit: Visit) {
        if !ready { _ = land; gpu.settle(); ready = true }
        plan = ActivityPlan(seed: visit.seed, options: [.recline, .nap, .hum])
        guard visit.seed != 0 else { return }
        t = 30 + visit.r(1) * 1200
        clock = Double(visit.r(2)) * 3000
        strength = 0.80 + 0.45 * visit.r(3)
        pink = visit.r(4) < 0.35 ? 0.65 + 0.35 * visit.r(5) : 0.34
        violet = 0.65 + 0.85 * visit.r(10)
        turned = (visit.r(6) - 0.5) * 0.18
        let r = visit.r(7)
        lights.arrange(r < 0.5 ? 0 : r < 0.75 ? 1 : 2, flip: visit.r(8) < 0.25, seed: visit.r(9) * 100)
    }

    func step(dt: Float) {
        t += dt
        surge = 0; front = 0
        if let p = shared.world.moment("aurora.surge", t: t, every: 330, lasts: 26, chance: 0.6, salt: 51) { surge = smooth(0, 0.42, p) * (1 - smooth(0.66, 1, p)); front = -0.1 + 1.3 * smooth(0.02, 0.62, p) }
        if shared.world.moment("aurora.meteor", t: t, every: 420, lasts: 7, chance: 0.55, salt: 52) == nil { meteorSeed = 0 }
        else if meteorSeed == 0 { meteorSeed = 1 + Int32(t) }
        clock += Double(dt * (1 + 2.2 * surge))
        pushWater(dt)
    }

    // ------------------------------------------------------------------ what this frame is drawn with
    private struct View {
        var cam = Cam(), u = AuroraU(), mood = AuroraMood()
        var pose = Pose(), rig = LightRig(), hull: AuroraBoatU
        var stars: StarU
        var rings: [V4] = [], meteors: [AuroraMeteor] = []
        var sky: MTLTexture
        var fire: Fireworks.Air?
    }
    private var now: View?

    // ---- the fireworks at midnight between the years, fired from the far shore behind the woods; not where the icons lie on the right
    private lazy var fireInLake = try? Fireworks.Brush(gpu, format: GPU.hdr, samples: 1, depth: false)
    private lazy var fireInSky = try? Fireworks.Brush(gpu, "Lake")
    private func fireworks(shown: Float) -> Fireworks.Air? {
        guard let T = shared.world.showTime, shown > 0.01 else { return nil }
        return Fireworks.midnight(at: T, late: shared.world.encore != nil, Fireworks.Site(middle: V3(-20, 0, -720), along: V3(205, 0, -30), low: 130, high: 325, size: 1.18, shown: shown))
    }

    private func view(_ size: V2, _ phase: Phase) -> View {
        let level: Float = 0.093          // how far the camera looks up: the shore lies two fifths up the picture
        var k: Float = 1                  // overall brightness (arriving from darkness)
        var amt: Float = 1, pitch = level
        var ahead: Float = 1              // the lights show up before the rest, like eyes adjusting
        var hours = 0.0                   // the stars wheel into their places as you arrive, and on as you leave
        switch phase {
        case .idle: break
        case .arriving(let a):
            k = powf(smooth(0.05, 0.85, a), 1.4)
            ahead = smooth(-0.12, 0.42, a)
            amt = smooth(0, 0.8, a)
            pitch = mixf(0.46, level, ease(a / 0.92))
            hours = -1.6 * Double(powf(1 - ease(a), 2))
        case .leaving(let l):
            pitch = level + ease((l - 0.04) / 0.62) * 1.07
            amt = 1 - smooth(0.34, 0.72, l)
            hours = 1.2 * Double(powf(ease(l), 2))
        }
        // the lights breathe: calm minutes, brighter ones
        let breath = 0.90 + 0.13 * sinf(t * 0.047) + 0.09 * sinf(t * 0.113 + 1.7)
        let shown = amt
        amt *= breath * (1 + 0.15 * surge) * (knobs.float("AURORA") ?? strength)      // JOURNEY_AURORA: a test of the sky without (0) or with much (2) of it
        var mood = AuroraMood(strength: amt, hem: pink + 0.9 * surge, violet: violet + 0.7 * surge, front: front, wave: 1.1 * surge, clock: clock)
        var crown: Float = 0
        if let p = shared.world.moment("aurora.corona", t: t, every: 3600, lasts: 70, chance: 0, salt: 53) {
            let env = smooth(0, 0.22, p) * (1 - smooth(0.78, 1, p))
            mood.crown = env * shown; mood.strength *= 1 - 0.70 * env
            crown = env                                   // the curtains step back for it, and the snow takes its red
        }
        let party = shared.world.celebrating, fire = fireworks(shown: shown)
        mood.strength *= 1 - 0.78 * party                 // and for the fireworks

        let aspect = size.x / size.y
        let fovy: Float = aspect < 1.4 ? 1.06 : 0.92
        mood.zenith = dirFrom(yaw: 0.085, pitch: level + fovy * 0.5 + 0.035)          // just above the top of the picture
        let eye = V3(0.05 * sinf(t * 0.05), 0.86 + 0.010 * sinf(t * 0.41), 0)
        let target = eye + dirFrom(yaw: 0.03 * sinf(t * 0.021), pitch: pitch + 0.006 * sinf(t * 0.33)) * 10
        var cam = Cam(), wide = Cam()
        cam.setup(eye: eye, target: target, fovy: fovy, size: size, time: t, near: 0.05, far: 500)
        wide.setup(eye: eye, target: target, fovy: fovy * 1.10, size: size, time: t, near: 0.05, far: 500)

        // ---- the boat drifts, bobs and rolls gently; the lantern swings on its hook
        let off: Float = 4.3, half = tanf(fovy * 0.5) * aspect
        let home = V3(-min(1.28, 0.31 * half * off), 0, -off)
        let at = home + V3(0.07 * sinf(t * 0.011), 0.010 * sinf(t * 0.63) + 0.004 * sinf(t * 1.07), 0.06 * sinf(t * 0.0083))
        let rollX = 0.022 * sinf(t * 0.53) + 0.008 * sinf(t * 0.91), rollZ = 0.012 * sinf(t * 0.41)
        let model = translation(at) * rotY(-2.36 + turned + 0.05 * sinf(t * 0.017)) * rotX(rollX) * rotZ(rollZ) * scaling(V3(repeating: AuroraStop.boatScale))
        let swing = rotX(-rollX * 1.3 + 0.030 * sinf(t * 1.9)) * rotZ(-rollZ * 1.4 + 0.022 * sinf(t * 1.63 + 1))
        let hang = translation(AuroraBoat.hook) * swing * translation(-AuroraBoat.hook)
        func world(_ m: M4, _ p: V3) -> V3 { let w = m * V4(p, 1); return V3(w.x, w.y, w.z) }
        let lamp = world(model * hang, AuroraBoat.flame)
        let flicker = 1 + 0.030 * sinf(t * 6.1) + 0.022 * sinf(t * 9.7 + 1.3)

        // ---- the moon as it really stands (JOURNEY_MOON=12:9:0.8 puts it 12 degrees right, 9 up, 80 % lit)
        let turn = shared.sky.turn(latitude: AuroraStop.latitude, facing: AuroraStop.facing, hours: hours)
        let bodies = shared.sky.sunAndMoon
        var moon = turn * bodies.moon, sun = turn * bodies.sun, lit = bodies.lit
        let test = (knobs["MOON"] ?? "").split(separator: ":").compactMap { Float($0) }
        if test.count == 3 {
            moon = dirFrom(yaw: test[0] * .pi / 180, pitch: test[1] * .pi / 180); lit = test[2]
            let side = simd_normalize(simd_cross(moon, V3(0, 1, 0))), a = acosf(max(-1, min(1, 1 - 2 * lit)))
            sun = moon * cosf(a) + simd_normalize(side - V3(0, 0.35, 0)) * sinf(a)
        }
        let up = smooth(-0.02, 0.10, moon.y), shining = up * powf(lit, 1.6)

        var u = AuroraU()
        u.sky = wide.viewProj
        let cool = simd_mix(V3(0.0155, 0.0560, 0.0310), V3(0.0230, 0.0430, 0.0500), V3(repeating: 0.26 * min(mood.violet, 1.6)))
        u.light = V4(cool, 0) * min(mood.strength * (1 + 1.0 * surge), 3.2) + V4(0.034, 0.0045, 0.0085, 0) * (crown * shown)
        u.light.w = mood.strength
        if let f = fire { u.light += V4(f.light * 0.020, 0) }
        u.tone = V4(max(k, 1e-3), min(200, ahead / max(k, 1e-3)), crown * shown, party)
        u.moon = V4(moon, up * (0.25 + 0.75 * lit))
        u.moonSun = V4(simd_normalize(sun - moon * 0.0026), 0.0112)
        u.moonLight = V4(V3(0.46, 0.62, 1.0) * (0.23 * shining), 0)
        u.boat = V4(at, 0)
        u.lamp = V4(lamp, 0.62 * flicker)
        func wrap(_ speed: Double) -> Float { Float((Double(t) * speed).truncatingRemainder(dividingBy: 1)) }
        u.drift = V4(wrap(0.0090), wrap(0.0125), wrap(-0.0210), wrap(0.0170))
        u.air = V4(wrap(0.00050), wrap(0.0021), 0.80, wrap(0.021))
        if let land { u.smoke = V4(land.chimney.x, land.chimney.y, land.window.x, land.window.y) }

        // ---- the mascot on the middle seat, gazing up at the sky now and then
        var pose = Pose()
        pose.scale = 0.52
        pose.pos = world(model, AuroraBoat.seat)
        let toCam = eye - pose.pos
        pose.yaw = atan2f(toCam.x, toCam.z) + 0.07 * sinf(t * 0.043) - 0.08
        pose.pitch = 0.022 * sinf(t * 0.53)
        pose.roll = 0.012 * sinf(t * 0.41)
        pose.open = eyeOpen(t)
        let gaze = smooth(0.2, 0.8, sinf(t * 0.061 + 0.7))
        pose.look = V2(0.35 * sinf(t * 0.083) + 0.15 * gaze, 0.05 + 0.6 * gaze + 0.08 * sinf(t * 0.19))
        // it sits like a teddy bear, its legs out in front of it on the blanket; leaning back or nodding off, they stay where they lie
        pose = shared.activity(pose, plan: plan, t: t)
        if party > 0, let T = shared.world.showTime.map({ Float($0) }) {       // half turned to them, looking up; at midnight both arms go up
            let cheer = smooth(-0.15, 0.2, T) * (1 - smooth(5.0, 6.4, T)), last = smooth(68, 68.4, T) * (1 - smooth(74, 76, T)), glad = max(cheer, last)
            pose.yaw += 0.62 * party
            pose.pitch -= 0.13 * party
            pose.roll += 0.045 * sinf(T * 8.2) * glad
            pose.look += (V2(0.75, 0.95) - pose.look) * party
            pose.open = max(pose.open, 1.15 * glad)
            pose.arms = V2(0.86 + 0.10 * sinf(T * 8.2), 0.86 - 0.10 * sinf(T * 8.2)) * glad
        }
        if pose.pitch < 0 { pose.pitch *= 0.55 }           // further back it would lift off the seat
        let (doing, much) = plan.at(t), awake = doing == .nap ? 1 - much : 1
        for i in 0..<4 {
            let k = (t / 13).rounded(.down), ph = t - k * 13 - 3, tap = hash2i(Int32(k), 71) < 0.45 ? smooth(0, 0.6, ph) * (1 - smooth(3, 4.4, ph)) : 0      // now and then it wiggles its feet
            pose.legPitch[i] = 1.555 + pose.pitch + 0.13 * awake * tap * max(0, sinf(ph * 4.6 - Float(i) * 1.1))
            pose.legSwing[i] = (Float(i) - 1.5) * 0.05
        }
        u.sit = V4(pose.pos.x, pose.pos.z, pose.yaw, 1 - shared.world.perch.away)
        let body = pose.pos + V3(0, 0.25 * pose.scale, 0), dist = simd_distance(lamp, body)
        let glow = V3(u.light.x, u.light.y, u.light.z), blue = V3(u.moonLight.x, u.moonLight.y, u.moonLight.z)
        // the flame is a little beside and behind it: lift the light toward us so that the face is not left dark
        let key = simd_normalize(simd_normalize(lamp - body) + simd_normalize(toCam) * 0.75 + V3(0, 0.15, 0))
        let rig = LightRig(keyDir: V4(key, 0), keyCol: V4(V3(1.0, 0.62, 0.36) * (u.lamp.w * 1.15 / (0.25 + dist * dist * 1.8) * k), 0),
                           rimDir: V4(simd_normalize(V3(0.45, 0.62, -0.62)), 0), rimCol: V4((glow * 6.0 + blue * 1.5) * k, 0),
                           ambTop: V4((glow * 0.95 + blue * 0.5 + V3(0.006, 0.009, 0.015)) * k, 0), ambBot: V4((V3(0.006, 0.006, 0.008) + glow * 0.12) * k, 0),
                           fog: V4(glow * 0.4 * k, 0.004))

        return View(cam: cam, u: u, mood: mood, pose: pose, rig: rig,
                    hull: AuroraBoatU(model: model, hang: hang), stars: StarU(turn: turn, bright: 1),
                    rings: ringsOnWater(cam), meteors: shootingStars(turn, aspect: aspect, half: tanf(fovy * 0.5)), sky: lights.picture(for: size), fire: fire)
    }

    /// A window that is dragged with its lower edge in the lake pushes the water in front of it like a plank: one wave after another leaves the whole edge.
    private struct Wave { var a: V2, b: V2, born: Float, force: Float }
    private var waves: [Wave] = [], sinceWave: Float = 0
    private func pushWater(_ dt: Float) {
        let desk = shared.world.desk
        waves.removeAll { desk.time - $0.born > 5 || desk.time < $0.born }
        sinceWave += dt
        guard sinceWave > 0.42 else { return }
        for w in desk.windows where w.moving > 0.5 {
            let speed = simd_length(w.vel), y = min(w.rect.w, 0.985)
            guard speed > 0.04, y > 0.64, w.rect.y < 0.95 else { continue }
            waves.append(Wave(a: V2(max(w.rect.x, 0), y), b: V2(min(w.rect.z, 1), y), born: desk.time, force: min(1.1, 0.35 + speed * 0.7)))
            sinceWave = 0
        }
        if waves.count > 16 { waves.removeFirst(waves.count - 16) }
    }

    /// Where the pointer and the windows met the lake (see aurora_rings).
    private func ringsOnWater(_ cam: Cam) -> [V4] {
        var q = [V4()]
        let desk = shared.world.desk, eye = V3(cam.camPos.x, cam.camPos.y, cam.camPos.z)
        func onWater(_ at: V2) -> V2? {
            let far = cam.invViewProj * V4((at.x - CamView.screensX) * 2 - 1, 1 - (at.y + CamView.screensY) * 2, 1, 1)
            let d = simd_normalize(V3(far.x, far.y, far.z) / far.w - eye)
            guard d.y < -0.012 else { return nil }
            let p = eye - d * (eye.y / d.y)
            return abs(p.x) < 60 && abs(p.z) < 80 ? V2(p.x, p.z) : nil
        }
        for c in desk.touches.suffix(12) {
            guard let p = onWater(c.at) else { continue }
            q.append(V4(p.x, p.y, desk.time - c.born, c.force)); q.append(V4(p.x, p.y, 0, 0))
        }
        for w in waves {
            guard let a = onWater(w.a), let b = onWater(w.b) else { continue }
            q.append(V4(a.x, a.y, desk.time - w.born, w.force)); q.append(V4(b.x, b.y, 0, 0))
        }
        q[0].x = Float((q.count - 1) / 2)
        return q
    }

    // ------------------------------------------------------------------ shooting stars
    /// The great showers: month, day, days it lasts to either side, and where its meteors seem to come from (hours, degrees).
    private static let showers: [(m: Int, d: Int, wide: Int, ra: Float, dec: Float)] = [
        (1, 3, 1, 15.3, 49.7), (4, 22, 1, 18.1, 34), (5, 5, 2, 22.5, -1), (8, 12, 2, 3.2, 58), (10, 21, 2, 6.3, 16), (11, 17, 1, 10.1, 22), (12, 14, 2, 7.5, 33), (12, 22, 1, 14.5, 75)]
    private func radiant() -> V3? {
        let w = shared.world
        guard let s = AuroraStop.showers.first(where: { $0.m == w.month && abs($0.d - w.dayOfMonth) <= $0.wide }) else { return nil }
        return NightSky.direction(ra: s.ra * .pi / 12, dec: s.dec * .pi / 180)
    }

    /// One every few minutes, fine and quick; on the nights of a shower far more often, all from one point of the sky. The moment aurora.meteor is
    /// a bright one that burns longer.
    private func shootingStars(_ turn: M3, aspect: Float, half: Float) -> [AuroraMeteor] {
        var out: [AuroraMeteor] = []
        let from = radiant().map { turn * $0 }
        func one(_ slot: Int32, age: Float, burn: Float, bright: Float) {
            // of a dozen possible ways through the picture it takes the one where the sky is darkest; never at the right, where the icons lie
            let big = bright > 1.5
            var a = V3(), way = V3(), long: Float = 0, best = Float.infinity
            func at(_ x: Float) -> Float { atanf((2 * x - 1) * half * aspect) }
            for k in 0..<Int32(14) {
                func r(_ q: Int32) -> Float { hash2i(slot &* 31 &+ k, 810 + q) }
                let el = mixf(0.26, 0.46, r(1)), start = dirFrom(yaw: at(mixf(0.08, 0.74, r(0))), pitch: el)
                let end = dirFrom(yaw: at(mixf(0.08, 0.74, r(2))), pitch: el - mixf(0.05, 0.24, r(3)))
                var w = end - start, l = mixf(0.10, 0.24, r(4))
                if big { l = min(from == nil ? max(0.2, simd_length(end - start)) : 1, 0.68 * half * aspect) }
                if let f = from, simd_length(start - f) > 0.05 { w = start - f }
                w = simd_normalize(w - start * simd_dot(w, start))
                // it is burnt out before it comes down to the hills
                if w.y < 0 { l = min(l, max(0.05, (asinf(start.y) - 0.15) / -w.y)) }
                var glare: Float = 0
                for i in 0...4 {
                    let g = l * Float(i) / 4, d = start * cosf(g) + w * sinf(g), az = atan2f(d.x, -d.z)
                    glare += lights.glare(az: az, el: asinf(d.y)) + (az < at(0.05) || az > at(0.77) ? 2 : 0)
                }
                glare += (big ? 16 : 2) * max(0, asinf(start.y * cosf(l) + w.y * sinf(l)) - 0.30)      // low enough for the lake to show it too
                if big { glare += 9 * max(0, 0.5 - l / (half * aspect)) }      // and a long one, if it is to be worth waiting for
                if glare < best { best = glare; a = start; way = w; long = l }
            }
            let b = simd_normalize(a * cosf(long) + way * sinf(long)), h = clamp01(age / burn)
            let head = h * (1.25 - 0.25 * h), tail = max(0, head - 0.46 * smooth(0, 0.25, h)) + smooth(0.85, 1.25, age / burn) * 0.42
            let live = smooth(0, 0.2, h) * (1 - smooth(1.0, 1.35, age / burn)), after = smooth(0.5, 1, h) * expf(-max(0, age - burn) * (big ? 1.1 : 2.2))
            out.append(AuroraMeteor(from: V4(a, 0), to: V4(b, 0), look: V4(head, min(tail, head - 0.001), bright * live, bright * after)))
        }
        if let p = shared.world.moment("aurora.meteor", t: t, every: 420, lasts: 7, chance: 0.55, salt: 52) {
            let age = p * 7 - 2.0                 // seen while the moment is at its height
            if age > 0 { one(meteorSeed, age: age, burn: 1.15, bright: 2.8) }
        }
        let every: Float = from == nil ? 170 : 24
        let slot = (t / every).rounded(.down), s = Int32(slot), age = t - slot * every - hash2i(s, 801) * (every - 4)
        if age > 0 && age < 2.5 && hash2i(s, 802) < 0.8 { one(s, age: age, burn: mixf(0.32, 0.62, hash2i(s, 803)), bright: mixf(0.55, 1.4, powf(hash2i(s, 804), 2))) }
        return out
    }

    // ------------------------------------------------------------------ before the scene: the lights, and the boat's mirror image
    private var mirrors: [Int: (color: MTLTexture, solid: MTLTexture, depth: MTLTexture)] = [:]
    private func mirror(for size: V2) -> (color: MTLTexture, solid: MTLTexture, depth: MTLTexture) {
        let w = Int(size.x / 2), h = Int(size.y / 2), key = w * 100_000 + h
        if let m = mirrors[key] { return m }
        if mirrors.count > 3 { mirrors.removeAll() }
        let m = (gpu.tex(w, h, GPU.hdr, [.renderTarget, .shaderRead], .private), gpu.tex(w, h, GPU.hdr, .renderTarget, .memoryless, samples: GPU.samples),
                 gpu.tex(w, h, GPU.depthFmt, .renderTarget, .memoryless, samples: GPU.samples))
        mirrors[key] = m
        return m
    }

    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        var v = view(size, phase)
        let fire = v.fire, cam = v.cam, all = v.u.sky, sky = v.sky
        lights.draw(cmd, into: v.sky, u: &v.u, mood: v.mood) { e in
            // (in this picture the lake finds its mirror image, and the snow its light)
            guard let f = fire, let b = self.fireInLake else { return }
            var c = cam
            c.viewProj = all
            c.viewport = V4(Float(sky.width), Float(sky.height), 1 / tanf(atanf(1 / cam.viewport.z) * 1.10), 0)
            Fireworks.draw(e, f, b, cam: c, bright: 1.35, thin: 0.8)
        }
        let m = mirror(for: size)
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = m.solid; rp.colorAttachments[0].resolveTexture = m.color
        rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.depthAttachment.texture = m.depth
        rp.depthAttachment.loadAction = .clear; rp.depthAttachment.storeAction = .dontCare; rp.depthAttachment.clearDepth = 1
        if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
            v.hull.info.x = 1
            drawBoat(e, &v)
            if shared.world.perch.away < 0.95 { drawMascotReflection(e, &v) }
            v.hull.info.x = 0
            e.endEncoding()
        }
        now = v
    }

    // ------------------------------------------------------------------ frame
    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        guard var v = now, let land else { return }
        drawBoat(e, &v)
        shared.drawMascot(e, cam: &v.cam, pose: v.pose, rig: &v.rig, pso: seatedPSO)

        // ---- sky, land and water behind everything
        let sky = shared.sky
        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setCullMode(.none)
        e.setFragmentBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&v.rings, length: MemoryLayout<V4>.stride * v.rings.count, index: 2)
        e.setFragmentBytes(&v.stars, length: MemoryLayout<StarU>.stride, index: 3)
        e.setFragmentBytes(&v.u, length: MemoryLayout<AuroraU>.stride, index: 4)
        for (i, x) in [sky.milky, v.sky, land.stuff, land.facing, lights.ripple, lights.vapour, mirror(for: size).color].enumerated() {
            e.setFragmentTexture(x, index: i)
            if i > 0 { e.setVertexTexture(x, index: i) }
        }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // ---- the stars, twice (the lake mirrors them)
        e.setVertexBytes(&v.rings, length: MemoryLayout<V4>.stride * v.rings.count, index: 3)
        e.setVertexBytes(&v.u, length: MemoryLayout<AuroraU>.stride, index: 4)
        sky.draw(e, cam: &v.cam, u: &v.stars, pso: starPSO, copies: 2)

        if let f = v.fire, let b = fireInSky {
            Fireworks.draw(e, f, b, cam: v.cam, soft: false)
            shared.world.sawMidnight()
        }
        if !v.meteors.isEmpty {
            e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
            e.setRenderPipelineState(meteorPSO)
            e.setVertexBytes(&v.meteors, length: MemoryLayout<AuroraMeteor>.stride * v.meteors.count, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 2 * v.meteors.count)
        }
        e.setRenderPipelineState(smokePSO)
        e.setFragmentBytes(&v.u, length: MemoryLayout<AuroraU>.stride, index: 4)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)

        // ---- the lantern's glow in the cold air
        e.setRenderPipelineState(glowPSO)
        e.setVertexBytes(&v.u, length: MemoryLayout<AuroraU>.stride, index: 3)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func drawBoat(_ e: MTLRenderCommandEncoder, _ v: inout View) {
        e.setRenderPipelineState(boatPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(boat.vb, offset: 0, index: 0)
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&v.hull, length: MemoryLayout<AuroraBoatU>.stride, index: 2)
        e.setFragmentBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&v.hull, length: MemoryLayout<AuroraBoatU>.stride, index: 2)
        e.setFragmentBytes(&v.u, length: MemoryLayout<AuroraU>.stride, index: 3)
        e.setFragmentTexture(lights.vapour, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: boat.count, indexType: .uint32, indexBuffer: boat.ib, indexBufferOffset: 0)
    }

    /// Claude upside down in the water: the same felt body mirrored through the lake, lit by mirrored lights.
    private func drawMascotReflection(_ e: MTLRenderCommandEncoder, _ v: inout View) {
        var q = shared.personality(v.pose, cam: v.cam)
        let gone = shared.world.perch.away           // as it leaps up, its mirror image sinks away
        q.pos.y += gone * 1.4
        var u = MascotU(model: scaling(V3(1, -1, 1)) * q.model, legPitch: q.legPitch, legSwing: q.legSwing,
                        eye: V4(q.open, q.look.x, q.look.y, q.smile), extra: V4(1 - gone, 0, q.arms.x, q.arms.y))
        u.soil.w = shared.world.partyHat ? 0.17 : 0
        var r = v.rig
        // half of its light stays in the water, and what comes back has the water's colour
        r.keyCol *= 0.55; r.rimCol *= 0.6; r.ambTop *= 0.7; r.ambBot *= 0.7
        r.fog = V4(V3(v.u.light.x, v.u.light.y, v.u.light.z) * 0.35 + V3(0.001, 0.003, 0.006), 0.07)
        r.keyDir.y = -r.keyDir.y
        r.rimDir.y = -r.rimDir.y
        swap(&r.ambTop, &r.ambBot)
        e.setRenderPipelineState(seatedPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back)
        e.setFrontFacing(.clockwise)
        e.setVertexBuffer(shared.mascotVB, offset: 0, index: 0)
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<MascotU>.stride, index: 2)
        e.setFragmentBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<MascotU>.stride, index: 2)
        e.setFragmentBytes(&r, length: MemoryLayout<LightRig>.stride, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: shared.mascotCount, indexType: .uint32,
                                indexBuffer: shared.mascotIB, indexBufferOffset: 0)
        e.setFrontFacing(.counterClockwise)
        e.setCullMode(.none)
        if shared.world.partyHat { shared.hat?.draw(e, cam: &v.cam, on: u, rig: &r) }
    }
}
