// Clawper — the rainy window. A deep window seat in an old house above a small hill town, in the monsoon: the mascot sits in a knitted
// cushion between a paper lamp and the wet pane and looks out; a mug steams beside it. Drops stand on the glass, each with the town upside
// down in it; now and then a heavy one lets go. The pointer or a dragged window wipes the misted pane clear, and the town is seen sharp.
// Arriving (out of the dark): pressed up to the wet glass, then back into the room. Leaving: up to the glass, the rain eases, and we tilt up
// to the clearing sky: stars by night, blue by day.
// The hour shows (RainHour): deep blue before dawn, silver mornings, a low sun under the clouds on some afternoons, the first lamps in the
// blue hour, the lit town at night, and after midnight only the street lamps.
// Rare moments: far lightning (`rain.lightning`), a cat on the roof opposite (`rain.cat`), and a power cut (`rain.powercut`): the whole town
// goes dark at once and comes back street by street.
// The town is in RainTown.swift, what drives through it in RainCars.swift, the room in RainRoom.swift; shaders 60 to 64.
import Foundation
import Metal
import simd

/// = RainU in 60_rain.metal, where each part is explained.
private struct RainU {
    var lamp = V4(), room = V4(), sky = V4(), sun = V4(), sunDir = V4(), beam = V4(), amb = V4(), skyLo = V4(), skyHi = V4(), lights = V4(), rain = V4()
    var seat = V4(), turn = V4(), cat = V4(), cat2 = V4(), near = V4(), leaf = V4(), visit = V4(), clear = V4()
}
/// A drop that stands on the pane, and one that runs down it (= in 63_rain_glass.metal).
private struct RainDrop { var a = V4(); var b = V4() }
private struct RainRun { var a = V4(); var b = V4() }

/// How far a running drop is from its column at this height (= rain_way in 63_rain_glass.metal).
private func rainWayOff(_ y: Float, _ own: Float) -> Float {
    func line(_ x: Float) -> Float { let i = x.rounded(.down), f = x - i; return mixf(hash2i(Int32(i), 71), hash2i(Int32(i) + 1, 71), f * f * (3 - 2 * f)) }
    return (line(y * 5.5 + own) - 0.5) * 0.050 + (line(y * 19 + own * 1.7) - 0.5) * 0.0075
}

