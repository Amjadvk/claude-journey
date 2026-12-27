// Clawper — Clockwork. Inside a mechanical watch that shows the real time.
import Metal
import simd

/// Matches clock_U in 85_clock.metal.
private struct ClockU {
    var clip = matrix_identity_float4x4      // watch → screen
    var eye = V4()                           // the camera in the watch's frame, w time
    var info = V4()                          // x the hairspring's turn, y glow of the luminous paint, z how much night it is, w size of a pixel at distance 1
    var sky = V4(), lamp = V4(), fill = V4() // light on the studio: from its side windows, from its lamp, always; fill.w size of the enamel's stars
    var turn = matrix_identity_float3x3      // the studio as it lies while the watch is tilted
    var seat = V4()                          // the middle of the mascot's body, w 1 while it sits there
    var body = V4()                          // half its width and depth, its height, and how high its middle is
    var sit = V4()                           // xy the way its width runs, zw how far its shadow falls for each unit of height
    var window = ClockLight(), second = ClockLight()
    var ring = V4()                          // xy how far the two gongs swing out, z how far the view has sunk into the enamel's night
    var bug = V4()                           // the ladybird's middle, w its half length (0: not there)
}
/// A soft rectangle of light in the room.
private struct ClockLight {
    var at = V4()                            // its middle
    var u = V4(), v = V4()                   // half its width and height; w: 1 / length²
    var away = V4()                          // the way it faces, from the watch outwards
    var col = V4()                           // w its kind (ClockPane)
    init() {}
    init(at p: V3, facing: V3, _ hw: Float, _ hh: Float, _ c: V3, _ kind: ClockPane = .plain) {
        let r = simd_normalize(simd_cross(facing, V3(0, 0, 1)))
        at = V4(p, 0); u = V4(r * hw, 1 / (hw * hw)); v = V4(simd_cross(r, facing) * hh, 1 / (hh * hh))
        away = V4(facing, 0); col = V4(c, kind.rawValue)
    }
}
/// How the big window is divided (clock_window).
private enum ClockPane: Float { case plain, bars, blinds, round }
/// What a surface throws back and how it was worked (clock_Metal), in the order of ClockMat.
private struct ClockMetal {
    var col: V4, how: V4
    enum Finish: Float { case polished, stripes, straight, perlage, turned, snail }
    init(_ r: Float, _ g: Float, _ b: Float, _ f: Finish, along: Float, across: Float, depth: Float = 0) {
        col = V4(r, g, b, f.rawValue); how = V4(along, across, depth, 0)
    }
    init(_ r: Float, _ g: Float, _ b: Float, rough: Float) { self.init(r, g, b, .polished, along: rough, across: rough) }
    static let all: [ClockMetal] = [
        ClockMetal(0.62, 0.62, 0.64, rough: 0.035),                                              // steelPolish
        ClockMetal(0.60, 0.60, 0.61, .stripes, along: 0.05, across: 0.20, depth: 0.05),          // stripes
        ClockMetal(0.54, 0.54, 0.56, .straight, along: 0.08, across: 0.24, depth: 0.05),         // satin
        ClockMetal(0.40, 0.375, 0.345, .perlage, along: 0.17, across: 0.26),                     // perlage
        ClockMetal(0.86, 0.60, 0.27, .turned, along: 0.06, across: 0.19, depth: 0.05),           // brass
        ClockMetal(0.88, 0.63, 0.30, rough: 0.05),                                               // brassPolish
        ClockMetal(0.60, 0.60, 0.62, .snail, along: 0.05, across: 0.20, depth: 0.05),            // snail
        ClockMetal(1.00, 0.72, 0.34, rough: 0.05),                                               // gold
        ClockMetal(0.050, 0.125, 0.50, rough: 0.05),                                             // blued
        ClockMetal(0.075, 0.03, 0.04, rough: 0.025),                                             // ruby
        ClockMetal(0.045, 0.05, 0.06, rough: 0.03),                                              // enamel
        ClockMetal(1.00, 0.78, 0.42, rough: 0.16),                                               // moon
        ClockMetal(0.04, 0.04, 0.04, rough: 0.5),                                                // lume
        ClockMetal(0.040, 0.050, 0.075, .turned, along: 0.09, across: 0.26, depth: 0.05),        // ring
        ClockMetal(0.02, 0.02, 0.02, rough: 0.4),                                                // dark
        ClockMetal(0.16, 0.24, 0.55, rough: 0.10),                                               // spring
        ClockMetal(0.045, 0.10, 0.40, .turned, along: 0.06, across: 0.20, depth: 0.04),          // bluedSatin
        ClockMetal(0.98, 0.70, 0.34, .turned, along: 0.07, across: 0.20, depth: 0.05),           // goldSatin
        ClockMetal(0.04, 0.04, 0.04, rough: 0.5),                                                // print
        ClockMetal(0.04, 0.04, 0.04, rough: 0.3),                                                // bench
        ClockMetal(0.90, 0.65, 0.32, rough: 0.06),                                               // brassEdge
        ClockMetal(0.60, 0.60, 0.62, rough: 0.02),                                               // blackPolish
        ClockMetal(0.62, 0.60, 0.60, rough: 0.05),                                               // gong
        ClockMetal(0.20, 0.19, 0.19, .turned, along: 0.09, across: 0.26, depth: 0.04),           // floor
        ClockMetal(0.56, 0.56, 0.58, .turned, along: 0.05, across: 0.17, depth: 0.035),          // caseTop
        ClockMetal(0.82, 0.80, 0.76, .snail, along: 0.09, across: 0.24, depth: 0.05),            // silver
        ClockMetal(0.05, 0.05, 0.05, rough: 0.06),                                               // bugRed
        ClockMetal(0.045, 0.045, 0.05, rough: 0.10),                                             // bugBlack
        ClockMetal(0.06, 0.06, 0.07, rough: 0.12),                                               // bugWing
        ClockMetal(1.00, 0.72, 0.34, rough: 0.05),                                               // star
        ClockMetal(0.05, 0.05, 0.055, rough: 0.03),                                              // glass
        ClockMetal(0.055, 0.055, 0.06, rough: 0.16),                                             // blackLacquer
    ]
    /// The same movement was made in a few finishes: the bridges, their brushed parts, and the ring round the dial.
    static func finish(_ k: Int) -> [ClockMetal] {
        var m = all
        func paint(_ what: ClockMat, _ r: Float, _ g: Float, _ b: Float) { m[what.rawValue].col = V4(r, g, b, m[what.rawValue].col.w) }
        switch k {
        case 1:         // grey ruthenium, a black ring
            paint(.stripes, 0.28, 0.285, 0.305); paint(.satin, 0.46, 0.465, 0.48); paint(.ring, 0.030, 0.031, 0.034); paint(.perlage, 0.36, 0.35, 0.34)
        case 2:         // rhodium, a dark green ring
            paint(.ring, 0.020, 0.052, 0.042)
        case 3:         // pale champagne, a deep brown ring
            paint(.stripes, 0.70, 0.60, 0.46); paint(.satin, 0.60, 0.53, 0.42); paint(.ring, 0.062, 0.040, 0.030); paint(.perlage, 0.34, 0.33, 0.33)
        default: break  // rhodium, a midnight blue ring
        }
        return m
    }
}
/// What is different on this visit: which finish the watch has, how it lies, and the room it lies in.
private struct ClockLook {
    var finish = 0
    /// where the window's reflection rests when nobody touches the watch
    var rest = V2(-1.6, 2.6)
    var pane = ClockPane.bars, wide: Float = 1, tall: Float = 1
    /// the lamp stands on the right (1) or on the left (-1), and how bright it is
    var side: Float = 1, lamp: Float = 1
    var yaw: Float = 0, near: Float = 1
    init() {}
    init(_ v: Visit) {
        let r = v.r(20)
        finish = r < 0.40 ? 0 : r < 0.62 ? 1 : r < 0.84 ? 2 : 3
        rest = V2(-1.6 + (v.r(21) - 0.5) * 7, 2.6 + (v.r(22) - 0.5) * 3)
        pane = [.bars, .blinds, .round, .bars][v.pick(23, 4)]
        wide = 0.75 + 0.5 * v.r(24); tall = 0.8 + 0.4 * v.r(25)
        side = v.r(26) < 0.55 ? 1 : -1; lamp = 0.6 + 0.8 * v.r(27)
        yaw = (v.r(28) - 0.5) * 0.15; near = 0.94 + 0.10 * v.r(29)
    }
}

