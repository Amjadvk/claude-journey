// Clawper — Koi Pond: an old temple tank in Kerala, seen from its edge. Close by the water is so clear that it is hardly there: river stones, koi, nets of light.
// Further out the same water is a mirror with the steps, the frangipani, the palms and the lamps in it. Nothing decides where one turns into the other but the angle we look at.
//
// Each picture: the sky on a small panorama, the waves (LotusWater), the light and shadow they and the leaves throw on the bed, then two pictures of their own (what is
// under the water, and the world upside down), and at last the scene with the water that puts the two together (lotus_water_fs).
import Metal
import simd

final class LotusStop: Stop {
    let name = "Koi Pond"
    let arrives = Channel.down
    let leaves = Channel.sky
    private let gpu: GPU
    private let shared: SharedObjects
    private let quality: Quality
    private var t: Float = 30
    private var plan = ActivityPlan()
    var pivot: Float { 2.6 }

    /// Everything that is made when we first come here.
    private struct Kit {
        let water: LotusWater, koi: LotusKoi, plants: LotusPlants, bank: LotusBank, life: LotusLife, atmos: Atmosphere
        let noise, bedColour, bedForm, pano: MTLTexture
        let bedIB: MTLBuffer, bedCount: Int, leafIB: MTLBuffer, leafSmallIB: MTLBuffer, giantIB: MTLBuffer, legVB: MTLBuffer, legIB: MTLBuffer, legCount: Int, petalIB: MTLBuffer, stemIB: MTLBuffer, heartIB: MTLBuffer
        let bedPSO, koiPSO, finPSO, koiShade, leafPSO, leafShade, stemPSO, petalPSO, heartPSO, bankPSO, skyPSO, waterPSO, mistPSO, shaftPSO, flamePSO, trackPSO, bodyPSO, bitPSO, rainPSO, clearPSO, starPSO, lifePSO, legPSO, legUnderPSO, legShade: MTLRenderPipelineState
        let panoPSO: MTLComputePipelineState
        let lampRing, bitRing: LotusRing
        var heap: MTLTexture?
    }
    private var kit: Kit?
    private struct Targets { let colour, depth, under, underDepth, bed, mirror: MTLTexture; var used = 0 }
    private var targets: [Int: Targets] = [:]
    private var wide = false           // so wide a screen that it sees the banks on both sides
    private var frame = 0, skyAge = 3

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        self.quality = quality
        kit = try makeKit()
    }

    // ------------------------------------------------------------------ this visit
    private struct Mood { var clouds: Float = 0.4, mist: Float = 0.5, wind: Float = 0.4, wet: Float = 0, frost: Float = 0, eye = V3(), turn: Float = 0, turnLeaf: Float = 0, stones = V4(1, 0, 0, 0) }
    private var mood = Mood()
    private static let mostLamps = 72, finger: Float = 1.35
    private static let leafR: Float = 0.80, size: Float = 0.485
    private var leafAt = V3(-0.80, 0.0, -2.62)

    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.nap, .hum, .curious])
        t = 30 + visit.r(1) * 600
        let s = shared.world.season
        mood = Mood(clouds: 0.18 + 0.62 * visit.r(2) + 0.35 * visit.wet, mist: 0.45 + 0.65 * visit.r(3) + 0.5 * s.mist, wind: 0.15 + 0.60 * visit.r(4) * visit.r(4) + 0.25 * visit.wet, wet: visit.wet,
                    frost: visit.wet > 0 ? 0 : min(1, s.snow * 1.2 + (visit.snowing ? 0.3 : 0)), eye: V3((visit.r(5) - 0.5) * 0.56, -0.12 + 0.30 * visit.r(6), 0), turn: (visit.r(7) - 0.5) * 0.17, turnLeaf: visit.r(8) * 6.28)
        // every visit we stand somewhere else: Clawper's leaf lies a third of the way across the picture, nearer or further away, and he sits on it turned a little more or less
        let across = 0.30 + 0.10 * visit.r(9), deep = 2.08 + 0.42 * visit.r(10), side = (across - 0.5) * 2 * 0.533 * 1.778 * deep * 1.05
        let sit = V2(mood.eye.x + side * cosf(mood.turn) + deep * sinf(mood.turn), -deep * cosf(mood.turn) + side * sinf(mood.turn))
        seatYaw = atan2f(mood.eye.x - sit.x, -sit.y) - 0.16 + 0.34 * visit.r(11)
        leafAt = V3(sit.x - sinf(seatYaw) * 0.612, 0, sit.y - cosf(seatYaw) * 0.612)
        let about = visit.r(12) * 6.28; mood.stones = V4(cosf(about), sinf(about), visit.r(13), 0)
        kit?.koi.gather(visit, count: quality == .low ? 5 : 7)
        kit?.plants.grow(visit, aim: mood.eye.x + 3.6 * mood.turn)
        kit?.water.rest()
        lean = V2(); leanV = V2(); lift = 0; liftV = 0; falling = []; drops = []; frogAt = nil; birdAt = nil; leapt = false; skyAge = 3
    }

    private func makeKit() throws -> Kit {
        let g = gpu
        func alpha(_ vs: String, _ fs: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = g.lib.makeFunction(name: vs); d.fragmentFunction = g.lib.makeFunction(name: fs)
            guard d.vertexFunction != nil, d.fragmentFunction != nil else { throw JourneyError(description: "missing shader \(vs)/\(fs)") }
            let c = d.colorAttachments[0]!
            c.pixelFormat = GPU.hdr; c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
            d.depthAttachmentPixelFormat = GPU.depthFmt; d.rasterSampleCount = GPU.samples
            return try g.device.makeRenderPipelineState(descriptor: d)
        }
        func shade(_ vs: String, _ fs: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = g.lib.makeFunction(name: vs); d.fragmentFunction = g.lib.makeFunction(name: fs)
            let c = d.colorAttachments[0]!
            c.pixelFormat = .rg8Unorm; c.isBlendingEnabled = true; c.rgbBlendOperation = .max; c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
            return try g.device.makeRenderPipelineState(descriptor: d)
        }
        let legs = LotusStop.legs()
        /// a sheet of nu by nv squares, its points in rows of nu + 1
        func grid(_ nu: Int, _ nv: Int, from: Int = 0) -> MTLBuffer {
            var i: [UInt32] = []; i.reserveCapacity(nu * nv * 6)
            for b in 0..<nv { for a in 0..<nu { let p = UInt32(from + b * (nu + 1) + a), q = p + UInt32(nu + 1); i += [p, p + 1, q, p + 1, q + 1, q] } }
            return g.buf(i)
        }
        let heart = (0..<7).flatMap { b in (0..<24).flatMap { a -> [UInt32] in let p = UInt32(b * 25 + a), q = p + 25; return [p, p + 1, q, p + 1, q + 1, q] } } + (0..<UInt32(60 * 6)).map { 200 + $0 }
        let n = quality == .low ? 1024 : 2048
        let kit = Kit(water: try LotusWater(gpu: g, quality: quality), koi: LotusKoi(gpu: g), plants: LotusPlants(gpu: g), bank: LotusBank(gpu: g), life: LotusLife(gpu: g), atmos: try Atmosphere(gpu: g),
                   noise: g.lotusTex(512, 512, .rgba8Unorm, [.shaderRead, .shaderWrite], mips: true), bedColour: g.lotusTex(n, n, .rgba8Unorm, [.shaderRead, .shaderWrite], mips: true),
                   bedForm: g.lotusTex(n, n, .rgba8Unorm, [.shaderRead, .shaderWrite], mips: true), pano: g.lotusTex(768, 256, .rgba16Float, [.shaderRead, .shaderWrite], mips: false),
                   bedIB: grid(239, 259), bedCount: 239 * 259 * 6, leafIB: grid(72, 14), leafSmallIB: grid(36, 7), giantIB: grid(LotusStop.round, 40), legVB: g.buf(legs.0), legIB: g.buf(legs.1), legCount: legs.1.count, petalIB: grid(6, 10), stemIB: grid(8, 22), heartIB: g.buf(heart),
                   bedPSO: try g.pso("lotus_bed_vs", "lotus_bed_fs"), koiPSO: try g.pso("lotus_koi_vs", "lotus_koi_fs"), finPSO: try alpha("lotus_koi_vs", "lotus_koi_fs"), koiShade: try shade("lotus_koi_shade_vs", "lotus_koi_shade_fs"),
                   leafPSO: try g.pso("lotus_leaf_vs", "lotus_leaf_fs"), leafShade: try shade("lotus_leaf_shade_vs", "lotus_leaf_shade_fs"), stemPSO: try g.pso("lotus_stem_vs", "lotus_stem_fs"),
                   petalPSO: try g.pso("lotus_petal_vs", "lotus_petal_fs"), heartPSO: try g.pso("lotus_heart_vs", "lotus_heart_fs"), bankPSO: try g.pso("lotus_bank_vs", "lotus_bank_fs"), skyPSO: try g.pso("fsq_vs", "lotus_sky_fs"),
                   waterPSO: try g.pso("lotus_water_vs", "lotus_water_fs"), mistPSO: try alpha("lotus_mist_vs", "lotus_mist_fs"), shaftPSO: try g.pso("lotus_shaft_vs", "lotus_shaft_fs", blend: .additive),
                   flamePSO: try g.pso("lotus_flame_vs", "lotus_flame_fs", blend: .additive), trackPSO: try g.pso("lotus_track_vs", "lotus_track_fs", blend: .additive), bodyPSO: try g.pso("lotus_body_vs", "mascot_fs"), bitPSO: try alpha("lotus_bit_vs", "lotus_bit_fs"),
                   rainPSO: try alpha("lotus_rain_vs", "lotus_rain_fs"), clearPSO: try alpha("lotus_clearing_vs", "lotus_clearing_fs"), starPSO: try g.pso("lotus_star_vs", "star_fs", blend: .additive),
                   lifePSO: try alpha("lotus_life_vs", "lotus_life_fs"), legPSO: try g.pso("lotus_body_vs", "lotus_leg_fs"), legUnderPSO: try g.pso("lotus_body_vs", "lotus_leg_under_fs"), legShade: try shade("lotus_leg_shade_vs", "lotus_koi_shade_fs"),
                   panoPSO: try g.lotusCompute("lotus_sky_cs"), lampRing: LotusRing(g, bytes: LotusStop.mostLamps * 16), bitRing: LotusRing(g, bytes: 256 * 48))
        try paint(kit)
        return kit
    }
    /// Four legs, straight: x across, y along (0 at the hip, below 0 toward the foot), z up; made of enough rings to bend (lotus_body_vs).
    private static func legs() -> ([MVert], [UInt32]) {
        let along = 46, sides = 24, r = LotusStop.toeRound
        var v: [MVert] = [], idx: [UInt32] = []
        for leg in 0..<4 {
            let base = UInt32(v.count), row = UInt32(sides + 1)
            for j in 0...along {
                // even rings, close together at the rounded end
                let f = Float(j) / Float(along), k = min(1, f / 0.8), q = max(0, (f - 0.8) / 0.2) * .pi / 2
                let s = (LotusStop.legLong - r) * k + r * sinf(q), thick: Float = q > 0 ? cosf(q) : 1, foot = LotusStop.legThick * (1 + 0.05 * smooth(0.45, 0.80, f))        // (a little fuller at the foot)
                for i in 0...sides {
                    let a = Float(i) / Float(sides) * 2 * .pi, c = cosf(a), n = sinf(a), p: Float = 0.72
                    let x = (c < 0 ? -1 : 1) * powf(abs(c), p) * (foot - r * (1 - thick)), z = (n < 0 ? -1 : 1) * powf(abs(n), p) * (foot - r * (1 - thick))
                    let out = simd_normalize(V2((c < 0 ? -1 : 1) * powf(abs(c), 2 - p), (n < 0 ? -1 : 1) * powf(abs(n), 2 - p))) * (q > 0 ? cosf(q) : 1)
                    v.append(MVert(pos: V4(x, -s, z, Float(leg + 1)), nrm: V4(out.x, q > 0 ? -sinf(q) : 0, out.y, 0)))
                }
            }
            for j in 0..<UInt32(along) { for i in 0..<UInt32(sides) { let a = base + j * row + i; idx += [a, a + 1, a + row, a + 1, a + row + 1, a + row] } }
            let c = UInt32(v.count), last = base + UInt32(along) * row
            v.append(MVert(pos: V4(0, -LotusStop.legLong, 0, Float(leg + 1)), nrm: V4(0, -1, 0, 0)))
            for i in 0..<UInt32(sides) { idx += [last + i, last + i + 1, c] }
        }
        return (v, idx)
    }
    /// how far each leg points to the side
    private static let spread: [Float] = [-0.07, -0.02, 0.02, 0.07]
    /// as in lotus_leg: how far a leg goes straight out, how tightly it bends over the rim, how high it leaves the body (body widths); and its whole length
    private static let legOut: Float = 0.350, knee: Float = 0.100, hipUp: Float = 0.102
    private static let legLong: Float = 0.685, legThick: Float = 0.079, toeRound: Float = 0.070, round = 252
    /// Where leg `i` goes through the water (bent as in lotus_leg): xz, which way it points there times how much wider than long the cut is; and how thick it is there, in metres.
    private static func waterline(_ body: Pose, _ i: Int) -> (V4, Float) {
        let G = body.ground[i], m = body.model
        func at(_ long: Float) -> V3 {
            let K = LotusStop.knee, s = long - LotusStop.legOut, bend = max(0, min(G.y, s / K)), rest = max(s - G.y * K, 0)
            let u = -K * (1 - cosf(bend)) - rest * sinf(bend), o = min(long, LotusStop.legOut) + K * sinf(bend) + rest * cosf(bend)
            let up = u * cosf(G.z) - o * sinf(G.z), out = u * sinf(G.z) + o * cosf(G.z)
            let q = m * V4(Stance.hip[i] + G.x * out, LotusStop.hipUp + up, out, 1)
            return V3(q.x, q.y, q.z)
        }
        var a = at(0.25)
        for k in 1...32 {
            let long = 0.25 + (legLong - 0.25) * Float(k) / 32, b = at(long)
            if a.y > 0.003, b.y <= 0.003 {
                let p = a + (b - a) * ((a.y - 0.003) / (a.y - b.y)), d = simd_normalize(b - a), flat = max(1e-3, hypotf(d.x, d.z))
                let end = max(0, (long - (legLong - toeRound)) / toeRound), r = size * (1.05 * legThick - toeRound * (1 - max(0, 1 - end * end).squareRoot()))
                // cut at a slant it is longer that way, but it goes no further than the foot does
                let steep = max(0.2, -d.y), back = r / steep, front = min(back, (legLong - long) * size / flat), f = V2(d.x, d.z) / flat
                let c = V2(p.x, p.z) + f * (front - back) * 0.5, k = 2 * r / max(back + front, 1e-4)
                return (V4(c.x, c.y, f.x * k, f.y * k), r * 0.97)
            }
            a = b
        }
        return (V4(99, 99, 0, 0), 0)
    }
    /// The things painted once: noise, stones, coats. In small pieces, so that no picture has to wait for one of them.
    private func paint(_ k: Kit) throws {
        let n = k.bedColour.width, heap = gpu.lotusTex(n, n, .rgba16Float, [.shaderRead, .shaderWrite], mips: false)
        func run(_ name: String, _ tex: [MTLTexture], pieces: Int) throws {
            let p = try gpu.lotusCompute(name), w = tex[0].width, h = tex[0].height / pieces
            gpu.once(name, pieces: pieces) { cmd, i in
                guard let c = cmd.makeComputeCommandEncoder() else { return }
                c.setComputePipelineState(p)
                for (at, x) in tex.enumerated() { c.setTexture(x, index: at) }
                GPU.slice(c, from: SIMD3(0, UInt32(i * h), 0), MTLSize(width: w, height: h, depth: 1), group: MTLSize(width: 16, height: 16, depth: 1))
                c.endEncoding()
            }
        }
        try run("lotus_noise_cs", [k.noise], pieces: 4)
        gpu.once("pond noise, smaller") { cmd, _ in k.water.mips(cmd, k.noise) }
        try run("lotus_heap_cs", [heap], pieces: 16)
        try run("lotus_bed_cs", [heap, k.bedColour, k.bedForm, k.noise], pieces: 16)
        let coats = try gpu.lotusCompute("lotus_coat_cs")
        gpu.once("koi coats", pieces: LotusKoi.kinds) { cmd, i in if let c = cmd.makeComputeCommandEncoder() { k.koi.paint(c, coats, i); c.endEncoding() } }
        gpu.once("pond bed and coats, smaller", pieces: 3) { cmd, i in k.water.mips(cmd, [k.bedColour, k.bedForm, k.koi.coatTex][i]) }
    }

    // ------------------------------------------------------------------ what moves
    private var lean = V2(), leanV = V2(), lift: Float = 0, liftV: Float = 0            // the giant leaf on the waves
    private var kicked = V4(), wasAway: Float = 0
    private struct Falling { var p: V3; var v: V3; var turn: Float; var spin: Float; var tilt: Float; var kind: Float; var size: Float; var age: Float = 0; var wet = false; var seed: Float }
    private var falling: [Falling] = []
    private var seat: V3 { let y = seatYaw; return leafAt + V3(sinf(y), 0, cosf(y)) * 0.612 }
    private var seatYaw: Float = 0.32
    private var rng = Rng(12)
    /// what the last picture looked like: where the pointer is on the water
    private var lastCam = Cam()
    private var lastPoint: V2?, rested: Float = 0, sinceMove: Float = 9
    private var windowsWere: [UInt32: V4] = [:]

    func step(dt: Float) {
        t += dt
        guard let k = kit, dt > 0 else { return }
        let w = shared.world, d = min(dt, 0.1), water = k.water
        k.koi.splash = { water.splash($0, r: $1, v: $2) }; k.plants.splash = k.koi.splash
        touch(k, d)
        // the leaf: held up by the water, tipped by its slope and by who sits there
        let p = water.probeOut.contents().bindMemory(to: V4.self, capacity: 16)
        var h: Float = 0, sl = V2()
        for i in 0..<6 { let q = p[i], a = Float(i) / 6 * 2 * .pi, o = V2(cosf(a), sinf(a)); if q.x.isFinite, q.z.isFinite { h += q.z / 6; sl += o * (q.z * 2 / 6 / 0.95) } }
        let here = 1 - w.perch.away, press = V2(sinf(seatYaw), cosf(seatYaw)) * (-0.010 * here)
        leanV += ((sl * 1.5 + press - lean) * 26 - leanV * 3.2) * d; lean += leanV * d
        liftV += ((h * 1.2 - 0.006 * here - lift) * 30 - liftV * 3.6) * d; lift += liftV * d
        if abs(w.perch.away - wasAway) > 0.0001 {
            if (wasAway < 0.5) != (w.perch.away < 0.5) { liftV += w.perch.away > 0.5 ? 0.10 : -0.16; ring(k, r: 0.10, v: w.perch.away > 0.5 ? 0.10 : -0.16) }
            wasAway = w.perch.away
        }
        water.leaf = V4(leafAt.x, LotusStop.leafR * 0.97, leafAt.z, liftV * 0.05)
        // its feet move now and then
        for i in 0..<4 where here > 0.5 {
            let k = kick(i), was = kicked[i]
            if was > 0.35 && k <= 0.35 { water.splash(foot(i), r: 0.055, v: -0.15) } else if was < 0.3 && k >= 0.3 { water.splash(foot(i), r: 0.05, v: 0.07) }
            kicked[i] = k
        }
        k.koi.toes = seat + V3(sinf(seatYaw), 0, cosf(seatYaw)) * 0.25
        let slot = floorf(t / 46); k.koi.nibble = hash2i(Int32(slot), 211) < 0.6 && t - slot * 46 < 19 && here > 0.5 ? 1 : 0
        k.koi.nibbler = Int(hash2i(Int32(slot), 212) * Float(max(1, k.koi.fish.count)))
        k.koi.step(d, t: t)
        // rain: the large drops near us are real ones
        if mood.wet > 0.01 {
            var n = 34 * mood.wet * d
            while n > 0 { if rng.next() < n { let z = -1.1 - 4.6 * powf(rng.next(), 1.4), wide = 1.0 - z * 0.95; let p = V2(rng.range(-wide, wide), z), hard = rng.next(); water.splash(p, r: 0.038 + 0.014 * hard, v: -0.12 - 0.30 * hard); if hard > 0.35, z > -3.8 { spray(p, 2, up: 0.55 + 0.5 * hard, out: 0.16, big: 0.75) } }; n -= 1 }
        }
        k.plants.step(d, t: t, wind: mood.wind, wet: mood.wet, dew: w.morning ? 1 - smooth(8.5, 10, w.hour) : 0) { q in self.brush(q) }
        visitors(k, d)
        fall(k, d)
    }

    // ---- who comes by (LotusLife), and what a leap or a dive throws up
    private struct Drop { var p: V3; var v: V3; var size: Float }
    private var drops: [Drop] = []
    private var frogAt: Float?, birdAt: Float?, leapt = false
    private static let frogSize: Float = 0.145, birdSize: Float = 0.42
    private var frogTo: V3 { let p = kit?.plants.pad ?? V3(); return V3(p.x - 0.62, 0, p.z + 0.30) }
    private let birdTo = V3(0.42, 0, -5.3)
    private func spray(_ p: V2, _ n: Int, up: Float, out: Float, big: Float = 1) {
        guard drops.count + n < 130 else { return }
        for _ in 0..<n { let a = rng.range(0, 6.283), k = rng.next(), size = big * (0.0028 + 0.0070 * powf(rng.next(), 2.4)); drops.append(Drop(p: V3(p.x, 0.005, p.y) + V3(cosf(a), 0, sinf(a)) * 0.04, v: V3(cosf(a) * out * (0.3 + 0.7 * k), up * (0.35 + 0.65 * rng.next()), sinf(a) * out * (0.3 + 0.7 * k)), size: size)) }
    }
    private func plunge(_ k: Kit, _ p: V2, _ hard: Float) {
        k.water.splash(p, r: 0.09, v: -0.40 * hard)
        for i in 0..<7 { let a = Float(i) * 0.898; k.water.splash(p + V2(cosf(a), sinf(a)) * 0.12, r: 0.08, v: 0.13 * hard) }
    }
    private func visitors(_ k: Kit, _ dt: Float) {
        let w = shared.world
        k.koi.landed = { [unowned self] p in spray(p, 78, up: 2.3, out: 1.05, big: 1.5); spray(p, 26, up: 3.3, out: 0.25, big: 1.4) }
        let f = w.moment("pond.frog", t: t, every: 150, lasts: 12, chance: 0.6, salt: 61).map { $0 * 12 }
        func passed(_ at: Float, _ was: Float?, _ now: Float?) -> Bool { guard let a = was, let b = now else { return false }; return a < at && b >= at && b - a < 1.5 }
        if passed(LotusLife.frogOut, frogAt, f) { let p = k.plants.pad; k.water.splash(V2(p.x + 0.05, p.z - 0.22), r: 0.07, v: 0.15); spray(V2(p.x + 0.05, p.z - 0.22), 6, up: 0.8, out: 0.3) }
        if passed(LotusLife.frogGo, frogAt, f) { let p = k.plants.pad; for i in 0..<6 { let a = Float(i) * 1.047; k.water.splash(V2(p.x + cosf(a) * 0.2, p.z + sinf(a) * 0.2), r: 0.06, v: 0.07) } }
        if passed(LotusLife.frogIn, frogAt, f) { let p = V2(frogTo.x, frogTo.z); plunge(k, p, 0.75); spray(p, 40, up: 2.0, out: 0.6, big: 1.7); k.koi.scare(p, force: 0.7) }
        frogAt = f
        let b = w.night > 0.6 ? nil : w.moment("pond.kingfisher", t: t, every: 420, lasts: 22, chance: 0.6, salt: 62).map { $0 * 22 }
        if passed(LotusLife.birdIn, birdAt, b) { let p = V2(birdTo.x, birdTo.z); plunge(k, p, 1.1); spray(p, 90, up: 2.7, out: 0.9, big: 2.1) }
        if passed(LotusLife.birdOut, birdAt, b) { let p = V2(birdTo.x, birdTo.z); plunge(k, p, 0.7); spray(p, 34, up: 2.1, out: 0.7, big: 1.9) }
        birdAt = b
        if let p = w.moment("pond.leap", t: t, every: 210, lasts: 8, chance: 0.6, salt: 63) {
            if !leapt, p > 0.15, p < 0.9, let q = k.koi.leap(clear: V3(leafAt.x, LotusStop.leafR, leafAt.z)) { leapt = true; spray(q, 40, up: 2.6, out: 0.55, big: 1.3) }
            if p < 0.1 { leapt = false }
        } else { leapt = false }
        for i in drops.indices { drops[i].v.y -= 9.81 * dt; drops[i].p += drops[i].v * dt }
        for d in drops where d.p.y < 0 && d.size > 0.005 { k.water.splash(V2(d.p.x, d.p.z), r: 0.05, v: -0.05) }
        drops.removeAll { $0.p.y < 0 }
        // rain runs off the leaf it holds
        if let h = heldLeaf(now), rng.next() < dt * 9 * mood.wet {
            // (over its sides and behind it: none runs down across its face)
            let y = now.body.yaw, a = (rng.next() < 0.5 ? -1 : 1) * rng.range(1.45, 2.9), way = V3(sinf(y + a), 0, cosf(y + a))
            k.plants.drip(V3(h.at.x, h.at.y - 0.03, h.at.z) + way * h.at.w, rng.range(0.003, 0.006))
        }
    }
    /// In the rain it holds a lotus leaf over its head.
    private func heldLeaf(_ v: View) -> LotusLeafI? {
        guard mood.wet > 0.05, v.body.placed == nil, v.u.seat.w > 0.5 else { return nil }
        let m = v.body.model
        func at(_ p: V3) -> V3 { let q = m * V4(p, 1); return V3(q.x, q.y, q.z) }
        let hand = at(V3(0.545, 0.36, 0.035)), top = at(V3(0.10, shared.world.partyHat ? 1.17 : 1.12, -0.06)), sway = V2(0.05 * sinf(t * 1.3) + 0.03 * sinf(t * 3.1), 0.04 * sinf(t * 1.1 + 1))
        return LotusLeafI(at: V4(top + V3(sway.x * 0.3, 0, sway.y * 0.3), 0.34), lean: V4(0.10 + sway.x, 0.12 + sway.y, 0.7, 0.31), look: V4(-0.24, 0, 0.55, 0), root: V4(hand, 0.0085))
    }

    private func foot(_ i: Int) -> V2 {
        let y = seatYaw
        return V2(seat.x, seat.z) + (V2(sinf(y), cosf(y)) * 0.53 + V2(cosf(y), -sinf(y)) * (Stance.hip[i] + LotusStop.spread[i] * 0.53)) * LotusStop.size
    }
    /// how far foot `i` is lifted out of the water: every now and then it paddles a little
    private func kick(_ i: Int) -> Float {
        let k = Int32(t / 9), ph = t - Float(k) * 9 - 1.5
        guard hash2i(k, 95) < 0.6, ph > 0, ph < 4.4 else { return 0 }
        let one = hash2i(k, 96), side = one < 0.35 ? (i % 2 == 0 ? Float(0) : .pi) : (one < 0.7 ? -Float(i) * 0.9 : (i < 2 ? 0 : .pi))
        return powf(max(0, sinf(ph * 2.9 + side)), 1.5) * smooth(0, 0.5, ph) * (1 - smooth(3.6, 4.4, ph))
    }
    private func ring(_ k: Kit, r: Float, v: Float) {
        for i in 0..<14 { let a = Float(i) / 14 * 2 * .pi; k.water.splash(V2(leafAt.x + cosf(a) * (LotusStop.leafR + 0.05), leafAt.z + sinf(a) * (LotusStop.leafR + 0.05)), r: r, v: v * 0.6) }
    }
    /// where a spot of the screen (0…1 from the top left) lies on the water
    private func onWater(_ at: V2) -> V2? {
        let c = lastCam, far = c.invViewProj * V4(at.x * 2 - 1, 1 - at.y * 2, 1, 1), eye = V3(c.camPos.x, c.camPos.y, c.camPos.z)
        let d = simd_normalize(V3(far.x, far.y, far.z) / far.w - eye)
        guard d.y < -0.05 else { return nil }
        let p = eye - d * (eye.y / d.y)
        return V2(p.x, p.z)
    }
    /// The pointer and the windows on the water.
    private func touch(_ k: Kit, _ dt: Float) {
        let desk = shared.world.desk
        guard desk.on, lastCam.camPos.y > 0.3 else { lastPoint = nil; k.koi.lure = nil; return }
        let speed = simd_length(desk.pointerVel)
        if desk.over > 0.3, let p = onWater(desk.pointer) {
            let was = lastPoint ?? p, gone = simd_distance(p, was)
            if gone > 0.003, gone < 2.5 {
                // a fingertip drawn through: it presses on the water where it is, for as long as it is there. Drawn slowly it sends out rings; faster than the waves run, it
                // leaves a V of fine ones and has no time to dig a trench
                let v = gone / dt, r = 0.040 + 0.012 * max(0, -p.y - 1.5), n = min(16, Int(gone / (r * 0.6)) + 1)
                let push = LotusStop.finger * (1 + 1.6 * v) * smooth(0, 0.12, v) * min(dt, 0.05) / Float(n)
                for i in 1...n { k.water.splash(was + (p - was) * (Float(i) / Float(n)), r: r, v: -push) }
                sinceMove = 0
                if speed > 0.75 { k.koi.scare(p, force: min(1, speed * 0.6)) }
            }
            sinceMove += dt; rested = speed < 0.05 ? rested + dt : 0
            k.koi.lure = rested > 1.2 && p.y > -4.8 && p.y < -1.0 && abs(p.x) < 2.6 ? p : nil
            lastPoint = p
        } else { lastPoint = nil; k.koi.lure = nil; rested = 0 }
        // windows: one that is dragged pushes a broad swell before it, one set down makes a heavy ring
        for win in desk.windows where win.moving > 0.3 {
            guard simd_length(win.vel) > 0.05 else { continue }
            for i in 0..<5 {
                let f = (Float(i) + 0.5) / 5
                let side = abs(win.vel.x) > abs(win.vel.y) ? V2(win.vel.x > 0 ? win.rect.z : win.rect.x, mixf(win.rect.y, win.rect.w, f)) : V2(mixf(win.rect.x, win.rect.z, f), win.vel.y > 0 ? win.rect.w : win.rect.y)
                if let p = onWater(side), p.y > -7 { k.water.splash(p, r: 0.13, v: min(0.05, 0.03 * simd_length(win.vel)) * min(1, dt * 60)) }
            }
        }
        // one that closes leaves the water: it springs up where the weight was, and a ring runs out (many at once is a change of desktop, not a window)
        let now = Dictionary(desk.windows.map { ($0.id, $0.rect) }, uniquingKeysWith: { a, _ in a }), left = windowsWere.filter { now[$0.key] == nil }
        if left.count == 1, now.count + 1 == windowsWere.count, let r = left.first?.value, let p = onWater(V2((r.x + r.z) * 0.5, min((r.y + r.w) * 0.5, 0.95))) {
            for i in 0..<9 { let a = Float(i) * 0.698; k.water.splash(p + V2(cosf(a), sinf(a)) * 0.15, r: 0.14, v: 0.13) }
        }
        windowsWere = now
        for c in desk.touches where c.force > 0.95 && desk.time - c.born < dt * 1.01 {
            if let p = onWater(V2(c.at.x, min(c.at.y, 0.97))) { for i in 0..<9 { let a = Float(i) * 0.698; k.water.splash(p + V2(cosf(a), sinf(a)) * 0.13, r: 0.13, v: -0.16) }; k.koi.scare(p, force: 0.8) }
        }
    }
    /// How the pointer moves the air at a spot: leaves nod as it passes them.
    private func brush(_ p: V3) -> V2 {
        let desk = shared.world.desk
        guard desk.over > 0.3, desk.stir > 0.05 else { return V2() }
        let c = lastCam.viewProj * V4(p, 1)
        guard c.w > 0.1 else { return V2() }
        let at = V2(c.x / c.w * 0.5 + 0.5, 0.5 - c.y / c.w * 0.5), o = (at - desk.pointer) * V2(desk.aspect, 1), r2 = simd_dot(o, o) / 0.008
        guard r2 < 6 else { return V2() }
        let v = desk.pointerVel * expf(-r2) * 0.9
        return V2(max(-1.6, min(1.6, v.x)), max(-0.9, min(0.9, v.y)))
    }
    /// Petals and leaves that let go of the frangipani, turn in the air, and lie on the water.
    private func fall(_ k: Kit, _ dt: Float) {
        let s = shared.world.season
        if falling.count < 26, rng.next() < dt * (0.10 + 0.25 * mood.wind + 0.3 * s.petals + 0.2 * s.leaves), let from = k.bank.tips.randomElement() {
            falling.append(Falling(p: from + V3(rng.range(-0.2, 1.4), 0, rng.range(0.3, 2.6)), v: V3(), turn: rng.range(0, 6), spin: rng.range(-2, 2), tilt: rng.range(-0.8, 0.8), kind: rng.next() < 0.78 ? 1 : 2, size: rng.range(0.030, 0.042), seed: rng.next()))
        }
        for i in falling.indices {
            var f = falling[i]
            f.age += dt
            if !f.wet {
                f.v += (V3(0.22 * sinf(t * 1.9 + f.seed * 30) + 0.16 * mood.wind, -0.55 + 0.15 * sinf(t * 3.8 + f.seed * 60), 0.20 + 0.18 * cosf(t * 1.7 + f.seed * 20)) - f.v) * min(1, dt * 3)
                f.p += f.v * dt; f.turn += f.spin * dt; f.tilt = 0.8 * sinf(t * 1.9 + f.seed * 30 + 1.2)
                if f.p.y < 0.005 { f.wet = true; f.p.y = 0.006; k.water.splash(V2(f.p.x, f.p.z), r: 0.05, v: -0.05); f.age = 0 }
            } else { f.p.x += dt * (0.010 + 0.012 * mood.wind); f.p.z += dt * 0.004 * sinf(f.seed * 50); f.turn += dt * 0.03 * f.spin; f.tilt += (0 - f.tilt) * min(1, dt * 4) }
            falling[i] = f
        }
        falling.removeAll { ($0.wet && $0.age > 150) || $0.p.z > 0.5 || $0.p.y > 0.004 && $0.age > 30 && !$0.wet }
    }

    // ------------------------------------------------------------------ one picture
    private struct View { var cam = Cam(), under = Cam(), mirror = Cam(), u = LotusU(), rig = LightRig(), body = Pose(), star = StarU(turn: matrix_identity_float3x3), starsOut = StarU(turn: matrix_identity_float3x3), sunWay = V3(), aerosol: Float = 2, look = AtmosS(), clear: Float = 0, stars: Float = 0 }
    private var now = View()

    private func view(_ size: V2, _ phase: Phase, _ k: Kit) -> View {
        let w = shared.world
        var v = View()
        var down: Float = 0, up: Float = 0, clear: Float = 0
        switch phase {
        case .idle: break
        case .arriving(let a): down = 1 - ease(a / 0.95)                 // (out of the cloud that Trips draws: the pond brings no mist of its own for it)
        case .leaving(let l): up = ease(l / 0.66); clear = smooth(0.18, 0.58, l)
        }
        let narrow = size.x / size.y < 1.2
        let fovy: Float = narrow ? 1.02 : 0.98
        var eye = V3(0.02 * sinf(t * 0.05), 1.05 + 0.008 * sinf(t * 0.37), 0) + mood.eye
        if narrow { eye.x = seat.x + 0.09 }
        eye.y += down * 3.4; eye.z += down * 0.9
        // leaving, the view first sinks to the sky in the water, then follows it out and up
        let dip = up < 0.32 ? sinf(up / 0.32 * .pi) * 0.10 : 0
        let pitch = -0.272 + 0.004 * sinf(t * 0.29) - 0.25 * down - dip + smooth(0.10, 1, up) * 1.42
        let target = eye + dirFrom(yaw: mood.turn + 0.012 * sinf(t * 0.021), pitch: pitch) * 10
        v.cam.setup(eye: eye, target: target, fovy: fovy, size: size, time: t, near: 0.08, far: 400)

        // ---- the hour
        let day = w.day, night = w.night, dawn = w.morning ? w.dusk : 0, dusk = w.morning ? 0 : w.dusk
        func mix4(_ a: V3, _ b: V3, _ c: V3, _ d: V3) -> V3 { a * day + b * dawn + c * dusk + d * night }
        // the golden hour: the last long light before sunset; even after rain some of it comes in under the clouds
        let honey = smooth(15.8, 17.0, w.hour) * (1 - smooth(17.9, 18.6, w.hour))
        let wet = mood.wet, grey = max(wet, smooth(0.75, 1.1, mood.clouds) * 0.5) * (1 - 0.68 * honey), gold = honey * (1 - 0.18 * wet)
        func warmer(_ c: V3, _ g: V3) -> V3 { c + (g - c) * gold }
        // low behind the tree in the morning, high and a little behind us at noon, low from the right in the evening
        let f = max(-0.1, min(1.1, (w.hour - 6.5) / 12)), el = w.sunElev, arch = sinf(.pi * max(0, min(1, f)))
        // in the afternoon it goes down on the right, a little behind us, and lights the steps and one side of everything
        let late = smooth(0.52, 0.86, f)
        let az = simd_normalize(V2(mixf(mixf(-0.40, 0.52, min(f, 0.5)), 1, late), f < 0.5 ? -1 + 1.45 * arch * arch : mixf(0.45, 0.42, late)))
        let sun = simd_normalize(V3(az.x * cosf(el), sinf(el) + 0.25 * arch, az.y * cosf(el)))
        v.sunWay = sun
        let full = 0.5 - 0.5 * cosf(w.moon * 2 * .pi)
        let moon = simd_normalize(V3(0.16 + mood.turn * 2, 0.255, -1))
        let light = simd_normalize(sun + (moon - sun) * smooth(0.25, 0.75, night))
        var u = LotusU()
        u.sun = V4(light, night)
        let sunlight = warmer(mix4(V3(2.35, 2.08, 1.66), V3(2.15, 1.42, 0.86), V3(2.70, 1.42, 0.62), V3(0.23, 0.31, 0.44) * (0.55 + 0.75 * full)), V3(4.0, 2.10, 0.80))
        // (the moon is far too weak for nets: a shimmer at most)
        u.sunCol = V4(sunlight * (1 - 0.80 * grey), (1 - 0.6 * grey) * mixf(1, 0.05 + 0.10 * full, night))
        u.amb = V4(warmer(mix4(V3(0.40, 0.445, 0.48), V3(0.215, 0.215, 0.245), V3(0.190, 0.162, 0.225), V3(0.092, 0.122, 0.180)), V3(0.225, 0.235, 0.285)) * (1 + 0.15 * grey + 0.25 * wet * night), wet)
        u.bounce = V4(warmer(mix4(V3(0.125, 0.135, 0.085), V3(0.070, 0.066, 0.055), V3(0.075, 0.055, 0.042), V3(0.018, 0.024, 0.030)), V3(0.120, 0.088, 0.050)), mood.frost * (1 - night * 0.3))
        let misty = mix4(V3(repeating: 0.016), V3(repeating: 0.145), V3(repeating: 0.055), V3(repeating: 0.060)).x * mood.mist * (1 + wet) * (1 - 0.7 * gold) + 0.05 * wet * (1 - 0.5 * gold)
        let greyMist = V3(0.30, 0.33, 0.345) * (day + 0.6 * dawn + 0.45 * dusk) + V3(0.018, 0.024, 0.034) * night + V3(0.13, 0.055, -0.04) * honey
        let mistCol = warmer(mix4(V3(0.56, 0.60, 0.59), V3(0.395, 0.395, 0.440), V3(0.355, 0.245, 0.300), V3(0.020, 0.028, 0.045)), V3(0.66, 0.44, 0.25))
        u.mist = V4(mistCol + (greyMist - mistCol) * grey, min(0.36, misty))
        u.air = V4(0.55 + 0.5 * dawn, (0.0045 + 0.0185 * dawn + 0.010 * dusk * (1 - gold) + 0.006 * night + 0.012 * wet * (1 - 0.55 * gold)), mood.wind, t)
        u.hours = V4(day, dawn, dusk, night)
        u.glow = V4(warmer(mix4(V3(0.16, 0.14, 0.10), V3(1.15, 0.66, 0.27), V3(1.20, 0.55, 0.20), V3(0.015, 0.02, 0.03)), V3(1.05, 0.56, 0.20)) * (1 - 0.9 * grey), gold)
        // refracted, sunlight falls steeper than it comes
        let s2 = V2(light.x, light.z) / 1.333, cs = sqrtf(max(0.2, 1 - simd_dot(s2, s2)))
        u.refr = V4(-s2.x / cs, 0.0165 + 0.014 * mood.wind, -s2.y / cs, mood.clouds)
        let yaw = seatYaw, here = 1 - w.perch.away
        let centre = leafAt + V3(0, 0.026 + lift, 0)
        u.leaf = V4(centre, LotusStop.leafR); u.tilt = V4(lean.x, lean.y, mood.turnLeaf, 0.92 * (0.35 + 0.65 * here))
        let at = V2(seat.x, seat.z) - V2(leafAt.x, leafAt.z), seatY = centre.y + simd_dot(at, lean) - 0.025
        u.seat = V4(seat.x, seat.z, yaw, here)
        let open = 1 - 0.93 * night * (1 - dawn) - 0.25 * dusk
        let half = atanf(tanf(fovy * 0.5) * size.x / size.y)
        // the lamps are lit one after another as it gets dark
        let lit = smooth(0.02, 0.55, w.morning ? night : (1 - day) * smooth(17.9, 18.9, w.hour < 3 ? 24 : w.hour))
        let lamps = k.bank.lamps.count + LotusBank.adrift + (CamView.screensX != 0 || half + 0.15 > 1 ? k.bank.sideLamps.count : 0)
        u.pass = V4(0, lit > 0.001 ? Float(min(LotusStop.mostLamps, lamps)) : 0, lit > 0.001 ? 1 : 0, open)
        u.moon = V4(moon, w.moon)
        let turned = max(-CamView.yawLimit, min(CamView.yawLimit, CamView.screensX * 2 * half))
        u.more = V4(turned, Float(k.bank.lamps.count), Float(LotusBank.adrift), mixf(max(0.97, half + 0.19), max(1.45, half + 0.6), smooth(0, 0.35, down)))      // (from high up we see more of the bed to the sides)
        u.bed = mood.stones; u.bed.w = narrow ? seat.x + 0.09 : mood.eye.x
        writeLamps(k, lit)

        // ---- the sky
        v.aerosol = 2.2 + 2.6 * mood.mist * (dawn + 0.4) + 3 * grey
        v.look.sun.w = 1; v.look.k = V4(9.5 * (1 - 0.3 * grey), 0.12 + 0.6 * grey, 28, 0); v.look.sunT.w = 40 * (1 - 0.8 * day) * (1 - grey)

        // ---- the mascot
        var pose = Pose()
        pose.scale = LotusStop.size
        pose.pos = V3(seat.x, seatY, seat.z)
        pose.yaw = yaw
        pose.pitch = -0.14 - lean.y * cosf(yaw) - lean.x * sinf(yaw) + 0.010 * sinf(t * 0.9)
        pose.roll = lean.x * cosf(yaw) - lean.y * sinf(yaw)
        pose.open = eyeOpen(t)
        pose.look = V2(0.25 * sinf(t * 0.083) + 0.15, -0.30 + 0.35 * sinf(t * 0.061))
        if let q = k.koi.fish.first(where: { $0.pos.y > -0.13 && abs($0.pos.x - seat.x) < 1.3 }) { pose.look = V2(max(-0.8, min(0.8, (q.pos.x - seat.x) * 0.9)), -0.5) }
        pose.stretch = 0.010 * sinf(t * 0.9)
        var body = shared.lively(shared.activity(pose, plan: plan, t: t), cam: v.cam)
        if body.placed == nil {
            // it sits like a teddy bear: legs out in front over the soft rim, feet in the water; now and then it lifts one out and lets it splash
            for i in 0..<4 {
                // (the legs stay where they lie when the body turns to look at something)
                let turn = body.yaw - yaw
                body.ground[i] = V4(LotusStop.spread[i] - tanf(max(-0.6, min(0.6, turn))), 1.22 + 0.05 * sinf(Float(i) * 2.6) + 0.06 * sinf(t * 0.7 + Float(i) * 1.7) - 0.50 * kick(i), 0.02 - body.pitch - 0.20 * kick(i), 0)
            }
            let cut = (0..<4).map { LotusStop.waterline(body, $0) }
            u.toes = (cut[0].0, cut[1].0, cut[2].0, cut[3].0); u.toeR = V4(cut[0].1, cut[1].1, cut[2].1, cut[3].1)
        }
        if mood.wet > 0.05, body.placed == nil { body.arms.y = max(body.arms.y, 0.96) }
        v.body = body
        let a = V3(u.amb.x, u.amb.y, u.amb.z)
        let warm = lit * V3(1.0, 0.52, 0.20) * 0.10
        v.rig = LightRig(keyDir: V4(simd_normalize(V3(0.42, 0.62, 0.75) + V3(0.42, -0.34, -0.12) * lit), 0), keyCol: V4(mix4(V3(0.95, 0.90, 0.82), V3(0.80, 0.66, 0.58), V3(0.88, 0.62, 0.48), V3(0.20, 0.21, 0.27)) * (1 - 0.35 * grey) + warm * 2.2, 0),
                         rimDir: V4(light, 0), rimCol: V4(V3(u.sunCol.x, u.sunCol.y, u.sunCol.z) * mixf(0.9, 3.2, night) + warm * 3, 0), ambTop: V4(a * 0.72, 0), ambBot: V4(V3(u.bounce.x, u.bounce.y, u.bounce.z) * 0.9, 0), fog: V4(mistCol, 0.004))
        let turn = shared.sky.turn(latitude: w.latitude, facing: 90)
        v.stars = night * night * (1 - 0.8 * grey)
        v.star = StarU(turn: turn, bright: 2.2 * v.stars, haze: 0.14)
        // leaving, we look up into the clear sky of the hour: blue by day, stars only by night
        v.clear = clear
        v.starsOut = StarU(turn: turn, bright: 2.2 * night * night * smooth(0.45, 0.95, clear), haze: 0.14)
        v.u = u
        // ---- the same view from under the mirror, stored upside down so that nothing turns inside out
        v.under = v.cam; v.mirror = v.cam
        let flip = scaling(V3(1, -1, 1))
        v.mirror.viewProj = flip * v.cam.viewProj * flip; v.mirror.invViewProj = v.mirror.viewProj.inverse; v.mirror.camPos.y = -v.cam.camPos.y
        return v
    }
    /// lamps that drift on the water by night
    private var floats: [V3] {
        // by day they wait at the foot of the steps; at dusk they are set afloat and come slowly out to us
        let w = shared.world, out = w.morning ? 1 - smooth(5.6, 6.6, w.hour < 3 ? 0 : w.hour) : smooth(17.6, 18.9, w.hour < 3 ? 24 : w.hour)
        return [V3(-0.45, 0, -6.4), V3(-2.35, 0, -4.9), V3(1.75, 0, -4.4), leafAt + V3(-1.25, 0, -0.13), leafAt + V3(1.16, 0, 0.67), leafAt + V3(2.08, 0, 0.17)].enumerated().map { i, p in
            let s = t * 0.013 + Float(i) * 1.9, wide: Float = p.z > -3 ? 0.14 : 0.35
            let wait = V3(-3.6 + 1.55 * Float(i) + 0.3 * hash2i(Int32(i), 71), 0, -9.02)
            return wait + (p - wait) * out + V3(wide * sinf(s), 0.050, 0.7 * wide * cosf(s * 0.8)) * V3(out, 1, out)
        }
    }
    private func writeLamps(_ k: Kit, _ lit: Float) {
        k.lampRing.next()
        let o = k.lampRing.now.contents().bindMemory(to: V4.self, capacity: LotusStop.mostLamps), all = k.bank.lamps + floats + k.bank.sideLamps
        for i in 0..<LotusStop.mostLamps {
            guard i < all.count else { o[i] = V4(); continue }
            let mine = hash2i(Int32(i), 77), on = smooth(mine * 0.85, mine * 0.85 + 0.12, lit), s = Float(i) * 2.3
            o[i] = V4(all[i], on * (0.88 + 0.07 * sinf(t * 5.3 + s) + 0.05 * sinf(t * 8.9 + s * 2)))
        }
    }

    private func key(_ size: V2) -> Int { Int(size.x) << 16 | Int(size.y) | (mood.wet > 0.3 ? 1 << 40 : 0) }
    private func targets(_ size: V2) -> Targets {
        let w = Int(size.x), h = Int(size.y), key = key(size)
        frame += 1
        if var x = targets[key] { x.used = frame; targets[key] = x; return x }
        targets = targets.filter { frame - $0.value.used < 240 }
        let bed: Float = quality == .high ? (mood.wet > 0.3 ? 0.60 : 0.66) : 0.56,     // (rings and rain hide the difference)
            bw = Int(size.x * bed), bh = Int(size.y * bed), mw = w * 2 / 5, mh = h * 2 / 5
        let S = GPU.samples
        let x = Targets(colour: gpu.tex(mw, mh, GPU.hdr, .renderTarget, .memoryless, samples: S), depth: gpu.tex(mw, mh, GPU.depthFmt, .renderTarget, .memoryless, samples: S),
                        under: gpu.tex(bw, bh, GPU.hdr, .renderTarget, .memoryless, samples: S), underDepth: gpu.tex(bw, bh, GPU.depthFmt, .renderTarget, .memoryless, samples: S),
                        bed: gpu.lotusTex(bw, bh, GPU.hdr, [.renderTarget, .shaderRead], mips: false), mirror: gpu.lotusTex(mw, mh, GPU.hdr, [.renderTarget, .shaderRead], mips: true), used: frame)
        targets[key] = x
        return x
    }
    private func pass(_ cmd: MTLCommandBuffer, _ colour: MTLTexture, _ depth: MTLTexture, into: MTLTexture, clear: MTLClearColor) -> MTLRenderCommandEncoder? {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = colour; rp.colorAttachments[0].resolveTexture = into
        rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].clearColor = clear; rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.depthAttachment.texture = depth; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.clearDepth = 1; rp.depthAttachment.storeAction = .dontCare
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return nil }
        shared.stir.bind(e)
        e.setCullMode(.none)
        return e
    }
    private func share(_ e: MTLRenderCommandEncoder, _ k: Kit, cam: inout Cam, u: inout LotusU) {
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1); e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<LotusU>.stride, index: 2); e.setFragmentBytes(&u, length: MemoryLayout<LotusU>.stride, index: 2)
        e.setVertexBuffer(k.lampRing.now, offset: 0, index: 5); e.setFragmentBuffer(k.lampRing.now, offset: 0, index: 5)
        e.setFragmentTexture(k.noise, index: 0)
    }

    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        guard let k = kit else { return }
        var v = view(size, phase, k)
        if CamView.primary { lastCam = v.cam }
        let at = k.water.probeAt.contents().bindMemory(to: V4.self, capacity: 16)
        for i in 0..<6 { let a = Float(i) / 6 * 2 * .pi; at[i] = V4(leafAt.x + cosf(a) * 0.95, leafAt.z + sinf(a) * 0.95, 0, 0) }
        k.water.move(cmd, t: t, rain: mood.wet)
        // ---- the sky everything reads; it changes so slowly that every fourth picture is enough
        _ = k.atmos.prepareSun(v.sunWay, aerosol: v.aerosol)
        k.atmos.update(cmd, sun: v.sunWay, aerosol: v.aerosol, look: v.look)
        skyAge += 1
        if skyAge > 3 { skyAge = 0 }
        if skyAge == 0, let c = cmd.makeComputeCommandEncoder() {
            k.atmos.bind(c)
            c.setComputePipelineState(k.panoPSO)
            c.setTexture(k.pano, index: 0); c.setTexture(k.noise, index: 1); c.setBytes(&v.u, length: MemoryLayout<LotusU>.stride, index: 2)
            c.dispatchThreads(MTLSize(width: k.pano.width, height: k.pano.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            c.endEncoding()
        }
        // ---- light and shadow on the bed
        k.koi.pose(t: t)
        k.life.start()
        if let s = frogAt { k.life.frog(s, pad: k.plants.pad, to: frogTo, size: LotusStop.frogSize) }
        if let s = birdAt { k.life.bird(s, perch: k.bank.stand, to: birdTo, size: LotusStop.birdSize) }
        if v.u.hours.x > 0.35, mood.wet < 0.05, mood.frost < 0.1 { k.life.fly(t, near: V3(1.55, 0.62, -3.35), size: 0.085) }
        let lit = v.u.pass.y > 0 ? min(LotusStop.mostLamps, k.bank.lamps.count + LotusBank.adrift + k.bank.sideLamps.count) : 0
        k.plants.pose(giant: LotusLeafI(at: v.u.leaf, lean: V4(lean.x, lean.y, v.u.tilt.z, 0.37), look: V4(0, 2, 0.5, 0), root: V4(leafAt + V3(0.1, -0.5, 0), 0.016)), held: heldLeaf(v), clock: t, light: 1 - 0.72 * v.u.hours.w - 0.4 * (v.u.hours.y + v.u.hours.z), open: v.u.pass.w, rafts: floats, lamps: UnsafeBufferPointer(start: k.lampRing.now.contents().bindMemory(to: V4.self, capacity: lit), count: lit))
        k.life.float(floats.map { V3($0.x, 0.010, $0.z) })
        k.water.cast(cmd, u: &v.u, noise: k.noise)
        let sp = MTLRenderPassDescriptor()
        sp.colorAttachments[0].texture = k.water.shade; sp.colorAttachments[0].loadAction = .clear; sp.colorAttachments[0].storeAction = .store
        if let e = cmd.makeRenderCommandEncoder(descriptor: sp) {
            e.setVertexBytes(&v.u, length: MemoryLayout<LotusU>.stride, index: 2)
            k.koi.shade(e, k.koiShade)
            if v.body.placed == nil { legs(e, k, &v.cam, v, pass: 3, k.legShade); e.setVertexBytes(&v.u, length: MemoryLayout<LotusU>.stride, index: 2) }
            e.setRenderPipelineState(k.leafShade); e.setVertexBuffer(k.plants.leafRing.now, offset: 0, index: 3)
            var net = V2(9, 73)
            e.setVertexBytes(&net, length: 8, index: 4)
            e.drawIndexedPrimitives(type: .triangle, indexCount: 72 * 8 * 6, indexType: .uint32, indexBuffer: k.leafIB, indexBufferOffset: 0, instanceCount: k.plants.leafCount)
            e.endEncoding()
        }
        k.water.halves.paint(cmd, [k.water.net, k.water.shade])
        let T = targets(size)
        wide = v.u.more.w > 1.0
        let gone = v.body.placed != nil
        // ---- under the water
        if let e = pass(cmd, T.under, T.underDepth, into: T.bed, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0.03)) {
            var u = v.u; u.pass.x = 2
            share(e, k, cam: &v.under, u: &u)
            e.setFragmentTexture(k.water.net, index: 2); e.setFragmentTexture(k.water.shade, index: 3)
            k.koi.draw(e, body: k.koiPSO, fins: nil)
            if !gone { legs(e, k, &v.under, v, pass: 2, k.legUnderPSO); share(e, k, cam: &v.under, u: &u) }
            stems(e, k)
            e.setRenderPipelineState(k.bedPSO); e.setDepthStencilState(gpu.depthWrite)
            e.setVertexTexture(k.bedColour, index: 0); e.setFragmentTexture(k.bedColour, index: 0); e.setFragmentTexture(k.bedForm, index: 1)
            e.drawIndexedPrimitives(type: .triangle, indexCount: k.bedCount, indexType: .uint32, indexBuffer: k.bedIB, indexBufferOffset: 0)
            e.setFragmentTexture(k.noise, index: 0)
            k.koi.draw(e, body: nil, fins: k.finPSO)
            e.endEncoding()
        }
        // ---- the world upside down
        if let e = pass(cmd, T.colour, T.depth, into: T.mirror, clear: MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)) {
            var u = v.u; u.pass.x = 1
            k.atmos.bind(e)
            share(e, k, cam: &v.mirror, u: &u)
            if !gone { drawBody(e, k, &v.mirror, v, pass: 1); share(e, k, cam: &v.mirror, u: &u) }
            things(e, k, coarse: true)
            leaping(e, k, fins: false)
            sky(e, k, &v.mirror, v)
            share(e, k, cam: &v.mirror, u: &u)
            leaping(e, k, fins: true)
            k.life.draw(e, lifePSO(k, e))
            tracks(e, k, v)
            flames(e, k, v)
            e.endEncoding()
        }
        k.water.mips(cmd, T.mirror)
        now = v
    }

    private func drawBody(_ e: MTLRenderCommandEncoder, _ k: Kit, _ cam: inout Cam, _ v: View, pass: Float) {
        var r = v.rig, u = v.u
        u.pass.x = pass
        e.setVertexBytes(&u, length: MemoryLayout<LotusU>.stride, index: 4); e.setVertexTexture(k.water.slopes, index: 1)
        shared.drawMascot(e, cam: &cam, pose: v.body, rig: &r, pso: k.bodyPSO)      // (its usual short legs stay inside the long ones)
        legs(e, k, &cam, v, pass: pass, k.legPSO)
    }
    /// Its legs over the rim, down into the water.
    private func legs(_ e: MTLRenderCommandEncoder, _ k: Kit, _ cam: inout Cam, _ v: View, pass: Float, _ pso: MTLRenderPipelineState) {
        var r = v.rig, u = v.u
        u.pass.x = pass
        var m = MascotU(model: v.body.model); m.ground = (v.body.ground[0], v.body.ground[1], v.body.ground[2], v.body.ground[3])
        e.setRenderPipelineState(pso)
        e.setVertexBuffer(k.legVB, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1); e.setVertexBytes(&m, length: MemoryLayout<MascotU>.stride, index: 2); e.setVertexBytes(&u, length: MemoryLayout<LotusU>.stride, index: 4)
        e.setVertexTexture(k.water.slopes, index: 1)
        if pass < 2.5 {
            e.setDepthStencilState(gpu.depthWrite)
            e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1); e.setFragmentBytes(&r, length: MemoryLayout<LightRig>.stride, index: 3); e.setFragmentBytes(&u, length: MemoryLayout<LotusU>.stride, index: 4)
        }
        e.drawIndexedPrimitives(type: .triangle, indexCount: k.legCount, indexType: .uint32, indexBuffer: k.legIB, indexBufferOffset: 0)
    }
    private func stems(_ e: MTLRenderCommandEncoder, _ k: Kit) {
        e.setRenderPipelineState(k.stemPSO); e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBuffer(k.plants.leafRing.now, offset: 0, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: 8 * 22 * 6, indexType: .uint32, indexBuffer: k.stemIB, indexBufferOffset: 0, instanceCount: k.plants.leafCount)
        var s = k.plants.stems()
        guard !s.isEmpty else { return }
        e.setVertexBytes(&s, length: MemoryLayout<LotusLeafI>.stride * s.count, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: 8 * 22 * 6, indexType: .uint32, indexBuffer: k.stemIB, indexBufferOffset: 0, instanceCount: s.count)
    }
    /// What stands above the water, near things first.
    private func things(_ e: MTLRenderCommandEncoder, _ k: Kit, coarse: Bool) {
        e.setDepthStencilState(gpu.depthWrite)
        e.setRenderPipelineState(k.leafPSO)
        e.setVertexBuffer(k.plants.leafRing.now, offset: 0, index: 3); e.setFragmentBuffer(k.plants.leafRing.now, offset: 0, index: 3)
        var net = V2(coarse ? 21 : 41, Float(LotusStop.round + 1))
        e.setVertexBytes(&net, length: 8, index: 4)
        e.drawIndexedPrimitives(type: .triangle, indexCount: LotusStop.round * Int(net.x - 1) * 6, indexType: .uint32, indexBuffer: k.giantIB, indexBufferOffset: 0, instanceCount: 1)
        net = coarse ? V2(8, 37) : V2(15, 73)
        e.setVertexBytes(&net, length: 8, index: 4)
        if k.plants.leafCount > 1 {
            e.drawIndexedPrimitives(type: .triangle, indexCount: Int(net.y - 1) * Int(net.x - 1) * 6, indexType: .uint32, indexBuffer: coarse ? k.leafSmallIB : k.leafIB, indexBufferOffset: 0, instanceCount: k.plants.leafCount - 1, baseVertex: 0, baseInstance: 1)
        }
        stems(e, k)
        e.setVertexBuffer(k.plants.bloomRing.now, offset: 0, index: 3)
        e.setRenderPipelineState(k.petalPSO)
        e.drawIndexedPrimitives(type: .triangle, indexCount: 6 * 10 * 6, indexType: .uint32, indexBuffer: k.petalIB, indexBufferOffset: 0, instanceCount: 24 * k.plants.bloomCount)
        e.setRenderPipelineState(k.heartPSO)
        e.drawIndexedPrimitives(type: .triangle, indexCount: 7 * 24 * 6 + 360, indexType: .uint32, indexBuffer: k.heartIB, indexBufferOffset: 0, instanceCount: k.plants.bloomCount)
        e.setRenderPipelineState(k.bankPSO)
        e.setVertexBuffer(k.bank.vb, offset: 0, index: 0); e.setVertexBuffer(k.bank.near, offset: 0, index: 6)
        let aside = CamView.screensX != 0 || wide
        e.drawIndexedPrimitives(type: .triangle, indexCount: aside ? k.bank.countAll : k.bank.count, indexType: .uint32, indexBuffer: k.bank.ib, indexBufferOffset: 0)
    }
    private func sky(_ e: MTLRenderCommandEncoder, _ k: Kit, _ cam: inout Cam, _ v: View) {
        e.setRenderPipelineState(k.skyPSO); e.setDepthStencilState(gpu.depthRead)
        e.setFragmentTexture(k.pano, index: 5); e.setFragmentTexture(shared.sky.milky, index: 6)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if v.stars > 0.02 {
            var s = v.star, u = v.u
            e.setVertexBytes(&u, length: MemoryLayout<LotusU>.stride, index: 4); e.setVertexTexture(k.noise, index: 0); e.setVertexTexture(k.pano, index: 5)
            shared.sky.draw(e, cam: &cam, u: &s, pso: k.starPSO)
        }
    }
    private func lifePSO(_ k: Kit, _ e: MTLRenderCommandEncoder) -> MTLRenderPipelineState { e.setDepthStencilState(gpu.depthWrite); return k.lifePSO }
    /// A koi in the air: the only time one is seen from outside the water.
    /// (its fins come last: they are clear, and what lies behind them must be there already)
    private func leaping(_ e: MTLRenderCommandEncoder, _ k: Kit, fins: Bool) {
        guard let i = k.koi.fish.firstIndex(where: { $0.air != nil }) else { return }
        e.setFragmentTexture(k.water.net, index: 2); e.setFragmentTexture(k.water.shade, index: 3)
        k.koi.draw(e, body: fins ? nil : k.koiPSO, fins: fins ? k.finPSO : nil, only: i)
        e.setFragmentTexture(k.noise, index: 0)
    }
    /// The long broken tracks of the lamps and the moon in the water.
    private func tracks(_ e: MTLRenderCommandEncoder, _ k: Kit, _ v: View) {
        guard v.u.pass.y > 0 || v.u.hours.w > 0.02 else { return }
        e.setRenderPipelineState(k.trackPSO); e.setDepthStencilState(gpu.depthRead)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Int(v.u.pass.y) + 1)
    }
    private func flames(_ e: MTLRenderCommandEncoder, _ k: Kit, _ v: View) {
        guard v.u.pass.y > 0 else { return }
        e.setRenderPipelineState(k.flamePSO); e.setDepthStencilState(gpu.depthRead)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Int(v.u.pass.y) * 2)
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        guard let k = kit, let T = targets[key(size)] else { return }
        var v = now
        e.setCullMode(.none)
        if v.body.placed != nil { shared.drawMascot(e, cam: &v.cam, pose: v.body, rig: &v.rig) } else { drawBody(e, k, &v.cam, v, pass: 0) }
        k.atmos.bind(e)
        share(e, k, cam: &v.cam, u: &v.u)
        things(e, k, coarse: false)
        leaping(e, k, fins: false)
        // ---- the water
        e.setRenderPipelineState(k.waterPSO); e.setDepthStencilState(gpu.depthWrite)
        e.setFragmentTexture(k.water.slopes, index: 1); e.setFragmentTexture(k.water.ripple, index: 2); e.setFragmentTexture(T.bed, index: 3); e.setFragmentTexture(T.mirror, index: 4); e.setFragmentTexture(k.water.rings, index: 6)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        sky(e, k, &v.cam, v)
        share(e, k, cam: &v.cam, u: &v.u)
        leaping(e, k, fins: true)
        // ---- what lies in the air
        if v.u.mist.w > 0.05 { mist(e, k, v) }
        bits(e, k, v)
        k.life.draw(e, lifePSO(k, e))
        flames(e, k, v)
        if mood.wet > 0.02 { e.setRenderPipelineState(k.rainPSO); e.setDepthStencilState(gpu.depthRead); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Int(900 * mood.wet)) }
        if v.clear > 0.001 {
            e.setRenderPipelineState(k.clearPSO); e.setDepthStencilState(gpu.depthOff)
            e.setFragmentBytes(&v.clear, length: 4, index: 3)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            if v.starsOut.look.x > 0.01 { shared.sky.draw(e, cam: &v.cam, u: &v.starsOut) }
        }
    }
    private func mist(_ e: MTLRenderCommandEncoder, _ k: Kit, _ v: View) {
        // banks of it standing over the water, the far ones first
        var w: [V4] = []
        for i in 0..<8 {
            let f = Float(i) / 7, z = -12.4 + 7.2 * f, h = hash2i(Int32(i), 91)
            let q = lotusTurn(V2(-z * (0.9 * (h - 0.5)) + 0.9 * sinf(t * 0.017 + h * 20), z), v.u.more.x)
            w.append(V4(q.x, i < 3 ? 0.6 : 0.0, q.y, h * 9));
            w.append(V4(-z * 0.95 + 1.5, 0.55 + 0.75 * hash2i(Int32(i), 92) + (i < 3 ? 1.2 : 0), 0, 0))
        }
        e.setRenderPipelineState(k.mistPSO); e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&w, length: w.count * 16, index: 3); e.setFragmentBytes(&w, length: w.count * 16, index: 3)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: w.count / 2)
        if v.u.hours.y + 0.6 * v.u.hours.z > 0.05, mood.wet < 0.3 {
            e.setRenderPipelineState(k.shaftPSO)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 9)
        }
    }
    /// Beads of water, petals, fireflies.
    private func bits(_ e: MTLRenderCommandEncoder, _ k: Kit, _ v: View) {
        e.setRenderPipelineState(k.bitPSO); e.setDepthStencilState(gpu.depthRead)
        e.setFragmentTexture(k.pano, index: 5)
        k.bitRing.next()
        let o = k.bitRing.now.contents().bindMemory(to: LotusBitI.self, capacity: 256)
        var n = 0
        for f in falling where n < 60 {
            let fade = min(1, f.age * 1.5) * (f.wet ? 1 - smooth(130, 150, f.age) : 1)
            o[n] = LotusBitI(at: V4(f.p, f.size), turn: V4(f.turn, f.tilt, f.kind, f.seed), col: f.kind < 1.5 ? V4(0.52, 0.50, 0.45, fade) : V4(0.20, 0.17, 0.045, fade)); n += 1
        }
        let clear = V3(v.u.amb.x, v.u.amb.y, v.u.amb.z) * 0.62 + V3(v.u.sunCol.x, v.u.sunCol.y, v.u.sunCol.z) * 0.05
        for d in drops where n < 190 { o[n] = LotusBitI(at: V4(d.p, d.size), turn: V4(d.v.x, d.v.y, 0, d.v.z), col: V4(clear, 0.85)); n += 1 }
        if v.u.hours.w > 0.3, mood.wet < 0.2 {
            for i in 0..<26 {
                let h = Float(i) * 0.618, a = t * (0.10 + 0.05 * hash2i(Int32(i), 1)) + h * 20
                let c = i % 3 == 0 ? V3(-4.0, 0.7, -6.2) : V3(3.6, 0.75, -4.8)
                let p = c + V3(1.5 * sinf(a) + 0.7 * sinf(a * 2.3 + h * 9), 0.45 * sinf(a * 1.3 + h * 5), 1.2 * cosf(a * 0.9 + h * 3))
                let on = powf(max(0, sinf(t * (0.55 + 0.3 * hash2i(Int32(i), 2)) + h * 31)), 3) * v.u.hours.w
                o[n] = LotusBitI(at: V4(p, 0.018), turn: V4(0, 0, 3, h), col: V4(1, 1, 1, on)); n += 1
            }
        }
        if n > 0 { e.setVertexBuffer(k.bitRing.now, offset: 0, index: 3); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n) }
        if k.plants.beadCount > 0 { e.setVertexBuffer(k.plants.beadRing.now, offset: 0, index: 3); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: k.plants.beadCount) }
    }
}
/// a spot on the water, turned about the place we sit at (radians to the right)
private func lotusTurn(_ p: V2, _ a: Float) -> V2 { V2(p.x * cosf(a) - p.y * sinf(a), p.x * sinf(a) + p.y * cosf(a)) }