/// The light of an hour.
private struct RainHour {
    var h: Float
    var low, high: V3        // the sky, low down and high up
    var town: V3             // what that leaves for the town
    var window: V3           // what comes in
    var lamp: Float          // the paper lamp
    var room: V3             // the lamp behind us, and daylight from the other windows
    var on: Float            // the town's lamps
    var keep: Float          // up to which one they are lit
    static let day: [RainHour] = [
        RainHour(h: 0.0, low: V3(0.026, 0.028, 0.042), high: V3(0.007, 0.011, 0.024), town: V3(0.020, 0.026, 0.044), window: V3(0.052, 0.072, 0.118), lamp: 0.92, room: V3(0.125, 0.078, 0.045), on: 1.0, keep: 0.62),
        RainHour(h: 1.2, low: V3(0.021, 0.025, 0.041), high: V3(0.006, 0.010, 0.024), town: V3(0.018, 0.025, 0.044), window: V3(0.050, 0.072, 0.124), lamp: 0.72, room: V3(0.090, 0.059, 0.038), on: 1.0, keep: 0.33),
        RainHour(h: 4.4, low: V3(0.022, 0.030, 0.052), high: V3(0.007, 0.013, 0.030), town: V3(0.020, 0.030, 0.054), window: V3(0.055, 0.082, 0.142), lamp: 0.62, room: V3(0.084, 0.059, 0.042), on: 1.0, keep: 0.30),
        RainHour(h: 5.7, low: V3(0.070, 0.115, 0.205), high: V3(0.026, 0.052, 0.120), town: V3(0.062, 0.100, 0.175), window: V3(0.115, 0.180, 0.310), lamp: 0.58, room: V3(0.088, 0.069, 0.056), on: 0.95, keep: 0.36),
        RainHour(h: 6.6, low: V3(0.260, 0.310, 0.370), high: V3(0.130, 0.185, 0.270), town: V3(0.230, 0.280, 0.330), window: V3(0.390, 0.480, 0.570), lamp: 0.40, room: V3(0.120, 0.112, 0.105), on: 0.60, keep: 0.30),
        // silver, low down between the hills, and the room still half dark
        RainHour(h: 8.0, low: V3(0.930, 0.985, 0.930), high: V3(0.330, 0.440, 0.500), town: V3(0.470, 0.600, 0.490), window: V3(0.860, 0.985, 0.930), lamp: 0.0, room: V3(0.200, 0.198, 0.182), on: 0.0, keep: 0.2),
        RainHour(h: 9.8, low: V3(1.000, 1.030, 0.950), high: V3(0.420, 0.530, 0.560), town: V3(0.560, 0.690, 0.540), window: V3(0.950, 1.050, 0.970), lamp: 0.0, room: V3(0.230, 0.224, 0.200), on: 0.0, keep: 0.2),
        // the heaviest rain of the day: green and heavy, and even light
        RainHour(h: 12.0, low: V3(0.400, 0.490, 0.440), high: V3(0.270, 0.345, 0.335), town: V3(0.440, 0.590, 0.400), window: V3(0.500, 0.600, 0.520), lamp: 0.0, room: V3(0.250, 0.262, 0.225), on: 0.0, keep: 0.2),
        RainHour(h: 13.6, low: V3(0.460, 0.520, 0.460), high: V3(0.300, 0.360, 0.355), town: V3(0.460, 0.580, 0.410), window: V3(0.540, 0.610, 0.530), lamp: 0.0, room: V3(0.250, 0.250, 0.212), on: 0.0, keep: 0.2),
        // the clouds lift a hand's breadth off the hills
        RainHour(h: 15.8, low: V3(0.930, 0.700, 0.440), high: V3(0.235, 0.260, 0.300), town: V3(0.420, 0.410, 0.340), window: V3(0.520, 0.480, 0.420), lamp: 0.50, room: V3(0.165, 0.138, 0.108), on: 0.10, keep: 0.2),
        RainHour(h: 17.3, low: V3(0.700, 0.440, 0.300), high: V3(0.130, 0.160, 0.235), town: V3(0.255, 0.260, 0.265), window: V3(0.330, 0.315, 0.340), lamp: 0.74, room: V3(0.135, 0.103, 0.075), on: 0.50, keep: 0.24),
        RainHour(h: 18.4, low: V3(0.200, 0.220, 0.310), high: V3(0.075, 0.108, 0.200), town: V3(0.155, 0.185, 0.260), window: V3(0.215, 0.270, 0.390), lamp: 0.82, room: V3(0.130, 0.090, 0.060), on: 0.85, keep: 0.62),
        RainHour(h: 19.1, low: V3(0.090, 0.112, 0.195), high: V3(0.030, 0.050, 0.120), town: V3(0.070, 0.095, 0.160), window: V3(0.120, 0.165, 0.280), lamp: 0.95, room: V3(0.132, 0.084, 0.051), on: 1.0, keep: 1.1),
        RainHour(h: 20.2, low: V3(0.038, 0.042, 0.068), high: V3(0.010, 0.017, 0.040), town: V3(0.030, 0.038, 0.062), window: V3(0.064, 0.088, 0.146), lamp: 1.0, room: V3(0.132, 0.082, 0.048), on: 1.0, keep: 1.1),
        RainHour(h: 23.0, low: V3(0.030, 0.032, 0.048), high: V3(0.008, 0.012, 0.027), town: V3(0.022, 0.028, 0.047), window: V3(0.055, 0.075, 0.124), lamp: 1.0, room: V3(0.132, 0.081, 0.047), on: 1.0, keep: 0.92),
        RainHour(h: 24.0, low: V3(0.026, 0.028, 0.042), high: V3(0.007, 0.011, 0.024), town: V3(0.020, 0.026, 0.044), window: V3(0.052, 0.072, 0.118), lamp: 0.92, room: V3(0.125, 0.078, 0.045), on: 1.0, keep: 0.62),
    ]
    static func at(_ h: Float) -> RainHour {
        var i = 0
        while i < day.count - 2, day[i + 1].h <= h { i += 1 }
        let a = day[i], b = day[i + 1], k = ease(clamp01((h - a.h) / (b.h - a.h)))
        func m(_ x: V3, _ y: V3) -> V3 { x + (y - x) * k }
        return RainHour(h: h, low: m(a.low, b.low), high: m(a.high, b.high), town: m(a.town, b.town), window: m(a.window, b.window), lamp: mixf(a.lamp, b.lamp, k), room: m(a.room, b.room), on: mixf(a.on, b.on, k), keep: mixf(a.keep, b.keep, k))
    }
}

/// A soft flash: quick rise to 1 at `at`, then a slow exponential fade (in moment progress units).
private func rainPulse(_ p: Float, _ at: Float, _ decay: Float) -> Float { p < at ? smooth(at - 0.012, at, p) : expf(-(p - at) / decay) }

final class RainStop: Stop {
    let name = "Rainy Window"
    let arrives = Channel.dark
    let leaves = Channel.sky
    let pivot: Float = 1.25
    private let gpu: GPU
    private let shared: SharedObjects
    private var town: RainTown
    private let pictures: RainTown.Pictures
    private let room: RainRoom.Painted
    private let sides: RainSides          // the rest of the room, for more screens
    private let roomPSO, downPSO, mascotPSO, panePSO, dropPSO, runPSO, steamPSO, softPSO, halfPSO, discPSO, carPSO, leafPSO, trackPSO: MTLRenderPipelineState
    private let shadePSO, wipePSO, rimPSO: MTLComputePipelineState
    private let film, beads, soft, half, leaf, tracks, shade, wipe, unwiped: MTLTexture
    private let lampVB, dropVB, rimVB: MTLBuffer
    private let dropCount: Int
    private let traffic: RainTraffic
    /// (counted exactly: somebody may stay here for days, and then the vehicles must still drive evenly)
    private var clock: Double = 40
    private var t: Float { Float(clock) }
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()
    private var look = RainU(), runs = [RainRun](repeating: RainRun(), count: RainStop.columns + RainStop.pushed)
    private var body = Pose()
    private var cam = Cam()

    /// where the low sun stands over the town (tangents), and the way to it from the room
    private static let sunAt = V2(0.13, 0.205)
    private static let sunWay = simd_normalize(V3(0.8660254 * sunAt.x - 0.5, sunAt.y, -0.5 * sunAt.x - 0.8660254))