final class ClockStop: Stop {
    let name = "Clockwork"
    let arrives = Channel.dark
    let leaves = Channel.sky
    /// how far away the mascot is; the moon's disc, while the view sinks into it
    private(set) var pivot: Float = 28
    private let gpu: GPU
    private let shared: SharedObjects
    private let metalPSO, meltPSO, bugPSO, bgPSO, skyPSO, dustPSO, mapPSO, deskPSO, shadePSO: MTLRenderPipelineState
    private let shrinkPSO: MTLComputePipelineState
    private let vb, ib, bugVB, bugIB: MTLBuffer
    private var mats: MTLBuffer
    private var look = ClockLook()
    private let count, all, bugCount: Int
    private let dust: Int
    private let room, brush, above, spots, desk, moon: MTLTexture
    private var deskDrawn = false
    private let aboveLevels: [MTLTexture]
    private var t: Float = 30
    private var plan = ActivityPlan()
    /// seconds since local midnight, as the watch shows them: runs evenly and is drawn to the real time
    private var clock: Double = -1, realBefore: Double = -1
    /// where on the bridges the window's reflection lies, and how fast it moves there
    private var pool = V3(-2.5, 3, 2), poolVel = V3()
    private var camNow = Cam()

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        metalPSO = try gpu.pso("clock_vs", "clock_fs")
        meltPSO = try gpu.pso("clock_vs", "clock_melt_fs")
        bugPSO = try gpu.pso("clock_bug_vs", "clock_fs")
        shadePSO = try gpu.pso("mascot_vs", "clock_shade_fs", blend: .over)
        skyPSO = try gpu.pso("fsq_vs", "clock_sky_fs", blend: .additive)
        dustPSO = try gpu.pso("clock_dust_vs", "clock_dust_fs", blend: .additive)
        bgPSO = try gpu.pso("fsq_vs", "clock_bg_fs")
        let md = MTLRenderPipelineDescriptor()
        md.vertexFunction = gpu.lib.makeFunction(name: "clock_map_vs"); md.fragmentFunction = gpu.lib.makeFunction(name: "clock_map_fs")
        let mc = md.colorAttachments[0]!
        mc.pixelFormat = .rgba8Unorm
        mc.isBlendingEnabled = true
        mc.rgbBlendOperation = .max; mc.alphaBlendOperation = .max      // each layer keeps its own channel
        mapPSO = try gpu.device.makeRenderPipelineState(descriptor: md)
        md.vertexFunction = gpu.lib.makeFunction(name: "clock_desk_map_vs"); md.fragmentFunction = gpu.lib.makeFunction(name: "clock_desk_map_fs")
        mc.pixelFormat = .r8Unorm
        deskPSO = try gpu.device.makeRenderPipelineState(descriptor: md)
        let dd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: 2048, height: 2048, mipmapped: true)
        dd.usage = [.renderTarget, .shaderRead]; dd.storageMode = .private
        desk = gpu.device.makeTexture(descriptor: dd)!
        shrinkPSO = try gpu.device.makeComputePipelineState(function: gpu.lib.makeFunction(name: "clock_map_shrink")!)
        let m = ClockWorks.build()
        vb = gpu.buf(m.v); ib = gpu.buf(m.idx); count = m.watch; all = m.idx.count
        mats = gpu.buf(ClockMetal.all)
        let b = ClockWorks.ladybird()
        bugVB = gpu.buf(b.v); bugIB = gpu.buf(b.idx); bugCount = b.idx.count
        dust = quality == .low ? 50 : 110
        room = try ClockStop.bakeRoom(gpu)
        brush = ClockStop.makeBrush(gpu)
        spots = try ClockStop.bake(gpu, "clock spots", "clock_spots_bake")
        moon = try ClockStop.bake(gpu, "clock moon", "clock_moon_bake")
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1024, height: 1024, mipmapped: true)
        d.mipmapLevelCount = 8
        d.usage = [.renderTarget, .shaderRead, .shaderWrite, .pixelFormatView]
        d.storageMode = .private
        let map = gpu.device.makeTexture(descriptor: d)!
        above = map
        aboveLevels = (0..<8).map { map.makeTextureView(pixelFormat: .rgba8Unorm, textureType: .type2D, levels: $0..<($0 + 1), slices: 0..<1)! }
    }

    /// The studio the metal mirrors, a blurrier one on each level.
    private static func bakeRoom(_ gpu: GPU) throws -> MTLTexture {
        let d = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: 256, mipmapped: true)
        d.mipmapLevelCount = 7
        d.usage = [.shaderRead, .shaderWrite, .pixelFormatView]
        d.storageMode = .private
        let cube = gpu.device.makeTexture(descriptor: d)!
        let pso = try gpu.device.makeComputePipelineState(function: gpu.lib.makeFunction(name: "clock_room_bake")!)
        // (the sharpest copy a face at a time)
        gpu.once("clock room", pieces: 12) { cmd, i in
            guard let e = cmd.makeComputeCommandEncoder() else { return }
            let k = max(0, i - 5)
            e.setComputePipelineState(pso)
            var rough = Float(1 << k) / 50
            e.setTexture(cube.makeTextureView(pixelFormat: .rgba16Float, textureType: .type2DArray, levels: k..<(k + 1), slices: 0..<6), index: 0)
            e.setBytes(&rough, length: 4, index: 0)
            GPU.slice(e, from: SIMD3(0, 0, UInt32(k == 0 ? i : 0)), MTLSize(width: 256 >> k, height: 256 >> k, depth: k == 0 ? 1 : 6),
                      group: MTLSize(width: min(8, 256 >> k), height: min(8, 256 >> k), depth: 1))
            e.endEncoding()
        }
        return cube
    }

    /// Something worked into the metal, drawn once by the kernel `how`. A repeating piece of perlage: the slope of the metal (xy) and which way
    /// its scratches run (zw, as twice the angle, so that the smaller copies blend into plain satin). The moon's face: its slope and its seas.
    private static func bake(_ gpu: GPU, _ what: String, _ how: String) throws -> MTLTexture {
        let n = 1024
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Snorm, width: n, height: n, mipmapped: true)
        d.usage = [.shaderRead, .shaderWrite, .renderTarget]
        d.storageMode = .private
        let tex = gpu.device.makeTexture(descriptor: d)!
        let pso = try gpu.device.makeComputePipelineState(function: gpu.lib.makeFunction(name: how)!)
        gpu.once(what, pieces: 4) { cmd, k in
            guard let e = cmd.makeComputeCommandEncoder() else { return }
            e.setComputePipelineState(pso)
            e.setTexture(tex, index: 0)
            GPU.slice(e, from: SIMD3(0, UInt32(n / 4 * k), 0), MTLSize(width: n, height: n / 4, depth: 1), group: MTLSize(width: 16, height: 16, depth: 1))
            e.endEncoding()
            if k == 3, let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: tex); b.endEncoding() }
        }
        return tex
    }

    /// Fine scratches: u runs along them, v across; the middle is 0.5. It repeats both ways.
    private static func makeBrush(_ gpu: GPU) -> MTLTexture {
        let n = 512
        var px = [Float](repeating: 0, count: n * n)
        // layers of strokes: how many rows one is wide, how many lie along the texture, how deep
        for (wide, parts, deep) in [(1, 3, 0.5), (1, 7, 0.3), (3, 2, 0.5), (9, 2, 0.35)] as [(Int, Int, Float)] {
            for j in 0..<n {
                let r0 = Int32(j / wide), f = wide == 1 ? 0 : Float(j % wide) / Float(wide), last = Int32((n - 1) / wide + 1)
                func row(_ r: Int32) -> (Int) -> Float {
                    let rr = r % last, off = hash2i(rr, Int32(parts * 100 + wide))
                    let k = (0..<parts).map { hash2i(rr, Int32($0 + parts * 17 + wide * 131)) - 0.5 }
                    return { i in
                        let x = (Float(i) / Float(n) + off) * Float(parts), c = Int(x) % parts, u = x - x.rounded(.down)
                        return k[c] + (k[(c + 1) % parts] - k[c]) * u * u * (3 - 2 * u)
                    }
                }
                let a = row(r0), b = row(r0 + 1), s = f * f * (3 - 2 * f)
                for i in 0..<n { px[j * n + i] += deep * (a(i) * (1 - s) + b(i) * s) }
            }
        }
        let bytes = px.map { UInt8(max(0, min(255, 127.5 + $0 * 210))) }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r8Unorm, width: n, height: n, mipmapped: true)
        d.usage = .shaderRead
        d.storageMode = gpu.storage(.shared)
        let tex = gpu.device.makeTexture(descriptor: d)!
        tex.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: bytes, bytesPerRow: n)
        gpu.once("clock brush") { cmd, _ in if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: tex); b.endEncoding() } }
        return tex
    }

    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.nap, .hum, .curious])
        t = 30 + visit.r(1) * 600
        clock = -1
        look = ClockLook(visit)
        mats = gpu.buf(ClockMetal.finish(look.finish))
        pool = V3(look.rest, 2); poolVel = V3()
    }

    func step(dt: Float) {
        t += dt
        let real = shared.world.wallClock, late = real - clock
        // (in tests the wall clock stands still: then the watch runs on by itself)
        if real == realBefore { clock += Double(dt) } else if clock < 0 || abs(late) > 0.6 { clock = real } else { clock += Double(dt) * (1 + max(-0.02, min(0.02, late * 0.1))) }
        realBefore = real
        // the window's reflection follows the pointer like something heavy on oil: about two seconds behind it, and half as far
        let desk = shared.world.desk
        var aim = V3(look.rest.x + 1.6 * sinf(t * 0.05), look.rest.y + 0.9 * sinf(t * 0.037 + 1), 2)
        if desk.over > 0.001, camNow.viewport.x > 0 {
            let p = V4(desk.pointer.x * 2 - 1, 1 - desk.pointer.y * 2, 1, 1), h = camNow.invViewProj * p
            let eye = V3(camNow.camPos.x, camNow.camPos.y, camNow.camPos.z), o = local(eye), d = local(V3(h.x, h.y, h.z) / h.w - eye)
            let at = o + d * ((2 - o.z) / min(d.z, -1e-3))
            aim += (simd_clamp(at, V3(-10, -8, 2), V3(10, 11, 2)) - aim) * (0.5 * desk.over)
        }
        // a window dragged across the desk makes the loose parts tremble
        let drag = desk.windows.reduce(Float(0)) { max($0, $1.moving * min(1, simd_length($1.vel) * 1.5)) }
        shake += (drag - shake) * min(1, dt * (drag > shake ? 6 : 1.6))
        strikes()
        let n = max(1, Int((dt * 60).rounded(.up))), h = dt / Float(n)
        for _ in 0..<min(n, 30) { poolVel += ((aim - pool) * 1.44 - poolVel * 2.4) * h; pool += poolVel * h }
        turnParts()
    }

    // ------------------------------------------------------------------ the chime
    private var shake: Float = 0
    /// each hammer's turn and each gong's swing
    private var hammer = V2(), gong = V2()
    /// On the full hour (and as a moment) the two hammers strike three times: high, low.
    private func strikes() {
        hammer = V2(sinf(t * 31), sinf(t * 27 + 1)) * 0.045 * shake; gong = V2()
        let past = Float((clock + 0.5).truncatingRemainder(dividingBy: 3600))
        guard let at = past < 12 ? past : shared.world.moment("clock.chime", t: t, every: 700, lasts: 12, chance: 0.5, salt: 91).map({ $0 * 12 }) else { return }
        let end = 1 - smooth(10, 12, at)
        for k in 0..<2 { for n in 0..<3 {
            let s = at - (0.9 + Float(n) * 2.0 + Float(k) * 0.62)
            // drawn back, let go, and off again before it can damp the sound
            if s > -0.7 && s < 0 { hammer[k] += -0.30 * smooth(-0.7, -0.14, s) + 0.375 * powf(max(0, 1 + s / 0.10), 2) * (s > -0.10 ? 1 : 0) }
            if s >= 0 && s < 1.2 { hammer[k] += 0.075 * exp(-s * 9) * cosf(s * 15) }
            if s >= 0 { gong[k] += 0.052 * exp(-s * 0.62) * sinf(s * 2 * .pi * (k == 0 ? 4.6 : 3.7)) * end }
        } }
    }

    // ------------------------------------------------------------------ the ladybird
    /// It walks up the lower bridge, looks at the centre wheel turning under its nose, opens its wings and is off.
    private func ladybird() -> (model: M4, open: Float, beat: Float, stride: Float)? {
        guard let p = shared.world.moment("clock.ladybird", t: t, every: 520, lasts: 40, chance: 0.5, salt: 92) else { return nil }
        let s = p * 40
        func ground(_ s: Float) -> V2 {
            let k = s < 9 ? s / 9 * 0.46 : s < 11 ? 0.46 : 0.46 + 0.54 * smooth(11, 22, s)          // it stops once on the way
            return V2(-3.5 + 1.15 * k + 0.32 * sinf(k * 7), -8.2 + 4.95 * k)
        }
        let a = ground(max(0, s - 0.15)), b = ground(s + 0.15), d = b - a, q = ground(s)
        var yaw: Float = atan2f(-1.15 * 0.5 - 0.32 * 3.5 * cosf(3.22), 4.95)
        if simd_length(d) > 0.004 { yaw = atan2f(-d.x, d.y) }
        if s > 21 { yaw = mixf(yaw, -0.55 + 0.18 * sinf(s * 1.1), smooth(21, 24, s)) }
        let open = smooth(28.5, 29.6, s), f = max(0, s - 29.9)
        var at = V3(q, ClockWorks.bridgeZ)
        at += V3(-0.30 * f * f - 0.25 * sinf(f * 1.5) * f, 0.42 * f * f, 0.5 * f + 0.34 * f * f)
        let pitch = 0.5 * smooth(0, 0.8, f), roll = -0.35 * smooth(0.5, 2, f)
        let m = translation(at) * rotZ(yaw + 0.35 * smooth(0, 2, f)) * rotX(pitch) * rotY(roll) * scaling(V3(repeating: 0.40))
        return (m, open, f > 0 ? 1 : smooth(29.4, 29.9, s), simd_length(d) > 0.004 ? s : 0)
    }

    // ------------------------------------------------------------------ the watch in the world
    /// propped up on the bench: the far edge is higher
    private static let slope: Float = 18 * .pi / 180
    private static let axisY = V3(0, sinf(slope), -cosf(slope)), axisZ = V3(0, cosf(slope), sinf(slope))
    private static let toWorld = M4(columns: (V4(1, 0, 0, 0), V4(axisY, 0), V4(axisZ, 0), V4(0, 0, 0, 1)))
    private func world(_ p: V3) -> V3 { V3(p.x, 0, 0) + ClockStop.axisY * p.y + ClockStop.axisZ * p.z }
    private func local(_ w: V3) -> V3 { V3(w.x, simd_dot(w, ClockStop.axisY), simd_dot(w, ClockStop.axisZ)) }

    private func frame(_ aspect: Float, _ phase: Phase) -> (eye: V3, target: V3, fovy: Float, away: Float) {
        // (a tall screen looks further down on it, so that the watch fills it)
        let pitch: Float = (-34 - 16 * ClockStop.steeper(aspect)) * .pi / 180, yaw = look.yaw
        let f = dirFrom(yaw: yaw, pitch: pitch), right = simd_normalize(simd_cross(f, V3(0, 1, 0))), up = simd_cross(right, f)
        let high: Float = (aspect < 1.5 ? max(12.2, 15.0 / aspect) : 12.2) * look.near           // how much of the watch the picture's height shows
        let fovy: Float = aspect < 1.2 ? 0.7 : 0.45
        var dist = high / (2 * tanf(fovy / 2))
        var middle = world(V3(0, 0, 4)) + right * (-0.10 * aspect * high) + up * (0.02 * high)
        switch phase {
        case .idle: break
        case .arriving(let a): dist *= 1 + 0.10 * powf(1 - ease(a / 0.95), 2)
        case .leaving(let l):
            // down to the enamel beside the moon: the distance shrinks evenly, so it never seems to rush
            let k = ease(l / 0.56), near: Float = 0.42 / (2 * tanf(fovy / 2))
            let to = world(V3(ClockWorks.moon + clearSky, 1.53)), d = dist * powf(near / dist, k)
            let along = (dist - d) / (dist - near)
            middle += (to - middle) * along
            dist = d
        }
        return (middle - f * dist, middle, fovy, dist)
    }
    /// the emptiest place on the moon's disc tonight
    private var clearSky: V2 {
        let a = (0.5 - shared.world.moon) * .pi, moon = V2(-sinf(a), cosf(a)) * 1.28
        var best = V2(0, 1.45), room: Float = -1
        for k in 0...20 {
            let q = Float(k) / 20 * 1.5 - 0.75, p = V2(sinf(q), cosf(q)) * 1.5
            let r = min(simd_distance(p, moon), simd_distance(p, -moon), simd_distance(p, V2(-1.28, 0)) - 0.1, simd_distance(p, V2(1.28, 0)) - 0.1)
            if r > room { room = r; best = p }
        }
        return best
    }

    /// where each part's axis is and how far it is turned (cosine, sine)
    private var parts: [V4] = (0..<24).map { k in let c = ClockPart(rawValue: k).map(ClockWorks.pivot) ?? V2(); return V4(c.x, c.y, 1, 0) }
    /// Every wheel's angle from the one clock (counter-clockwise, as seen from above).
    private func turnParts() {
        let beat = clock * 2, k = beat.rounded(.down), f = beat - k
        let shown = (k - 1 + 1 - exp(-13 * f) * cos(19 * f)) / 2
        func turn(_ period: Double) -> Float { Float((shown / period).truncatingRemainder(dividingBy: 1) * 2 * .pi) }
        func set(_ p: ClockPart, _ a: Float) { parts[p.rawValue].z = cosf(a); parts[p.rawValue].w = sinf(a) }
        // (while a window is dragged about, everything with a little play trembles)
        let loose = shake * 0.0035 * sinf(t * 29)
        set(.centre, -turn(3600)); set(.minuteHand, -turn(3600) + loose)
        set(.third, turn(450))
        set(.fourth, -turn(60)); set(.secondHand, -turn(60) + loose * 9)
        set(.escape, turn(15)); set(.barrel, turn(8 * 3600))
        set(.minuteWheel, turn(3 * 3600)); set(.hourWheel, -turn(12 * 3600)); set(.hourHand, -turn(12 * 3600) - loose * 0.8)
        set(.balance, balanceAngle)
        let d = ClockWorks.balance - ClockWorks.lever, s: Double = Int64(k) % 2 == 0 ? 1 : -1
        set(.lever, atan2f(d.y, d.x) - .pi / 2 + Float(s * (1 - 2 * exp(-22 * f))) * 0.09)
        set(.moon, (0.5 - shared.world.moon) * .pi)
        set(.hammerA, hammer.x); set(.hammerB, hammer.y)
    }
    private var balanceAngle: Float { 1.9 * sinf(Float(clock.truncatingRemainder(dividingBy: 1)) * 2 * .pi) + 0.11 * shake * sinf(t * 24) }

    // ------------------------------------------------------------------ the mascot
    private static let seat = V3(-7.3, 1.18, ClockWorks.cockZ - 0.03), size: Float = 2.6, turned: Float = 0.33

    /// The minute (past the hour) at which the minute hand lies over a spot of the watch, for whoever looks at it from `cam`.
    private func handOver(_ p: V3, _ cam: Cam) -> Float {
        let eye = local(V3(cam.camPos.x, cam.camPos.y, cam.camPos.z)), q = p + (eye - p) * ((ClockWorks.minuteZ - p.z) / (eye.z - p.z))
        let m = atan2f(q.x, q.y) / (2 * .pi) * 60
        return m < 0 ? m + 60 : m
    }
    /// It sits on the edge of the bridge and watches the balance swing. About a quarter to, the minute hand comes round over it: it sees that
    /// coming, ducks flat on the metal with its eyes shut, looks up at the hand passing overhead, and pops up again once that is well past.
    private func sitting(_ cam: Cam) -> Pose {
        var pose = Pose()
        pose.scale = ClockStop.size
        pose.pos = world(ClockStop.seat)
        pose.yaw = ClockStop.turned
        pose.pitch = 0.21; pose.roll = 0.07
        pose.look = V2(0.75, -0.95)
        // now and then its eyes go to and fro with the balance for a while, or up to whoever is looking
        func now(_ every: Float, _ lasts: Float, _ salt: Int32) -> Float {
            let k = (t / every).rounded(.down), s = t - k * every - hash2i(Int32(k), salt) * (every - lasts)
            return smooth(0, 0.7, s) * (1 - smooth(lasts - 0.7, lasts, s))
        }
        pose.look.x += 0.45 * now(47, 9, 301) * sinf(Float(clock.truncatingRemainder(dividingBy: 1)) * 2 * .pi)
        let glance = now(61, 4.5, 302)
        pose.look += (V2(-0.2, 0.35) - pose.look) * glance
        pose.yaw += (0.12 - ClockStop.turned) * glance * 0.8
        pose.pitch -= 0.08 * glance
        pose.open = eyeOpen(t)
        let busy = shared.activity(pose, plan: plan, t: t)
        // the hand reaches the front of it lying flat; it is off its eyes; it is past its back, also once that is up again
        let side = V3(cosf(ClockStop.turned), sinf(ClockStop.turned), 0), front = V3(side.y, -side.x, 0), minute = Float((clock / 60).truncatingRemainder(dividingBy: 60))
        func at(_ x: Float, _ y: Float, _ z: Float) -> Float { handOver(ClockStop.seat + side * x + front * y + V3(0, 0, z), cam) }
        let first = min(at(-1.2, 1.1, 0), at(1.2, 1.1, 0)) - 0.3, seen = at(0, 1.1, 0.85) + 0.25, last = max(at(-1.2, -0.8, 1.75), at(1.2, -0.8, 1.75)) + 0.4
        let coming = smooth(first - 1.6, first - 1.1, minute) * (1 - smooth(first - 0.04, first, minute)), under = smooth(first - 0.04, first, minute) * (1 - smooth(last, last + 0.03, minute))
        let shut = under * (1 - smooth(seen, seen + 0.03, minute)), after = smooth(last, last + 0.04, minute) * (1 - smooth(last + 0.35, last + 0.8, minute))
        // whatever else it was doing waits until then
        let free = 1 - smooth(first - 2.2, first - 1.7, minute) * (1 - smooth(last + 1, last + 1.5, minute))
        pose.yaw += (busy.yaw - pose.yaw) * free; pose.pitch += (busy.pitch - pose.pitch) * free; pose.roll += (busy.roll - pose.roll) * free
        pose.open += (busy.open - pose.open) * free; pose.look += (busy.look - pose.look) * free
        pose.legPitch += (busy.legPitch - pose.legPitch) * free; pose.legSwing += (busy.legSwing - pose.legSwing) * free

        pose.stretch += 0.13 * coming - 0.42 * under + 0.10 * after + 0.006 * sinf(t * 1.5)
        pose.pitch += -0.10 * coming + 0.09 * under - 0.05 * after
        pose.roll -= 0.07 * under
        pose.pos += world(V3(0.12, 0, 0)) * under      // (flat it is wider: a little away from the ring)
        pose.look += (V2(0.2, -1.0) - pose.look) * coming
        pose.look += (V2(0.35 * sinf(t * 0.23), 1.2) - pose.look) * max(under, after)
        pose.open *= 1 - 0.93 * shut
        return pose
    }
    /// how much more steeply a tall screen looks down on the watch, 0 to 1
    private static func steeper(_ aspect: Float) -> Float { smooth(1.2, 0.6, aspect) }

    private func uniforms(_ cam: Cam, _ phase: Phase, stretch: Float) -> ClockU {
        let w = shared.world, day = w.day, night = w.night
        // the first half of the day is cool: pearl light before the sun is high, and a thin lamp; the evening is amber
        let am = w.morning ? 1 - smooth(8.5, 12, w.hour) : 0, dawn = w.dusk * am, dusk = w.dusk - dawn
        let noon = day * smooth(9.5, 12.2, w.hour) * (1 - smooth(13.5, 16, w.hour)), late = day * smooth(13.5, 16.5, w.hour)
        var u = ClockU()
        u.clip = cam.viewProj * ClockStop.toWorld
        let eye = local(V3(cam.camPos.x, cam.camPos.y, cam.camPos.z))
        u.eye = V4(eye, t)
        u.info = V4(balanceAngle, night * 0.17, night, cam.viewport.w)
        // the window stands where its reflection in the bridges lies at `pool`
        var pool = pool + V3(-1.5 * dusk, 1.2 * noon, 0), shine: Float = 1, edges: Float = 1, all: Float = 1, sink: Float = 0, stars: Float = 1
        switch phase {
        case .idle: break
        case .arriving(let a):
            // out of the dark one light sweeps across: the edges catch it first
            pool += V3(-17, 3, 0) * powf(1 - ease((a - 0.10) / 0.80), 2)
            edges = smooth(0.06, 0.50, a); shine = smooth(0.10, 0.45, a); all = smooth(0.38, 0.95, a)
        case .leaving(let l):
            sink = smooth(0.44, 0.60, l)
            // the enamel's stars stay small while it comes nearer
            stars = min(1, max(0.05, pivot / 9))
        }
        let toPool = simd_normalize(pool - eye), away = V3(toPool.x, toPool.y, -toPool.z)
        let wide = look.wide * (13 - 5 * dusk), tall = look.tall * (16 + 5 * dusk - 6 * noon)
        let light = V3(1.0, 1.0, 1.0) * (1.85 * day * (1 - am) + 0.35 * noon) - V3(0.0, 0.10, 0.24) * late + V3(0.72, 0.90, 1.18) * 1.6 * day * am
            + V3(0.58, 0.80, 1.20) * 1.6 * dawn + V3(1.0, 0.58, 0.26) * 2.6 * dusk + V3(0.60, 0.74, 1.0) * 0.74 * night
        u.window = ClockLight(at: pool + away * 46, facing: away, wide, look.pane == .round ? wide : tall, light * shine, look.pane)
        // a pale wall in front; late in the evening the shade of the lamp beside the bench, the one warm thing in the blue
        let front = simd_normalize(V3(-0.25, -0.75, 0.62) * (1 - night) + V3(0.62 * look.side, -0.05, 0.78) * night)
        u.second = ClockLight(at: front * 50, facing: front, 16 - 9 * night, 7, (V3(0.75, 0.8, 0.9) * 0.45 * day + V3(0.62, 0.74, 0.95) * 0.34 * dawn + V3(0.5, 0.55, 0.9) * 0.28 * dusk
                                                                     + V3(1.0, 0.56, 0.24) * 1.25 * night) * all)
        u.sky = V4((V3(0.80, 0.92, 1.10) * 0.62 * day + V3(0.46, 0.70, 1.20) * 0.55 * dawn + V3(0.50, 0.60, 1.0) * 0.46 * dusk + V3(0.42, 0.58, 1.0) * 0.36 * night) * edges, edges)
        let lamp = day * (0.42 - 0.20 * am) - 0.10 * noon + 0.26 * dawn + 0.75 * dusk
        u.lamp = V4(V3(1.0, 0.62, 0.30) * (lamp * look.lamp + 0.44 * night * max(look.lamp, 0.95)) * all, 0)
        u.fill = V4((V3(0.80, 0.90, 1.05) * 0.55 * day + V3(0.52, 0.70, 1.08) * 0.40 * dawn + V3(0.52, 0.54, 0.74) * 0.42 * dusk + V3(0.45, 0.56, 0.95) * 0.07 * night) * all, stars)
        u.info.y *= edges
        u.ring = V4(gong.x, gong.y, sink, all)
        // the room leans along with the window; its lamp stands on one side or the other
        let lean = V2(pool.x + 1.6, pool.y - 2.6)
        let q = simd_quatf(angle: lean.x * 0.035, axis: V3(0, 1, 0)) * simd_quatf(angle: -lean.y * 0.035, axis: V3(1, 0, 0))
        u.turn = simd_float3x3(diagonal: V3(look.side, 1, 1)) * simd_float3x3(q)
        let high = 1 + stretch, wide_ = 1 / high.squareRoot()
        u.seat = V4(ClockStop.seat + V3(0, 0, high), 1 - w.perch.away)
        u.body = V4(1.29 * wide_, 0.79 * wide_, 1.3 * high, high)
        // (its shadow falls to the right by day, away from the lamp by night)
        u.sit = V4(cosf(ClockStop.turned), sinf(ClockStop.turned), 0.62 * (1 - night) - 0.5 * look.side * night, 0.30)
        return u
    }

    /// Once: where things stand on the desk, for the shadows round them.
    private func drawDesk(_ cmd: MTLCommandBuffer) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = desk
        d.colorAttachments[0].loadAction = .clear
        d.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: d) else { return }
        e.setRenderPipelineState(deskPSO)
        e.setVertexBuffer(vb, offset: 0, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: all, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)
        e.endEncoding()
        guard let b = cmd.makeBlitCommandEncoder() else { return }
        b.generateMipmaps(for: desk); b.endEncoding()
    }

    /// Draws the map of the watch from above, which the metal looks up to see its neighbours, and its soft copies.
    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        if !deskDrawn { deskDrawn = true; drawDesk(cmd) }
        var u = ClockU()
        u.ring = V4(gong.x, gong.y, 0, 0)
        u.info.x = balanceAngle
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = aboveLevels[0]
        d.colorAttachments[0].loadAction = .clear
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        d.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: d) else { return }
        e.setRenderPipelineState(mapPSO)
        e.setCullMode(.back); e.setFrontFacing(.counterClockwise)
        e.setVertexBuffer(vb, offset: 0, index: 0)
        e.setVertexBytes(&u, length: MemoryLayout<ClockU>.stride, index: 2)
        e.setVertexBytes(&parts, length: MemoryLayout<V4>.stride * parts.count, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)
        e.endEncoding()
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        c.setComputePipelineState(shrinkPSO)
        for k in 1..<aboveLevels.count {
            c.setTexture(aboveLevels[k - 1], index: 0); c.setTexture(aboveLevels[k], index: 1)
            c.dispatchThreads(MTLSize(width: 1024 >> k, height: 1024 >> k, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
        c.endEncoding()
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        var cam = Cam()
        let fr = frame(size.x / size.y, phase)
        pivot = fr.away
        cam.setup(eye: fr.eye, target: fr.target, fovy: fr.fovy, size: size, time: t, near: min(2, fr.away * 0.2), far: 260)

        if CamView.primary { camNow = cam }
        let pose = sitting(camNow.viewport.x > 0 ? camNow : cam)
        var u = uniforms(cam, phase, stretch: pose.stretch)
        let bug = ladybird()
        if let b = bug { let q = b.model.columns.3; u.bug = V4(q.x, q.y, q.z + 0.16, 0.40) }
        if case .leaving = phase { e.setRenderPipelineState(meltPSO) } else { e.setRenderPipelineState(metalPSO) }
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back)
        e.setFrontFacing(.counterClockwise)
        e.setVertexBuffer(vb, offset: 0, index: 0)
        e.setVertexBytes(&u, length: MemoryLayout<ClockU>.stride, index: 2)
        e.setVertexBytes(&parts, length: MemoryLayout<V4>.stride * parts.count, index: 3)
        e.setFragmentBytes(&u, length: MemoryLayout<ClockU>.stride, index: 2)
        e.setFragmentBuffer(mats, offset: 0, index: 4)
        e.setFragmentTexture(room, index: 0); e.setFragmentTexture(brush, index: 1); e.setFragmentTexture(above, index: 2); e.setFragmentTexture(spots, index: 3)
        e.setFragmentTexture(desk, index: 4); e.setFragmentTexture(moon, index: 5)
        let wide = size.x / size.y > 2 || CamView.screensX != 0 || CamView.screensY != 0
        e.drawIndexedPrimitives(type: .triangle, indexCount: wide ? all : count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)

        // the same light on the felt: the window from the left, by night a small warm lamp in front and the moon behind
        let night = shared.world.night, bright = 1 - night
        func rgb(_ l: V4) -> V3 { V3(l.x, l.y, l.z) }
        let sky = rgb(u.sky), lamp = rgb(u.lamp), edges = u.sky.w, all = u.ring.w
        let sunny = simd_reduce_max(rgb(u.window.col)) > 0 ? rgb(u.window.col) / 2 : V3()
        let key = (sunny * 0.62 + V3(0.30, 0.28, 0.27)) * bright + V3(1.0, 0.76, 0.54) * 0.34 * night
        var rig = LightRig(keyDir: V4(simd_normalize(V3(-0.5, 0.6, 0.7) * bright + V3(0.75 * look.side, 0.40, 0.65) * night), 0), keyCol: V4(key * all, 0),
                           rimDir: V4(simd_normalize(V3(-0.2, 0.6, -0.8)), 0), rimCol: V4((V3(0.9, 0.95, 1.0) * 0.75 * bright + V3(0.55, 0.74, 1.0) * 1.15 * night) * edges, 0),
                           ambTop: V4((sky * 0.26 + lamp * 0.05) * all, 0), ambBot: V4((sky * 0.04 + lamp * 0.07) * all, 0), fog: V4(0, 0, 0, 0))
        var body = shared.lively(pose, cam: cam)
        if body.placed == nil { let (a, k) = plan.at(t); Stance.sitting(&body, t: t, reach: 0.50, awake: a == .nap ? 1 - k : 1) }
        shared.drawMascot(e, cam: &cam, pose: body, rig: &rig)
        if body.placed == nil {      // and the shadow of the hands on it
            var back = ClockStop.toWorld.transpose
            e.setFragmentBytes(&u, length: MemoryLayout<ClockU>.stride, index: 5)
            e.setFragmentBytes(&back, length: MemoryLayout<M4>.stride, index: 6)
            e.setFragmentTexture(above, index: 2)
            shared.drawMascot(e, cam: &cam, pose: body, rig: &rig, pso: shadePSO, dressed: false)
        }

        if let b = bug {
            var parts = bugParts(b)
            e.setRenderPipelineState(bugPSO)
            e.setDepthStencilState(gpu.depthWrite)
            e.setCullMode(.none)
            e.setVertexBuffer(bugVB, offset: 0, index: 0)
            e.setVertexBytes(&u, length: MemoryLayout<ClockU>.stride, index: 2)
            e.setVertexBytes(&parts, length: MemoryLayout<M4>.stride * parts.count, index: 3)
            e.setFragmentBytes(&u, length: MemoryLayout<ClockU>.stride, index: 2)
            e.setFragmentBuffer(mats, offset: 0, index: 4)
            e.setFragmentTexture(room, index: 0); e.setFragmentTexture(brush, index: 1); e.setFragmentTexture(above, index: 2); e.setFragmentTexture(spots, index: 3)
            e.drawIndexedPrimitives(type: .triangle, indexCount: bugCount, indexType: .uint32, indexBuffer: bugIB, indexBufferOffset: 0)
        }

        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setCullMode(.none)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<ClockU>.stride, index: 2)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        if u.ring.z > 0 {
            e.setRenderPipelineState(skyPSO)
            e.setDepthStencilState(gpu.depthOff)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        e.setRenderPipelineState(dustPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<ClockU>.stride, index: 2)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: dust)
    }

    private func bugParts(_ b: (model: M4, open: Float, beat: Float, stride: Float)) -> [M4] {
        let o = b.open, step = sinf(b.stride * 13) * (b.stride > 0 ? 0.13 : 0), whirr = sinf(t * 95) * 0.55 * b.beat
        func hinge(_ s: Float, _ m: M4) -> M4 { translation(V3(s * 0.12, 0.62, 0.55)) * m * translation(V3(s * -0.12, -0.62, -0.55)) }
        func turned(_ s: Float) -> M4 { translation(V3(0, step * s * 0.6, 0)) * rotZ(step * s) }
        let still = matrix_identity_float4x4
        return [still, hinge(-1, rotZ(-0.85 * o) * rotY(0.55 * o) * rotX(-0.30 * o)), hinge(1, rotZ(0.85 * o) * rotY(-0.55 * o) * rotX(-0.30 * o)),
                hinge(-1, rotZ(-1.15 * o) * rotY(whirr)) * scaling(V3(0.6 + 0.8 * o, 0.7 + 0.5 * o, 1)), hinge(1, rotZ(1.15 * o) * rotY(-whirr)) * scaling(V3(0.6 + 0.8 * o, 0.7 + 0.5 * o, 1)),
                turned(1), turned(-1)].map { b.model * $0 }
    }
}
