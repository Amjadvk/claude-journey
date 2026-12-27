// Clawper — Paper Valley: a deep handmade light box. Fifteen sheets of cut card stand one behind another with a lamp behind
// them, and the lamp follows the pointer. The drawings are in PaperValley.swift (and PaperPlants, PaperPlaces, PaperPen), the
// press that cuts them in PaperPress.swift, the light in shaders/65_paper.metal.
import CoreGraphics
import Foundation
import Metal
import simd

private func v4(_ a: V2, _ z: Float, _ w: Float) -> V4 { V4(a.x, a.y, z, w) }
private func v4(_ a: V3, _ w: Float) -> V4 { V4(a.x, a.y, a.z, w) }

private struct PaperPartU { var at = V4(), turn = V4(), pin = V4(), look = V4(), page = V4() }
private struct PaperCellU { var part: UInt32; var l: Int16, t: Int16, r: Int16, b: Int16 }
private struct PaperLineU { var from: V4, to: V4 }

/// paper_U in the shader: single values first, then the lists.
private enum PaperU {
    static let view = 0, region = 1, lamp = 2, lampCol = 3, key = 4, keyCol = 5, amb = 6, warm = 7, info = 8, seat = 9
    static let here = 10, sits = 11, sheet = 12, lights = 28, paper = 44, glow = 76, stuff = 108, count = 140
}

final class PaperStop: Stop {
    let name = "Paper Valley"
    let arrives = Channel.sky
    let leaves = Channel.dark
    var viewYawLimit: Float { 0 }            // the sheets are flat: other screens look further along the box instead
    var pivot: Float { PaperStop.seatZ }
    private static let half: Float = tanf(0.25)      // tan of half the resting view: what an art unit is at distance 1
    private static let seatZ: Float = 4.2

    private let gpu: GPU
    private let shared: SharedObjects
    private let press: PaperPress
    private let wholePSO, edgePSO, linePSO, starPSO, rainPSO, flakePSO, shadePSO, shadeWholePSO: MTLRenderPipelineState
    private let softenPSO, lightPSO: MTLComputePipelineState
    private var t: Float = 30, came: Float = 30
    private var plan = ActivityPlan()

    // ---- one visit's valley, made off the main thread
    private var building: DispatchGroup?
    private let lock = NSLock()
    private var fresh: Built?
    private var here: Built?
    private typealias Cells = (part: Int, at: Range<Int>)
    private struct Built {
        var valley: PaperValley, cuts: [PaperCut]
        var whole: MTLBuffer, edge: MTLBuffer
        /// which cells are whose: those that are all paper, and sheet by sheet those with an edge in them
        var solid: [Cells], edges: [[Cells]]
        var stars: MTLBuffer, starCount: Int
        /// threads of rain or dots of snow, sheet by sheet
        var falling: MTLBuffer?, fallen: [Range<Int>]
        /// what changes every frame: pieces, threads, light
        var parts: MTLBuffer, lines: MTLBuffer, values: MTLBuffer
        var partsLen: Int, linesLen: Int
    }
    private static let slots = 12, maxLines = 64
    private var slot = 0
    /// where every piece is right now
    private var spots: [(at: V2, angle: Float, z: Float)] = []
    /// how far each hinged piece has swung, and how fast it is swinging
    private var swings: [V2] = []
    private var threads: [(sheet: Int, range: Range<Int>)] = []
    /// on the screen being drawn: how far aside every piece stands, whether any of it can be seen, and the cells to draw
    private var aside: [Float] = [], seen: [Bool] = []
    private var solidRuns: [Range<Int>] = [], edgeRuns = [[Range<Int>]](repeating: [], count: PaperSheet.depth.count)
    /// whether this visit's valley has been on a screen yet
    private var shown = false
    /// the threads of each sheet, gathered afresh every frame
    private var lines = [[PaperLineU]](repeating: [], count: PaperSheet.depth.count)
    private var up = [Float](repeating: 0, count: PaperSheet.depth.count)
    /// whether the plane and the whale are put away
    private var away = [true, true]

