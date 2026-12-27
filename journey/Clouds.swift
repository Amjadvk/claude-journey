// The Highlands: the mascot rides the basket of a hot-air balloon over a green valley, with woods, fields, a village on the river,
// a lake and one great snow mountain at its end. Hours, sun and moon are the real ones. The valley is in the Valley*.swift files
// and shaders/81 to 84_valley_*.metal; this file holds the balloon (shaders/80_clouds.metal), the light and the camera.
// Arriving: looking up into a high dark sky, the camera tilts down and the valley opens below.
// Leaving: the burner roars, we rise until the land falls away and the earth's rim shows; then the sky deepens toward space.
import Metal
import simd

private enum CloudsLook {
    /// what falls on the balloon and the mascot from above, from the horizon and from below
    struct Pal { var zen: V3; var hor: V3; var shade: V3 }
    static let evening = Pal(zen: V3(0.028, 0.034, 0.095), hor: V3(0.42, 0.22, 0.26), shade: V3(0.075, 0.060, 0.13))
    static let dawn = Pal(zen: V3(0.040, 0.060, 0.14), hor: V3(0.34, 0.27, 0.38), shade: V3(0.075, 0.085, 0.16))
    static let day = Pal(zen: V3(0.075, 0.13, 0.25), hor: V3(0.30, 0.34, 0.41), shade: V3(0.16, 0.19, 0.26))
    static let night = Pal(zen: V3(0.0035, 0.0055, 0.015), hor: V3(0.020, 0.028, 0.052), shade: V3(0.017, 0.023, 0.044))
    static let moonDir = simd_normalize(V3(0.3326, 0.2010, -0.9214))
    /// where the balloon hangs in front of the camera (basket floor centre)
    static let basket = V3(-1.55, -2.30, -7.1)
    /// … and the other ways it may hang: further off to the left, high up before the slopes on the right, small over the lake's near end
    static let facing = atanf(basket.x / basket.z)
    static let hangs = [basket, V3(-2.95, -2.62, -10.0), V3(3.45, -2.05, -11.8), V3(-1.35, -2.95, -14.5)]
    /// it draws slowly ahead of us during the flight, toward the gap between the mountains: where it hangs at the end
    static let goals = [V3(-1.30, -2.42, -10.6), V3(-2.45, -2.75, -14.0), V3(3.15, -2.40, -14.8), V3(-0.90, -2.90, -17.0)]
    static let mouth: Float = 1.42      // mirrored in 80_clouds.metal
}

struct CloudsObjU { var model: M4; var params: V4 }

/// The flight up the valley: from the first view of it over the village and along the river, over the lake and past the waterfalls, toward the
/// mountains at its end. It takes as long as the visit does, so the desktop and the lock screen are always at the same place of it.
struct Flight {
    /// where we are: with a still wind, in slow bends after the river
    static func at(_ way: Float) -> V3 {
        let d = way * ValleyLand.way, x: [Float] = [0, 0, 80, 185, 228, 215, 170, 155, 240, 400, 590, 780, 960], i = min(Int(d / 520), 9), f = d / 520 - Float(i)
        let a = x[i], b = x[i + 1], c = x[i + 2], e = x[min(i + 3, 12)], g = 1 - f          // (a smooth curve near these, one every 520 m)
        return V3((g * g * g * a + (3 * f * f * f - 6 * f * f + 4) * b + (3 * g * g * g - 6 * g * g + 4) * c + f * f * f * e) / 6 * smooth(0, 500, d), 1240, -d)
    }
    /// how far we turn after the valley's bend (radians), and how much more we look up to the peaks, which grow as we come nearer
    static func look(_ way: Float) -> V2 { V2(0.07 * (smooth(0.58, 0.80, way) - smooth(0.84, 1, way)), 0.082 * way) }
    private var starts: Double?, set = false, pace: Float = 5, gone = 0.0, ahead: Float = 0
    init(_ visit: Visit = Visit()) {
        starts = visit.starts
        // (m a second. A long visit gets there early, and drifts before the great cliff for the rest of it: see roam)
        if let a = visit.starts, let b = visit.ends, b > a { pace = max(4, min(7, ValleyLand.way / Float(b - a))) }
        ahead = knobs["FLY"].flatMap { Float($0) } ?? 0
        if let v = knobs["PACE"].flatMap({ Float($0) }) { pace = v }
    }
    /// It keeps to the clock, and goes straight to its place only where nobody sees it jump: at the start, and while the screen is dark or
    /// locked. After standing still behind windows it catches up little by little, at most twice as fast.
    mutating func step(_ dt: Float, clock: Double, unseen: Bool) {
        gone += Double(dt)
        guard let starts else { return }
        var now = clock - starts; if now < -43200 { now += 86400 } else if now > 43200 { now -= 86400 }
        let off = now - gone
        if unseen || !set {
            if JourneyView.logging, !set || abs(off) > 0.5 { FileHandle.standardError.write("flight: set to \(Int(now)) s, was \(Int(gone)) s\n".data(using: .utf8)!) }
            gone = now; set = true
        } else {
            if JourneyView.logging, abs(off) > 0.5, Int(gone / 5) != Int((gone + Double(dt)) / 5) { FileHandle.standardError.write("flight: \(String(format: "%.1f", off)) s behind the clock\n".data(using: .utf8)!) }
            gone += Double(dt) * max(-0.5, min(1, off / 10))
        }
    }
    /// how much of it lies behind us (0…1), now or some seconds ago
    func way(ago: Float = 0) -> Float {
        let s = max(0, Float(gone) - ago), x = (ahead + pace * (s < 20 ? s * s / 40 : s - 10)) / ValleyLand.way
        return x < 0.8 ? x : 1 - 0.2 * expf(-(x - 0.8) / 0.2)
    }
    /// Once there it does not stand still: the valley's air carries it slowly from side to side before the great cliff, for as long as we stay.
    func roam() -> V3 {
        let k = smooth(0.80, 0.99, way()), s = gone
        return V3(210 * Float(sin(s * 0.0108)), 34 * Float(sin(s * 0.0167 + 0.7)), 60 * Float(sin(s * 0.0083 + 2))) * k
    }
}

