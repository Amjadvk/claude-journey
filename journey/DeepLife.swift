// Clawper — what lives and moves in the deep sea: fish that swim by themselves and shy away from the pointer, jellyfish,
// kelp and specks carried by the water, bubbles torn loose by a quick stroke or a window, and the mascot's glass ball
// rocking in the waves. All but the ball is moved on the GPU once a frame (shaders/41_deep_life.metal).
import Metal
import simd

final class DeepLife {
    static let bubbles = 420, joints = 8, snow = 4000

    /// Where the main screen looks from: everything that happens on the desktop is seen from there.
    struct View {
        var eye = V3(), right = V3(1, 0, 0), up = V3(0, 1, 0), fwd = V3(0, 0, -1)
        var half: Float = 0.39, aspect: Float = 16.0 / 9
        init() {}
        init(eye e: V3, target t: V3, fovy: Float, aspect: Float) {
            eye = e; fwd = simd_normalize(t - e)
            right = simd_normalize(simd_cross(fwd, V3(0, 1, 0))); up = simd_cross(right, fwd)
            half = tanf(fovy * 0.5); self.aspect = aspect
        }
        /// heights from the middle of the screen, up positive, and how far away
        func seen(_ p: V3) -> V3 {
            let v = p - eye, z = max(simd_dot(v, fwd), 0.3), k = 1 / (z * 2 * half)
            return V3(simd_dot(v, right) * k, simd_dot(v, up) * k, z)
        }
        /// how large a ball looks there (heights)
        func radius(_ r: Float, _ z: Float) -> Float { r / (sqrtf(max(z * z - r * r, 0.01)) * 2 * half) }
        func across(_ d: V2, _ z: Float) -> V3 { (right * d.x + up * d.y) * z * 2 * half }
    }
    private struct LifeU { var time = V4(), eye = V4(), right = V4(), up = V4(), fwd = V4(), pointer = V4(), ball = V4(), info = V4(), more = V4() }
    private struct Spawn { var at: V4; var go: V4 }

    let swim, drift, lean, carried, air: MTLBuffer
    private let swimPSO, floatPSO, swayPSO, carryPSO, risePSO: MTLComputePipelineState
    private let airPSO: MTLRenderPipelineState
    private let gpu: GPU
    private let fishCount, kelpCount: Int
    let jellies: DeepJellies
    private var rng = Rng(77)
    private var fresh = true, due: Float = 0