    /// The shapes that take the processor longest: made side by side while the shaders are prepared.
    private final class Made: @unchecked Sendable { var town: RainTown!, room: RainRoom!, sides: SidesRoom!, drops: [RainDrop] = [], cars: [RainCars.Shape] = [] }

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        let small = quality == .low, made = Made(), making = DispatchGroup(), side = DispatchQueue.global(qos: .userInitiated)
        side.async(group: making) { made.town = RainTown() }
        side.async(group: making) { made.room = RainRoom() }
        side.async(group: making) { made.sides = SidesRoom() }
        side.async(group: making) { made.drops = RainStop.scatter(small ? 0.6 : 1) }
        side.async(group: making) { made.cars = RainTraffic.shapes() }
        defer { making.wait() }
        roomPSO = try gpu.pso("rain_room_vs", "rain_room_fs")
        mascotPSO = try gpu.pso("mascot_vs", "rain_mascot_fs")
        panePSO = try gpu.pso("rain_pane_vs", "rain_pane_fs")
        steamPSO = try gpu.pso("rain_steam_vs", "rain_steam_fs", blend: .additive)
        /// laid over what is there (the colour already weighed by how much it covers)
        func over(_ vs: String, _ fs: String, samples: Int, depth: Bool, format: MTLPixelFormat = GPU.hdr, _ op: MTLBlendOperation = .add) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            guard let v = gpu.lib.makeFunction(name: vs), let f = gpu.lib.makeFunction(name: fs) else { throw JourneyError(description: "missing shader \(vs)/\(fs)") }
            d.vertexFunction = v; d.fragmentFunction = f; d.rasterSampleCount = samples
            if depth { d.depthAttachmentPixelFormat = GPU.depthFmt }
            let c = d.colorAttachments[0]!
            c.pixelFormat = format; c.isBlendingEnabled = true; c.rgbBlendOperation = op; c.alphaBlendOperation = op
            c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = op == .max ? .one : .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = op == .max ? .one : .oneMinusSourceAlpha
            return try gpu.device.makeRenderPipelineState(descriptor: d)
        }
        downPSO = try over("rain_down_vs", "rain_down_fs", samples: GPU.samples, depth: true)
        dropPSO = try over("rain_drop_vs", "rain_drop_fs", samples: GPU.samples, depth: true)
        runPSO = try over("rain_run_vs", "rain_drop_fs", samples: GPU.samples, depth: true)
        softPSO = try gpu.pso("fsq_vs", "rain_soft_fs", samples: 1, depth: false)
        halfPSO = try gpu.pso("fsq_vs", "rain_half_fs", samples: 1, depth: false)
        discPSO = try gpu.pso("rain_lampdisc_vs", "rain_disc_fs", samples: 1, depth: false, blend: .additive)
        carPSO = try gpu.pso("rain_cardisc_vs", "rain_disc_fs", samples: 1, depth: false, blend: .additive)
        leafPSO = try over("rain_leaf_vs", "rain_leaf_fs", samples: 1, depth: false)
        trackPSO = try over("rain_track_vs", "rain_track_fs", samples: 1, depth: false, format: .rg8Unorm, .max)
        func work(_ n: String) throws -> MTLComputePipelineState {
            guard let f = gpu.lib.makeFunction(name: n) else { throw JourneyError(description: "missing \(n)") }
            return try gpu.device.makeComputePipelineState(function: f)
        }
        shadePSO = try work("rain_shade"); wipePSO = try work("rain_wipe"); rimPSO = try work("rain_rim")

        making.wait()
        town = made.town
        traffic = try RainTraffic(gpu: gpu, shapes: made.cars) { try over($0, $1, samples: $2, depth: $3) }
        made.cars = []
        pictures = try RainTown.paint(gpu, town, small: small)
        town.mesh = RainMesh()          // (painted: only its lamps and its road are needed from now on)
        room = try RainRoom.paint(gpu, made.room, sun: RainStop.sunWay, small: small)
        sides = try RainSides(gpu: gpu, room: made.sides, bake: room.bake, small: small)
        made.sides = nil
        film = try RainRoom.picture(gpu, "rain_film_fs", 512, 512)
        beads = try RainRoom.picture(gpu, "rain_beads_fs", 1024, 1024)
        soft = gpu.tex(1024, 512, GPU.hdr, [.renderTarget, .shaderRead], .private)
        half = gpu.tex(1280, 640, GPU.hdr, [.renderTarget, .shaderRead], .private)
        wipe = gpu.tex(1024, 576, GPU.hdr, [.shaderRead, .shaderWrite], .private)
        unwiped = gpu.tex(1, 1, GPU.hdr, [.shaderRead], .shared)
        unwiped.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: [UInt64(0)], bytesPerRow: 8)
        rimVB = gpu.buf([RainDrop](repeating: RainDrop(), count: RainStop.rim))
        leaf = gpu.tex(512, 256, GPU.hdr, [.renderTarget, .shaderRead], .private)
        tracks = gpu.tex(1024, 768, .rg8Unorm, [.renderTarget, .shaderRead], .private)
        shade = gpu.tex(240, 160, GPU.hdr, [.shaderRead, .shaderWrite], .private)
        lampVB = gpu.buf(town.lamps)
        let drops = made.drops
        dropVB = gpu.buf(drops); dropCount = drops.count
    }

    /// Where the drops stand: the big ones first, the smaller ones in the gaps between them.
    private static func scatter(_ share: Float) -> [RainDrop] {
        var r = Rng(0xD409), out: [RainDrop] = []
        let cell: Float = 0.014, nx = Int(2 * RainRoom.wide / cell) + 2, ny = Int(RainRoom.high / cell) + 2
        var grid = [[Int32]](repeating: [], count: nx * ny)
        for (n, r0, r1, comes) in [(420, 0.0052, 0.0090, 0), (2600, 0.0030, 0.0056, 0), (9000, 0.0016, 0.0031, 0), (15000, 0.0008, 0.0016, 0), (1500, 0.0011, 0.0030, 1)] as [(Int, Float, Float, Int)] {
            for _ in 0..<Int(Float(n) * share) {
                let k = r.next(), size = r0 + (r1 - r0) * k * k, p = V2(r.range(-1, 1) * RainRoom.wide, r.next() * RainRoom.high)
                let cx = Int((p.x + RainRoom.wide) / cell), cy = Int(p.y / cell)
                var fits = true
                for y in max(0, cy - 1)...min(ny - 1, cy + 1) where fits { for x in max(0, cx - 1)...min(nx - 1, cx + 1) where fits {
                    for i in grid[y * nx + x] { let q = out[Int(i)].a; if simd_distance(V2(q.x, q.y), p) < (q.z + size) * 1.12 { fits = false; break } }
                } }
                guard fits else { continue }
                grid[cy * nx + cx].append(Int32(out.count))
                let bend = 0.05 + 0.13 * size / 0.008
                out.append(RainDrop(a: V4(p.x, p.y, size, r.next()), b: V4(r.range(-1, 1) * bend, r.range(-1, 1) * bend, r.range(-1, 1) * bend * 0.6, Float(comes))))
            }
        }
        return out
    }

    // ------------------------------------------------------------------ per frame
    func step(dt: Float) { clock += Double(dt); gather(); sides.step(dt: dt, desk: shared.world.desk) }

    /// Water that was pushed aside and runs down: from the edge under the pointer's way, and from under a window that is dragged off.
    private struct Push { var at = V2(), born: Float = -99, own: Float = 0 }        // at: on the main screen, as in Desk
    private static let pushed = 6
    private var pushes = [Push](repeating: Push(), count: RainStop.pushed), nextPush = 0, wipedFor: Float = 0, held: Set<UInt32> = []
    private func gather() {
        let d = shared.world.desk
        guard d.on else { return }
        func push(_ at: V2, after: Float) {
            guard t - pushes[nextPush].born > 14 else { return }
            pushes[nextPush] = Push(at: at, born: t + after, own: hash2i(Int32(truncatingIfNeeded: Int(t * 60)), Int32(nextPush)))
            nextPush = (nextPush + 1) % RainStop.pushed
        }
        if d.over > 0.5 {
            wipedFor += simd_length(V2((d.pointer.x - d.pointerBefore.x) * d.aspect, d.pointer.y - d.pointerBefore.y))
            if wipedFor > 0.8 { wipedFor = 0; push(d.pointer + V2(0, 0.052), after: 0.5) }
        }
        for w in d.windows {
            let was = held.contains(w.id)
            if w.moving > 0.5, !was {
                held.insert(w.id)
                for k in 0..<2 { push(V2(w.rect.x + w.width * (0.16 + 0.42 * Float(k) + 0.26 * hash2i(Int32(truncatingIfNeeded: Int(t * 60)), Int32(k + 9))), w.rect.w + 0.008), after: 0.7 + 1.3 * Float(k)) }
            } else if w.moving < 0.1, was { held.remove(w.id) }
        }
    }
    /// Those drops now, on the pane as this screen sees it.
    private func runPushed() {
        for (k, p) in pushes.enumerated() {
            let i = RainStop.columns + k, tau = t - p.born
            guard tau > 0, tau < 40, rainOnly else { runs[i].b.z = 0; continue }
            let q = cam.invViewProj * V4((p.at.x - CamView.screensX) * 2 - 1, 1 - (p.at.y - CamView.screensY) * 2, 0.5, 1), d = V3(q.x, q.y, q.z) / q.w - V3(cam.camPos.x, cam.camPos.y, cam.camPos.z)
            guard d.z < -1e-4 else { runs[i].b.z = 0; continue }
            let s = -cam.camPos.z / d.z, top = cam.camPos.y + d.y * s, x = cam.camPos.x + d.x * s
            guard abs(x) < RainRoom.wide, top > 0.05, top < RainRoom.high else { runs[i].b.z = 0; continue }
            // it swells first, then goes in fits and starts
            let go = max(tau - 1.4, 0), v = 0.075 + 0.05 * p.own, w = 1.1 + 0.6 * p.own, way = go - (0.75 / w) * sinf(go * w) * smooth(0, 1.2, go), own = p.own * 90
            let y = top - v * way, speed = 1 - 0.75 * cosf(go * w)
            var run = RainRun(a: V4(y, 0, 0.0040 + 0.0012 * p.own, top), b: V4(own, v, smooth(0, 1.4, tau), clamp01(speed * 0.5) * smooth(0, 0.6, go)))
            run.a.y = x - rainWayOff(top, own)
            runs[i] = run
        }
    }
    private var rainOnly: Bool { look.skyLo.w < 0.01 }

    /// Each visit: a drizzle, steady rain or a downpour with gusts (heavier in the monsoon); the sun looks in on some afternoons.
    private var pour: Float = 0.6, gust: Float = 0, sunny: Float = 0      // pour: 0 a drizzle … 1 a downpour
    private var came: Float = 40, sunFrom: Float = 20, mist: Float = 0.7
    private var stand = V3(), shift = V2(), hangs = V2(0.5, 0.5)           // where we stand, how the drops lie, where the leaf hangs
    private var steamy: Float = 1          // how misted the pane is this time
    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.nap, .hum, .curious])
        guard visit.seed != 0 else { return }
        clock = Double(40 + visit.r(1) * 1200)
        pushes = pushes.map { _ in Push() }; held = []; wipedFor = 0
        came = t
        pour = min(1, 0.08 + 0.78 * visit.r(2) + 0.22 * shared.world.season.rain)
        gust = smooth(0.55, 0.95, pour)
        sunny = visit.r(5) < 0.80 ? 1 : 0; sunFrom = 8 + 26 * visit.r(12)
        steamy = 0.50 + 0.56 * visit.r(6); mist = 0.45 + 0.55 * visit.r(11)
        stand = V3(visit.r(7) - 0.5, visit.r(8) - 0.5, visit.r(9) - 0.5)
        shift = V2(visit.r(13), visit.r(14)); hangs = V2(visit.r(15), visit.r(16))
    }

    /// The cat's walk along the ridge of the roof opposite: in from the left, sits a while looking around, walks on.
    private static func catPath(_ p: Float) -> (Float, Float, Float) {
        let x = p < 0.14 ? 0.30 * p / 0.14 : p < 0.66 ? 0.30 : mixf(0.30, 1, (p - 0.66) / 0.34)
        return (x, smooth(0.14, 0.19, p) * (1 - smooth(0.61, 0.66, p)), smooth(0.24, 0.30, p) * (1 - smooth(0.46, 0.52, p)))
    }

    /// how many places for drops along the edge of what was wiped (= RAIN_RIM in 63_rain_wipe.metal)
    private static let rim = 92 * 52
    /// somebody wiped the glass a moment ago (it takes about a minute to mist over again)
    private var wiping: Bool { (shared.world.desk.on && shared.world.desk.calm < 92) || knobs.has("WIPED") }

    static let columns = 64
    /// The drops running down the pane now. Each lets go, runs in fits and starts, and is off the pane long before the next one in its column.
    private func run(_ much: Float) {
        for k in 0..<RainStop.columns {
            let c = Int32(k), P = 34 + 26 * hash2i(c, 1), u = t + hash2i(c, 2) * P * 3, n = (u / P).rounded(.down), ev = Int32(truncatingIfNeeded: Int(n)), tau = u - n * P
            guard hash3i(c, ev, 3) <= 0.40 * much else { runs[k].b.z = 0; continue }
            let v = 0.085 + 0.13 * hash3i(c, ev, 4), top = 1.43 - 0.95 * powf(hash3i(c, ev, 5), 1.5), r = 0.0036 + 0.0030 * hash3i(c, ev, 8), own = hash3i(c, ev, 9) * 90
            // it swells where it stands, then goes; it halts, gathers, and goes on
            let wait: Float = 2.5, go = max(tau - wait, 0), w = 0.9 + 0.7 * hash3i(c, ev, 6), way = go - (0.80 / w) * sinf(go * w) * smooth(0, 1.5, go) + 0.18 * sinf(go * 2.7 + own)  - 0.18 * sinf(own)
            let speed = 1 - 0.80 * cosf(go * w) , x = ((Float(k) + 0.15 + 0.7 * hash3i(c, ev, 7)) / Float(RainStop.columns) * 2 - 1) * RainRoom.wide
            let y = top - v * max(way, 0), fell = clamp01((top - y) / 1.0)
            runs[k] = RainRun(a: V4(y, x, r * (1 + 0.45 * fell), top), b: V4(own, v, smooth(0, 2.2, tau), clamp01(speed * 0.55) * smooth(0, 0.6, go)))
        }
    }

    /// Everything of this moment: the camera, the light, the weather, the mascot.
    private func compose(_ size: V2, _ phase: Phase) {
        let aspect = size.x / size.y, narrow = 1 - smooth(1.0, 1.45, aspect)
        // from the room, off to the right, across the seat and out of the window; turned so that the mascot has its place in any shape of picture
        var eye = V3(0.50, 0.375, 1.10) + V3(0.03, 0.08, 0.32) * narrow
        eye += V3(stand.x * 0.17, stand.y * 0.055, stand.z * 0.11) * (1 - narrow)
        eye += V3(sinf(t * 0.031) * 0.022, sinf(t * 0.043) * 0.010, sinf(t * 0.023) * 0.018)
        var fovy = mixf(0.63, 0.80, narrow)
        let seat = RainRoom.seat, across = tanf(fovy / 2) * aspect, yaw = atan2f(seat.x - eye.x, eye.z - seat.z) - atanf(mixf(-0.315 + 0.05 * stand.z, -0.05, narrow) * across)
        var target = eye + dirFrom(yaw: yaw, pitch: mixf(-0.142, -0.13, narrow)) * 1.6 + V3(sinf(t * 0.027) * 0.012, 0, 0)
        var rainK: Float = 1, drops: Float = 1, stars: Float = 0, bokeh: Float = 1
        switch phase {
        case .idle: break
        case .arriving(let a):
            // pressed up to the wet glass, then back into the room
            let k = powf(ease(clamp01((a - 0.06) / 0.94)), 1.35), e0 = V3(-0.10, 0.52, 0.15), t0 = e0 + dirFrom(yaw: -0.42, pitch: -0.03) * 1.2
            // (away from the glass first, and high, so that the mascot comes into view from a distance)
            eye = V3(mixf(e0.x, eye.x, k), mixf(e0.y, eye.y, powf(k, 1.6)), mixf(e0.z, eye.z, powf(k, 0.6)))
            let kt = powf(k, 1.2)
            target = V3(mixf(t0.x, target.x, kt), mixf(t0.y, target.y, powf(k, 2.0)), mixf(t0.z, target.z, kt))
            fovy = mixf(0.62, fovy, k)
            bokeh = mixf(1.5, 1, k)
        case .leaving(let l):
            // the rain eases; we go up to the glass and tilt up to a clearing, starry sky
            let k = ease(clamp01(l / 0.85)), tilt = ease(clamp01((l - 0.18) / 0.62)), e1 = V3(-0.04, 0.70, 0.075)
            let mid = e1 + dirFrom(yaw: -0.42, pitch: -0.05) * 1.2, up = e1 + dirFrom(yaw: -0.12, pitch: 0.86) * 2
            eye = eye + (e1 - eye) * k
            target = target + (mid - target) * ease(clamp01(l / 0.3))
            target = target + (up - target) * tilt
            rainK = 1 - 0.95 * ease(l / 0.55); drops = 1 - ease((l - 0.06) / 0.30); stars = ease((l - 0.22) / 0.36)
            bokeh = mixf(1, 1.2, k)
        }
        cam.setup(eye: eye, target: target, fovy: fovy, size: size, time: t, near: 0.02, far: 100)

        // ---- the hour
        let w = shared.world, H = RainHour.at(w.hour)
        var idle = false
        if case .idle = phase { idle = true }
        look.lamp = V4(RainRoom.lamp, H.lamp)
        look.room = V4(H.room, clamp01(H.lamp * 1.05))
        // the low sun: it finds a gap soon after we arrive, and again every few minutes
        let since = t - came, round = (since - sunFrom).truncatingRemainder(dividingBy: 250), gapOpen = since < sunFrom ? 0 : smooth(0, 14, round) * (1 - smooth(125, 150, round))
        let when = smooth(15.2, 16.2, w.hour) * (1 - smooth(17.7, 18.35, w.hour)), sun = sunny * when * gapOpen * (1 - stars)
        // (when the sun comes in under the clouds the whole sky turns to gold with it)
        let gold = V3(1, 1, 1) + (V3(1.10, 0.86, 0.62) - V3(1, 1, 1)) * sun
        look.skyLo = V4(H.low * gold, stars); look.skyHi = V4(H.high * (V3(1, 1, 1) + (gold - V3(1, 1, 1)) * 0.25), steamy * (1 - 0.35 * w.day) * (1 - 0.8 * stars))
        // in the morning the light sky lies low and comes in as a clear patch; later on the clouds only leave a gap over the hills
        let early = smooth(6.4, 8.2, w.hour) * (1 - smooth(10.2, 11.8, w.hour)), gap = smooth(14.2, 15.8, w.hour) * (1 - smooth(18.2, 19.4, w.hour))
        look.amb = V4(H.town, mist * (smooth(5.4, 7.4, w.hour) * (1 - smooth(10.2, 11.8, w.hour)) + 0.35 * gap))
        look.sun = sun > 0.001 ? V4(V3(1.0, 0.50, 0.18) * (2.3 - 0.5 * smooth(16.5, 18.2, w.hour)) * sun, sun) : V4()
        look.sunDir = V4(RainStop.sunAt.x, RainStop.sunAt.y, early, 0)
        look.beam = V4(RainStop.sunWay, max(gap, 0.55 * early))
        look.sky = V4(H.window + V3(0.10, 0.05, 0.01) * sun, 0)
        look.clear = V4(w.day, w.dusk, w.night, 0)
        look.lights = V4(H.on, H.keep, 2, bokeh)
        if idle, let p = w.moment("rain.lightning", t: t, every: 300, lasts: 10, chance: 0.5, salt: 41) {
            // two soft pulses with a faint flicker before the first, far off behind the hills
            let f = 0.22 * rainPulse(p, 0.27, 0.012) + 0.68 * rainPulse(p, 0.31, 0.045) + 0.5 * rainPulse(p, 0.45, 0.07)
            look.sky.w = min(f, 1.0) * (1 - 0.6 * w.day)
            look.sunDir.w = -0.1 + 0.55 * hash2i(Int32(truncatingIfNeeded: Int(t / 300)), 913)
            look.sky += V4(0.10, 0.115, 0.15, 0) * look.sky.w
        }
        if idle, let p = w.moment("rain.powercut", t: t, every: 700, lasts: 22, chance: 0.5, salt: 47) {
            // dark at once, and the big lamp in here too; the paper lamp only winks (it has a battery), and the town comes back street by street
            look.lights.z = p < 0.10 ? 2 : p < 0.52 ? -0.2 : mixf(-0.05, 1.05, powf((p - 0.52) / 0.42, 1.25))
            let dim = smooth(0.10, 0.106, p) * (1 - smooth(0.60, 0.64, p))
            look.room *= V4(repeating: 1 - 0.55 * dim); look.lamp.w *= 1 + 0.10 * dim; look.room.w *= 1 - 0.8 * dim
        }
        look.cat = V4(); look.near = V4()
        if idle, let p = w.moment("rain.cat", t: t, every: 420, lasts: 24, chance: 0.5, salt: 43) {
            let (x, sit, turn) = RainStop.catPath(p), a = town.catWalk.0, b = town.catWalk.1, q = a + (b - a) * x
            look.cat = V4(q.x, q.y, sit, smooth(0, 0.03, p) * (1 - smooth(0.95, 1, p)))
            // and one on our own sill: in from the right, it sits down and looks in, and strolls on behind the mascot
            let stop = 0.42 + 0.14 * narrow            // (on a tall screen further in, where the pane shows)
            let go = p < 0.17 ? stop * smooth(0, 1, p / 0.17 * 0.5 + 0.25 * p / 0.17 + 0.25 * min(1, p / 0.17)) : p < 0.68 ? stop : stop + 0.98 * powf((p - 0.68) / 0.32, 1.25)
            look.near = V4(0.36 - go, go / 0.285 / 0.40 * .pi, smooth(0.165, 0.205, p) * (1 - smooth(0.645, 0.685, p)), 1)
            look.cat2 = V4(x * simd_length(b - a) / 0.0160 / 0.24 * .pi, turn, 0, 0)
        }
        look.cat2.w = knobs.has("WIPED") ? 1 : 0          // (a test: all of the glass wiped clear)

        // ---- the weather
        let gusts = 1 + gust * 0.35 * (vnoise(t * 0.13, 7) - 0.3)
        look.rain = V4(rainK * (0.30 + 0.95 * pour) * gusts, drops, rainK * (0.25 + 1.30 * pour), gust)
        look.visit = V4(shift.x, shift.y, pour, 1 - clamp01(look.lights.z))
        if knobs.has("DRY") { look.rain.y = 0; look.rain.z = 0 }          // (a test: no drops on the glass)
        run(look.rain.z); runPushed()
        let late = smooth(0.4, 1.4, w.hour) * (1 - smooth(4.5, 5.6, w.hour))
        let L = look.lights
        traffic.move(town, t: t, clock: clock, since: since, burn: 0.30 + 0.70 * smooth(0.05, 0.6, H.on), dark: smooth(0.3, 0.9, H.on), late: late, density: max(1200, min(3300, size.y / (2 * tanf(fovy / 2))))) { l in
            L.x * (1 - smooth(L.y - 0.03, L.y + 0.03, l.col.w)) * smooth(l.col.w - 0.02, l.col.w + 0.05, L.z)       // (= rain_on)
        }
        var gone: Float = 0          // (we pass under the leaf before we look up)
        // drops land on the leaf: it dips and swings back
        let hit = Int32(t / 1.9), u = t - Float(hit) * 1.9 - 0.8 * hash2i(hit, 61), dip = u > 0 ? expf(-u * 2.6) * sinf(u * 6.5) * (0.35 + 0.65 * hash2i(hit, 62)) : 0
        if case .leaving(let l) = phase { gone = smooth(0.0, 0.34, l) }
        look.leaf = V4(sinf(t * 0.33) * 0.5 + sinf(t * 0.21 + 1) * 0.5 + gust * 1.2 * (vnoise(t * 0.4, 3) - 0.5), 0.35 * dip * min(1.2, look.rain.x) + 0.2 * sinf(t * 0.27), hangs.x, hangs.y + gone * 2)

        // ---- the mascot: deep in its cushion, looking out, now and then a glance back
        var pose = Pose()
        pose.scale = 0.30; pose.pos = seat
        let glance = smooth(0.55, 0.85, sinf(t * 0.045 + 1.3) * 0.5 + 0.5), peek = smooth(0.7, 0.95, sinf(t * 0.13 + 0.4) * 0.5 + 0.5) * (1 - glance)
        pose.yaw = 1.80 - 0.80 * glance - 0.18 * peek + 0.04 * sinf(t * 0.21)
        pose.pitch = -0.045 + 0.012 * sinf(t * 1.1)          // it leans back a little, and breathes
        pose.roll = 0.015 * sinf(t * 0.37)
        pose.open = eyeOpen(t)
        pose.look = V2(-0.35 * (1 - glance) + 0.25 * sinf(t * 0.09), 0.15 + 0.15 * sinf(t * 0.07) - 0.2 * glance)
        body = shared.lively(shared.activity(pose, plan: plan, t: t), cam: cam)
        if body.placed == nil { let (a, k) = plan.at(t); Stance.sitting(&body, t: t, reach: 0.43, rise: 0.085, awake: a == .nap ? 1 - k : 1) }
        look.seat = V4(body.placed == nil ? body.pos : seat, 1 - w.perch.away)
        look.turn = V4(body.yaw, body.pitch, body.roll, pose.scale)
    }

    /// The small pictures the scene is put together from: the soft town with its lights, the leaf, the tracks on the pane, the mascot's shadow.
    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        compose(size, phase)
        let U = MemoryLayout<RainU>.stride
        traffic.draw(cmd, sharp: wiping, dist: pictures.dist) { e in e.setVertexBytes(&look, length: U, index: 2); e.setFragmentBytes(&look, length: U, index: 2) }
        func pass(_ tex: MTLTexture, _ draw: (MTLRenderCommandEncoder) -> Void) {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = tex; rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].storeAction = .store; rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
            e.setVertexBytes(&look, length: U, index: 2); e.setFragmentBytes(&look, length: U, index: 2)
            draw(e); e.endEncoding()
        }
        func town(_ e: MTLRenderCommandEncoder, _ pso: MTLRenderPipelineState, _ day: MTLTexture, _ lamp: MTLTexture, blur: Float) {
            e.setRenderPipelineState(pso)
            e.setFragmentTexture(day, index: 0); e.setFragmentTexture(lamp, index: 1); e.setFragmentTexture(pictures.dist, index: 2)
            traffic.bind(e)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            traffic.soft(e, radius: blur)
            if look.lights.x > 0.01 {
                var T = V4(t, 0, 0, 0)
                e.setRenderPipelineState(discPSO)
                e.setVertexBuffer(lampVB, offset: 0, index: 0); e.setVertexBytes(&T, length: 16, index: 3)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: self.town.lamps.count)
            }
            if traffic.any {
                e.setRenderPipelineState(carPSO); e.setVertexTexture(pictures.dist, index: 2)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 6)
            }
            e.setRenderPipelineState(leafPSO)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 64)
        }
        pass(soft) { e in town(e, softPSO, pictures.daySoft, pictures.lampSoft, blur: 0.015 * look.lights.w) }
        if wiping {
            let w = look.lights.w
            look.lights.w = w * 0.60
            pass(half) { e in town(e, halfPSO, pictures.day, pictures.lamp, blur: 0.0055) }
            look.lights.w = w
        }
        pass(leaf) { e in e.setRenderPipelineState(leafPSO); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 64) }
        pass(tracks) { e in
            e.setRenderPipelineState(trackPSO)
            runs.withUnsafeBytes { e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 146, instanceCount: runs.count)
        }
        if let c = cmd.makeComputeCommandEncoder() {
            c.setComputePipelineState(shadePSO); c.setTexture(shade, index: 0); c.setBytes(&look, length: U, index: 2)
            c.dispatchThreads(MTLSize(width: shade.width, height: shade.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            if wiping {
                shared.stir.bind(c)
                c.setComputePipelineState(wipePSO); c.setTexture(wipe, index: 0)
                c.dispatchThreads(MTLSize(width: wipe.width, height: wipe.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
                c.setComputePipelineState(rimPSO); c.setBuffer(rimVB, offset: 0, index: 0); c.setBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
                c.dispatchThreads(MTLSize(width: RainStop.rim, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 1, depth: 1))
            }
            c.endEncoding()
        }
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        let C = MemoryLayout<Cam>.stride, U = MemoryLayout<RainU>.stride
        e.setCullMode(.none)
        // first what stands in front, then the room
        let mc = RainRoom.seat + V3(0, 0.1, 0), way = simd_normalize(V3(-0.2, 0.9, 2.4) - mc), l = look
        var rig = LightRig(keyDir: V4(way, 0), keyCol: V4(l.room.x, l.room.y, l.room.z, 0) * 3 + V4(1.0, 0.60, 0.30, 0) * 0.35 * l.lamp.w, rimDir: V4(simd_normalize(V3(-0.25, 0.35, -1)), 0), rimCol: V4(l.sky.x, l.sky.y, l.sky.z, 0) * 0.9,
                           ambTop: V4(l.sky.x, l.sky.y, l.sky.z, 0) * 0.30 + V4(0.02, 0.018, 0.018, 0), ambBot: V4(l.room.x, l.room.y, l.room.z, 0) * 0.5, fog: V4())
        e.setFragmentBytes(&look, length: U, index: 4)
        shared.drawMascot(e, cam: &cam, pose: body, rig: &rig, pso: body.placed == nil ? mascotPSO : nil)
        e.setCullMode(.none)
        e.setRenderPipelineState(roomPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBytes(&cam, length: C, index: 1); e.setFragmentBytes(&cam, length: C, index: 1)
        e.setVertexBytes(&look, length: U, index: 2); e.setFragmentBytes(&look, length: U, index: 2)
        e.setVertexBuffer(room.vb, offset: 0, index: 0); e.setVertexBuffer(room.light, offset: 0, index: 3)
        for (i, tex) in [room.map, room.teak, room.plaster, room.knit, shade, soft].enumerated() { e.setFragmentTexture(tex, index: i) }
        e.drawIndexedPrimitives(type: .triangle, indexCount: room.count, indexType: .uint32, indexBuffer: room.ib, indexBufferOffset: 0)
        sides.draw(e, cam: cam, teak: room.teak, plaster: room.plaster, soft: soft)

        // the pane and what stands and runs on it
        e.setRenderPipelineState(panePSO)
        for (i, tex) in [soft, pictures.day, pictures.lamp, tracks, film, beads, leaf, wiping ? wipe : unwiped, half].enumerated() { e.setFragmentTexture(tex, index: i) }
        traffic.bind(e, first: 9); e.setFragmentTexture(pictures.dist, index: 11)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexTexture(tracks, index: 3); e.setVertexTexture(wiping ? wipe : unwiped, index: 7)
        if look.rain.y > 0.01 {
            e.setRenderPipelineState(dropPSO)
            e.setVertexBuffer(dropVB, offset: 0, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: dropCount)
            if wiping {
                e.setVertexBuffer(rimVB, offset: 0, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: RainStop.rim)
            }
            e.setRenderPipelineState(runPSO)
            runs.withUnsafeBytes { e.setVertexBytes($0.baseAddress!, length: $0.count, index: 0) }
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: runs.count)
        }
        // the down on the cushion, against whatever is behind it
        e.setRenderPipelineState(downPSO)
        e.setVertexBuffer(room.vb, offset: 0, index: 0); e.setVertexBuffer(room.light, offset: 0, index: 3); e.setFragmentTexture(shade, index: 4)
        e.drawIndexedPrimitives(type: .triangle, indexCount: room.wool.count, indexType: .uint32, indexBuffer: room.ib, indexBufferOffset: room.wool.lowerBound * 4, instanceCount: 4)
        var mug = V4(RainRoom.mug + V3(0, 0.080, 0), 0)
        e.setRenderPipelineState(steamPSO)
        e.setVertexBytes(&mug, length: 16, index: 3)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
}
