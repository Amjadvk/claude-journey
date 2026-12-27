// Clawper — Glowing Shore: a warm beach at the head of a small bay, where the sea lights up when it moves.
import Metal
import simd

/// The same for the shaders (struct shore_U in shaders/45_shore.metal).
private struct ShoreU {
    var clock = V4()
    var waves = (V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4())
    var grid = V4(), finger = V4(), press = V4(), track = V4(), stroke = V4(), dug = V4()
}

/// The dolphins' picture (struct shore_Pod in the shaders).
private struct ShorePodU { var crop = V4(1, 1, 0, 0), info = V4() }

/// What the beach looks like at this hour (struct shore_Look in the shaders).
private struct ShoreLook {
    var hours = V4(), sun = V4(), sunCol = V4(), sky = V4(), glow = V4(), lamp = V4(), deep = V4(), seat = V4(), rain = V4(0, 0, 1, 0)
    var boat = V4(), cloud = V4(), cloudSun = V4(), cloudSky = V4(), netLamp = V4(), guest = V4(), thin = V4()
}

/// The line of still water round the bay. q runs along it in metres, 0 beside the camera; the camera looks along
/// it and out to sea, so the far side of the bay closes the view.
private enum ShoreCurve {
    static let samples = 2048
    static func q(at u: Float) -> Float { 5 + 6 * sinhf(mixf(-3.1, 3.95, u)) }      // as shore_qAt in the shaders

    /// For every sample: where it is (x, z) and which way the sea lies (x, z).
    static func points() -> [V4] {
        let dq: Float = 0.05
        func bend(_ q: Float) -> Float { smooth(12, 34, q) * (1 - smooth(96, 104, q)) / 52 - smooth(96, 104, q) / 14 }
        let zero = Int((1 - q(at: 0)) / dq), n = zero + Int((q(at: 1) + 1) / dq)
        var line = [V3](repeating: V3(), count: n + 1)       // x, z, heading
        for i in (0..<zero).reversed() { line[i] = line[i + 1] + V3(0, dq, 0) }
        for i in (zero + 1)...n {
            let p = line[i - 1], h = p.z + bend(Float(i - zero) * dq) * dq
            line[i] = V3(p.x + sinf(h) * dq, p.y - cosf(h) * dq, h)
        }
        return (0..<samples).map { i in
            let f = q(at: Float(i) / Float(samples - 1)) / dq + Float(zero)
            let k = max(0, min(n - 1, Int(f))), t = f - Float(k)
            let p = line[k] + (line[k + 1] - line[k]) * t
            return V4(p.x, p.y, cosf(p.z), sinf(p.z))
        }
    }
}

/// The sand without its small ripples (as shore_bed in the shaders), and where a point of the beach is in the world.
private struct ShoreGround {
    let curve: [V4]
    static func bed(_ x: Float, _ q: Float) -> Float {
        var y = x < 0 ? 0.42 * (1 - expf(x * 0.1)) : -0.042 * x - 0.030 * powf(max(x - 0.5, 0), 1.4)
        let k = (q - 4.6) / 2.4, h = (q - 0.4) / 1.9
        y += 0.22 * expf(-k * k) * smooth(0.2, 2.6, -x)
        y -= 0.026 * expf(-h * h) * smooth(-0.5, 2.5, -x)
        return y + 0.030 * sinf(q * 0.42 + 0.6) * smooth(10, 18, q) * smooth(0, 3, -x)
    }
    /// A point on the sand, and the turn about the vertical that points a thing's x axis out to sea there.
    func place(_ x: Float, _ q: Float) -> (at: V3, turn: Float) {
        let f = (asinhf((q - 5) / 6) + 3.1) / 7.05 * Float(curve.count - 1), k = max(0, min(curve.count - 2, Int(f)))
        let c = curve[k] + (curve[k + 1] - curve[k]) * (f - Float(k))
        return (V3(c.x + c.z * x, Self.bed(x, q), c.y + c.w * x), atan2f(-c.w, c.z))
    }
    /// How high the sand is at a spot of the world, not far from the one that `place` gives for x and q.
    func height(_ w: V2, near x: Float, _ q: Float) -> Float {
        var x = x, q = q
        for _ in 0..<3 {
            let g = place(x, q).at, a = (place(x + 0.05, q).at - g) / 0.05, b = (place(x, q + 0.05).at - g) / 0.05, d = w - V2(g.x, g.z), det = a.x * b.z - a.z * b.x
            x += (d.x * b.z - d.y * b.x) / det; q += (a.x * d.y - a.z * d.x) / det
        }
        return Self.bed(x, q)
    }
}

/// Everything that stands on the beach, made once, on the first visit.
private final class ShoreScenery {
    struct Part { let vb, ib, places: MTLBuffer; let count, copies: Int; var inScene = true, inMirror = true }
    private(set) var parts: [Part] = []
    /// the lamp on the fishing net, the mascot's seat, its lantern, the two ends of its boat
    let netLamp, seat, lantern, stern, bow: V3
    static let spot = V2(-2.25, 4.5)

    init(gpu: GPU, ground: ShoreGround, quality: Quality) {
        struct Place { var model = M4(1); var more = V4() }
        func on(_ x: Float, _ q: Float) -> V3 { ground.place(x, q).at }
        let far = quality == .low ? 26 : 38
        var r = Rng(0xc0c0)
        // a grove along the far side of the bay, thicker toward the point, every tree leaning out to the light
        var groves: [[Place]] = [[], [], [], []]
        for k in 0..<30 {
            let f = Float(k) / 29, q = 27 + 80 * powf(f, 0.8) + r.range(-2, 2), x = -r.range(4.5, 15) * (q > 96 ? 0.45 : 1)
            let g = ground.place(x, q), size = r.range(0.86, 1.16)
            groves[k % 4].append(Place(model: translation(g.at - V3(0, 0.15, 0)) * rotY(g.turn + r.range(-0.7, 0.7)) * scaling(V3(repeating: size)),
                                       more: V4(r.next() * 6.28, 0.10, 1, 0)))
        }
        var made: [Part] = []
        func add(_ m: ShoreMesh, _ p: [Place], inScene: Bool = true, inMirror: Bool = true) {
            guard !p.isEmpty else { return }
            made.append(Part(vb: gpu.buf(m.v), ib: gpu.buf(m.i), places: gpu.buf(p), count: m.i.count, copies: p.count, inScene: inScene, inMirror: inMirror))
        }
        seat = on(Self.spot.x, Self.spot.y)
        lantern = on(-2.82, 4.28)
        stern = on(-4.35, 6.62); bow = on(-1.55, 5.42)
        // the boat lies a little on its side, toward us, sunk into the sand
        let mid = (stern + bow) * 0.5, along = simd_normalize(bow - stern)
        let hull = translation(mid + V3(0, -0.085, 0)) * rotY(atan2f(along.x, along.z)) * rotX(-0.035) * rotZ(0.21)
        add(ShoreThings.boat(), [Place(model: hull, more: V4(0, 0.5, 0, 0))])
        add(ShoreThings.lantern(), [Place(model: translation(lantern) * rotY(0.6), more: V4(0, 0.3, 0, 0))])
        // a few shells above the reach of most waves
        let shells = (0..<11).map { _ -> Place in
            let g = ground.place(r.range(-3.5, -2.2), r.range(1.5, 3.7)), size = r.range(0.030, 0.060)
            return Place(model: translation(g.at - V3(0, 0.10 * size, 0)) * rotY(r.range(0, 6.3)) * rotX(r.range(-0.15, 0.12)) * scaling(V3(repeating: size)), more: V4(0, r.range(0.01, 0.12), 0, 0))
        }
        add(ShoreThings.shell(), shells)
        let net = ground.place(2.4, 105), stand = translation(V3(net.at.x, 0, net.at.z)) * rotY(net.turn) * scaling(V3(repeating: 1.45))
        netLamp = { V3($0.x, $0.y, $0.z) }(stand * V4(0.5, 2.7, 1.9, 1))
        add(ShoreThings.fishingNet(), [Place(model: stand, more: V4(1, 0.25, 0, 0))])
        for (k, g) in groves.enumerated() {
            // the nearest with all their leaves; far away half as many broader ones do, and in the mirror, which is blurred, a few
            func palm(_ leaflets: Int, _ joints: Int) -> ShoreMesh {
                ShoreThings.palm(seed: UInt64(k) * 97 + 5, height: [13, 15, 11.5, 14][k], lean: [0.32, 0.18, 0.50, 0.25][k], leaflets: leaflets, joints: joints)
            }
            let simple = palm(20, 2), rough = palm(10, 1), near = Array(g.prefix(3))
            add(palm(far, 3), near, inMirror: false)
            add(simple, Array(g.dropFirst(3)), inMirror: false)
            add(rough, g, inScene: false)
        }
        parts = made
    }
}