    init(gpu: GPU, fish: Int, jellies: DeepJellies, kelp: Int) throws {
        self.gpu = gpu
        fishCount = fish; self.jellies = jellies; kelpCount = kelp
        func k(_ n: String) throws -> MTLComputePipelineState {
            guard let f = gpu.lib.makeFunction(name: n) else { throw JourneyError(description: "missing \(n)") }
            return try gpu.device.makeComputePipelineState(function: f)
        }
        swimPSO = try k("deep_swim"); floatPSO = try k("deep_float"); swayPSO = try k("deep_sway")
        carryPSO = try k("deep_carry"); risePSO = try k("deep_rise")
        func b(_ vectors: Int) -> MTLBuffer { gpu.device.makeBuffer(length: vectors * MemoryLayout<V4>.stride, options: .storageModePrivate)! }
        swim = b(fish * 4); drift = b(jellies.at.count * 9); lean = b(kelp * DeepLife.joints); carried = b(DeepLife.snow); air = b(DeepLife.bubbles * 3)
        airPSO = try DeepLife.over(gpu, "deep_air_vs", "deep_air_fs")
    }
    /// Laid over what is behind it, by its alpha (already multiplied in).
    static func over(_ gpu: GPU, _ vs: String, _ fs: String) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = gpu.lib.makeFunction(name: vs); d.fragmentFunction = gpu.lib.makeFunction(name: fs)
        d.depthAttachmentPixelFormat = GPU.depthFmt; d.rasterSampleCount = GPU.samples
        let c = d.colorAttachments[0]!
        c.pixelFormat = GPU.hdr; c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
        c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        return try gpu.device.makeRenderPipelineState(descriptor: d)
    }

    /// where it was last seen from
    private(set) var view = View()
    func step(_ dt: Float) { due += dt }
    /// A new visit: everything starts where it belongs.
    func restart() { fresh = true }

    // ---- bubbles --------------------------------------------------------------------------------------
    private var dark: Float = 0
    private var spawns: [Spawn] = [], cursor = 0, untilAir: Float = -1, owedStroke: Float = 0, owedWindow: Float = 0
    /// strings of bubbles that rise by themselves: from the ground, or out of the mascot's ball
    private var string = (from: V3(), left: 0, wait: Float(0), size: Float(0)), nextString: Float = 9
    private func bubble(_ p: V2, _ v: V2, _ r: Float, away: Float, lasts: Float = 13) {
        guard spawns.count < 40 else { return }
        spawns.append(Spawn(at: V4(p.x, p.y, r, away), go: V4(v.x, v.y, rng.next(), lasts)))
    }
    /// mostly tiny beads, some you can look into, now and then a large one
    private func air(_ most: Float, tiny: Float = 2.4) -> Float {
        let u = rng.next()
        // (in the dark a bead is hard to see: more of those that are large enough to look like a ball)
        if rng.next() < dark * 0.24 { return 0.005 + 0.006 * powf(rng.next(), 1.4) }
        return u > 0.93 ? most * rng.range(0.75, 1.3) : 0.0013 + most * 0.62 * powf(u, tiny)
    }

    private func loosen(_ desk: Desk, dt: Float, t: Float, view: View, ball: V3, ballR: Float, calm: Bool) {
        let A = view.aspect
        // a quick stroke
        let v = V2(desk.pointerVel.x, -desk.pointerVel.y), speed = simd_length(v)
        let glass = view.seen(ball + push), g = V2(glass.x + A * 0.5, glass.y + 0.5), gr = view.radius(ballR, glass.z)
        // (on an upright screen the same movement of the hand covers fewer heights)
        let tear = max(0, speed / sqrtf(min(1, A)) - 0.34)
        owedStroke = min(owedStroke + desk.over * min(tear * 95 + tear * tear * 60, 190) * (1 + 0.3 * dark) * dt, 12)
        while owedStroke >= 1 {
            owedStroke -= 1
            let p = simd_mix(desk.pointerBefore, desk.pointer, V2(repeating: rng.next()))
            let spread = V2(rng.range(-1, 1), rng.range(-1, 1)) * (0.012 + 0.01 * min(speed, 2))
            let at = V2(p.x * A, 1 - p.y) + spread
            // (across the mascot's ball they come loose behind it, not on its face)
            let behind = simd_length(at - g) < gr * 1.02
            bubble(at, v * rng.range(0.05, 0.45) + spread * 4, air(0.0095), away: behind ? glass.z + rng.range(0.7, 1.3) : rng.range(1.8, 3.4))
        }
        // a window pulled through the water: from its trailing edges, and air caught under it
        for w in desk.windows where w.moving > 0.5 {
            let wv = V2(w.vel.x, -w.vel.y), s = simd_length(wv)
            guard s > 0.1 else { continue }
            owedWindow = min(owedWindow + (16 + min(s, 2.5) * 170) * dt, 14)
            while owedWindow >= 1 {
                owedWindow -= 1
                let r = w.rect, u = rng.next(), side = rng.next() < 0.45 ? 2 : Int(rng.next() * 4)
                let n = [V2(-1, 0), V2(1, 0), V2(0, -1), V2(0, 1)][side]
                // hardly any at the front
                if side != 2 && simd_dot(n, wv) > 0.3 * s && rng.next() > 0.15 { continue }
                let x = side == 0 ? r.x : side == 1 ? r.z : mixf(r.x, r.z, u), y = side == 2 ? r.w : side == 3 ? r.y : mixf(r.y, r.w, u)
                bubble(V2(x * A, 1 - y) + n * 0.012, wv * 0.5 + n * 0.05, air(0.0115, tiny: 1.6), away: rng.range(1.8, 3.2))
            }
        }
        // in quiet times a single string now and then
        guard calm else { return }
        nextString -= dt
        if nextString < 0 {
            nextString = rng.range(16, 38)
            if rng.next() < 0.3 {
                string = (ball + V3(rng.range(-0.2, 0.2), ballR * 0.98, 0.1), Int(rng.range(3, 7)), 0, 0.0030)
            } else {
                let z = rng.range(-13, -8.5)
                string = (V3(rng.range(-0.42, 0.50) * -z, -4.6, z), Int(rng.range(9, 20)), 0, 0.0034)
            }
        }
        string.wait -= dt
        if string.left > 0 && string.wait <= 0 {
            string.left -= 1
            string.wait = rng.range(0.12, 0.42)
            let q = view.seen(string.from)
            bubble(V2(q.x + A * 0.5 + rng.range(-0.0015, 0.0015), q.y + 0.5), V2(0, 0.02), string.size * rng.range(0.45, 1), away: q.z, lasts: 16)
        }
    }

    // ---- the mascot's ball ---------------------------------------------------------------------------
    /// where the water has pushed it (world), how it leans, and which way it looks (where the last wave came from)
    private(set) var push = V3(), roll: Float = 0, heed = V2(), heeding: Float = 0
    /// how it is pressed in: a direction and an amount, for the first and the second swing (deep_bubble_vs)
    private(set) var dent = (V4(0, 1, 0, 0), V4(1, 0, 0, 0))
    /// how far out the glass stands in a direction (1: as when it is at rest); the same as in deep_bubble_vs
    func swell(_ n: V3) -> Float {
        let a = simd_dot(n, V3(dent.0.x, dent.0.y, dent.0.z)), b = simd_dot(n, V3(dent.1.x, dent.1.y, dent.1.z))
        return 1 + dent.0.w * (1.5 * a * a - 0.5) + dent.1.w * (2.5 * b * b * b - 1.5 * b)
    }
    private var puff: (at: V3, from: V3)? = nil
    /// Something small knocks on the glass there, coming from `from`: the ball gives way a little, and air slips out of its mouth.
    func tap(_ at: V3, _ from: V3) {
        puff = (at, from)
        pushV.x -= simd_dot(from, view.right) * 0.05
        rollV += simd_dot(from, view.right) * 0.10
    }
    private var pushV = V2(), pushAt = V2(), rollV: Float = 0, wave = V2(), dentV = V2()
    private func rock(_ desk: Desk, dt: Float, view: View, ball: V3) {
        let q = view.seen(ball)
        let p = V2((desk.pointer.x - 0.5) * view.aspect, 0.5 - desk.pointer.y), d = V2(q.x, q.y) - p
        let v = V2(desk.pointerVel.x, -desk.pointerVel.y)
        var hit = v * desk.over * expf(-simd_length_squared(d) / (0.21 * 0.21)), from = -d
        for w in desk.windows where w.moving > 0.05 {
            let c = V2(q.x / view.aspect + 0.5, 0.5 - q.y), n = simd_clamp(c, V2(w.rect.x, w.rect.y), V2(w.rect.z, w.rect.w))
            let o = (c - n) * V2(view.aspect, -1), k = expf(-simd_length_squared(o) / (0.16 * 0.16)) * w.moving
            let h = V2(w.vel.x, -w.vel.y) * k
            if simd_length(h) > simd_length(hit) { hit = h; from = simd_length(o) > 0.01 ? -o : -h }
        }
        let l = simd_length(hit)
        hit /= 1 + 0.35 * l
        wave += (hit - wave) * (1 - expf(-dt * 6))               // it takes a moment to get there
        let s = simd_length(wave)
        pushV += (wave * 0.62 - pushAt * 1.9 - pushV * 0.95) * dt
        pushAt += pushV * dt
        push = view.right * pushAt.x + view.up * pushAt.y
        rollV += (-wave.x * 2.6 - roll * 7 - rollV * 1.1) * dt
        roll += rollV * dt
        // the glass gives, and rings
        if s > 0.05 && abs(dent.0.w) < 0.04 {
            let a = simd_normalize(view.right * wave.x + view.up * wave.y + view.fwd * 0.25 * s)
            dent.0 = V4(simd_normalize(simd_mix(V3(dent.0.x, dent.0.y, dent.0.z), a, V3(repeating: min(1, dt * 12))) + V3(0, 1e-4, 0)), dent.0.w)
            dent.1 = V4(simd_normalize(simd_mix(V3(dent.1.x, dent.1.y, dent.1.z), a, V3(repeating: min(1, dt * 7))) + V3(1e-4, 0, 0)), dent.1.w)
        }
        let s1 = s / (1 + s)
        dentV.x += (-s1 * 3.0 - dent.0.w * 62 - dentV.x * 1.9) * dt
        dentV.y += (s1 * 1.0 - dent.1.w * 120 - dentV.y * 3.0) * dt
        dent.0.w = max(-0.06, min(0.06, dent.0.w + dentV.x * dt))
        dent.1.w = max(-0.012, min(0.012, dent.1.w + dentV.y * dt))
        if l > 0.12 && simd_length(from) > 1e-3 {
            heed += (simd_normalize(from) - heed) * min(1, dt * 7)
            heeding = min(1, heeding + dt * 4 * min(1, l * 2))
        } else { heeding = max(0, heeding - dt * 0.45) }
    }

    // ---- each frame ----------------------------------------------------------------------------------
    private var still: Float = 0, interest: Float = 0, crowd: Float = 0
    /// Moves everything on by the time that passed. Called once per screen; only the first call does anything.
    func encode(_ cmd: MTLCommandBuffer, t: Float, view: View, world: World, stir: Stir, fish: MTLBuffer, schools: MTLBuffer, jellies jellyBuf: MTLBuffer,
                kelp: MTLBuffer, ball: V3, ballR: Float, berth: V3, turn: Float, calm: Bool) {
        self.view = view
        guard due > 0 || fresh else { return }
        let desk = world.desk
        // (after a pause nobody saw, everything starts in its place)
        let start = fresh || due > 0.4
        let n = max(1, Int((due * 60 - 0.01).rounded(.up))), dt = min(due / Float(n), 1.0 / 60)
        spawns.removeAll(keepingCapacity: true)
        if start { untilAir = -1; still = 0; interest = 0; puff = nil; wave = V2(); pushV = V2(); pushAt = V2(); push = V3(); roll = 0; rollV = 0; dentV = V2(); dent.0.w = 0; dent.1.w = 0; heeding = 0 } else {
            dark = world.night
            loosen(desk, dt: due, t: t, view: view, ball: ball, ballR: ballR, calm: calm)
            if let p = puff {
                let q = view.seen(p.at + p.from * 0.02)
                for i in 0..<3 { bubble(V2(q.x + view.aspect * 0.5 + 0.004 * Float(i), q.y + 0.5 + 0.003 * Float(i)), V2(0.03 + 0.02 * Float(i), 0.03), [0.0068, 0.0046, 0.0032][i], away: q.z - 0.05, lasts: 9) }
                puff = nil
            }
            for _ in 0..<n { rock(desk, dt: dt, view: view, ball: ball) }
            still = simd_length(desk.pointerVel) > 0.04 || desk.over < 0.5 ? 0 : still + due
            let want = smooth(1.0, 2.5, still) * (1 - smooth(16, 22, still))
            crowd += ((desk.alive ? 1 : 0) - crowd) * (1 - expf(-due * 0.7))
            interest += (want - interest) * (1 - expf(-due * 1.5))
        }
        fresh = false; due = 0
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        var u = LifeU()
        u.time = V4(t, dt, Float(n), start ? 1 : 0)
        u.eye = V4(view.eye, view.half); u.right = V4(view.right, view.aspect); u.up = V4(view.up, interest); u.fwd = V4(view.fwd, desk.over)
        u.pointer = V4((desk.pointer.x - 0.5) * view.aspect, 0.5 - desk.pointer.y, desk.pointerVel.x, -desk.pointerVel.y)
        let seen = view.seen(ball + push)
        u.ball = V4(seen.x + view.aspect * 0.5, seen.y + 0.5, view.radius(ballR, seen.z), seen.z)
        u.info = V4(Float(spawns.count), Float(cursor), Float(fishCount), crowd > 0.01 ? crowd : 0)
        u.more = V4(desk.time.truncatingRemainder(dividingBy: 1000), world.night, 0, 0)
        stir.bind(c)
        c.setBytes(&u, length: MemoryLayout<LifeU>.stride, index: 2)
        func run(_ p: MTLComputePipelineState, _ state: MTLBuffer, _ what: MTLBuffer?, _ count: Int) {
            c.setComputePipelineState(p)
            c.setBuffer(state, offset: 0, index: 0)
            if let w = what { c.setBuffer(w, offset: 0, index: 1) }
            c.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: min(32, p.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
        }
        c.setBuffer(schools, offset: 0, index: 3)
        run(swimPSO, swim, fish, fishCount)
        let home = View(eye: V3(), target: dirFrom(yaw: 0, pitch: 0.05), fovy: 2 * atanf(view.half), aspect: view.aspect).seen(berth)
        jellies.move(t: t, dt: Float(n) * dt, start: start, aspect: view.aspect, fovy: 2 * atanf(view.half), ball: V3(home.x, home.y, view.radius(ballR, home.z)), turn: turn)
        jellies.at.withUnsafeBytes { c.setBytes($0.baseAddress!, length: $0.count, index: 4) }
        run(floatPSO, drift, jellyBuf, jellies.at.count)
        run(swayPSO, lean, kelp, kelpCount)
        run(carryPSO, carried, nil, DeepLife.snow)
        if !spawns.isEmpty { untilAir = t + 17 }
        if t < untilAir || start {
            spawns.withUnsafeBytes { if $0.count > 0 { c.setBytes($0.baseAddress!, length: $0.count, index: 1) } else { var none = Spawn(at: V4(), go: V4()); c.setBytes(&none, length: 32, index: 1) } }
            run(risePSO, air, nil, DeepLife.bubbles)
            cursor = (cursor + spawns.count) % DeepLife.bubbles
        }
        c.endEncoding()
    }
    /// The bubbles, over everything else (the camera is bound at 1).
    func drawAir(_ e: MTLRenderCommandEncoder, t: Float) {
        guard t < untilAir else { return }
        e.setRenderPipelineState(airPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBuffer(air, offset: 0, index: 4)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: DeepLife.bubbles)
    }
}