final class CloudsStop: Stop {
    let name = "The Highlands"
    let arrives = Channel.up
    let leaves = Channel.up
    let pivot: Float = 7.2, depthSpan: Float = 0.9
    private let gpu: GPU
    private let shared: SharedObjects
    private let skyPSO, objPSO, starPSO: MTLRenderPipelineState
    private let land: ValleyLand, trees: ValleyTrees, village: ValleyVillage, water: ValleyWater, life: ValleyLife
    private var u = CloudsU()
    private let atmos: Atmosphere
    private let vclouds: VClouds?
    private let vb, ib: MTLBuffer
    private let count: Int
    private var t: Float = 80
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()
    private var flight = Flight()

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        skyPSO = try gpu.pso("fsq_vs", "valley_sky_fs")
        starPSO = try gpu.pso("valley_star_vs", "star_fs", blend: .additive)
        objPSO = try gpu.pso("clouds_obj_vs", "clouds_obj_fs")

        let plan = ValleyVillage.layout(), town = ValleyVillage.town(gpu, plan)
        land = try ValleyLand(gpu: gpu, town: town)
        trees = try ValleyTrees(gpu: gpu, land: land, town: town)
        village = try ValleyVillage(gpu: gpu, plan: plan, town: town, land: land)
        water = try ValleyWater(gpu: gpu, land: land)
        life = try ValleyLife(gpu: gpu, noise: shared.cloudNoise?.texture)
        atmos = try Atmosphere(gpu: gpu)
        vclouds = shared.cloudNoise.flatMap { try? VClouds(gpu: gpu, noise: $0) }