/// The cross-section of a wave as it rises, curls over and falls: drawn by hand at nine stages, in wave heights,
/// ahead of the crest and up from still water. (It must end where it began, or the beach would jump there.)
private enum ShoreBreaker {
    static let points = 160, stages = 33
    /// Where each knot lies on the calm surface. The water runs through its shape: until the lip lands (stage 5) its tip is at 0.28;
    /// then the white front that tumbles down takes up most of the mesh, and what is folded away beneath it hardly any.
    private static let rests: [[Float]] = {
        let calm: [Float] = [-6, -3.6, -2.0, -0.9, -0.25, 0.05, 0.18, 0.28, 0.38, 0.50, 0.66, 1.05, 1.7, 2.6, 4.2]
        let fallen: [Float] = [-6, -3.6, -2.0, -1.05, -0.50, -0.12, 0.34, 0.98, 1.06, 1.14, 1.24, 1.42, 1.8, 2.6, 4.2]
        return [calm, calm, calm, calm, calm, calm, fallen, fallen, fallen]
    }()
    private static let keys: [[V2]] = [
        // a swell, steeper, upright
        [V2(-6, 0), V2(-3.6, 0.10), V2(-2.0, 0.42), V2(-0.9, 0.83), V2(-0.25, 0.985), V2(0.05, 1.0), V2(0.18, 0.99), V2(0.28, 0.975),
         V2(0.38, 0.95), V2(0.50, 0.91), V2(0.66, 0.85), V2(1.05, 0.66), V2(1.7, 0.33), V2(2.6, 0.07), V2(4.2, 0)],
        [V2(-6, 0), V2(-3.5, 0.10), V2(-1.9, 0.42), V2(-0.85, 0.82), V2(-0.25, 0.98), V2(0.02, 1.0), V2(0.12, 0.985), V2(0.19, 0.95),
         V2(0.25, 0.905), V2(0.33, 0.83), V2(0.43, 0.72), V2(0.66, 0.45), V2(1.05, 0.15), V2(1.8, -0.02), V2(4.2, 0)],
        [V2(-6, 0), V2(-3.4, 0.10), V2(-1.8, 0.40), V2(-0.8, 0.80), V2(-0.22, 0.97), V2(0.05, 1.0), V2(0.17, 0.99), V2(0.235, 0.955),
         V2(0.245, 0.90), V2(0.225, 0.82), V2(0.21, 0.70), V2(0.29, 0.42), V2(0.60, 0.11), V2(1.4, -0.05), V2(4.2, 0)],
        // the lip leaves the crest, flies and touches down
        [V2(-6, 0), V2(-3.4, 0.10), V2(-1.8, 0.38), V2(-0.8, 0.76), V2(-0.2, 0.95), V2(0.12, 1.0), V2(0.36, 0.985), V2(0.54, 0.91),
         V2(0.55, 0.855), V2(0.40, 0.865), V2(0.20, 0.76), V2(0.10, 0.43), V2(0.40, 0.09), V2(1.2, -0.07), V2(4.2, 0)],
        [V2(-6, 0), V2(-3.3, 0.10), V2(-1.75, 0.36), V2(-0.75, 0.71), V2(-0.15, 0.90), V2(0.22, 0.965), V2(0.62, 0.93), V2(0.98, 0.66),
         V2(0.95, 0.60), V2(0.70, 0.76), V2(0.32, 0.77), V2(0.03, 0.42), V2(0.30, 0.07), V2(1.1, -0.08), V2(4.2, 0)],
        [V2(-6, 0), V2(-3.2, 0.10), V2(-1.7, 0.33), V2(-0.7, 0.64), V2(-0.1, 0.82), V2(0.30, 0.88), V2(0.80, 0.80), V2(1.30, 0.10),
         V2(1.21, 0.04), V2(0.90, 0.53), V2(0.50, 0.68), V2(0.08, 0.40), V2(0.30, 0.05), V2(0.95, -0.07), V2(4.2, 0)],
        // it collapses into a low rolling front with the hollow shut inside it, which sinks
        [V2(-6, 0), V2(-3.1, 0.08), V2(-1.6, 0.24), V2(-0.55, 0.45), V2(0.10, 0.56), V2(0.62, 0.58), V2(1.18, 0.44), V2(1.66, 0.03),
         V2(1.58, -0.02), V2(1.10, 0.26), V2(0.72, 0.36), V2(0.34, 0.20), V2(0.50, -0.03), V2(1.3, -0.08), V2(4.2, 0)],
        [V2(-6, 0), V2(-3.0, 0.07), V2(-1.5, 0.18), V2(-0.50, 0.30), V2(0.15, 0.36), V2(0.68, 0.37), V2(1.22, 0.28), V2(1.64, 0.015),
         V2(1.56, -0.03), V2(1.12, 0.10), V2(0.80, 0.14), V2(0.56, 0.06), V2(0.70, -0.04), V2(1.4, -0.06), V2(4.2, 0)],
        [V2(-6, 0), V2(-3.0, 0.05), V2(-1.5, 0.11), V2(-0.50, 0.17), V2(0.15, 0.205), V2(0.70, 0.21), V2(1.22, 0.16), V2(1.60, 0.008),
         V2(1.54, -0.02), V2(1.16, 0.04), V2(0.88, 0.055), V2(0.66, 0.02), V2(0.80, -0.02), V2(1.4, -0.03), V2(4.2, 0)]]

    /// The point of the section at `l` (its place on the calm surface), for a row of knots that rest at `rest`.
    private static func along(_ k: [V2], _ rest: [Float], _ l: Float) -> V2 {
        var i = 0
        while i < rest.count - 2 && l > rest[i + 1] { i += 1 }
        func slope(_ j: Int) -> V2 {
            if j == 0 { return (k[1] - k[0]) / (rest[1] - rest[0]) }
            if j == rest.count - 1 { return (k[j] - k[j - 1]) / (rest[j] - rest[j - 1]) }
            let a = rest[j] - rest[j - 1], b = rest[j + 1] - rest[j]
            return ((k[j] - k[j - 1]) / a * b + (k[j + 1] - k[j]) / b * a) / (a + b)
        }
        let h = rest[i + 1] - rest[i], t = max(0, min(1, (l - rest[i]) / h)), t2 = t * t, t3 = t2 * t
        let a = k[i] * (2 * t3 - 3 * t2 + 1) + slope(i) * (h * (t3 - 2 * t2 + t))
        return a + k[i + 1] * (3 * t2 - 2 * t3) + slope(i + 1) * (h * (t3 - t2))
    }
    /// All stages in one table, its points gathered where the lip is thin (shore_section reads it back).
    static func table() -> [MTLPackedFloat3] {
        let k: Float = 6, lc: Float = 0.3, s0 = -logf(1 + (lc + 6) * k), s1 = logf(1 + (4.2 - lc) * k)
        var out: [MTLPackedFloat3] = []
        for j in 0..<stages {
            let s = Float(j) / Float(stages - 1) * 8, i = min(7, Int(s)), f = s - Float(i)
            let a = keys[max(0, i - 1)], b = keys[i], c = keys[i + 1], d = keys[min(8, i + 2)]
            /// smoothly through the four stages round this one
            func through<T: SIMD>(_ p: T, _ q: T, _ r: T, _ w: T) -> T where T.Scalar == Float {
                let u: T = (r - p) * f, v: T = (p * 2 - q * 5 + r * 4 - w) * (f * f), x: T = (q * 3 - p - r * 3 + w) * (f * f * f)
                return (q * 2 + u + v + x) * 0.5
            }
            let row = a.indices.map { through(a[$0], b[$0], c[$0], d[$0]) }
            let g = f * f * (3 - 2 * f), rest = zip(rests[i], rests[i + 1]).map { $0 + ($1 - $0) * g }
            // where each point is, and how far it is from the crest along the skin of the water
            var line: [V2] = [], far: [Float] = []
            for m in 0..<points {
                let e = mixf(s0, s1, Float(m) / Float(points - 1))
                line.append(along(row, rest, lc + (e < 0 ? -1 : 1) * (expf(abs(e)) - 1) / k))
                far.append(m == 0 ? 0 : far[m - 1] + simd_distance(line[m], line[m - 1]))
            }
            let crest = far[Int((0 - s0 - logf(1 + lc * k)) / (s1 - s0) * Float(points - 1))]
            for m in 0..<points { out.append(MTLPackedFloat3Make(line[m].x, line[m].y, far[m] - crest)) }
        }
        return out
    }
}

/// Pictures made once on the GPU, the first time the shore is visited: foam, ripples, sand, white water, clouds, palm shade.
/// And the ones that change with every frame: what the water carries, what is written in the sand, the sky at a glance.
private final class ShoreTiles {
    let foam, ripples, sand, heap, cloud, shade, lie, pano, raised, relief: MTLTexture
    /// two of each: one is read while the other is written
    var carried, run, written, wavelets: [MTLTexture]

    init(gpu: GPU, quality: Quality) throws {
        func make(_ w: Int, _ h: Int, _ f: MTLPixelFormat, mips: Bool = true) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: mips)
            d.usage = [.shaderRead, .shaderWrite]
            d.storageMode = .private
            return gpu.device.makeTexture(descriptor: d)!
        }
        foam = make(1024, 1024, .rgba8Unorm)
        ripples = make(512, 512, .rg16Float)
        sand = make(1024, 1024, .rgba8Unorm)
        heap = make(512, 512, .rgba8Unorm)
        cloud = make(1024, 1024, .rg16Unorm)
        shade = make(512, 512, .r8Unorm)
        lie = make(640, 1024, .rgba16Float, mips: false)
        pano = make(512, 256, .rgba16Float)
        let k = quality == .low ? 2 : 1
        carried = (0..<2).map { _ in make(512 / k, 1024 / k, .rgba16Float, mips: false) }
        run = (0..<2).map { _ in make(512 / k, 1024 / k, .rgba16Float, mips: false) }
        wavelets = (0..<2).map { _ in make(512, 1024, .rg16Float, mips: false) }
        written = (0..<2).map { _ in make(1024 / k, 1664 / k, .rgba16Float, mips: false) }
        raised = make(1024 / k, 1664 / k, .r16Float, mips: false)
        relief = make(1024 / k, 1664 / k, .rgba16Float)
        let baked = [(foam, "shore_bake_foam"), (ripples, "shore_bake_ripples"), (sand, "shore_bake_sand"), (heap, "shore_bake_heap"),
                     (cloud, "shore_bake_cloud"), (shade, "shore_bake_shade"), (lie, "shore_bake_lie")]
        for (t, n) in baked + (carried + run + wavelets + written + [raised, relief]).map({ ($0, "stir_zero") }) {
            guard let f = gpu.lib.makeFunction(name: n) else { throw JourneyError(description: "missing \(n)") }
            let pso = try gpu.device.makeComputePipelineState(function: f)
            let strips = n == "shore_bake_foam" ? 4 : 1, tall = t.height / strips
            gpu.once(n, pieces: strips) { cmd, k in
                guard let c = cmd.makeComputeCommandEncoder() else { return }
                c.setComputePipelineState(pso)
                c.setTexture(t, index: 0)
                GPU.slice(c, from: SIMD3(0, UInt32(tall * k), 0), MTLSize(width: t.width, height: tall, depth: 1), group: MTLSize(width: 16, height: 16, depth: 1))
                c.endEncoding()
                // (also of what starts out empty: a smaller copy that nobody has painted holds whatever was in memory there)
                if k == strips - 1, t.mipmapLevelCount > 1, let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding() }
            }
        }
    }
}