    // ---- light
    private var cover: MTLTexture?, light: MTLTexture?, coverViews: [MTLTexture] = []
    private var starK: Float = 0
    /// 1 while anything in the box is lit, 0 when the last window has gone out: the mascot fades with it
    private var lit: Float = 1
    private var lamp = V2(0.3, 0.35), lampVel = V2(), follow: Float = 0
    /// where the light in the room comes from (see paper_U.key)
    private var turn = V2(-0.5, 0.8)

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        press = try PaperPress(gpu: gpu, quality: quality)
        wholePSO = try gpu.pso("paper_vs", "paper_whole_fs")
        starPSO = try gpu.pso("paper_star_vs", "paper_star_fs", blend: .additive)
        func made(_ vs: String, _ fs: String, _ set: (MTLRenderPipelineDescriptor) -> Void) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            guard let v = gpu.lib.makeFunction(name: vs), let f = gpu.lib.makeFunction(name: fs) else { throw JourneyError(description: "missing shader \(vs)/\(fs)") }
            d.vertexFunction = v; d.fragmentFunction = f
            let c = d.colorAttachments[0]!
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            set(d)
            return try gpu.device.makeRenderPipelineState(descriptor: d)
        }
        func over(_ d: MTLRenderPipelineDescriptor) { d.colorAttachments[0].pixelFormat = GPU.hdr; d.depthAttachmentPixelFormat = GPU.depthFmt; d.rasterSampleCount = GPU.samples }
        func small(_ d: MTLRenderPipelineDescriptor) { d.colorAttachments[0].pixelFormat = .r8Unorm; d.inputPrimitiveTopology = .triangle }
        edgePSO = try made("paper_vs", "paper_edge_fs", over)
        linePSO = try made("paper_line_vs", "paper_line_fs", over)
        rainPSO = try made("paper_rain_vs", "paper_rain_fs", over)
        flakePSO = try made("paper_flake_vs", "paper_flake_fs", over)
        shadePSO = try made("paper_shade_vs", "paper_shade_fs", small)
        shadeWholePSO = try made("paper_shade_vs", "paper_shade_whole_fs", small)
        func k(_ n: String) throws -> MTLComputePipelineState {
            guard let f = gpu.lib.makeFunction(name: n) else { throw JourneyError(description: "missing \(n)") }
            return try gpu.device.makeComputePipelineState(function: f)
        }
        softenPSO = try k("paper_soften"); lightPSO = try k("paper_light")
    }

    // ------------------------------------------------------------------ a visit's valley
    func prepare(_ visit: Visit) {
        var n: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &n)
        shown = false
        make(visit, wide: n > 1 || shared.world.desk.aspect > 1.85)
        plan = ActivityPlan(seed: visit.seed, options: [.nap, .hum, .curious])
        t = 30 + visit.r(1) * 600; came = t
    }
    /// `wide`: with the stretches beside the middle one, for a very wide screen or a second one
    private func make(_ visit: Visit, wide: Bool) {
        let lanterns = shared.world.season.lanterns > 0.2, moon = shared.world.moon
        let g = DispatchGroup(), before = building
        g.enter()
        building = g
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            defer { g.leave() }
            before?.wait()
            guard let self else { return }
            let t0 = Date()
            let b = self.build(PaperValley(visit, lanterns: lanterns, moon: moon, wide: wide))
            if knobs.has("PAPER_LOG") { print(String(format: "paper valley: %.0f ms, %d pieces, %d whole and %d edge cells, %d pages", Date().timeIntervalSince(t0) * 1000, b.valley.parts.count, b.solid.last?.at.upperBound ?? 0, b.edges.reduce(0) { $0 + $1.reduce(0) { $0 + $1.at.count } }, self.press.pages?.arrayLength ?? 0)) }
            self.lock.lock(); self.fresh = b; self.lock.unlock()
        }
    }
    private func z(_ p: PaperPart) -> Float { p.sheet.z - p.nearer }
    private func build(_ v: PaperValley) -> Built {
        let cuts = press.press(v.drawings), sheets = PaperSheet.allCases.count
        var whole: [PaperCellU] = [], edge: [PaperCellU] = [], solid: [Cells] = [], edges = [[Cells]](repeating: [], count: sheets)
        // back to front, so what is nearer is laid over what is further
        let order = v.parts.indices.sorted { z(v.parts[$0]) > z(v.parts[$1]) }
        for i in order where !PaperStop.torn(v.parts[i].paper) {
            let from = whole.count
            for b in cuts[v.parts[i].cut].whole { whole.append(PaperCellU(part: UInt32(i), l: b.x, t: b.y, r: b.z, b: b.w)) }
            solid.append((i, from..<whole.count))
        }
        for s in (0..<sheets).reversed() {
            for i in order where v.parts[i].sheet.rawValue == s {
                let c = cuts[v.parts[i].cut], from = edge.count
                for b in (PaperStop.torn(v.parts[i].paper) ? c.whole : []) + c.edge { edge.append(PaperCellU(part: UInt32(i), l: b.x, t: b.y, r: b.z, b: b.w)) }
                edges[s].append((i, from..<edge.count))
            }
        }
        // stars punched in the back wall: mostly small, denser along a band
        var r = Rng(v.visit.seed &+ 77), stars: [V4] = []
        for _ in 0..<150 { stars.append(V4(r.range(-1.95, 1.95), r.range(1.1, 2.6), 1.15 + 2.9 * powf(r.next(), 5) + 0.5 * r.next(), r.next())) }      // (for a tall screen, and for the way in)
        let H = PaperValley.half, ends = v.wide ? PaperValley.ring / 2 : H + 0.05, more = v.wide ? 3 : 1
        for i in 0..<(230 * more) {
            var p = V2(r.range(-ends, ends), r.range(-0.05, 1.12))
            if i % 3 != 0 { let u = r.range(-ends, ends); p = V2(u, 0.62 + 0.36 * sinf(u * 0.56) + (r.next() + r.next() - 1) * 0.30) }
            let big = powf(r.next(), 5)
            stars.append(V4(p.x, p.y, 1.15 + 2.9 * big + 0.5 * r.next(), r.next()))
        }
        // what falls: hung or let go between the sheets
        var falling: [V4] = [], fallen = [Range<Int>](repeating: 0..<0, count: sheets)
        let wet = v.visit.wet > 0.5, snow = v.visit.snowing
        if wet || snow {
            for s in 0..<13 {
                let from = falling.count, z0 = PaperSheet.depth[s], z1 = PaperSheet.depth[s + 1]
                for _ in 0..<((snow ? 32 : s < 2 ? 5 : 11) * more) {
                    let x = r.range(-ends, ends), z = mixf(z0, z1, r.range(0.1, 0.9))
                    if !snow && s < 2 && abs(x - PaperValley.seat.x) < 0.30 { continue }      // not across the mascot's face
                    falling.append(snow ? V4(x, r.next(), z, r.next()) : V4(x, r.range(-0.75, 0.25) + 0.045 * (z - 4), z, r.next()))
                }
                fallen[s] = from..<falling.count
            }
        }
        let slots = PaperStop.slots, pl = max(1, v.parts.count) * MemoryLayout<PaperPartU>.stride, ll = PaperStop.maxLines * MemoryLayout<PaperLineU>.stride
        func memory(_ n: Int) -> MTLBuffer { gpu.device.makeBuffer(length: n, options: .storageModeShared)! }
        return Built(valley: v, cuts: cuts, whole: gpu.buf(whole), edge: gpu.buf(edge), solid: solid, edges: edges, stars: gpu.buf(stars), starCount: stars.count,
                     falling: falling.isEmpty ? nil : gpu.buf(falling), fallen: fallen,
                     parts: memory(pl * slots), lines: memory(ll * slots), values: memory(PaperU.count * 16 * slots), partsLen: pl, linesLen: ll)
    }
    private static func torn(_ kind: Int) -> Bool { kind == PaperKind.mist.rawValue }
    var settled: Bool { building.map { $0.wait(timeout: .now()) == .success } ?? true }
    private func ready() -> Bool {
        if let g = building {
            g.wait()
            building = nil
            lock.lock()
            if let f = fresh {
                here = f; fresh = nil
                spots = f.valley.parts.map { ($0.at, $0.angle, z($0)) }
                swings = Array(repeating: V2(), count: f.valley.parts.count)
                aside = Array(repeating: 0, count: f.valley.parts.count); seen = Array(repeating: false, count: f.valley.parts.count)
            }
            lock.unlock()
        }
        return here != nil
    }

    // ------------------------------------------------------------------ time
    func step(dt: Float) {
        t += dt
        let desk = shared.world.desk
        // the lamp: after the pointer while it is over the open desktop, on its own slow way otherwise; heavy, so it swings after
        follow += ((desk.on ? desk.over : 0) - follow) * (1 - expf(-dt * 0.7))
        let rest = shownSky() + V2(0.05 * sinf(t * 0.047), 0.035 * sinf(t * 0.071 + 1))
        let goal = rest + (pointer(desk) - rest) * follow, w: Float = 1.7
        lampVel += ((goal - lamp) * w * w - lampVel * 2 * w) * dt
        lamp += lampVel * dt
        swing(dt)
    }
    private func pointer(_ d: Desk) -> V2 { V2((d.pointer.x * 2 - 1) * d.aspect, 1 - d.pointer.y * 2) }

    /// Where the sun or the moon hangs at this hour: up out of the gap in the hills, over the valley and down into it again.
    private static func along(_ list: [(Float, V2)], _ h: Float) -> V2 {
        guard let i = list.firstIndex(where: { $0.0 >= h }) else { return list[list.count - 1].1 }
        guard i > 0 else { return list[0].1 }
        let a = list[i - 1], b = list[i], k = (h - a.0) / (b.0 - a.0), p = list[max(0, i - 2)].1, q = list[min(list.count - 1, i + 1)].1
        let l = a.1 * 2 + (b.1 - p) * k, m = (p * 2 - a.1 * 5 + b.1 * 4 - q) * (k * k), n = (a.1 * 3 - b.1 * 3 + q - p) * (k * k * k)
        return (l + m + n) * 0.5
    }
    private static let sunPath: [(Float, V2)] = [(5.4, V2(0.12, -0.10)), (6.6, V2(0.06, 0.20)), (8, V2(-0.12, 0.50)), (10, V2(-0.24, 0.74)), (12.5, V2(-0.04, 0.80)), (15, V2(0.30, 0.68)), (17, V2(0.36, 0.40)), (18.4, V2(0.27, 0.16)), (19.4, V2(0.20, -0.12))]
    private static let moonPath: [(Float, V2)] = [(18.8, V2(0.10, -0.10)), (20, V2(0.0, 0.30)), (22, V2(-0.13, 0.62)), (24, V2(0.02, 0.76)), (26, V2(0.24, 0.70)), (28, V2(0.34, 0.44)), (29.6, V2(0.28, 0.10)), (30.4, V2(0.2, -0.10))]
    private var sun: V2 { risen(PaperStop.along(PaperStop.sunPath, shared.world.hour)) }
    private var moon: V2 { let h = shared.world.hour; return risen(PaperStop.along(PaperStop.moonPath, h < 12 ? h + 24 : h)) }
    /// how much higher than wide the main screen is (1: as wide or wider); up there they climb further
    private var high: Float = 1
    private func risen(_ p: V2) -> V2 { V2(p.x, p.y * (p.y > 0 ? 1 + 0.75 * (high - 1) : 1)) }
    private func sky() -> V2 { let n = shared.world.night; return sun * (1 - n) + moon * n }
    /// On some visits the whole valley is the other way round: -1. Everything below works in the valley as it was drawn; only what goes to
    /// the screen is turned (`fill`), and what comes from there turned back.
    private var hand: Float { here?.valley.hand ?? 1 }
    private func shownSky() -> V2 { sky() * V2(hand, 1) }

    /// Moves every piece the way it can move, and lets the pointer's wind and the windows push it.
    private func swing(_ dt: Float) {
        guard let v = here?.valley, dt > 0 else { return }
        let d = shared.world.desk, side = V2(hand, 1), p = pointer(d) * side, gust = V2(d.pointerVel.x, -d.pointerVel.y) * side * 2 * d.over
        let blowing = simd_length_squared(gust) > 0.002
        let h = min(dt, 1.0 / 30)
        v.parts.withUnsafeBufferPointer { parts in
            for i in parts.indices {
                let q = parts[i]
                // how far it gives, how fast it swings back, how soon it is still again
                let give: Float, om: Float, calm: Float, s = spots[i]
                var way = paperDir(q.flip ? .pi + s.angle : s.angle), mid = s.at + way * (0.3 * q.size)
                switch q.move {
                case let .sway(g, speed): give = min(1, g * 28); om = 2.2 * speed + 1.6; calm = 0.55
                case let .hang(l): give = 0.48; om = 1.9 / sqrtf(max(0.3, l)); calm = 0.28; way = V2(0, -1); mid = s.at
                case .slide, .sun, .moon, .bird: give = 0.13; om = 1.5; calm = 0.35; way = V2(0, -1); mid = s.at
                default: continue
                }
                var push: Float = 0
                if blowing {
                    let r = mid - p, k = expf(-simd_length_squared(r) / 0.10)
                    push += (way.x * gust.y - way.y * gust.x) * k * 9
                }
                for w in d.windows where w.moving > 0.02 {
                    let e = V2(max(w.rect.x, min(w.rect.z, mid.x * hand / d.aspect * 0.5 + 0.5)), max(w.rect.y, min(w.rect.w, 0.5 - mid.y * 0.5)))
                    let r = mid - V2((e.x * 2 - 1) * d.aspect, 1 - e.y * 2) * side, vel = V2(w.vel.x, -w.vel.y) * side * 2
                    push += (way.x * vel.y - way.y * vel.x) * expf(-simd_length_squared(r) / 0.06) * w.moving * 5
                }
                var x = swings[i]
                x.y += (push * give - om * om * x.x - calm * om * x.y) * h
                x.x += x.y * h
                x.x = max(-0.42, min(0.42, x.x))
                swings[i] = x
            }
        }
    }
    /// How far a sheet still has to come up (or down on its threads, for what hangs in the sky) while the box is being set up.
    private func waiting(_ sheet: Int, _ phase: Phase) -> Float {
        guard case let .arriving(a) = phase, sheet < 14 else { return 0 }
        let u = clamp01((a - (0.30 + 0.0265 * Float(13 - sheet))) / 0.36)
        return powf(1 - u, 3)
    }
    private static func hangs(_ p: PaperPart) -> Bool {
        switch p.move {
        case .hang, .slide, .sun, .moon, .bird, .plane, .whale: return true
        default: return p.sheet == .front && p.at.y > 0.3
        }
    }
    private func arrange(_ v: PaperValley, _ phase: Phase) {
        let fi = Float(0.618), w = shared.world
        let plane = w.moment("paper.plane", t: t, every: 150, lasts: v.wide ? 24 : 14, chance: 0.6, salt: 81), whale = w.moment("paper.whale", t: t, every: 420, lasts: 40, chance: 0.5, salt: 82)
        for s in up.indices { up[s] = waiting(s, phase) }
        away = [plane == nil, whale == nil]
        for i in v.parts.indices {
            let p = v.parts[i], f = Float(i) * fi * 6.2832
            var at = p.at, angle = p.angle
            switch p.move {
            case .still: break
            case let .sway(give, speed):
                angle += give * (0.62 * sinf(t * speed * 0.9 + f) + 0.38 * sinf(t * speed * 0.37 + f * 1.7)) * (0.7 + 0.3 * sinf(t * 0.11 + p.at.x * 2)) + swings[i].x
            case let .hang(l):
                let a = 0.022 * sinf(t * sqrtf(2.2 / l) + f) + 0.010 * sinf(t * 0.31 + f) + swings[i].x
                at += V2(0, l) + V2(sinf(a), -cosf(a)) * (l - p.knob)      // the end of the thread; the piece turns about that, a little further
                angle += a * 1.5; at -= paperTurn(V2(0, p.knob), angle)
            case let .slide(v):
                at.x += 0.26 * sinf(t * v / 0.26 + f); at.y += 0.004 * sinf(t * 0.21 + f)
                at.x += swings[i].x * 0.4; angle += swings[i].x * 0.12
            case let .rock(far, turn):
                let a = t * 6.2832 / turn + Float(p.sheet.rawValue) * 2.4      // (strips beside each other move as one)
                at += V2(cosf(a) * far.x, sinf(a) * far.y)
            case .boat:
                at = V2(boat().x, -0.400 + 0.0028 * sinf(t * 0.83)); angle = 0.010 * sinf(t * 0.61)
            case .pad: at.y += 0.010 * w.perch.away
            case .sun: at = sun + V2(swings[i].x * 0.4, 0); angle = 0.02 * sinf(t * 0.4) + swings[i].x * 0.4
            case .moon: at = moon + V2(swings[i].x * 0.4, 0); angle = 0.02 * sinf(t * 0.4) + swings[i].x * 0.4
            case let .bird(k, part):
                let b = bird(k)
                at = b.at + V2(swings[i].x * 0.3, 0); angle = b.tilt
                if part > 0 { angle += b.flap * (part == 1 ? 1 : 0.86) + (part == 1 ? 0.0 : 0.22) }
            case let .plane(k): if let plane { (at, angle) = glide(plane, k) } else { at.y = 90 }
            case let .whale(k): if let whale { (at, angle) = swim(whale, k) } else { at.y = 90 }
            }
            var z = self.z(p)
            if p.on < 0 { at.y += up[p.sheet.rawValue] * (PaperStop.hangs(p) ? 1.7 : -1.6) }
            if p.on >= 0 {
                let o = spots[p.on]
                at = o.at + paperTurn(at, o.angle); angle += o.angle; z = self.z(p)
            }
            spots[i] = (at, angle, z)
        }
    }
    /// The folded plane: first far off, out from behind the tall palm and across the river, then back in a long swoop close by.
    private static let farWay = [V2(0.95, 0.40), V2(0.58, 0.20), V2(0.24, 0.05), V2(-0.18, 0.02), V2(-0.62, 0.16), V2(-1.1, 0.42)]
    private static let nearWay = [V2(-2.2, 0.18), V2(-1.2, 0.34), V2(-0.35, 0.26), V2(0.35, 0.02), V2(0.95, 0.06), V2(1.55, 0.36), V2(2.3, 0.70)]
    private static func on(_ way: [V2], _ u: Float) -> V2 {
        func at(_ i: Int) -> V2 { way[max(0, min(way.count - 1, i))] }
        let x = clamp01(u) * Float(way.count - 1), i = min(way.count - 2, Int(x)), f = x - Float(i), a = at(i - 1), b = at(i), c = at(i + 1), d = at(i + 2)
        let l = b * 2 + (c - a) * f, m = (a * 2 - b * 5 + c * 4 - d) * (f * f), n = (b * 3 - c * 3 + d - a) * (f * f * f)
        return (l + m + n) * 0.5
    }
    private func glide(_ p: Float, _ k: Int) -> (V2, Float) {
        let u = k == 0 ? p / 0.28 : (p - 0.23) / 0.77
        guard u > 0, u < 1 else { return (V2(0, 90), 0) }
        let way = k == 0 ? PaperStop.farWay : PaperStop.nearWay.map { V2($0.x * (here?.valley.wide == true ? 2.4 : 1), $0.y) }
        let v = u + 0.03 * sinf(u * 9), a = PaperStop.on(way, v), d = PaperStop.on(way, v + 0.012) - PaperStop.on(way, v - 0.012)
        return (a, atan2f(d.y, d.x) + 0.05 * sinf(u * 17))
    }
    /// The whale crosses the sky from left to right; a slow wave runs back through its slices and grows towards the tail.
    private func swim(_ p: Float, _ k: Int) -> (V2, Float) {
        let L = PaperValley.whaleLong, j = PaperPlaces.whaleJoints
        func bend(_ i: Int) -> Float { 0.05 * cosf(p * 5) + (0.020 + 0.018 * Float(i)) * sinf(t * 0.95 - Float(i) * 0.62) }
        // let down on its threads and pulled up again at the other end; slowest in the open sky between the leaves and the tall palm
        var at = V2(mixf(-1.95, 2.95, p + 0.66 * sinf(p * 6.2832) / 6.2832), 1.3 * (1 - smooth(0, 0.10, p) + smooth(0.90, 1, p)) + 0.54 + 0.07 * sinf(p * 5) + 0.012 * sinf(t * 0.95 + 0.8)), u: Float = 0
        if k == -2 { return (V2(-0.213, 0.001) * L, 0) }      // the eye goes with the head
        if k < 0 { let a = bend(0); return (at - paperDir(a) * (0.27 * L) + paperTurn(V2(0, -0.055), a) * L, a + 0.30 * sinf(t * 0.7) + 0.1) }
        for i in 0..<k { at -= paperDir(bend(i)) * ((j[i] - u) * L); u = j[i] }
        return (at, bend(k))
    }
    /// The houseboat goes down the river to its left end and comes back. At both ends it turns round where it is, like the card it is.
    /// `facing`: how wide it is seen, 1 on its way to the left.
    private func boat() -> (x: Float, facing: Float) {
        guard let v = here?.valley else { return (0, 1) }
        let from: Float = 0.80, long: Float = v.wide ? 8.6 : 2.4, go = long / 0.0077
        let k = ((t - came) / go + (0.14 + 0.40 * v.visit.r(3)) / long).truncatingRemainder(dividingBy: 2), u = k < 1 ? k : 2 - k
        return (from - long * u, (k < 1 ? 1 : -1) * max(0.05, sinf(min(1, min(u, 1 - u) * go / 6) * .pi / 2)))
    }
    /// (they come and go where nobody sees it)
    private var birdsFar: Float { here?.valley.wide == true ? PaperValley.ring / 2 : 2.2 }
    private func bird(_ k: Int) -> (at: V2, tilt: Float, flap: Float) {
        let far = birdsFar, long = far / 2.2, lap: Float = 150 * long, lead = (t + 60) / lap, u = (lead - lead.rounded(.down)) * lap / (80 * long) - 0.03 * Float(k) / long
        let x = far * (2 * u - 1), y = 0.30 + 0.30 * sinf(u * 2.6 + 0.3) + [0, 0.075, -0.035][k] + 0.012 * sinf(t * 0.8 + Float(k) * 2)
        let beat = t * 5.0 + Float(k) * 1.9, glide = smooth(0.1, 0.7, sinf(t * 0.45 + Float(k)))
        return (V2(x + [0, -0.17, -0.27][k], y), 0.12 * cosf(u * 2.6 + 0.3), mixf(0.62 * sinf(beat), -0.15 + 0.06 * sinf(t * 1.3), glide) - 0.25)
    }

    // ------------------------------------------------------------------ colours
    /// The light in the scene that ends up as this colour on the screen, after the engine's exposure and film curve.
    private static func shown(_ hex: UInt32) -> V3 {
        let c = lin(hex)
        func inv(_ v: Float) -> Float {
            let y = min(v, 0.96), a = 2.51 - 2.43 * y, b = 0.03 - 0.59 * y, d = -0.14 * y
            return (-b + (b * b - 4 * a * d).squareRoot()) / (2 * a) / 0.82
        }
        return V3(inv(c.x), inv(c.y), inv(c.z))
    }
    private static func lab(_ c: V3) -> V3 {
        let l = cbrtf(0.4122214708 * c.x + 0.5363325363 * c.y + 0.0514459929 * c.z)
        let m = cbrtf(0.2119034982 * c.x + 0.6806995451 * c.y + 0.1073969566 * c.z)
        let s = cbrtf(0.0883024619 * c.x + 0.2817188376 * c.y + 0.6299787005 * c.z)
        return V3(0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s, 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s)
    }
    private static func rgb(_ c: V3) -> V3 {
        let l = c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, m = c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, s = c.x - 0.0894841775 * c.y - 1.2914855480 * c.z
        let a = l * l * l, b = m * m * m, d = s * s * s
        return simd_max(V3(), V3(4.0767416621 * a - 3.3077115913 * b + 0.2309699292 * d, -1.2684380046 * a + 2.6097574011 * b - 0.3413193965 * d, -0.0041960863 * a - 0.7034186147 * b + 1.7076147010 * d))
    }

    /// One hour's papers and lights.
    private struct Look {
        var paper = [V3](repeating: V3(), count: PaperKind.count), glow = [V3](repeating: V3(), count: PaperKind.count)
        var lamp = V3(), key = V3(), amb = V3(), warm = V3()
        /// front to back: what each sheet is made of, and what the lamp makes of it; then the kinds in PaperKind's order
        init(sheets: [UInt32], glows: [UInt32], kinds: [PaperKind: (UInt32, UInt32)], lamp: UInt32, key: V3, amb: V3, warm: V3) {
            func ramp(_ s: [UInt32], _ u: Float) -> V3 {
                let x = clamp01(u) * Float(s.count - 1), i = min(s.count - 2, Int(x)), a = PaperStop.lab(PaperStop.shown(s[i])), b = PaperStop.lab(PaperStop.shown(s[i + 1]))
                return PaperStop.rgb(a + (b - a) * (x - Float(i)))
            }
            for i in 0..<15 {
                let u = Float(i) / 14
                paper[i] = ramp(sheets, u); glow[i] = ramp(glows, u) * mixf(0.35, 1, u * u)
            }
            for (k, c) in kinds { paper[k.rawValue] = PaperStop.shown(c.0); glow[k.rawValue] = PaperStop.shown(c.1) }
            self.lamp = PaperStop.shown(lamp); self.key = key; self.amb = amb; self.warm = warm
        }
    }
    private static let day = Look(sheets: [0x1d4a47, 0x215650, 0x2a675b, 0x3a7c6d, 0x4f9280, 0x6ca690, 0x88b69f, 0x95b9a4, 0x9abbad, 0x9db9b7, 0xa1b6b1],
                                  glows: [0x1a4a40, 0x2a6b58, 0x3f8a6c, 0x5aa583, 0x7cb892, 0x9ecaa4, 0xbbd7b4, 0xaec6ae, 0xa8c0b8, 0x97b3b6, 0xb0b49e],
                                  kinds: [.plane: (0xeeb44c, 0x8a6a30), .walls: (0xe9dcc3, 0xe8c79a), .roofs: (0xb0583f, 0x9c4a30), .windows: (0x8c9a92, 0xe0b878), .boat: (0xc99f63, 0xb98848), .cloud: (0xe9ece6, 0x7c7a70), .mist: (0xbcc7c2, 0xcecec4),
                                          .sun: (0xf6b64a, 0xffd070), .moon: (0xeef3f2, 0xf5f8f4), .moonDark: (0xcfdedb, 0xdfe9e4), .lantern: (0xc8493a, 0xd8583c), .lanternGlow: (0xe8b070, 0xffc983), .star: (0xf4efd9, 0xfff3cf),
                                          .blossom: (0xe6dcc8, 0x9a8458), .bird: (0xdde2de, 0x6c6c64), .glitter: (0x62aba3, 0xfffbe6), .whale: (0x3f7f94, 0x5f9aa8), .zenith: (0x64a4b4, 0x74b2be)],
                                  lamp: 0xfff4d8, key: V3(0.95, 0.93, 0.90), amb: V3(0.32, 0.34, 0.38), warm: V3(0.20, 0.13, 0.06))
    private static let dusk = Look(sheets: [0x3a1c3c, 0x441f42, 0x522448, 0x652a4a, 0x7a344c, 0x8c3b48, 0xa24646, 0xba5c46, 0xcc7448, 0xd98a54, 0xe8a868],
                                   glows: [0x40152a, 0x642333, 0x8a3338, 0xa84439, 0xc05639, 0xcf683c, 0xdb7c40, 0xe58e48, 0xea9c54, 0xeda862, 0xffd48a],
                                   kinds: [.plane: (0xfbe4c0, 0x907850), .walls: (0xc9906a, 0xd98a4c), .roofs: (0x6e2a35, 0x8c3a30), .windows: (0xb8793e, 0xffc56e), .boat: (0x93583c, 0xa65f34), .cloud: (0xe8a890, 0x8a6450), .mist: (0xe8a678, 0xffc98c),
                                           .sun: (0xe8552e, 0xe86434), .moon: (0xf0cfa8, 0xf5d8b0), .moonDark: (0xd59a6c, 0xe0a878), .lantern: (0xb5322f, 0xd8482f), .lanternGlow: (0xf0a050, 0xffbf6a), .star: (0xf7d29a, 0xffe0a4),
                                           .blossom: (0xe8c8ac, 0x9c6040), .bird: (0xf2d8b8, 0x8a7454), .glitter: (0xd07a4a, 0xffdf9e), .whale: (0x7c3a55, 0xb4584c), .zenith: (0x9c4a66, 0xb85a68)],
                                   lamp: 0xffd9a0, key: V3(0.88, 0.72, 0.66), amb: V3(0.30, 0.27, 0.34), warm: V3(0.85, 0.46, 0.17))
    private static let dawn = Look(sheets: [0x45324f, 0x4d3856, 0x5b4260, 0x6f4f68, 0x876075, 0xa07582, 0xb2888d, 0xbb9696, 0xbd9e9e, 0xc0a3a3, 0xcaaea2],
                                   glows: [0x4a2c44, 0x6e4258, 0x915a68, 0xac7076, 0xc48880, 0xd49e90, 0xd9ac9e, 0xd7b1a8, 0xd4b2ad, 0xd0b3af, 0xe0c7ac],
                                   kinds: [.plane: (0xd9735e, 0x8a4a3c), .walls: (0xd9bfb0, 0xe0b098), .roofs: (0x8a4a52, 0x9c5850), .windows: (0xc89478, 0xffcf96), .boat: (0xa87860, 0xb88866), .cloud: (0xefd8d4, 0x807270), .mist: (0xd3c2be, 0xe0cabe),
                                           .sun: (0xf09070, 0xffa880), .moon: (0xf4e6de, 0xf8ece4), .moonDark: (0xdcc2ba, 0xe6d0c6), .lantern: (0xb84a4a, 0xd0604c), .lanternGlow: (0xf0b080, 0xffcb94), .star: (0xf6e4d0, 0xffecd0),
                                           .blossom: (0xe8d6cc, 0xa07c6c), .bird: (0xf0e6e0, 0x84786f), .glitter: (0xb08a94, 0xfff0dc), .whale: (0x7f6a8c, 0xa88aa0), .zenith: (0x9a90b8, 0xa89cc0)],
                                   lamp: 0xffeed8, key: V3(0.92, 0.82, 0.84), amb: V3(0.34, 0.32, 0.40), warm: V3(0.50, 0.28, 0.13))
    private static let night = Look(sheets: [0x111938, 0x24436c, 0x1a2c58, 0x1f3665, 0x223e72, 0x254680, 0x284d8c, 0x2a5294, 0x2c5699, 0x2e5a9e, 0x2c5796],
                                    glows: [0x081428, 0x143050, 0x132c56, 0x1a3b6c, 0x20477e, 0x265390, 0x2c5e9e, 0x3167aa, 0x356db0, 0x3a74b8, 0x5f98d4],
                                    kinds: [.plane: (0xb4c4e6, 0x6a7ca4), .walls: (0x3f4f74, 0x6c7898), .roofs: (0x1c2444, 0x2c3a5c), .windows: (0xc07a34, 0xffb765), .boat: (0x33405e, 0x4a5c80), .cloud: (0x4468a4, 0x486698), .mist: (0x3b5c94, 0x7fa6d8),
                                            .sun: (0xf6b64a, 0xffd070), .moon: (0xb8c4de, 0x8093bd), .moonDark: (0x2a4478, 0x36568c), .lantern: (0x9c2a2c, 0xd84a34), .lanternGlow: (0xf0a050, 0xffb45c), .star: (0xc8d6f2, 0xd8e4fa),
                                            .blossom: (0x9fb0d6, 0x5a6c98), .bird: (0x8ea4cc, 0x8fa6d2), .glitter: (0x25477e, 0xcfe0fa), .whale: (0x5d80b8, 0x4a6ea8), .zenith: (0x0f1d42, 0x142850)],
                                    lamp: 0xa8c4f2, key: V3(0.60, 0.68, 0.86), amb: V3(0.30, 0.35, 0.48), warm: V3(1.75, 0.58, 0.14))

    /// late afternoon: honey and olive gold behind a warm plum front
    private static let honey = Look(sheets: [0x2f2038, 0x3b283e, 0x4d3440, 0x624540, 0x7a5c42, 0x917346, 0xa3864c, 0xb29555, 0xb9a064, 0xbca978, 0xc2b188],
                                    glows: [0x301a2c, 0x522f34, 0x744838, 0x90643a, 0xaa7f40, 0xc09848, 0xcca951, 0xd1b460, 0xcfb86f, 0xccb97d, 0xd3be8a],
                                    kinds: [.plane: (0xc9503c, 0x7c3828), .walls: (0xe2bf92, 0xe4b070), .roofs: (0x9c4634, 0x9c4430), .windows: (0xb89058, 0xffc878), .boat: (0xb07a46, 0xb47c3c), .cloud: (0xf0dcbc, 0x86704e), .mist: (0xccbb96, 0xd9c499),
                                            .sun: (0xf29a3c, 0xf8a848), .moon: (0xf4e4c4, 0xf8e8c8), .moonDark: (0xdcc090, 0xe6cc9c), .lantern: (0xc03e34, 0xd85038), .lanternGlow: (0xf0a858, 0xffc274), .star: (0xf7e2b0, 0xffeabc),
                                            .blossom: (0xeadabc, 0x9c7c50), .bird: (0xf4e6cc, 0x8a7a5c), .glitter: (0xc09a54, 0xfff0bc), .whale: (0x74605c, 0xb08c5c), .zenith: (0xb08c86, 0xc89c8c)],
                                    lamp: 0xffe8b4, key: V3(0.94, 0.84, 0.74), amb: V3(0.31, 0.30, 0.34), warm: V3(0.55, 0.32, 0.13))

    /// an hour after sunrise: the rose gone to apricot, sage in the hills, the first blue overhead
    private static let early = Look(sheets: [0x33374a, 0x3e424f, 0x4d5254, 0x5f675a, 0x778062, 0x91986e, 0xa7aa7d, 0xb9b68d, 0xc1ba9a, 0xc7bba3, 0xd0bea5],
                                    glows: [0x342c42, 0x54484e, 0x746656, 0x908260, 0xaa9c6e, 0xc2b380, 0xcfc08e, 0xd5c69a, 0xd7c7a3, 0xd5c5ae, 0xdfc7a9],
                                    kinds: [.plane: (0xd8664e, 0x8a4434), .walls: (0xe6cfb4, 0xe8bc94), .roofs: (0xa04e42, 0x9c4c3c), .windows: (0xa89884, 0xf0c48c), .boat: (0xba8a5c, 0xb88850), .cloud: (0xf2e4d6, 0x84786a), .mist: (0xd7ccc0, 0xe0d3c2),
                                            .sun: (0xf6a860, 0xffbc7c), .moon: (0xf2ece4, 0xf6f0e8), .moonDark: (0xdcd0c4, 0xe6dace), .lantern: (0xc04840, 0xd45844), .lanternGlow: (0xecb078, 0xffca8c), .star: (0xf6ead2, 0xfff0cf),
                                            .blossom: (0xeadccc, 0x9c8260), .bird: (0xf2ebe0, 0x7c7464), .glitter: (0x9a9c86, 0xfff4d8), .whale: (0x64788c, 0x8c9ca4), .zenith: (0x86a8bc, 0x98b6c0)],
                                    lamp: 0xfff0d6, key: V3(0.94, 0.88, 0.84), amb: V3(0.33, 0.33, 0.39), warm: V3(0.34, 0.20, 0.09))

    // ------------------------------------------------------------------ one frame
    private struct View { var eye = V3(), target = V3(), fovy: Float = 0.5, wide = V2(1.78, 1), middle: Float = 0, aside: Float = 0 }      // (wide: half of what is seen; middle, aside: where its middle is)
    private func view(_ size: V2, _ phase: Phase) -> View {
        let lean = shared.world.desk.lean
        var v = View()
        v.eye = V3(0.05 * sinf(t * 0.11) + lean.x * 0.11, 0.02 * sinf(t * 0.083) + lean.y * 0.05, 0)
        v.target = V3(0, 0, -PaperStop.seatZ)
        switch phase {
        case .idle: break
        case let .arriving(a): let k = powf(1 - ease(a), 1.5); v.eye.z = -2.6 * k; v.target.z -= 14 * k; v.eye.y += 0.35 * k; v.target.y += 3.4 * k
        case let .leaving(l): v.eye.z = -0.55 * ease(l / 0.75)
        }
        let aspect = size.x / size.y
        if main { high = aspect < 1.25 ? max(1, 0.98 / aspect) : 1 }
        v.wide = V2(aspect, 1)
        if aspect < 1.25 {      // a tall screen: look from the mascot's side, and see more, most of it sky
            let half = max(1, 0.98 / aspect), x: Float = main ? -0.22 * hand * min(1, (1.25 - aspect) * 2) : 0
            v.fovy = 2 * atanf(PaperStop.half * half)
            v.target.x = x * PaperStop.seatZ * PaperStop.half; v.eye.x += v.target.x
            v.wide = V2(aspect * half, half)
            v.middle = (half - 1) * 0.86
            v.aside = v.target.x / (PaperStop.seatZ * PaperStop.half)
            v.target.y += v.middle * PaperStop.seatZ * PaperStop.half      // (looking up, not from higher up: that would show where the sheets end)
        }
        return v
    }
    /// whether this is the screen with the mascot
    private var main: Bool { CamView.screensX == 0 && CamView.screensY == 0 }
    /// How far along the box this screen looks (art units): the one beside the main screen begins where that ends.
    private func slide(_ b: Built, _ v: View) -> Float {
        if main || !b.valley.wide { return 0 }
        let x = CamView.screensX, way: Float = (x != 0 ? x : CamView.screensY) < 0 ? -1 : 1
        return way * max(abs(x) * 2 * v.wide.x, max(1, shared.world.desk.aspect) + v.wide.x)
    }
    private func fill(_ b: Built, _ v: View, _ phase: Phase) {
        let w = shared.world, T = PaperStop.half, sheets = PaperSheet.depth
        let u = (b.values.contents() + slot * PaperU.count * 16).bindMemory(to: V4.self, capacity: PaperU.count)
        let tall = v.wide.y > 1.1, above = 0.5 + v.middle + v.wide.y       // (where the threads come from: out of sight)
        u[PaperU.view] = V4(T, Float(sheets.count), 0.013, t)
        // coming in, the eye still looks up: the light slices reach as high as it sees, or their last row would run up the sky in bands
        var rise: Float = 0
        if case .arriving = phase { rise = max(0, (v.target.y - v.eye.y) / (v.eye.z - v.target.z) / T - v.middle) + 0.1 * max(0, -v.eye.z) }
        let hand = b.valley.hand, slide = slide(b, v), reach = max(2.02, v.wide.x * 1.137), ring: Float = b.valley.wide ? PaperValley.ring : 1e5
        u[PaperU.region] = V4(0, v.middle + rise * 0.5, reach, (tall ? v.wide.y * 1.1 : 1.12) + rise * 0.5)
        let lampZ: Float = 16
        u[PaperU.lamp] = v4(lamp * (lampZ * T), lampZ, 0.75)
        // what hangs into the top corners does so on a tall screen too
        let corner = tall ? V2(1.78 - v.wide.x, v.middle + v.wide.y - 1) : V2(), top = v.middle + v.wide.y + 2 * rise + 0.1
        // which way the shadows fall: away from the lamp; left alone it comes from the upper left and wanders
        let own = 1 - follow
        turn = V2(lamp.x * 1.05 + own * (-0.45 + 0.50 * sinf(t * 0.047)), 0.42 + lamp.y * 0.85)
        u[PaperU.key] = v4(turn, 0, 0)
        // coming in, the box is still dark blue, only its stars show, and the lamp warms up; at the end it is turned down until
        // only the windows are lit, then those go out
        var lampK: Float = 1, windowK: Float = 1, dark: Float = 0, haze: Float = 1      // (the mist gathers last)
        switch phase {
        case .idle: break
        case let .arriving(a): haze = smooth(0.62, 0.95, a); dark = 1 - smooth(0.26, 0.78, a); lampK = mixf(0.14, 1, smooth(0.24, 0.85, a)); windowK = smooth(0.55, 0.9, a)
        case let .leaving(l): lampK = powf(1 - smooth(0.03, 0.42, l), 1.6); windowK = 1 - smooth(0.42, 0.57, l)
        }
        lit = smooth(0, 0.5, lampK + windowK)
        starK = mixf(w.night, 1.25, dark) * min(1, lampK * 2)
        u[PaperU.here] = V4(slide, ring, hand, starK)
        // the clock mixes six looks
        // (green and red would mix to grey: the way from one to the other leads through honey, in the morning through apricot)
        let gold = smooth(0, 1, 12 * w.day * w.dusk), low = w.dusk * (1 - gold), dawn = w.morning ? low : 0, dusk = low - dawn, on = 1 - dark
        let mix = [(PaperStop.day, w.day * on * (1 - gold)), (w.morning ? PaperStop.early : PaperStop.honey, gold * on), (PaperStop.dusk, dusk * on), (PaperStop.dawn, dawn * on), (PaperStop.night, w.night * on + dark)].filter { $0.1 > 0.001 }
        let wet: Float = b.valley.visit.wet > 0.5 ? 1 : 0
        /// under rain everything is a little greyer and darker
        func damp(_ c: V3) -> V3 { let l = simd_dot(c, V3(0.25, 0.65, 0.10)); return c + (V3(0.90, 1.0, 1.10) * l * 0.80 - c) * 0.42 * wet }
        for i in 0..<PaperKind.count {
            var p = V3(), g = V3()
            for (l, k) in mix { p += l.paper[i] * k; g += l.glow[i] * k }
            let own = i == PaperKind.windows.rawValue || i == PaperKind.lanternGlow.rawValue || i == PaperKind.lantern.rawValue
            u[PaperU.paper + i] = v4(own ? p : damp(p), i == 0 ? PaperStop.seatZ : i == 1 ? sky().y : 1 + 1.3 * w.night); u[PaperU.glow + i] = v4(own ? g * windowK : damp(g) * lampK, 0)
            u[PaperU.stuff + i] = V4(1, 0, 0, 0)
        }
        var lampC = V3(), key = V3(), amb = V3(), warm = V3()
        for (l, k) in mix { lampC += l.lamp * k; key += l.key * k; amb += l.amb * k; warm += l.warm * k }
        lampC = damp(lampC) * lampK; key *= lampK * (1 - 0.15 * wet); amb *= lampK; warm *= windowK * (1 + 0.5 * wet)
        u[PaperU.lampCol] = v4(lampC, 7.5); u[PaperU.keyCol] = v4(key, lampK); u[PaperU.amb] = v4(amb, shownSky().x - slide)
        u[PaperU.info] = V4(Float(PaperSheet.behindLamp), Float(min(w.desk.windows.count, 12)), w.desk.aspect, 3.5)
        u[PaperU.seat] = v4(V2(PaperValley.seat.x * hand, PaperValley.seat.y - 1.6 * up[PaperSheet.ledge.rawValue]), PaperStop.big / (PaperStop.sitsAt * T), main ? 1 - w.perch.away : 0)      // it sits on one screen only
        u[PaperU.sits] = V4(1, 0, -PaperValley.seat.y * T, 0)
        for i in 0..<sheets.count { u[PaperU.sheet + i] = V4(sheets[i], 1 / (sheets[i] * T), i > 9 ? 0.25 : 0.08, 0) }
        u[PaperU.sheet + PaperSheet.close] = V4(7.7, 1 / (7.7 * T), 0.08, 0)
        func stuff(_ k: PaperKind, _ x: Float, _ y: Float, _ z: Float, _ w: Float) { u[PaperU.stuff + k.rawValue] = V4(x, y, z, w) }
        let lit = min(1.1, w.night + w.dusk * 0.75 + 0.10 + 0.45 * wet * w.day)
        stuff(.windows, 1, 0, 0.9 * lit, 1); stuff(.lanternGlow, 1, 0, 1.25 * lit, 1)
        stuff(.mist, haze * min(0.85, 0.34 + 0.25 * dawn + 0.35 * wet + 0.3 * w.season.mist), 1, 0, 0)
        stuff(.sun, 1, 0, 0.55 * (1 - w.night) + 0.1, 1); stuff(.moon, 1, 0, 0.55 * w.night + 0.05, 1); stuff(.moonDark, 0.9, 0, 0.05, 1)
        stuff(.glitter, 1, 0, 0.85, 2); stuff(.star, 1, 0, 0.12 + 0.3 * w.night, 1); stuff(.lantern, 1, 0, 0.16 * lit, 1)
        // where every piece stands on this screen, the short way round the ring; what is out of sight is left out
        let parts = (b.parts.contents() + slot * b.partsLen).bindMemory(to: PaperPartU.self, capacity: b.valley.parts.count)
        for s in lines.indices { lines[s].removeAll(keepingCapacity: true) }
        func across(_ x: Float) -> Float { let d = x * hand - slide; return -slide - ring * (d / ring).rounded() }
        let facing = boat().facing
        for i in b.valley.parts.indices {
            let x = b.valley.parts[i], s = spots[i], c = b.cuts[x.cut], r = x.sheet.rawValue
            aside[i] = x.on >= 0 ? aside[x.on] : across(s.at.x)
            if x.frame && tall && x.on < 0 && abs(x.at.x) < 2 { aside[i] += v.aside + corner.x * (x.at.x * hand < 0 ? 1 : -1) }
            let lifted = x.frame ? corner.y : 0
            func here(_ p: V2) -> V2 { V2(p.x * hand + aside[i], p.y + lifted) }
            func thread(_ s0: Int, _ from: V2, _ to: V2, _ bright: Float = 0.6, _ z: Float = 0) {
                let a = here(from), b = here(to)
                lines[s0].append(PaperLineU(from: V4(a.x, a.y, s.z + z, 1.7), to: V4(b.x, b.y, 0, bright)))
            }
            var wide: Float = (x.flip ? -1 : 1) * hand, size = x.size, at = here(s.at)
            if case .boat = x.move { wide *= facing }
            if x.on >= 0, case .boat = b.valley.parts[x.on].move { wide *= facing }
            switch x.move {
            case .sun: if w.night > 0.98 || wet > 0 { size = 0 }
            case .moon: wide = 1; if w.night < 0.02 || wet > 0 { size = 0 }      // (the real moon is never the other way round)
            case .bird: if abs(s.at.x) > birdsFar - 0.1 || wet > 0 { size = 0 }
            case .plane: if at.y > 50 { size = 0 }
            case .whale: if away[1] { size = 0 }
            default: break
            }
            if x.high && !tall { size = 0 }
            seen[i] = size > 0 && abs(at.x) - c.radius * size < reach + 0.1 && (at.y - c.radius * size < top || c.last < 1e6)
            if seen[i] {
                let p = s.at
                switch x.move {
                case let .hang(l):
                    let pin = V2(x.at.x, x.at.y + l + 1.7 * up[r]), end = p + paperTurn(V2(0, x.knob + 0.012 * x.size), s.angle), more = max(0, above - pin.y) / max(0.1, pin.y - end.y)      // on past the pin in a straight line
                    // (a lantern hangs before the leaves of its own sheet: its thread is drawn after their edges, with the next sheet)
                    thread(x.paper == PaperKind.lantern.rawValue ? r - 1 : r, pin + (pin - end) * more, end)
                case .slide where x.paper == PaperKind.cloud.rawValue: for q in [-c.reach * 0.45, c.reach * 0.45] { thread(r, V2(p.x + q, above), p + V2(q, 0.03), 0.45) }
                case .sun: thread(r, V2(p.x, above), p + V2(0, 0.13))
                case .moon: if x.paper == PaperKind.moon.rawValue { thread(r, V2(p.x, above), p + V2(0, 0.103)) }
                case let .whale(k): if k == 0 || k == 3 || k == 6 { let q = p + paperTurn(V2(k == 0 ? -0.18 : -0.05, k == 0 ? 0.10 : 0.12 - 0.012 * Float(k)) * PaperValley.whaleLong, s.angle); thread(r, V2(q.x, above), q, 0.5, 0.01) }
                case let .bird(_, k): if k == 0 { thread(r, V2(p.x, above), p + V2(0, 0.01), 0.4) }
                default: break
                }
            }
            at.y += size == 0 ? 90 : 0
            let a = x.move.isMoon ? s.angle : s.angle * hand
            parts[i] = PaperPartU(at: v4(at, s.z, max(size, 0.0001)), turn: V4(cosf(a), sinf(a), wide, Float(i) * 0.37),
                                  pin: v4(c.pin, Float(c.page), c.perUnit), look: V4(Float(x.lit < 0 ? x.sheet.rawValue : x.lit), Float(x.paper), x.solid, x.tone),
                                  page: V4(c.last, Float(x.casts < 0 ? x.sheet.rawValue : x.casts), 0, 0))
        }
        // the cells of what can be seen, in as few pieces as makes sense
        func runs(_ list: [Cells]) -> [Range<Int>] {
            var out: [Range<Int>] = []
            for (p, r) in list where seen[p] && !r.isEmpty {
                if let l = out.last, r.lowerBound - l.upperBound < 60 { out[out.count - 1] = l.lowerBound..<r.upperBound } else { out.append(r) }
            }
            return out
        }
        solidRuns = runs(b.solid)
        for s in b.edges.indices { edgeRuns[s] = runs(b.edges[s]) }

        // the lights, those near this screen
        var n = 0
        for l in b.valley.lights where n < 16 {
            var at = l.at
            if l.on >= 0 { let o = spots[l.on]; at = o.at + paperTurn(l.at, o.angle) } else { at.y -= 1.6 * up[PaperSheet.village.rawValue] }
            at.x = at.x * hand + (l.on >= 0 ? aside[l.on] : across(at.x))
            guard abs(at.x) < reach + 0.4 else { continue }
            u[PaperU.lights + n] = v4(at * (l.z * T), l.z, l.power)
            n += 1
        }
        u[PaperU.warm] = v4(warm, Float(n))

        let out = (b.lines.contents() + slot * b.linesLen).bindMemory(to: PaperLineU.self, capacity: PaperStop.maxLines)
        threads.removeAll(keepingCapacity: true)
        n = 0
        for s in (0..<sheets.count).reversed() where !lines[s].isEmpty {
            let from = n
            for l in lines[s] where n < PaperStop.maxLines { out[n] = l; n += 1 }
            threads.append((s, from..<n))
        }
    }

    private func textures() {
        guard cover == nil else { return }
        let n = PaperSheet.depth.count + 1
        func made(_ w: Int, _ h: Int, _ f: MTLPixelFormat, _ use: MTLTextureUsage, _ levels: Int) -> MTLTexture {
            let d = MTLTextureDescriptor()
            d.textureType = .type2DArray; d.pixelFormat = f; d.width = w; d.height = h; d.arrayLength = n; d.mipmapLevelCount = levels
            d.usage = use; d.storageMode = .private
            return gpu.device.makeTexture(descriptor: d)!
        }
        let c = made(640, 360, .r8Unorm, [.renderTarget, .shaderRead, .shaderWrite, .pixelFormatView], 7)
        cover = c
        light = made(448, 252, .rgba16Float, [.shaderRead, .shaderWrite], 1)
        coverViews = (0..<7).map { c.makeTextureView(pixelFormat: .r8Unorm, textureType: .type2DArray, levels: $0..<($0 + 1), slices: 0..<n)! }
    }

    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        guard ready() else { return }
        // a screen that looks further than was made for this visit: made now if nothing of it has been seen, otherwise on the next visit
        if !shown, let v = here?.valley, !v.wide, !main || size.x / size.y > 1.85 { make(v.visit, wide: true); guard ready() else { return } }
        shown = true
        guard let b = here, let lace = press.lace else { return }
        textures()
        guard let cover, let light else { return }
        slot = (slot + 1) % PaperStop.slots
        arrange(b.valley, phase)
        fill(b, view(size, phase), phase)
        let n = PaperSheet.depth.count + 1, values = slot * PaperU.count * 16
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = cover
        rp.colorAttachments[0].loadAction = .clear
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        rp.colorAttachments[0].storeAction = .store
        rp.renderTargetArrayLength = n
        if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
            e.setVertexBuffer(b.parts, offset: slot * b.partsLen, index: 0)
            e.setVertexBuffer(b.values, offset: values, index: 2)
            e.setFragmentTexture(lace, index: 0)
            for (pso, cells, all) in [(shadeWholePSO, b.whole, [solidRuns]), (shadePSO, b.edge, edgeRuns)] {
                e.setRenderPipelineState(pso)
                e.setVertexBuffer(cells, offset: 0, index: 1)
                for r in all.joined() { e.drawPrimitives(type: .triangle, vertexStart: r.lowerBound * 6, vertexCount: r.count * 6) }
            }
            e.endEncoding()
        }
        guard let e = cmd.makeComputeCommandEncoder() else { return }
        e.setComputePipelineState(softenPSO)
        for l in 1..<7 {
            e.setTexture(coverViews[l - 1], index: 0); e.setTexture(coverViews[l], index: 1)
            e.dispatchThreads(MTLSize(width: coverViews[l].width, height: coverViews[l].height, depth: n), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
        e.setComputePipelineState(lightPSO)
        shared.stir.bind(e)
        e.setTexture(cover, index: 0); e.setTexture(light, index: 1)
        e.setBuffer(b.values, offset: values, index: 2)
        e.dispatchThreads(MTLSize(width: light.width, height: light.height, depth: n), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        e.endEncoding()
    }

    /// the mascot on the leaf over the edge: how far from the eye (just before the leaf), how big, and which way it looks: over the river
    private static let sitsAt: Float = 4.13, big: Float = 0.412, turned: Float = 0.44
    private func mascot(_ e: MTLRenderCommandEncoder, _ b: Built, _ v: View, _ u: UnsafeMutablePointer<V4>, _ cam: inout Cam) {
        let T = PaperStop.half
        var pose = Pose()
        pose.scale = PaperStop.big
        pose.pos = V3(PaperValley.seat.x * hand, PaperValley.seat.y - 1.6 * up[PaperSheet.ledge.rawValue], 0) * (PaperStop.sitsAt * T) - V3(0, 0, PaperStop.sitsAt)
        pose.yaw = PaperStop.turned * hand
        pose.open = eyeOpen(t)
        pose.fade = lit
        pose.look = V2(0.3 * sinf(t * 0.13), 0.1 + 0.1 * sinf(t * 0.21))
        let lampAt = V3(u[PaperU.lamp].x, u[PaperU.lamp].y, -u[PaperU.lamp].z), lampC = V3(u[PaperU.lampCol].x, u[PaperU.lampCol].y, u[PaperU.lampCol].z)
        let warm = V3(u[PaperU.warm].x, u[PaperU.warm].y, u[PaperU.warm].z) * (b.valley.lanterns ? 0.16 : 0.07)      // a little from the lanterns and windows
        let key = V3(u[PaperU.keyCol].x, u[PaperU.keyCol].y, u[PaperU.keyCol].z), amb = V3(u[PaperU.amb].x, u[PaperU.amb].y, u[PaperU.amb].z)
        var rig = LightRig(keyDir: v4(simd_normalize(V3(turn.x * 0.55, 0.30 + turn.y * 0.35, 0.80)), 0), keyCol: v4(key * 0.95 + warm, 0), rimDir: v4(simd_normalize(lampAt - pose.pos), 0), rimCol: v4(lampC * 0.6, 0),
                           ambTop: v4(amb * 0.5, 0), ambBot: v4(amb * 0.16, 0), fog: V4(0, 0, 0, 0))
        pose = shared.activity(pose, plan: plan, t: t)
        pose.open *= smooth(0.10, 0.65, u[PaperU.keyCol].w)      // it falls asleep as the lamp goes down, and wakes with it
        pose = shared.lively(pose, cam: cam)
        if pose.placed == nil { let (a, k) = plan.at(t); Stance.sitting(&pose, t: t, reach: 0.45, rise: -0.012, awake: (a == .nap ? 1 - k : 1) * smooth(0.3, 0.7, u[PaperU.keyCol].w)) }
        u[PaperU.sits].x = cosf(pose.yaw); u[PaperU.sits].y = sinf(pose.yaw)      // its shadow lies the way it sits right now
        shared.drawMascot(e, cam: &cam, pose: pose, rig: &rig)
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        guard let b = here, let pages = press.pages, let tones = press.tones, let light else { return }
        let v = view(size, phase)
        var cam = Cam()
        cam.setup(eye: v.eye, target: v.target, fovy: v.fovy, size: size, time: t, near: 0.05, far: 60)
        let u = (b.values.contents() + slot * PaperU.count * 16).bindMemory(to: V4.self, capacity: PaperU.count)

        if main { mascot(e, b, v, u, &cam) }

        // ---- the paper
        let values = slot * PaperU.count * 16
        e.setCullMode(.none)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBuffer(b.values, offset: values, index: 2)
        e.setFragmentBuffer(b.values, offset: values, index: 2)
        e.setFragmentTexture(pages, index: 0); e.setFragmentTexture(light, index: 1)
        e.setFragmentTexture(press.grain, index: 2); e.setFragmentTexture(tones, index: 3)
        e.setRenderPipelineState(wholePSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBuffer(b.parts, offset: slot * b.partsLen, index: 0)
        e.setVertexBuffer(b.whole, offset: 0, index: 3)
        for r in solidRuns { e.drawPrimitives(type: .triangle, vertexStart: r.lowerBound * 6, vertexCount: r.count * 6) }
        e.setDepthStencilState(gpu.depthRead)
        if starK > 0.01 {
            e.setRenderPipelineState(starPSO)
            e.setVertexBuffer(b.stars, offset: 0, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: b.starCount)
        }
        func fall(_ s: Int) {      // what falls just in front of a sheet
            guard s >= 0, let k = b.falling, !b.fallen[s].isEmpty else { return }
            let snow = b.valley.visit.snowing
            e.setRenderPipelineState(snow ? flakePSO : rainPSO)
            e.setVertexBuffer(k, offset: 0, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: snow ? 4 : 18, instanceCount: b.fallen[s].count, baseInstance: b.fallen[s].lowerBound)
        }
        for s in (0..<b.edges.count).reversed() {
            if let l = threads.first(where: { $0.sheet == s }) {
                e.setRenderPipelineState(linePSO)
                e.setVertexBuffer(b.lines, offset: slot * b.linesLen, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: l.range.count, baseInstance: l.range.lowerBound)
            }
            if s < b.edges.count - 1 { fall(s) }
            guard !edgeRuns[s].isEmpty else { continue }
            e.setRenderPipelineState(edgePSO)
            e.setVertexBuffer(b.parts, offset: slot * b.partsLen, index: 0)
            e.setVertexBuffer(b.edge, offset: 0, index: 3)
            for r in edgeRuns[s] { e.drawPrimitives(type: .triangle, vertexStart: r.lowerBound * 6, vertexCount: r.count * 6) }
        }
    }
}