        var v: [MVert] = [], idx: [UInt32] = []
        CloudsStop.buildEnvelope(&v, &idx)
        CloudsStop.buildBasket(&v, &idx)
        vb = gpu.buf(v); ib = gpu.buf(idx); count = idx.count
    }

    func step(dt: Float) {
        t += dt
        flight.step(dt, clock: shared.world.wallClock, unseen: shared.world.dark)
        // the basket is a slow pendulum: the pointer passing close to it, or a window dragged past, sets it swinging a little
        let d = shared.world.desk; var push: Float = 0
        if d.on {
            let here = seen
            let q = (d.pointer - here) * V2(d.aspect, 1); push = d.pointerVel.x * d.over * expf(-simd_dot(q, q) * 16) * 0.12
            for w in d.windows where w.moving > 0.05 {
                let r = V2(max(w.rect.x - here.x, here.x - w.rect.z, 0) * d.aspect, max(w.rect.y - here.y, here.y - w.rect.w, 0))
                push += w.vel.x * w.moving * expf(-simd_dot(r, r) * 16) * 0.45
            }
            push = max(-0.10, min(0.10, push))
        }
        guard abs(push) + abs(swing) + abs(swingBy) > 1e-5 else { swing = 0; swingBy = 0; return }
        var left = min(dt, 0.5)
        while left > 0 { let h = min(left, 1.0 / 120); swingBy += (push - 1.9 * swing - 0.45 * swingBy) * h; swing += swingBy * h; left -= h }
    }
    /// how far the balloon swings (radians), and how fast
    private var swing: Float = 0, swingBy: Float = 0
    /// The real sky above the clouds. The balloon may drift any way it likes: each visit it faces where the Milky Way stands best
    /// tonight, between the balloon and the moon.
    private var bearing = 0.0, glow: Float = 1
    private func lookForTheMilkyWay() {
        let h = Double(shared.world.hour)
        let best = shared.sky.bestBearing(latitude: shared.world.latitude, hours: h > 6 && h < 19.5 ? 19.5 - h : 0, across: -0.10...0.26, up: 0.10...0.30)
        bearing = best.bearing
        glow = min(3.5, 0.80 / max(best.bright, 0.1))            // (the eye opens wider for a faint piece of it)
    }

    /// Each visit: the sun from a slightly different bearing, the balloon turned a little differently, the day's weather.
    private var visit = Visit()
    /// where the balloon hangs this time, which cloth it wears, and where its basket is in the picture
    private var hang = CloudsLook.hangs[0], goal = CloudsLook.goals[0], cloth: Float = 0, seen = V2(0.385, 0.65)
    private var sunYaw: Float = 0, yawOff: Float = 0, wet: Float = 0, snowing: Float = 0
    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.hum, .curious, .nap])
        lookForTheMilkyWay()
        self.visit = visit; flight = Flight(visit)
        wet = visit.wet; snowing = visit.snowing ? 1 : 0
        if visit.seed == 0 { t = 80; sunYaw = 0; yawOff = 0 } else {
            t = 80 + visit.r(1) * 6000
            sunYaw = (visit.r(2) - 0.5) * 0.3
            yawOff = (visit.r(3) - 0.5) * 0.07
        }
        let pick = knobs["HANG"].flatMap { Int($0) } ?? (visit.seed == 0 ? 0 : [1, 2, 0, 1, 3, 2, 1][min(6, Int(visit.r(45) * 7))])
        hang = CloudsLook.hangs[pick]; goal = CloudsLook.goals[pick]
        cloth = visit.seed == 0 ? 0 : [0, 0, 1, 3, 0, 4, 2][min(6, Int(visit.r(46) * 7))]
        land.relight(light().land)
    }

    // ---- geometry ---------------------------------------------------------------------------------
    private static let gores = 16
    /// The envelope: sixteen gores of cloth that belly out between the load tapes, a scoop at the mouth. Material 0.
    /// (nrm.w: how far up along the cloth, 0…1)
    private static func buildEnvelope(_ v: inout [MVert], _ idx: inout [UInt32]) {
        let per = 12, NP = gores * per, NJ = 84
        // the outline from the mouth up to the crown (radius, height), a smooth curve through these
        let line: [V2] = [V2(0.30, 0), V2(0.36, 0.13), V2(0.53, 0.40), V2(0.86, 0.86), V2(1.13, 1.34), V2(1.215, 1.74),
                          V2(1.12, 2.13), V2(0.82, 2.46), V2(0.42, 2.64), V2(0, 2.69)]
        func outline(_ u: Float) -> V2 {
            let x = u * Float(line.count - 1), i = min(Int(x), line.count - 2), f = x - Float(i)
            let p0 = i > 0 ? line[i - 1] : line[0] * 2 - line[1], p1 = line[i], p2 = line[i + 1]
            let p3 = i + 2 < line.count ? line[i + 2] : V2(-line[i].x, line[i].y)
            let a = (p2 - p0) * 0.5, b = (p3 - p1) * 0.5, f2 = f * f, f3 = f2 * f
            return p1 * (2 * f3 - 3 * f2 + 1) + a * (f3 - 2 * f2 + f) + p2 * (3 * f2 - 2 * f3) + b * (f3 - f2)
        }
        func at(_ i: Int, _ j: Int) -> V3 {
            let u = Float(j) / Float(NJ), o = outline(u)
            let phi = Float(i) / Float(NP) * 2 * .pi - .pi
            let g = abs(sinf(phi * Float(gores) / 2))              // 0 on a tape, 1 in the middle of a gore
            let puff = 0.056 * (powf(g, 0.75) - 0.6) * smooth(0, 0.16, u) * (1 - 0.6 * smooth(0.75, 1, u))
            // the cloth between two tapes also bellies a little from panel to panel
            let row = 0.0035 * abs(sinf(u * .pi * 22)) * g
            let r = max(0, o.x) * (1 + puff + row)
            return V3(cosf(phi) * r, o.y + CloudsLook.mouth, sinf(phi) * r)
        }
        let base = UInt32(v.count)
        for j in 0...NJ {
            for i in 0..<NP {
                let p = at(i, j)
                var n = simd_cross(at(i + 1, j) - at(i - 1, j), at(i, min(j + 1, NJ)) - at(i, max(j - 1, 0)))
                n = simd_length(n) < 1e-7 ? V3(0, 1, 0) : simd_normalize(n)
                if simd_dot(n, V3(p.x, j > NJ - 12 ? 1 : 0, p.z)) < 0 { n = -n }
                v.append(MVert(pos: V4(p, 0), nrm: V4(n, Float(j) / Float(NJ))))
            }
        }
        for j in 0..<NJ {
            for i in 0..<NP {
                let a = base + UInt32(j * NP + i), b = base + UInt32(j * NP + (i + 1) % NP)
                idx += [a, a + UInt32(NP), b + UInt32(NP), a, b + UInt32(NP), b]
            }
        }
    }

    /// The basket (wicker, a padded leather rim), the poles that carry the burner, the ropes, sandbags and a lantern.
    /// Materials: 1 wicker, 2 leather, 3 rope, 4 metal, 5 flame, 6 canvas, 7 the lantern's glass.
    private static func buildBasket(_ v: inout [MVert], _ idx: inout [UInt32]) {
        func box(_ c: V3, _ h: V3, _ r: Float, _ n: Int, _ m: Float) {
            SharedObjects.roundedBox(&v, &idx, half: h, r: r, n: n, part: m, offset: c)
        }
        let s: Float = 0.47, wt: Float = 0.028, top: Float = 0.45
        box(V3(0, 0.03, 0), V3(s, 0.03, s), 0.025, 6, 2)                                   // floor, bound in leather
        box(V3(0, top / 2 + 0.02, s - wt), V3(s, top / 2, wt), 0.025, 10, 1)
        box(V3(0, top / 2 + 0.02, -s + wt), V3(s, top / 2, wt), 0.025, 10, 1)
        box(V3(s - wt, top / 2 + 0.02, 0), V3(wt, top / 2, s - 0.01), 0.025, 10, 1)
        box(V3(-s + wt, top / 2 + 0.02, 0), V3(wt, top / 2, s - 0.01), 0.025, 10, 1)
        for k in [Float(-1), 1] {
            box(V3(0, top + 0.03, k * (s - wt)), V3(s + 0.02, 0.036, 0.046), 0.035, 12, 2)
            box(V3(k * (s - wt), top + 0.03, 0), V3(0.046, 0.036, s + 0.02), 0.035, 12, 2)
            for z in [Float(-1), 1] { box(V3(k * (s - 0.012), 0.22, z * (s - 0.012)), V3(0.03, 0.21, 0.03), 0.026, 6, 2) }   // corners
        }
        // the burner's frame on four poles, the burner, the flame
        let fy: Float = 1.16, fr: Float = 0.25
        for (x, z) in [(Float(1), Float(1)), (-1, 1), (1, -1), (-1, -1)] {
            rope(&v, &idx, V3(x * (s - 0.03), top + 0.04, z * (s - 0.03)), V3(x * fr, fy, z * fr), 0.014, 2)
        }
        for k in [Float(-1), 1] {
            rope(&v, &idx, V3(-fr, fy, k * fr), V3(fr, fy, k * fr), 0.012, 4)
            rope(&v, &idx, V3(k * fr, fy, -fr), V3(k * fr, fy, fr), 0.012, 4)
            rope(&v, &idx, V3(k * 0.07, fy, -fr), V3(k * 0.07, fy, fr), 0.009, 4)
            box(V3(k * 0.07, fy + 0.055, 0), V3(0.042, 0.055, 0.042), 0.030, 8, 4)
        }
        for k in [Float(-1), 1] {
            let base = UInt32(v.count), nu = 14, nv = 16
            for j in 0...nu { for i in 0..<nv {
                let u = Float(j) / Float(nu), a = Float(i) / Float(nv) * 2 * .pi
                let r = 0.048 * powf(u + 0.12, 0.35) * powf(1 - u, 0.8)
                v.append(MVert(pos: V4(k * 0.07 * (1 - 0.6 * u) + cosf(a) * r, fy + 0.11 + 0.34 * u, sinf(a) * r, 5), nrm: V4(cosf(a), 0.2, sinf(a), 0)))
            } }
            for j in 0..<nu { for i in 0..<nv {
                let a = base + UInt32(j * nv + i), b = base + UInt32(j * nv + (i + 1) % nv)
                idx += [a, a + UInt32(nv), b, b, a + UInt32(nv), b + UInt32(nv)]
            } }
        }
        // eight lines up to the mouth
        for i in 0..<8 {
            let a = (Float(i) + 0.5) / 8 * 2 * .pi
            let c = V3(cosf(a), 0, sinf(a)), k = fr / max(abs(c.x), abs(c.z))
            rope(&v, &idx, V3(c.x * k, fy, c.z * k), V3(c.x * 0.30, CloudsLook.mouth + 0.02, c.z * 0.30), 0.0055, 3)
        }
        // sandbags over the side
        for (x, z, y) in [(Float(-0.24), Float(1), Float(0.23)), (0.20, 1, 0.20), (1, 0.22, 0.22), (1, -0.20, 0.20), (-1, 0.05, 0.21)] {
            let side = abs(x) == 1
            let c = side ? V3(x * (s + 0.055), y, z) : V3(x, y, z * (s + 0.055))
            box(c, V3(side ? 0.045 : 0.062, 0.085, side ? 0.062 : 0.045), 0.040, 8, 6)
            rope(&v, &idx, c + V3(0, 0.07, 0), V3(side ? x * (s + 0.02) : x, top + 0.05, side ? z : z * (s + 0.02)), 0.0065, 3)
        }
        // the lantern, on the front corner nearest the middle of the picture
        let l = CloudsStop.lantern
        box(l, V3(0.030, 0.042, 0.030), 0.024, 8, 7)
        box(l + V3(0, 0.050, 0), V3(0.036, 0.012, 0.036), 0.011, 4, 4)
        box(l - V3(0, 0.048, 0), V3(0.036, 0.009, 0.036), 0.008, 4, 4)
        // (it hangs by a ring from a bracket that is bound to the pole)
        let arm = V3(l.x, l.y + 0.135, l.z), pole = V3(0.336, 0.857, 0.336)
        rope(&v, &idx, l + V3(0, 0.055, 0), arm, 0.0035, 4)
        rope(&v, &idx, arm + V3(0.012, 0, 0), pole, 0.0065, 4)
        rope(&v, &idx, mix3(arm, pole, 0.45), V3(0.381, 0.70, 0.381), 0.0050, 4)
        box(pole, V3(0.024, 0.020, 0.024), 0.014, 4, 2)
    }
    fileprivate static let lantern = V3(0.60, 0.66, 0.34)
    private static func mix3(_ a: V3, _ b: V3, _ k: Float) -> V3 { a + (b - a) * k }

    private static func rope(_ v: inout [MVert], _ idx: inout [UInt32], _ a: V3, _ b: V3, _ r: Float, _ m: Float) {
        var tv: [MVert] = [], ti: [UInt32] = []
        let len = simd_length(b - a)
        SharedObjects.roundedBox(&tv, &ti, half: V3(r, len / 2, r), r: r * 0.9, n: 3, part: m, offset: V3())
        let dir = (b - a) / len
        let q = simd_quatf(from: V3(0, 1, 0), to: dir)
        let mid = (a + b) / 2
        let base = UInt32(v.count)
        for x in tv {
            let p = q.act(V3(x.pos.x, x.pos.y, x.pos.z)) + mid
            let n = q.act(V3(x.nrm.x, x.nrm.y, x.nrm.z))
            v.append(MVert(pos: V4(p, m), nrm: V4(n, 0)))
        }
        idx += ti.map { $0 + base }
    }

    // ---- lighting from the real clock -------------------------------------------------------------
    /// The sun goes round the valley in a day: up on the left, behind our left shoulder in the morning (the balloon's shadow then
    /// lies on the fields before us), behind us at noon, on the right in the afternoon, and down at the far end of the valley:
    /// long light along river and lake.
    private static let sunPath: [(h: Float, deg: Float)] = [(5.2, -50), (6.6, -64), (7.4, -92), (8.2, -128), (9.0, -153), (10.5, -168), (12.5, -186), (14.0, -214), (15.0, -242), (16.0, -286), (16.6, -322), (17.2, -350), (17.8, -355), (18.6, -356), (20, -360)]
    private func sunBearing(_ h: Float) -> Float {
        let p = CloudsStop.sunPath
        if h <= p[0].h { return p[0].deg * .pi / 180 }
        for i in 1..<p.count where h < p[i].h {
            return mixf(p[i - 1].deg, p[i].deg, (h - p[i - 1].h) / (p[i].h - p[i - 1].h)) * .pi / 180
        }
        return p[p.count - 1].deg * .pi / 180
    }

    private func mix(_ a: V3, _ b: V3, _ k: Float) -> V3 { a + (b - a) * k }
    private struct Light {
        var sun = V3(), dir = V3(), land = V3(), col = V3(), fill = V3(), night: Float = 0, elev: Float = 0
        var zen = V3(), hor = V3(), shade = V3()
    }

    private func light() -> Light {
        let w = shared.world
        let dusk = w.morning ? CloudsLook.dawn : CloudsLook.evening
        func mix3(_ k: KeyPath<CloudsLook.Pal, V3>) -> V3 {
            CloudsLook.day[keyPath: k] * w.day + dusk[keyPath: k] * w.dusk + CloudsLook.night[keyPath: k] * w.night
        }
        var L = Light()
        L.zen = mix3(\.zen); L.hor = mix3(\.hor); L.shade = mix3(\.shade)
        let e = w.sunElev, n = max(0, e / 0.95)
        L.elev = e > 0 ? 0.5 * e + 0.13 * n * n * n * n : 0.6 * e
        let low = smooth(16, 17.2, w.hour), yaw = sunBearing(w.hour) + sunYaw * (1 - 0.7 * low)
        L.sun = dirFrom(yaw: yaw, pitch: L.elev)
        L.night = w.night
        if w.night < 0.6 {
            // up here the sun is still there a little after it has set below, then its glow over the horizon lights the slopes
            let T = Atmosphere.sunTransmittance(elevation: max(0.012, L.elev + 0.03), aerosol: 0.8)
            let set = smooth(-0.05, 0.02, L.elev)
            L.col = T * mix(V3(2.5, 2.45, 2.45), V3(5.9, 3.35, 2.9), w.dusk) * set + V3(1.25, 0.46, 0.38) * (1 - set) * smooth(0.6, 0.40, w.night)
            L.dir = dirFrom(yaw: yaw, pitch: max(0.10, L.elev))
            // the last light finds its way down the valley through the gap at its end, a little higher than the sun that is seen
            // (and while the sun is out of the picture the land gets it from a little higher, or the ridges would shade the whole valley)
            let clear = 0.24 * smooth(7.6, 8.8, w.hour) + 0.16 * smooth(12.5, 14.5, w.hour)
            L.land = dirFrom(yaw: mixf(yaw, -2 * .pi, low), pitch: max(mixf(0.10 + clear, 0.165, low), L.elev))
        } else {
            let full = 0.5 - 0.5 * cosf(2 * .pi * w.moon)
            L.col = V3(0.30, 0.38, 0.56) * (0.45 + 0.75 * full) * smooth(0.6, 1, w.night)
            L.dir = CloudsLook.moonDir
            // (the moon stands low behind the peaks: the valley gets its light from a little higher, or it would all lie in shadow)
            L.land = dirFrom(yaw: 0.42, pitch: 0.44)
        }
        return L
    }

    // ---- frame ------------------------------------------------------------------------------------
    /// One frame's camera, light and balloon, the same for the clouds' passes and for the scene.
    private struct Frame {
        var cam = Cam(), L = Light(), root = matrix_identity_float4x4
        /// how far we have risen while leaving (m)
        var rise: Float = 0
        /// how much of the clouds there is: looked at from below they would close over us, and on the way up we leave them behind
        var clouds: Float = 1
        var burn: Float = 0, bYaw: Float = 0, bRoll: Float = 0, alt: Float = 0
        /// how much of the flight up the valley lies behind us (0…1)
        var way: Float = 0, roam = V3()
    }

    private func atmosLook(_ L: Light) -> (aerosol: Float, look: AtmosS) {
        var a = AtmosS()
        a.sun.w = 1
        a.k = V4(9.0, 0.06, 1, 0)
        a.sunT.w = 40
        return (1.3 + 1.2 * shared.world.dusk, a)
    }

    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        let f = frame(size, phase), L = f.L
        let a = atmosLook(L)
        _ = atmos.prepareSun(L.sun, aerosol: a.aerosol)
        atmos.update(cmd, sun: L.sun, aerosol: a.aerosol, look: a.look)
        let iv = f.cam.invViewProj, eye = V3(f.cam.camPos.x, f.cam.camPos.y, f.cam.camPos.z)
        func ray(_ x: Float, _ y: Float) -> V3 { let p = iv * V4(x, y, 1, 1); return simd_normalize(V3(p.x, p.y, p.z) / p.w - eye) }
        let fwd = ray(0, 0), right = simd_normalize(simd_cross(fwd, V3(0, 1, 0))), up = simd_cross(right, fwd)
        let ty = 1 / f.cam.viewport.z
        u.right = V4(right, ty * size.x / size.y); u.up = V4(up, ty); u.fwd = V4(fwd, t)
        u.eye = V4(Flight.at(f.way) + f.roam + V3(180 * sinf(t * 0.0057) * (1 - 0.75 * f.way), 18 * sinf(t * 0.021) + f.rise, 120 * sinf(t * 0.0041 + 1)), 1 - f.alt)
        u.light = V4(L.dir, L.elev)
        u.lightCol = V4(L.col, L.night)
        u.amb = V4(CloudsLook.night.zen * 6, 0.00035)
        u.hor = V4(CloudsLook.night.hor, shared.world.dusk)
        let w = shared.world, S = w.season, evening = max(w.dusk, smooth(0.24, 0.10, L.elev) * (1 - L.night))
        let here = V3(u.eye.x, u.eye.y, u.eye.z)
        v.viewProj = perspective(fovy: 2 * atanf(u.up.w), aspect: u.right.w / u.up.w, near: 150, far: 90000) * lookAt(here, here + V3(u.fwd.x, u.fwd.y, u.fwd.z))
        v.eye = V4(here, t)
        // down here the low sun is gold, and rose on the heights once it has set for the valley
        let set = smooth(-0.03, -0.10, L.elev) * smooth(0.6, 0.5, L.night), lum = simd_dot(L.col, V3(0.3, 0.6, 0.1)), gold = mix(V3(1.42, 1.0, 0.44) * 2.1, V3(1.55, 0.86, 0.68), set) * lum
        v.sun = V4(L.land, evening); v.sunCol = V4(mix(L.col, gold, 0.85 * evening), L.night)
        v.season = V4(S.leaves, max(S.snow, 0.55 * snowing), S.blossom, S.dry); v.bloom = V4(S.blossomCol, S.lush)
        // mist lies on the river from before dawn until the sun has warmed the valley, thicker in the damp seasons
        let mist = smooth(3.5, 5.6, w.hour) * smooth(9.0, 7.6, w.hour) * mixf(0.65, 1, S.mist) * (1 - 0.6 * snowing)
        v.day = V4(set, mist, 0, 0)
        // a light rain comes in showers, and when one has just passed and the sun is out again there may be a rainbow
        let fall = wet < 0.72 ? wet * smooth(0.30, 0.62, vnoise(t / 75, visit.r(41) * 90)) : wet
        let bow = wet > 0.05 && wet < 0.72 && visit.r(42) < 0.7 ? smooth(0.02, 0.12, fall) * smooth(0.42, 0.24, fall) * smooth(0.02, 0.10, L.elev) * smooth(0.72, 0.60, L.elev) : 0
        v.day.z = bow; v.day.w = f.clouds
        v.weather = V4(fall, snowing, smooth(0.15, 0.75, visit.r(44)) * f.clouds, 0.4 + 0.5 * wet)
        // our own shadow crosses the fields while the sun stands behind us (thrown from a little ahead, so that it stays in the picture longer)
        v.balloon = V4(here + V3(70, 30, -330), 0.80 * smooth(0.06, 0.16, L.elev) * (1 - L.night))
        life.prepare(&v, world: w, visit: visit, flight: flight, t: t, night: L.night)
        land.follow(cmd, &v)
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        land.prepare(c, &v, sky: &u, atmos: atmos)
        trees.prepare(c, &v, land: land)
        c.endEncoding()
        trees.count(cmd)
        // a few soft clouds far behind the peaks (under the closed ceiling of rain and snow, which valley_sky_fs paints, nobody sees them)
        if let vc = vclouds, max(fall, snowing) * f.clouds < 0.4 {
            var l = VClouds.Look()
            l.light = L.dir
            l.coverage = 0.17 + 0.09 * visit.r(43) - 0.07 * L.night
            l.base = 3400; l.top = 5600; l.speed = 6; l.density = 1.2; l.wind = V2(-0.95, 0.31); l.hazeDist = 40000   // (lower ones pass close over us and look like blobs)
            var cam = f.cam; cam.camPos = V4(eye.x, eye.y, eye.z, t)
            vc.render(cmd, size: size, cam: cam, look: l)
        }
    }
    private var v = ValleyU()

    private func frame(_ size: V2, _ phase: Phase) -> Frame {
        var F = Frame(); F.way = flight.way(); F.roam = flight.roam()
        var lookUp: Float = 0       // extra camera pitch (radians)
        var drop: Float = 0         // balloon offset above its place while arriving
        var climb: Float = 0        // balloon climbing away while leaving
        var burnTravel: Float = 0
        switch phase {
        case .idle: break
        case .arriving(let a):
            lookUp = (1 - ease(a / 0.85)) * 1.2
            F.clouds = smooth(0.45, 0.85, a)
            drop = powf(1 - ease(a / 0.9), 2) * 7
        case .leaving(let l):
            burnTravel = smooth(0, 0.06, l) * (1 - smooth(0.35, 0.5, l))
            // first the land falls away below us, until the earth's rim shows in its haze; then we look up, and the balloon goes on ahead
            F.rise = 11000 * powf(ease(l / 0.50), 2)
            F.clouds = 1 - smooth(0.06, 0.26, l)
            climb = powf(ease((l - 0.14) / 0.46), 2) * 60
            lookUp = -0.07 * smooth(0, 0.2, l) * smooth(0.45, 0.25, l) + powf(ease((l - 0.20) / 0.42), 1.7) * 1.15
            F.alt = smooth(0.34, 0.6, l)
        }

        // burner: a short burn every ~26 s, a gentle lift after it
        let ph = t.truncatingRemainder(dividingBy: 26)
        let burnIdle = smooth(0, 0.25, ph) * (1 - smooth(2.2, 3.2, ph)) * (0.93 + 0.07 * sinf(t * 23) * sinf(t * 7.3))
        F.burn = max(burnIdle, burnTravel, 0.10 * shared.world.night)
        let lift = 0.05 * smooth(1, 6, ph) * (1 - smooth(10, 22, ph))

        let bob = 0.06 * sinf(t * 0.31) + 0.03 * sinf(t * 0.17 + 1) + lift
        let upright = size.x / size.y < 1.4, from = upright ? CloudsLook.hangs[0] : hang, to = upright ? CloudsLook.goals[0] : goal
        // (the wind is never quite even: it slips a little ahead, to a side, and lets us catch up)
        let slip = V3(0.17 * sinf(t * 0.061) + 0.07 * sinf(t * 0.143 + 1), 0.07 * sinf(t * 0.047 + 2), 0.36 * sinf(t * 0.052 + 1)) * (from.z / CloudsLook.basket.z)
        let hang = from + (to - from) * smooth(0, 1, F.way) + slip
        F.bYaw = 0.35 * sinf(t * 0.011) + 0.08 * sinf(t * 0.047) + atanf(hang.x / hang.z) - CloudsLook.facing       // (the same side toward us wherever it hangs)
        F.bRoll = 0.012 * sinf(t * 0.4) + 0.006 * sinf(t * 0.93) + swing
        let bPos = hang + V3(0.05 * sinf(t * 0.07), bob + (drop + climb) * hang.z / CloudsLook.basket.z, 0)
        let hung = V3(0, 2.6, 0)          // (it hangs from the middle of the cloth)
        F.root = translation(bPos + hung) * rotZ(swing) * translation(-hung) * rotY(F.bYaw) * rotZ(F.bRoll - swing) * rotX(0.008 * sinf(t * 0.29))

        let narrow = size.x / size.y < 1.4
        let eye = V3(0.08 * sinf(t * 0.05), 0.04 * sinf(t * 0.037), narrow ? 1.2 : 0)
        let turn = Flight.look(F.way), pitch: Float = -0.085 + turn.y + 0.006 * sinf(t * 0.045) + lookUp       // (the peaks grow as we come nearer: we look up to them a little)
        let target = eye + dirFrom(yaw: (narrow ? -0.10 : -0.035) + turn.x + yawOff + 0.01 * sinf(t * 0.023), pitch: pitch) * 10
        F.cam.setup(eye: eye, target: target, fovy: narrow ? 0.90 : 0.74, size: size, time: t, far: 12000)
        F.L = light()
        F.cam.sunDir = V4(F.L.dir, F.L.night)
        F.cam.sunCol = V4(F.L.col, F.alt)
        F.cam.p3 = V4(F.L.sun, shared.world.moon)
        let c = F.cam.viewProj * V4(bPos + V3(0, 0.6, 0), 1)
        if case .idle = phase, CamView.primary { seen = V2(c.x, -c.y) / c.w * 0.5 + 0.5 }
        return F
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        let F = frame(size, phase), L = F.L, root = F.root, burn = F.burn, bYaw = F.bYaw, bRoll = F.bRoll
        var cam = F.cam
        e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(size.x), height: Double(size.y), znear: 0, zfar: 0.9))

        // lights for the balloon and the mascot: the sky's soft fill from our side, the sun or the moon as the key when it is
        // behind us and as a rim when it is ahead, the bright cloud below, the burner and the lantern
        let lamp = smooth(0.25, 0.8, L.night + 0.5 * shared.world.dusk * (1 - smooth(-0.03, 0.05, L.elev)))
        let front = smooth(-0.25, 0.6, L.dir.z)
        let warm = V3(1.0, 0.50, 0.18)
        let fill = L.zen * 1.5 + L.hor * 0.55 + V3(0.02, 0.026, 0.045) + V3(0.02, 0.03, 0.06) * L.night
        let keyDir = simd_normalize(V3(-0.35, 0.55, 0.8) * (1 - front) + L.dir * front + V3(0.5, 0.0, 0.5) * lamp)
        var rig = LightRig(keyDir: V4(keyDir, 0), keyCol: V4(fill * (1 + 0.5 * (1 - front)) + L.col * 0.27 * front + warm * (0.42 * lamp + 0.42 * burn), 0),
                           rimDir: V4(L.dir, shared.world.dusk), rimCol: V4(L.col * 0.8, 0),
                           ambTop: V4(L.zen * 0.9 + L.hor * 0.25 + warm * (0.06 * lamp + 0.5 * burn), 0),
                           ambBot: V4(L.shade * 0.9 + L.col * 0.10 + warm * 0.05 * lamp, 0),
                           fog: V4(L.hor, 0.0004))

        // (the evening light is red enough for the land; on felt and willow it would wash away their own colour)
        let tint = 0.55 * shared.world.dusk
        func own(_ c: V4) -> V4 { let y = 0.30 * c.x + 0.60 * c.y + 0.10 * c.z; return V4(mix(V3(c.x, c.y, c.z), V3(1.03, 1.0, 0.94) * y, tint), c.w) }
        rig.keyCol = own(rig.keyCol); rig.rimCol = own(rig.rimCol); rig.ambTop = own(rig.ambTop); rig.ambBot = own(rig.ambBot)
        var soft = cam; soft.sunCol = own(cam.sunCol)

        // ---- the mascot in the basket
        var pose = Pose()
        pose.scale = 0.78
        let local = V3(-0.03, 0.33, 0.08)
        let wp = root * V4(local, 1)
        pose.pos = V3(wp.x, wp.y, wp.z)
        let g = glance(t)
        // he looks into the valley, whichever side of it we hang on
        let side: Float = root.columns.3.x > 0 ? -1 : 1, us = CloudsLook.facing
        pose.yaw = bYaw + us + side * (mixf(0.42 + 0.12 * sinf(t * 0.05), 0.05, g) - us)
        pose.roll = bRoll + 0.015 * sinf(t * 0.6)
        pose.pitch = 0.01 * sinf(t * 0.5)
        pose.open = eyeOpen(t)
        pose.look = V2(side * mixf(0.55 + 0.25 * sinf(t * 0.13), 0.0, g), mixf(0.05 + 0.08 * sinf(t * 0.21), 0.12, g))
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 0.1 * sinf(t * 0.7 + fi)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * 0.04
        }
        shared.drawMascot(e, cam: &soft, pose: shared.activity(pose, plan: plan, t: t), rig: &rig)

        // ---- the balloon
        e.setRenderPipelineState(objPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(vb, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        // (the lantern and the burner light the balloon in its own shader)
        var own = rig
        own.keyCol -= V4(warm * (0.42 * lamp + 0.42 * burn), 0)
        own.ambTop -= V4(warm * (0.06 * lamp + 0.5 * burn), 0)
        own.ambBot -= V4(warm * 0.05 * lamp, 0)
        e.setFragmentBytes(&own, length: MemoryLayout<LightRig>.stride, index: 3)
        var ou = CloudsObjU(model: root, params: V4(burn, cloth, 0, lamp))
        e.setVertexBytes(&ou, length: MemoryLayout<CloudsObjU>.stride, index: 2)
        e.setFragmentBytes(&ou, length: MemoryLayout<CloudsObjU>.stride, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)

        // ---- far off: the peaks, then the sky, both behind the clouds. They get the last tenth of the depth range.
        e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(size.x), height: Double(size.y), znear: 0.9, zfar: 1))
        land.draw(e, &v, cam: &cam, sky: &u, atmos: atmos)
        village.draw(e, &v, land: land)
        trees.draw(e, &v)
        var far = cam, dull = own
        far.viewProj = v.viewProj; far.camPos = V4(v.eye.x, v.eye.y, v.eye.z, t); far.sunDir = V4(L.land, L.night); dull.fog = V4()
        life.draw(e, &v, land: land, cam: &far, rig: &dull, atmos: atmos, balloon: (vb, ib, count), lamp: lamp)
        trees.drawShadows(e, &v, land: land)               // (after everything solid: the chip then never paints land that a tree hides)
        e.setRenderPipelineState(skyPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<CloudsU>.stride, index: 2)
        atmos.bind(e)
        var su = StarU(turn: shared.sky.turn(latitude: shared.world.latitude, facing: bearing), bright: 2.1, haze: 0.05)
        su.more.z = glow
        e.setFragmentBytes(&su, length: MemoryLayout<StarU>.stride, index: 6)
        e.setFragmentTexture(shared.sky.milky, index: 8)
        vclouds?.bind(e)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        let h = shared.world.hour, hearths = max(smooth(5.4, 6.2, h) * smooth(9.4, 8.4, h), smooth(16.4, 17.2, h) * smooth(21.5, 20, h)) * (1 - 0.8 * wet)
        water.draw(e, &v, land: land)
        life.drawAir(e, &v, land: land, size: size)
        village.drawAir(e, &v, land: land, dark: lamp, smoke: hearths, px: 2 * u.up.w / size.y)
        if L.night > 0.3 || F.alt > 0.05 {
            e.setVertexBytes(&u, length: MemoryLayout<CloudsU>.stride, index: 4); e.setVertexBytes(&v, length: MemoryLayout<ValleyU>.stride, index: 5)
            e.setVertexTexture(vclouds?.texture ?? shared.blank, index: VClouds.texIndex)
            shared.sky.draw(e, cam: &cam, u: &su, pso: starPSO)
        }
        e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(size.x), height: Double(size.y), znear: 0, zfar: 0.9))
        life.drawNear(e, &v, land: land, cam: &cam, sky: &u)
    }

    /// 0…1: every so often the mascot turns from the view to glance at us for a few seconds.
    private func glance(_ t: Float) -> Float {
        let period: Float = 31
        let k = (t / period).rounded(.down)
        let start = hash2i(Int32(k), 77) * 18
        let ph = t - k * period - start
        return smooth(0, 0.9, ph) * (1 - smooth(4.5, 5.6, ph))
    }
}