final class ShoreStop: Stop {
    let name = "Glowing Shore"
    let arrives = Channel.sky
    let leaves = Channel.dark
    var pivot: Float { 5 }
    private let gpu: GPU
    private let shared: SharedObjects
    private let tablePSO, evenPSO, rowsPSO, gridPSO, smoothPSO, fieldPSO, agePSO, writePSO, heapPSO, reliefPSO, waveletPSO, panoPSO: MTLComputePipelineState
    /// the beach and the sea: level ground, standing waves, torn water; each for a dry day, for a dry night, and for any weather
    private static let lights = ["day", "night", "any"]
    private let flatPSO, wavePSO, tornPSO: [MTLRenderPipelineState]
    private let thingPSO, bgPSO, starPSO, mirrorSkyPSO, mirrorPSO, mirrorThingPSO, mirrorStarPSO, sprayPSO, frothPSO, glowPSO, skyPSO, dotPSO, podPSO, podThreadPSO, podStirPSO, podInPSO, podInMirrorPSO, flingPSO: MTLRenderPipelineState
    private let curve, breaker, waveTable, evenTable, rowTable, grid, gridIndex, coarseIndex: MTLBuffer
    private let rowLag: [Float]
    private let columns: Int, rows: Int, gridCount: Int, coarseCount: Int
    private let quality: Quality
    private let atmos: Atmosphere
    private let ground: ShoreGround
    private var tiles: ShoreTiles?
    private let scenery: ShoreScenery
    private var mirrors: [SIMD2<Int32>: (color: MTLTexture, depth: MTLTexture, sky: MTLTexture)] = [:]
    private var t: Float = 30
    private var seed: UInt64 = 1
    private var fingerAt: V2?
    /// the last bit of the line a finger draws (x, q), the newest last; how long the whole line is (m)
    private var line: [V2] = [], lineLong: Float = 0
    private let life = ShoreLife()
    private lazy var halves = Halves(gpu)
    private var cast = ShoreCast()
    /// the dolphins, while they are here; the wave they come with, and how far it has grown for them
    private var pod: ShorePod?
    private var podWave: (index: Int, grown: Float)?
    private var podAt = ShorePodU()
    /// since when they are due, and when this visit began
    private var podSince: Float?
    private var came: Float = 0
    /// the clock the waves and what they carry have been moved on to
    private var seaAt: Float = -1
    private var cloudy: Float = 0.5, wet: Float = 0, drift: Float = 0
    private var plan = ActivityPlan()
    private var stance = Stance()
    /// since the pointer or a window last touched the sand, and the water (s)
    private var sinceWritten: Float = 999, sinceStirred: Float = 999
    /// the part of the sand that has marks in it (x, q), and how long ago they last aged
    private var marked: (lo: V2, hi: V2)?
    private var sinceAged: Float = 0
    /// small waves round the pointer: time not yet worked through, and where it went in it
    private var rippled: Float = 0, ripplesFrom: V2?, ripplesTo = V2(), ripplesPress = V4()
    /// what is written there is from an earlier visit
    private var stale = false
    /// the sand's relief has just changed (its coarser copies are due)
    private var engraved = false
    /// how much of the turtle's track is laid (0…1 of her walk)
    private var trodden: Float = 0, troddenAt: Float = 0

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        self.quality = quality
        func kernel(_ n: String) throws -> MTLComputePipelineState {
            guard let f = gpu.lib.makeFunction(name: n) else { throw JourneyError(description: "missing \(n)") }
            return try gpu.device.makeComputePipelineState(function: f)
        }
        tablePSO = try kernel("shore_table")
        evenPSO = try kernel("shore_even")
        rowsPSO = try kernel("shore_rows")
        gridPSO = try kernel("shore_grid")
        smoothPSO = try kernel("shore_smooth")
        fieldPSO = try kernel("shore_field")
        agePSO = try kernel("shore_age")
        writePSO = try kernel("shore_write")
        heapPSO = try kernel("shore_heap")
        reliefPSO = try kernel("shore_relief")
        waveletPSO = try kernel("shore_wavelets")
        panoPSO = try kernel("shore_pano")
        flatPSO = try Self.lights.map { try gpu.pso("shore_vs", "shore_flat_\($0)_fs") }
        wavePSO = try Self.lights.map { try gpu.pso("shore_vs", "shore_wave_\($0)_fs") }
        tornPSO = try Self.lights.map { try gpu.pso("shore_vs", "shore_torn_\($0)_fs", alphaToCoverage: true) }
        thingPSO = try gpu.pso("shore_thing_vs", "shore_thing_fs", alphaToCoverage: true)
        mirrorThingPSO = try gpu.pso("shore_thingMirror_vs", "shore_thing_fs", format: .rg11b10Float, samples: 1, alphaToCoverage: true)
        skyPSO = try gpu.pso("fsq_vs", "shore_skyHalf_fs", samples: 1, depth: false)
        bgPSO = try gpu.pso("fsq_vs", "shore_bg_fs")
        starPSO = try gpu.pso("shore_star_vs", "star_fs", blend: .additive)
        mirrorSkyPSO = try gpu.pso("fsq_vs", "shore_mirrorSky_fs", format: .rg11b10Float, samples: 1)
        mirrorPSO = try gpu.pso("shore_mirror_vs", "shore_mirror_fs", format: .rg11b10Float, samples: 1)
        mirrorStarPSO = try gpu.pso("shore_star_vs", "star_fs", format: .rg11b10Float, samples: 1, blend: .additive)
        dotPSO = try gpu.pso("shore_dot_vs", "shore_dot_fs", blend: .additive)
        glowPSO = try gpu.pso("shore_glow_vs", "shore_glow_fs", blend: .additive)
        let over = MTLRenderPipelineDescriptor()
        over.vertexFunction = gpu.lib.makeFunction(name: "shore_spray_vs")
        over.fragmentFunction = gpu.lib.makeFunction(name: "shore_spray_fs")
        over.depthAttachmentPixelFormat = GPU.depthFmt
        over.rasterSampleCount = GPU.samples
        let c = over.colorAttachments[0]!
        c.pixelFormat = GPU.hdr
        c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
        c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        sprayPSO = try gpu.device.makeRenderPipelineState(descriptor: over)
        over.vertexFunction = gpu.lib.makeFunction(name: "shore_froth_vs")
        over.fragmentFunction = gpu.lib.makeFunction(name: "shore_froth_fs")
        frothPSO = try gpu.device.makeRenderPipelineState(descriptor: over)
        over.vertexFunction = gpu.lib.makeFunction(name: "shore_fling_vs")
        over.fragmentFunction = gpu.lib.makeFunction(name: "shore_fling_fs")
        flingPSO = try gpu.device.makeRenderPipelineState(descriptor: over)
        over.vertexFunction = gpu.lib.makeFunction(name: "shore_podIn_vs")
        over.fragmentFunction = gpu.lib.makeFunction(name: "shore_podIn_fs")
        podInPSO = try gpu.device.makeRenderPipelineState(descriptor: over)
        over.vertexFunction = gpu.lib.makeFunction(name: "shore_podInMirror_vs")
        over.colorAttachments[0].pixelFormat = .rg11b10Float
        over.rasterSampleCount = 1
        podInMirrorPSO = try gpu.device.makeRenderPipelineState(descriptor: over)
        podPSO = try gpu.pso("shore_pod_vs", "shore_pod_fs")
        podThreadPSO = try gpu.pso("shore_podThread_vs", "shore_podStir_fs", blend: .additive)
        podStirPSO = try gpu.pso("shore_podStir_vs", "shore_podStir_fs", blend: .additive)
        atmos = try Atmosphere(gpu: gpu)
        let line = ShoreCurve.points()
        curve = gpu.buf(line)
        ground = ShoreGround(curve: line)
        scenery = ShoreScenery(gpu: gpu, ground: ground, quality: quality)
        breaker = gpu.buf(ShoreBreaker.table())
        waveTable = gpu.device.makeBuffer(length: ShoreCurve.samples * 8 * 32, options: .storageModePrivate)!
        evenTable = gpu.device.makeBuffer(length: ShoreCurve.samples * 8 * 8, options: .storageModePrivate)!
        rowTable = gpu.device.makeBuffer(length: ShoreCurve.samples * 16, options: .storageModePrivate)!
        (columns, rows) = quality == .high ? (216, 400) : (quality == .med ? (180, 400) : (150, 300))
        grid = gpu.device.makeBuffer(length: columns * rows * 64, options: .storageModePrivate)!
        let columns = columns, rows = rows
        func mesh(_ step: Int) -> [UInt32] {
            var idx: [UInt32] = []
            idx.reserveCapacity((columns / step) * (rows / step) * 6)
            for r in stride(from: 0, to: rows - step, by: step) {
                for c in stride(from: 0, to: columns - step, by: step) {
                    let a = UInt32(r * columns + c), b = a + UInt32(columns * step), k = UInt32(step)
                    idx += [a, b, a + k, a + k, b, b + k]
                }
            }
            return idx
        }
        // how much later than beside us a wave breaks there, as in shore_table; as far along as a falling lip is drawn at all
        rowLag = (0..<(rows - 1)).map { ShoreCurve.q(at: Float($0 * (ShoreCurve.samples - 1) / (rows - 1)) / Float(ShoreCurve.samples - 1)) }
            .prefix { $0 < 43 }.map { 19 * (1 - expf(-max($0, -8) / 75)) }
        let fine = mesh(1), coarse = mesh(3)
        gridIndex = gpu.buf(fine); gridCount = fine.count
        coarseIndex = gpu.buf(coarse); coarseCount = coarse.count
        if GPU.isGentle { tiles = try ShoreTiles(gpu: gpu, quality: quality); life.make(gpu); _ = podPicture }
    }

    /// Not built ahead of the visit (the app starts here, or somebody was quick): made now, and waited for. They are emptied on a queue of their own,
    /// and when that came after the first steps of the sea it took back how long each spot had been dry: a beach all dark and wet.
    private func makeTiles() {
        guard tiles == nil else { return }
        tiles = try? ShoreTiles(gpu: gpu, quality: quality); gpu.settle()
    }
    func prepare(_ visit: Visit) {
        seed = visit.seed
        plan = ActivityPlan(seed: visit.seed, options: [.nap, .hum, .curious])
        t = 60 + visit.r(1) * 600
        came = t; podSince = nil
        wet = visit.wet
        cloudy = mixf(0.25, 0.85, visit.r(2)) + 0.3 * wet
        drift = visit.r(3) * 7
        seaAt = -1
        sinceWritten = 999; sinceStirred = 999
        stale = marked != nil
        makeTiles()
    }

    private var looking: (t: Float, size: V2, v: View)?
    func step(dt: Float) {
        t += dt
    }

    // ---- the waves ---------------------------------------------------------------------------------
    static let between: Float = 7.2       // seconds from one wave to the next

    /// One of them: when it breaks (s), how high it is (m), a number of its own, how high its wash runs (m).
    private func wave(_ k: Int) -> V4 {
        let i = Int32(k), s = Int32(truncatingIfNeeded: seed)
        let set = 0.5 + 0.5 * sinf(Float(k) * 0.83 + hash2i(s, 3) * 6)          // bigger waves come in sets
        let big = 0.55 * hash2i(i, s ^ 11) + 0.45 * set
        var w = V4((Float(k) + (hash2i(i, s ^ 7) - 0.5) * 0.30) * Self.between, mixf(0.72, 1.10, big), hash2i(i, s ^ 23), mixf(0.15, 0.25, big))
        if let p = podWave, p.index == k { w.y = mixf(w.y, max(w.y, 1.0), p.grown) }     // (the dolphins' wave is a big one)
        return w
    }

    /// When the waves break and how big they are: worked out from their number, so nothing has to be remembered.
    private func waves(at t: Float, dt: Float) -> ShoreU {
        var u = ShoreU()
        let newest = Int(((t + 15) / Self.between).rounded(.down))
        u.clock = V4(t, Self.between, Float(newest), dt)
        withUnsafeMutableBytes(of: &u.waves) { p in
            let w = p.bindMemory(to: V4.self)
            for k in (newest - 7)...newest { w[((k % 8) + 8) % 8] = wave(k) }
        }
        u.grid = V4(Float(columns), Float(rows), 0, 0)
        return u
    }

    // ---- the hour ------------------------------------------------------------------------------------
    private struct View { var cam = Cam(); var look = ShoreLook(); var rig = LightRig(); var star = StarU(turn: matrix_identity_float3x3); var up: Float = 0 }

    /// The sun rises inland, behind us to the left, stands high, and sets over the sea beyond the fishing net.
    private var sun: V3 {
        let w = shared.world, k = (w.hour - 12.5) / 6
        let az: Float = k < 0 ? mixf(-0.75, -2.2, min(1.3, powf(-k, 0.8))) : mixf(-0.75, 0.80, min(1.05, powf(k, 0.8)))
        return dirFrom(yaw: az, pitch: w.sunElev)
    }

    /// How much of the light is day, dusk and night: as everywhere, but over this open sea in the west the evening lingers.
    private var light: (day: Float, dusk: Float, night: Float) {
        let w = shared.world
        guard !w.morning else { return (w.day, w.dusk, w.night) }
        let night = smooth(-0.135, -0.33, w.sunElev)
        return (w.day, max(0, 1 - w.day - night), night)
    }

    private func view(_ size: V2, _ phase: Phase) -> View {
        let w = shared.world, h = light
        var v = View()
        var pitch: Float = -0.030, bright: Float = 1, lit: Float = 1, hours = 0.0
        switch phase {
        case .idle: break
        case .arriving(let a):                      // from the stars down to the bay, and the sea begins to glow
            pitch = mixf(0.80, pitch, ease(a / 0.96))
            hours = -1.4 * Double(powf(1 - ease(a), 2))
            bright = smooth(0, 0.35, a)
            lit = smooth(0.42, 0.98, a)
        case .leaving(let l):                       // a last wave runs up to us, and its light goes out
            v.up = ease(l / 0.60)
            lit = 1 - smooth(0.22, 0.54, l)
            bright = 1 - smooth(0.24, 0.60, l)
            pitch -= 0.10 * ease(l / 0.60)
        }
        let wide = size.x / size.y
        let eye = V3(-4.5, 0.80 + 0.006 * sinf(t * 0.37), 0)
        let yaw: Float = (wide < 1.2 ? 0.50 : 0.698) + 0.006 * sinf(t * 0.05)
        v.cam.setup(eye: eye, target: eye + dirFrom(yaw: yaw, pitch: pitch) * 10, fovy: wide < 1.2 ? 0.95 : 0.72, size: size, time: t, near: 0.05, far: 900)
        // the Milky Way stands over the sea every night, whatever the season (the real one is below the horizon for half the year);
        // it still turns, a little, as the night goes on
        let since = w.hour < 12 ? w.hour + 5 : w.hour - 19, spin = (0.030 * since + Float(hours) * 0.10)
        let R = NightSky.turn(ra: 17.9 + spin * 3.8197, dec: -29, to: dirFrom(yaw: 0.98, pitch: 0.19), roll: -0.62)
        v.star = StarU(turn: R, bright: 2.3)

        let sun = self.sun, clear = 1 - 0.85 * wet
        let moon = 0.5 - 0.5 * cosf(w.moon * 2 * .pi)                    // 1 when it is full
        let toward = simd_normalize(mixv(simd_normalize(V3(sun.x, max(sun.y, 0.02), sun.z)), simd_normalize(V3(-0.45, 0.72, 0.35)), h.night))
        v.look.hours = V4(h.day, h.dusk, h.night, w.morning ? 1 : 0)
        let dawn: Float = w.morning ? 1 : 0
        let sunT = atmos.prepareSun(sun, aerosol: 2.6), seen = smooth(-0.045, 0.02, w.sunElev)
        // the last two hours before the sun goes down are golden
        let gold = w.morning ? 0 : smooth(0.48, 0.20, w.sunElev) * smooth(0.02, 0.15, w.sunElev) * clear
        func warm(_ c: V3) -> V3 { mixv(V3(repeating: 1), c, gold) }
        let day = V3(1.62, 1.48, 1.26) * warm(V3(1.10, 0.82, 0.50)) * h.day * smooth(-0.02, 0.05, w.sunElev) + mixv(sunT * 2.4, V3(1.05, 0.68, 0.44), dawn) * h.dusk * smooth(-0.02, 0.05, w.sunElev)
        v.look.sun = V4(toward, (h.day * 1.2 + h.dusk * 2.2) * seen)
        v.look.sunCol = V4((day + V3(0.040, 0.056, 0.092) * h.night * (0.10 + 0.90 * moon)) * clear, gold)
        let twilight = mixv(V3(0.23, 0.19, 0.25), V3(0.44, 0.42, 0.46), dawn) * mixf(0.45, 1, smooth(-0.22, 0.05, w.sunElev))
        v.look.sky = V4(V3(0.36, 0.44, 0.55) * warm(V3(1.16, 0.94, 0.76)) * h.day + twilight * h.dusk + V3(0.022, 0.036, 0.064) * h.night * (1 + 0.6 * moon), Float(seed % 997) / 997)
        let dim = h.night + 0.60 * h.dusk * smooth(-0.05, -0.17, w.sunElev) * (1 - dawn * 0.7)
        v.look.glow = V4(0.007, 0.190, 0.82, 1.15 * dim * lit)
        let flicker = 1 + 0.03 * sinf(t * 6.1) + 0.025 * sinf(t * 9.7 + 1.3)
        v.look.lamp = V4(scenery.lantern + V3(0, 0.118, 0), (0.19 * h.night + 0.075 * h.dusk) * flicker)
        v.look.netLamp = V4(scenery.netLamp, h.night + 0.7 * h.dusk)
        v.look.deep = V4(V3(0.012, 0.115, 0.135) * h.day + V3(0.030, 0.050, 0.070) * h.dusk + V3(0.0012, 0.0045, 0.0095) * h.night, mixf(0.55, 0.9, wet))
        v.look.thin = V4(V3(0.055, 0.50, 0.46) * h.day * (0.5 + 0.5 * clear) + (V3(0.05, 0.16, 0.16) + sunT * V3(0.20, 0.30, 0.22)) * h.dusk + V3(0.002, 0.010, 0.022) * h.night,
                         sinceStirred < 8 ? 1 : 0)
        v.look.seat = V4(scenery.seat.x, turned, scenery.seat.z, 1 - w.perch.away)
        v.look.boat = V4(scenery.stern.x, scenery.stern.z, scenery.bow.x, scenery.bow.z)
        v.look.rain = V4(smooth(0.45, 0.9, wet), max(0.62 * wet, 0.17 * h.dusk * dawn), bright, smooth(0, 0.8, wet))
        v.look.cloud = V4(cloudy * (1 - 0.72 * h.night), drift + t * 0.00022, max(h.day * clear * smooth(0.1, 0.4, w.sunElev), 0.85 * gold), sinceWritten < 60 ? 1 : 0)
        let low = V3(1.0, 0.50, 0.26) * smooth(-0.13, 0.02, w.sunElev) + V3(0.34, 0.11, 0.12) * smooth(-0.26, -0.05, w.sunElev)
        let rosy = V3(0.80, 0.52, 0.46) * smooth(-0.14, 0.06, w.sunElev)
        v.look.cloudSun = V4(V3(1.0, 0.96, 0.90) * warm(V3(1.10, 0.80, 0.55)) * h.day * 0.80 + mixv(low, rosy, dawn) * h.dusk * 0.80 + V3(0.012, 0.017, 0.028) * h.night * moon, (1 - dawn) * smooth(0.035, -0.07, w.sunElev))
        v.look.cloudSky = V4(V3(0.34, 0.41, 0.52) * h.day + twilight * V3(0.75, 0.72, 0.95) * h.dusk + V3(0.0045, 0.0075, 0.0150) * h.night, smooth(-0.04, -0.21, w.sunElev))

        // the mascot: by day the sun, after dark the lantern beside it and the blue of the sea
        let g = V3(v.look.glow.x, v.look.glow.y, v.look.glow.z) * v.look.glow.w
        let toLamp = simd_normalize(scenery.lantern + V3(0, 0.25, 0.35) - scenery.seat - V3(0, 0.2, 0))
        let key = simd_normalize(mixv(simd_normalize(V3(sun.x * 0.6 - 0.35, max(sun.y, 0.35), max(sun.z, 0) + 0.55)), toLamp, h.night))
        let amb = V3(v.look.sky.x, v.look.sky.y, v.look.sky.z)
        v.rig = LightRig(keyDir: V4(key, 0),
                         keyCol: V4(V3(1.05, 0.98, 0.86) * warm(V3(1.10, 0.86, 0.60)) * h.day * mixf(0.45, 1, clear) + mixv(V3(0.62, 0.42, 0.30), V3(0.62, 0.52, 0.46), dawn) * h.dusk + V3(0.66, 0.37, 0.19) * h.night, 0),
                         rimDir: V4(simd_normalize(V3(0.8, 0.35, -0.6)), 0), rimCol: V4(V3(0.6, 0.6, 0.6) * h.day + V3(1.3, 0.72, 0.30) * gold + (sunT * 0.9 + V3(0.2, 0.2, 0.25)) * h.dusk + g * 1.5, 0),
                         ambTop: V4(amb * 0.9 + g * 0.05, 0), ambBot: V4(amb * 0.45 + g * 0.06, 0), fog: V4(0, 0, 0, 0))
        for k in [\LightRig.keyCol, \.rimCol, \.ambTop, \.ambBot] { v.rig[keyPath: k] *= bright }
        return v
    }

    // ---- before the picture --------------------------------------------------------------------------
    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        makeTiles()
        guard let k = tiles else { return }
        var v = view(size, phase)
        visitors(v)
        v.look.guest = cast.guest
        looking = (t, size, v)
        // dawn comes up behind us: over the sea it is pale and pearly
        let dawn = shared.world.morning ? light.dusk : 0
        atmos.update(cmd, sun: sun, aerosol: 2.6 + 1.2 * wet,
                     look: AtmosS(sun: V4(0, 0, 0, 1), k: V4(9 + 9 * dawn, 0.06 + 0.55 * dawn, 28, 0), sunT: V4(0, 0, 0, 45),
                                  tint: V4(mixv(V3(repeating: 1), V3(1.00, 0.97, 1.10), dawn), 0)))
        if let c = cmd.makeComputeCommandEncoder() {
            if seaAt != t { moveSea(c, k, &v) }
            c.setComputePipelineState(panoPSO)
            c.setBytes(&v.look, length: MemoryLayout<ShoreLook>.stride, index: 2)
            c.setBytes(&v.star, length: MemoryLayout<StarU>.stride, index: 6)
            atmos.bind(c)
            c.setTexture(k.pano, index: 0)
            c.setTexture(shared.sky.milky, index: 3)
            c.setTexture(k.cloud, index: 7)
            c.dispatchThreads(MTLSize(width: k.pano.width, height: k.pano.height, depth: 1), threadsPerThreadgroup: MTLSize(width: 16, height: 16, depth: 1))
            halves.paint(cmd, engraved ? [k.pano, k.relief] : [k.pano], last: c)
            engraved = false
        }
        drawPod(cmd, &v)
        drawMirror(cmd, size, &v)
    }

    /// The dolphins in the wave, and the light they stir, as they would be seen without the water: a picture of just that part of
    /// the view, which the face of the wave then shows through its ripples (shore_podIn).
    private lazy var podPicture: (color: MTLTexture, depth: MTLTexture, flat: MTLTexture) = {
        let w = 1536, h = 512
        func many(_ f: MTLPixelFormat) -> MTLTexture {
            let d = MTLTextureDescriptor()
            d.textureType = .type2DMultisample; d.sampleCount = GPU.samples; d.pixelFormat = f; d.width = w; d.height = h
            d.usage = .renderTarget; d.storageMode = .memoryless
            return gpu.device.makeTexture(descriptor: d)!
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: GPU.hdr, width: w, height: h, mipmapped: true)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        return (many(GPU.hdr), many(GPU.depthFmt), gpu.device.makeTexture(descriptor: d)!)
    }()
    private func drawPod(_ cmd: MTLCommandBuffer, _ v: inout View) {
        guard let pod = pod else { return }
        let (bodies, trails, leaving) = pod.swimming(t)
        // the part of the view they are in
        var lo = V2(9, 9), hi = V2(-9, -9)
        for p in trails where p.w > 0 {
            for e in [V3(0, 0.45, 1.1), V3(0, -0.45, -0.5)] {
                let c = v.cam.viewProj * V4(p.x + e.x, p.y + e.y, -p.z - e.z, 1)
                if c.w > 1 { lo = simd_min(lo, V2(c.x, c.y) / c.w); hi = simd_max(hi, V2(c.x, c.y) / c.w) }
            }
        }
        lo = simd_max(lo, V2(-1.1, -1.1)); hi = simd_min(hi, V2(1.1, 1.1))
        podAt = ShorePodU()
        guard hi.x > lo.x, hi.y > lo.y, let w = podWave else { return }
        podAt = ShorePodU(crop: V4(2 / (hi.x - lo.x), 2 / (hi.y - lo.y), -(hi.x + lo.x) / (hi.x - lo.x), -(hi.y + lo.y) / (hi.y - lo.y)),
                          info: V4(Float(((w.index % 8) + 8) % 8), pod.clock(t), ShorePod.past, 1 + leaving))
        let m = podPicture, rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = m.color; rp.colorAttachments[0].resolveTexture = m.flat
        rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].storeAction = .multisampleResolve
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.depthAttachment.texture = m.depth; rp.depthAttachment.loadAction = .clear; rp.depthAttachment.clearDepth = 1; rp.depthAttachment.storeAction = .dontCare
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp), let k = tiles else { return }
        e.setCullMode(.none)
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1); e.setFragmentBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&podAt, length: MemoryLayout<ShorePodU>.stride, index: 2); e.setFragmentBytes(&podAt, length: MemoryLayout<ShorePodU>.stride, index: 2)
        e.setFragmentTexture(k.heap, index: 6)
        e.setRenderPipelineState(podPSO)
        e.setDepthStencilState(gpu.depthWrite)
        life.draw(e, gpu, [(ShoreLife.Mesh.dolphin.rawValue, bodies)])
        e.setRenderPipelineState(podThreadPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(trails, length: MemoryLayout<V4>.stride * trails.count, index: 3)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 2 * 80, instanceCount: ShorePod.count * 15)       // (SHORE_THREAD)
        e.setRenderPipelineState(podStirPSO)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: ShorePod.count * 700)
        e.endEncoding()
        if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: m.flat); b.endEncoding() }
    }

    /// Where a point of the screen (0…1 from the top left) lies on the beach: x, q. Nil in the sky and round the bend of the bay.
    private func onBeach(_ p: V2, _ cam: Cam) -> V2? {
        // (the camera may be that of a second screen)
        let far = cam.invViewProj * V4((p.x - CamView.screensX) * 2 - 1, 1 - (p.y + CamView.screensY) * 2, 1, 1), eye = V3(cam.camPos.x, cam.camPos.y, cam.camPos.z)
        let d = simd_normalize(V3(far.x, far.y, far.z) / far.w - eye)
        guard d.y < -0.012 else { return nil }
        var y: Float = 0, at = eye
        for _ in 0..<5 { at = eye + d * ((y - eye.y) / d.y); y = max(ShoreGround.bed(at.x, -at.z), 0) }
        let q = -at.z
        return at.x > -9 && at.x < 11 && q > -8 && q < 16 ? V2(at.x, q) : nil
    }

    /// Who is on the beach at this moment, and the little lights they leave.
    private func visitors(_ v: View) {
        cast = ShoreCast()
        let w = shared.world, h = light, g = V3(v.look.glow.x * 6, v.look.glow.y * 2.2, v.look.glow.z * 1.4) * v.look.glow.w, bed = ShoreGround.bed
        if let p = w.moment("shore.crab", t: t, every: 300, lasts: 24, chance: 0.6, salt: 71) { ShoreLife.crab(p, lasts: 24, bed: bed, glow: g, into: &cast) }
        if h.night > 0.3 {
            if let p = w.moment("shore.turtle", t: t, every: 900, lasts: 60, chance: 0.5, salt: 72) {
                // (if she was on her way before we came to look, her track is laid quickly, up to where she is)
                trodden = p < trodden ? 0 : trodden
                trodden = min(p, trodden + 0.18 * max(0, min(0.1, t - troddenAt)))
                troddenAt = t
                var been = ShoreCast()
                ShoreLife.turtle(trodden, lasts: 60, bed: bed, glow: V3(), into: &been)
                ShoreLife.turtle(p, lasts: 60, bed: bed, glow: g, into: &cast)
                cast.track = been.track; cast.stroke = been.stroke; cast.dug = been.dug
                if cast.stroke.x > 0 { sinceWritten = 0 }
            }
        }
        // dolphins come with a wave: the first that is still far out when their moment begins, or when we come to look
        pod = nil; podWave = nil
        let p = h.night > 0.3 ? w.moment("shore.dolphins", t: t, every: 1500, lasts: 24, chance: 0.5, salt: 73) : nil
        if podSince == nil, let p = p { podSince = max(t - p * 24, came) }
        if let since = podSince {
            let far = since + 6.5, k = Int((far / Self.between).rounded(.down)), n = (k...(k + 2)).first { wave($0).x >= far } ?? k + 2
            let s = ShorePod(swell: ShoreSwell(w: wave(n))).clock(t)
            podWave = (n, smooth(-10.5, -7.5, s) * (1 - smooth(7, 8, s)))
            if s > ShorePod.begins, s < ShorePod.ends { pod = ShorePod(swell: ShoreSwell(w: wave(n))); pod?.leaping(t, glow: g, into: &cast) }
            if s >= ShorePod.ends, p == nil { podSince = nil }          // (once begun they stay for all of their wave)
        }
    }

    /// Moves the waves on, and all they carry. A visit starts with the last half minute caught up in a few frames, unseen.
    private func moveSea(_ c: MTLComputeCommandEncoder, _ k: ShoreTiles, _ v: inout View) {
        let whole: Float = 26
        let fresh = seaAt < 0 || t - seaAt > whole || t < seaAt
        if fresh { seaAt = t - whole }
        let late = t - seaAt, steps = late > 0.12 ? min(10, Int((late / 0.12).rounded(.up))) : 1
        let dt = min(late / Float(steps), 0.16)
        for n in 1...steps {
            var u = waves(at: seaAt + dt, dt: dt)
            seaAt = n == steps && late < 1.7 ? t : seaAt + dt
            u.grid.z = v.up
            u.track = cast.track; u.stroke = cast.stroke; u.dug = cast.dug
            u.press.w = fresh && n == 1 ? 1 : 0
            step(c, k, &v, &u, last: n == steps)
        }
    }
    private func step(_ c: MTLComputeCommandEncoder, _ k: ShoreTiles, _ v: inout View, _ u: inout ShoreU, last: Bool) {
        let dt = u.clock.w, desk = shared.world.desk
        sinceWritten += dt; sinceStirred += dt
        if last, desk.on {
            // (from where the last stroke ended, so that no piece of the groove is ever left out)
            let from = fingerAt ?? desk.pointerBefore
            fingerAt = desk.over > 0.5 ? desk.pointer : nil
            if desk.over > 0.5, simd_distance(desk.pointer, from) > 1e-5, let a = onBeach(from, v.cam), let b = onBeach(desk.pointer, v.cam),
               simd_distance(a, b) < 4 {
                u.finger = V4(a.x, a.y, b.x, b.y)
                let far = simd_distance(V3(b.x, 0, -b.y), V3(v.cam.camPos.x, v.cam.camPos.y, v.cam.camPos.z))
                u.press.x = 1; u.press.y = max(0.036, 0.0110 * far)
                sinceStirred = 0
                if b.x < 1 { sinceWritten = 0 }
            }
            if desk.windows.contains(where: { $0.moving > 0.05 }) { u.press.z = 1; sinceWritten = 0; sinceStirred = 0 }
        }
        let rowOf = MTLSize(width: 64, height: 1, depth: 1), block = MTLSize(width: 32, height: 8, depth: 1)
        func over(_ t: MTLTexture) -> MTLSize { MTLSize(width: t.width, height: t.height, depth: 1) }
        c.setBytes(&u, length: MemoryLayout<ShoreU>.stride, index: 1)
        c.setBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 3)
        c.setComputePipelineState(tablePSO)
        c.setBuffer(waveTable, offset: 0, index: 0)
        c.dispatchThreads(MTLSize(width: ShoreCurve.samples, height: 8, depth: 1), threadsPerThreadgroup: rowOf)
        c.setBuffer(waveTable, offset: 0, index: 2)
        c.setComputePipelineState(evenPSO)
        c.setBuffer(evenTable, offset: 0, index: 0)
        c.dispatchThreads(MTLSize(width: ShoreCurve.samples, height: 8, depth: 1), threadsPerThreadgroup: rowOf)
        c.setComputePipelineState(rowsPSO)
        c.setBuffer(rowTable, offset: 0, index: 0)
        c.dispatchThreads(MTLSize(width: ShoreCurve.samples, height: 1, depth: 1), threadsPerThreadgroup: rowOf)
        shared.stir.bind(c)
        c.setComputePipelineState(fieldPSO)
        c.setBuffer(curve, offset: 0, index: 4)
        c.setBuffer(evenTable, offset: 0, index: 5)
        for (n, t) in [k.carried[0], k.run[0], k.carried[1], k.run[1], k.ripples].enumerated() { c.setTexture(t, index: n) }
        c.dispatchThreads(over(k.carried[0]), threadsPerThreadgroup: block)
        k.carried.swapAt(0, 1); k.run.swapAt(0, 1)
        if last {
            c.setBuffer(rowTable, offset: 0, index: 2)
            write(c, k, u, v.cam)
            c.setBytes(&u, length: MemoryLayout<ShoreU>.stride, index: 1)
            if sinceStirred < 8 {
                // (they run at a pace of their own, whatever the screen's)
                rippled = min(rippled + dt, 0.1)
                if u.press.x > 0 { if ripplesFrom == nil { ripplesFrom = V2(u.finger.x, u.finger.y) }; ripplesPress = u.press; ripplesTo = V2(u.finger.z, u.finger.w) }
                c.setComputePipelineState(waveletPSO)
                while rippled >= 1.0 / 60 {
                    rippled -= 1.0 / 60
                    var w = u
                    w.press.x = 0
                    if let from = ripplesFrom { w.press = ripplesPress; w.finger = V4(from.x, from.y, ripplesTo.x, ripplesTo.y); ripplesFrom = nil }
                    c.setBytes(&w, length: MemoryLayout<ShoreU>.stride, index: 1)
                    c.setTexture(k.wavelets[0], index: 0); c.setTexture(k.wavelets[1], index: 1)
                    c.dispatchThreads(over(k.wavelets[0]), threadsPerThreadgroup: block)
                    k.wavelets.swapAt(0, 1)
                }
                c.setBytes(&u, length: MemoryLayout<ShoreU>.stride, index: 1)
            }
            let all = MTLSize(width: columns, height: rows, depth: 1)
            c.setBuffer(waveTable, offset: 0, index: 2)
            c.setComputePipelineState(gridPSO)
            c.setBuffer(grid, offset: 0, index: 0)
            c.setBuffer(breaker, offset: 0, index: 3)
            c.dispatchThreads(all, threadsPerThreadgroup: block)
            c.setComputePipelineState(smoothPSO)
            c.dispatchThreads(all, threadsPerThreadgroup: block)
        }
    }

    /// The marks in the sand. What is being pressed is drawn every frame, only where it is; all that is written there ages a few times a second.
    private func write(_ c: MTLComputeCommandEncoder, _ k: ShoreTiles, _ u: ShoreU, _ cam: Cam) {
        guard sinceWritten < 60 else { line = []; return }
        sinceAged += u.clock.w
        var fresh: (lo: V2, hi: V2)?
        func press(_ lo: V2, _ hi: V2) { fresh = fresh.map { (simd_min($0.lo, lo), simd_max($0.hi, hi)) } ?? (lo, hi) }
        // (a copy: the wavelets go by the last step only, a groove by the last hand's breadth, over which it reaches its depth)
        var u = u
        if sinceStirred > 0.25 { line = [] }
        if u.press.x > 0 {
            let to = V2(u.finger.z, u.finger.w), wide = max(0.30, 5 * u.press.y)
            if line.isEmpty { line = [V2(u.finger.x, u.finger.y)]; lineLong = 0 }
            lineLong += simd_distance(line.last!, to)
            // (from where it was at full depth already when it was drawn last)
            while line.count > 1, simd_distance(line[1], line.last!) > wide { line.removeFirst() }
            line.append(to)
            u.finger = V4(line[0].x, line[0].y, to.x, to.y); u.press.x = lineLong
            let a = line[0], b = to, r = V2(repeating: 0.2 + 2 * u.press.y)
            press(simd_min(a, b) - r, simd_max(a, b) + r)
        }
        if u.stroke.x > 0 { press(V2(u.track.x, u.track.y) - 0.9, V2(u.track.x, u.track.y) + 0.9) }
        if u.press.z > 0 {
            for w in shared.world.desk.windows where w.moving > 0.05 {
                let on = [V2(w.rect.x, w.rect.y), V2(w.rect.z, w.rect.y), V2(w.rect.x, w.rect.w), V2(w.rect.z, w.rect.w)].compactMap { onBeach($0, cam) }
                // (one that reaches above the sand may touch all of it)
                if on.count < 4 { press(V2(-9, -9), V2(9, 19)) } else { press(on.reduce(on[0], simd_min) - 0.6, on.reduce(on[0], simd_max) + 0.6) }
            }
        }
        if let f = fresh { marked = marked.map { (simd_min($0.lo, f.lo), simd_max($0.hi, f.hi)) } ?? f }
        let due = stale || sinceAged > 0.066
        guard due || fresh != nil, let all = marked else { return }
        let dt = u.clock.w, size = V2(Float(k.relief.width), Float(k.relief.height)), block = MTLSize(width: 32, height: 8, depth: 1)
        func work(_ pso: MTLComputePipelineState, _ part: (lo: V2, hi: V2), margin: Float = 0, _ textures: MTLTexture...) {
            func cell(_ p: V2) -> V2 { (p - V2(-5.2, 0)) / V2(6.2, 10) * size }         // (SHORE_SX0… in the shaders)
            let lo = simd_clamp(cell(part.lo) - margin, V2(), size - 16), hi = simd_clamp(cell(part.hi) + margin, lo + 16, size)
            var corner = SIMD2<UInt32>(UInt32(lo.x), UInt32(lo.y))
            c.setComputePipelineState(pso)
            c.setBytes(&corner, length: 8, index: 6)
            for (n, t) in textures.enumerated() { c.setTexture(t, index: n) }
            c.dispatchThreads(MTLSize(width: Int(hi.x) - Int(lo.x), height: Int(hi.y) - Int(lo.y), depth: 1), threadsPerThreadgroup: block)
        }
        if due {
            u.clock.w = stale ? 600 : min(sinceAged, 0.25); sinceAged = 0; stale = false
            c.setBytes(&u, length: MemoryLayout<ShoreU>.stride, index: 1)
            work(agePSO, all, k.written[0], k.written[1])
            k.written.swapAt(0, 1)
            u.clock.w = dt
        }
        c.setBytes(&u, length: MemoryLayout<ShoreU>.stride, index: 1)
        if let f = fresh { work(writePSO, f, k.written[0]) }
        let part = due ? all : fresh!
        work(heapPSO, part, margin: 9, k.written[0], k.raised)
        work(reliefPSO, part, margin: 10, k.raised, k.relief)
        engraved = true
    }

    /// What lies in the wet sand: the sky, the waves and what stands on the beach, upside down.
    private func mirror(_ size: V2) -> (color: MTLTexture, depth: MTLTexture, sky: MTLTexture) {
        let w = min(1280, Int(size.x)), h = max(1, Int(Float(w) * size.y / size.x)), key = SIMD2(Int32(size.x), Int32(size.y))
        if let m = mirrors[key] { return m }
        if mirrors.count > 3 { mirrors.removeAll() }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg11b10Float, width: w, height: h, mipmapped: true)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        let m = (gpu.device.makeTexture(descriptor: d)!, gpu.tex(w, h, GPU.depthFmt, [.renderTarget], .memoryless),
                 gpu.tex(Int(size.x) / 2, Int(size.y) / 2, GPU.hdr, [.renderTarget, .shaderRead], .private))
        mirrors[key] = m
        return m
    }
    private func bind(_ e: MTLRenderCommandEncoder, _ k: ShoreTiles, _ v: inout View) {
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&v.look, length: MemoryLayout<ShoreLook>.stride, index: 2)
        e.setFragmentBytes(&v.star, length: MemoryLayout<StarU>.stride, index: 6)
        atmos.bind(e)
        e.setFragmentTexture(k.foam, index: 0); e.setFragmentTexture(k.ripples, index: 1); e.setFragmentTexture(k.sand, index: 2)
        e.setFragmentTexture(shared.sky.milky, index: 3); e.setFragmentTexture(k.pano, index: 5); e.setFragmentTexture(k.heap, index: 6)
        e.setFragmentTexture(k.cloud, index: 7); e.setFragmentTexture(k.carried[0], index: 8); e.setFragmentTexture(k.run[0], index: 9)
        e.setFragmentTexture(k.written[0], index: 12); e.setFragmentTexture(k.wavelets[0], index: 16); e.setFragmentTexture(k.shade, index: 17)
        e.setVertexBytes(&v.look, length: MemoryLayout<ShoreLook>.stride, index: 2)
        e.setVertexTexture(k.pano, index: 5)
        e.setFragmentTexture(k.relief, index: 18); e.setFragmentTexture(k.lie, index: 19)
    }
    /// The palms, the net, the boat and the lantern; `mirror` draws them upside down about that height.
    private func drawThings(_ e: MTLRenderCommandEncoder, _ pso: MTLRenderPipelineState, _ v: inout View, mirror: Float? = nil) {
        var m = V4(mirror == nil ? 1 : -1, mirror ?? 0, 0.8, t), lamp = V4(0, 0, 0, v.look.lamp.w * 11)
        e.setRenderPipelineState(pso)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBytes(&m, length: MemoryLayout<V4>.stride, index: 4)
        e.setFragmentBytes(&lamp, length: MemoryLayout<V4>.stride, index: 5)
        for p in scenery.parts where mirror == nil ? p.inScene : p.inMirror {
            e.setVertexBuffer(p.vb, offset: 0, index: 0)
            e.setVertexBuffer(p.places, offset: 0, index: 3)
            e.drawIndexedPrimitives(type: .triangle, indexCount: p.count, indexType: .uint32, indexBuffer: p.ib, indexBufferOffset: 0, instanceCount: p.copies)
        }
        life.draw(e, gpu, cast)
    }
    private func drawStars(_ e: MTLRenderCommandEncoder, _ pso: MTLRenderPipelineState, _ k: ShoreTiles, _ v: inout View, mirrored: Bool) {
        guard v.look.hours.z > 0.01, wet < 0.7 else { return }
        var m = V4(mirrored ? -1 : 1, mirrored ? 1.6 : 1, 0, 0), s = v.star
        s.look.x *= v.look.rain.z
        e.setVertexBytes(&v.look, length: MemoryLayout<ShoreLook>.stride, index: 3)
        e.setVertexBytes(&m, length: MemoryLayout<V4>.stride, index: 4)
        e.setVertexTexture(k.cloud, index: 7)
        shared.sky.draw(e, cam: &v.cam, u: &s, pso: pso)
    }

    /// On the evenings of 31 December and 1 January they let off fireworks further down the coast, over the sea (see Fireworks).
    private lazy var fireBrush = try? Fireworks.Brush(gpu)
    private lazy var fireMirrorBrush = try? Fireworks.Brush(gpu, format: .rg11b10Float, samples: 1)
    private func fireworks(_ v: View) -> Fireworks.Air? {
        guard let T = shared.world.newYear, wet < 0.5 else { return nil }
        let eye = V3(v.cam.camPos.x, 0, v.cam.camPos.z), way = dirFrom(yaw: 0.815, pitch: 0)
        return Fireworks.evening(at: T, dark: light.night, Fireworks.Site(middle: eye + way * 1500, along: V3(-way.z, 0, way.x) * 225, low: 130, high: 285, size: 1.2, shown: light.night * v.look.rain.z))
    }

    private func drawMirror(_ cmd: MTLCommandBuffer, _ size: V2, _ v: inout View) {
        guard let k = tiles else { return }
        let m = mirror(size)
        let above = MTLRenderPassDescriptor()
        above.colorAttachments[0].texture = m.sky
        above.colorAttachments[0].loadAction = .dontCare
        above.colorAttachments[0].storeAction = .store
        if let e = cmd.makeRenderCommandEncoder(descriptor: above) {
            bind(e, k, &v)
            e.setRenderPipelineState(skyPSO)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = m.color
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].storeAction = .store
        rp.depthAttachment.texture = m.depth
        rp.depthAttachment.loadAction = .clear
        rp.depthAttachment.clearDepth = 1
        rp.depthAttachment.storeAction = .dontCare
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setCullMode(.none)
        bind(e, k, &v)
        e.setRenderPipelineState(mirrorPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBuffer(grid, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: coarseCount, indexType: .uint32, indexBuffer: coarseIndex, indexBufferOffset: 0)
        var u = waves(at: t, dt: 0)
        drawPodIn(e, &v, &u, mirrored: true)
        drawThings(e, mirrorThingPSO, &v, mirror: 0.06)
        e.setRenderPipelineState(mirrorSkyPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        drawStars(e, mirrorStarPSO, k, &v, mirrored: true)
        if let f = fireworks(v), let b = fireMirrorBrush {
            var c = v.cam
            c.viewProj = scaling(V3(0.80, 1, 1)) * c.viewProj            // (SHORE_MARGIN)
            c.viewport.x = Float(m.color.width); c.viewport.y = Float(m.color.height)
            Fireworks.draw(e, f, b, cam: c, bright: 2.6, thin: 0.8, mirrored: 0)
        }
        e.endEncoding()
        if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: m.color); b.endEncoding() }
    }

    /// The rows of the mesh where a wave may be breaking right now (give or take its unevenness), `layers` times over.
    private func drawBreaking(_ e: MTLRenderCommandEncoder, _ u: inout ShoreU, since: Float, layers: Int) {
        withUnsafeBytes(of: &u.waves) { p in
            let waves = p.bindMemory(to: V4.self), perRow = (columns - 1) * 6
            func breaking(_ r: Int) -> Bool {
                for w in waves { let age = u.clock.x - w.x - rowLag[r]; if age > since && age < 5.7 { return true } }
                return false
            }
            var r = 0
            while r < rowLag.count {
                guard breaking(r) else { r += 1; continue }
                var end = r + 1
                while end < rowLag.count, breaking(end) { end += 1 }
                e.drawIndexedPrimitives(type: .triangle, indexCount: (end - r) * perRow, indexType: .uint32, indexBuffer: gridIndex, indexBufferOffset: r * perRow * 4, instanceCount: layers)
                r = end
            }
        }
    }

    /// The dolphins seen in the wave: its rows of the mesh once more, over what is there.
    private func drawPodIn(_ e: MTLRenderCommandEncoder, _ v: inout View, _ u: inout ShoreU, mirrored: Bool = false) {
        guard pod != nil, podAt.info.w > 0 else { return }
        e.setRenderPipelineState(mirrored ? podInMirrorPSO : podInPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBuffer(grid, offset: 0, index: 0)
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<ShoreU>.stride, index: 4)
        e.setVertexBuffer(waveTable, offset: 0, index: 5)
        e.setVertexBytes(&podAt, length: MemoryLayout<ShorePodU>.stride, index: 7)
        e.setFragmentBytes(&podAt, length: MemoryLayout<ShorePodU>.stride, index: 7)
        e.setFragmentTexture(podPicture.flat, index: 15)
        let perRow = (columns - 1) * 6
        func row(_ q: Float) -> Int { max(0, min(rows - 2, Int((asinhf((q - 5) / 6) + 3.1) / 7.05 * Float(rows - 1)))) }
        let a = row(0), b = row(16)
        e.drawIndexedPrimitives(type: .triangle, indexCount: (b - a) * perRow, indexType: .uint32, indexBuffer: gridIndex, indexBufferOffset: a * perRow * 4)
    }

    // ---- the picture ------------------------------------------------------------------------------------
    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        guard let k = tiles else { return }
        // (what prepass worked out a moment ago still holds)
        var v = looking.map { $0.t == t && $0.size == size } == true ? looking!.v : view(size, phase), u = waves(at: t, dt: 0)
        e.setCullMode(.none)
        bind(e, k, &v)
        e.setFragmentTexture(mirror(size).color, index: 4)
        e.setFragmentBuffer(rowTable, offset: 0, index: 3)
        drawThings(e, thingPSO, &v)
        var body = shared.lively(shared.activity(pose(sqrtf(v.look.rain.z)), plan: plan, t: t), cam: v.cam)
        if body.placed == nil {
            let (a, k) = plan.at(t)
            stance.plant(&body, t: t, low: 1, awake: a == .nap ? 1 - k : 1) { (sand($0), 0.016) }
            body.soil = V4(0.33, 0.265, 0.19, 0)
        }
        shared.drawMascot(e, cam: &v.cam, pose: body, rig: &v.rig)
        e.setCullMode(.none)
        bind(e, k, &v)
        e.setFragmentTexture(mirror(size).color, index: 4)
        e.setFragmentBuffer(rowTable, offset: 0, index: 3)
        let l = v.look, light = l.rain.x > 0 || l.rain.w > 0 ? 2 : (l.glow.w > 0.001 || l.lamp.w > 0 ? 1 : 0)
        e.setRenderPipelineState(flatPSO[light])
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBuffer(grid, offset: 0, index: 0)
        e.setVertexBytes(&u, length: MemoryLayout<ShoreU>.stride, index: 4)
        var torn: Int32 = 0
        e.setVertexBytes(&torn, length: 4, index: 5)
        e.drawIndexedPrimitives(type: .triangle, indexCount: gridCount, indexType: .uint32, indexBuffer: gridIndex, indexBufferOffset: 0)
        torn = 2
        e.setRenderPipelineState(wavePSO[light])
        e.setVertexBytes(&torn, length: 4, index: 5)
        e.drawIndexedPrimitives(type: .triangle, indexCount: gridCount, indexType: .uint32, indexBuffer: gridIndex, indexBufferOffset: 0)
        torn = 1
        e.setRenderPipelineState(tornPSO[light])
        e.setVertexBytes(&torn, length: 4, index: 5)
        drawBreaking(e, &u, since: -1.2, layers: 1)
        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setCullMode(.none)
        bind(e, k, &v)
        e.setFragmentTexture(mirror(size).sky, index: 3)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        drawStars(e, starPSO, k, &v, mirrored: false)
        e.setDepthStencilState(gpu.depthRead)
        if let f = fireworks(v), let b = fireBrush { Fireworks.draw(e, f, b, cam: v.cam, bright: 1.8, thin: 0.75); bind(e, k, &v) }
        drawPodIn(e, &v, &u)
        e.setRenderPipelineState(frothPSO)
        e.setVertexBuffer(grid, offset: 0, index: 0)
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&v.look, length: MemoryLayout<ShoreLook>.stride, index: 2)
        drawBreaking(e, &u, since: -0.8, layers: 3)       // (SHORE_SHELLS)
        drawSpray(e, &v, &u)
    }

    private func drawSpray(_ e: MTLRenderCommandEncoder, _ v: inout View, _ u: inout ShoreU) {
        let puffs = quality == .high ? 3600 : (quality == .med ? 2400 : 1000), drops = quality == .low ? 2000 : 6000
        var m = V4(Float(puffs), 0, 0, 0)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&v.cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&v.look, length: MemoryLayout<ShoreLook>.stride, index: 2)
        e.setRenderPipelineState(sprayPSO)
        e.setVertexBytes(&u, length: MemoryLayout<ShoreU>.stride, index: 4)
        e.setVertexBuffer(waveTable, offset: 0, index: 5)
        e.setVertexBuffer(curve, offset: 0, index: 6)
        e.setVertexBytes(&m, length: MemoryLayout<V4>.stride, index: 7)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: puffs + drops)
        // what a leaping dolphin flings about: as it leaves the water, on its way, and where it comes down (SHORE_FLUNG)
        for var f in cast.flings {
            e.setRenderPipelineState(flingPSO)
            e.setVertexBytes(&f, length: MemoryLayout<ShoreFling>.stride, index: 3)
            for (from, to, begins, ends) in [(0, 420, Float(-0.2), Float(1.2)), (420, 900, 0, f.speed.w + 1), (900, 1900, f.speed.w, f.speed.w + 2.4)] where f.from.w > begins && f.from.w < ends {
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: Int(Float(to - from) * (f.more.w > 0 ? 0.4 : 1)), baseInstance: from)
            }
        }
        e.setRenderPipelineState(glowPSO)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 7)
        // (at most 4 KB at a time)
        for from in stride(from: 0, to: cast.dots.count, by: 120) {
            var some = Array(cast.dots[from..<min(from + 120, cast.dots.count)])
            e.setRenderPipelineState(dotPSO)
            e.setVertexBytes(&some, length: MemoryLayout<ShoreDot>.stride * some.count, index: 3)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: some.count)
        }
    }

    private var turned: Float { -0.42 + 0.10 * sinf(t * 0.043) }
    private func sand(_ w: V2) -> Float { ground.height(w, near: ShoreScenery.spot.x, ShoreScenery.spot.y) }
    /// The mascot sits on the dry tongue of sand, a little sunk in and leaning as the beach does, and watches the waves come in.
    private func pose(_ bright: Float) -> Pose {
        var p = Pose()
        p.scale = 0.58
        p.yaw = turned
        let at = V2(scenery.seat.x, scenery.seat.z), side = V2(cosf(p.yaw), -sinf(p.yaw)) * 0.24, front = V2(sinf(p.yaw), cosf(p.yaw)) * 0.12
        let l = sand(at - side), r = sand(at + side), b = sand(at - front), f = sand(at + front)
        p.pos = V3(at.x, (l + r + b + f) / 4 - 0.022, at.y)
        p.pitch = -atan2f(f - b, 0.24)
        p.roll = atan2f(r - l, 0.48) + 0.010 * sinf(t * 0.41)
        p.stretch = 0.012 * sinf(t * 1.25)
        p.open = eyeOpen(t)
        p.fade = bright
        let out = smooth(0.1, 0.8, sinf(t * 0.071 + 0.7))          // now and then it looks out to sea
        p.look = V2(0.65 * out + 0.15 * sinf(t * 0.19), 0.10 * sinf(t * 0.13) + 0.12 * out)
        return p
    }
}

private func mixv(_ a: V3, _ b: V3, _ t: Float) -> V3 { a + (b - a) * t }
