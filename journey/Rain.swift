// Claude Journey — the rainy window. A cozy room at night: the mascot sits sideways on a deep
// wooden windowsill on a knitted cushion, a mug of tea steaming beside it, watching a rain-blurred
// city. Rain beads on the glass and now and then a drop runs down, clearing a wet trail.
// Arriving (out of the dark the deep fades into): we start on a close-up of the rainy glass and pull back into the room.
// Leaving: the rain eases, the camera drifts up to the glass and tilts up to a clearing, starry sky.
// The hour shows: a grey-blue overcast city by day, cool blue at dawn, the evening look at dusk,
// darker at night and, in the small hours, most of the windows across the street gone dark.
// Rare moments: soft sheet lightning far behind the buildings (`rain.lightning`) and a cat walking
// along a rooftop across the street, stopping to sit for a while (`rain.cat`).
import Metal
import simd

/// Matches RainLook in 60_rain.metal.
private struct RainLook {
    var a = V4(0, 0, 0, 0)   // day, night, dawn, alt-city mix
    var b = V4(0, -0.6, 0, 1) // flash, flash azimuth, late night, alt sharp lod shift
    var c = V4(0, 0, 0, 0)   // cat azimuth, feet elevation, sitting, alpha
    var d = V4(0, 0, 0, 0)   // cat walk phase, head turn
}

/// A soft flash: quick rise to 1 at `at`, then a slow exponential fade (in moment progress units).
private func rainPulse(_ p: Float, _ at: Float, _ decay: Float) -> Float {
    p < at ? smooth(at - 0.012, at, p) : expf(-(p - at) / decay)
}

final class RainStop: Stop {
    let name = "Rainy Window"
    let arrives = Channel.dark
    let leaves = Channel.sky
    private let gpu: GPU
    private let shared: SharedObjects
    private let roomPSO, propPSO, steamPSO: MTLRenderPipelineState
    private let propVB, propIB: MTLBuffer
    private let propCount: Int
    private let cityBlur, citySharp: MTLTexture
    private let dayBlur, daySharp, lateBlur, lateSharp: MTLTexture   // daytime and small-hours versions of the city
    private var t: Float = 40
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()

    // layout in metres: the sill top is y = 0, the glass is the plane z = 0, the room is +z
    private let seat = V3(-0.40, 0.058, 0.215)
    private let mug = V3(-0.03, 0.0, 0.28)
    private let lamp = V3(0.70, 0.40, 0.62)

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        roomPSO = try gpu.pso("fsq_vs", "rain_room_fs")
        propPSO = try gpu.pso("rain_prop_vs", "rain_prop_fs")
        steamPSO = try gpu.pso("rain_steam_vs", "rain_steam_fs", blend: .additive)

        // bake the city (buildings + bokeh lights) once, blurred and sharp, in azimuth/elevation space
        func bakeTex(_ w: Int, _ h: Int, _ R: Float, _ mode: Float = 0) throws -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: GPU.hdr, width: w, height: h, mipmapped: true)
            d.usage = [.renderTarget, .shaderRead]
            d.storageMode = .private
            guard let tex = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "rain city texture") }
            let pso = try gpu.pso("fsq_vs", "rain_bake_fs", samples: 1, depth: false)
            guard let cmd = gpu.queue.makeCommandBuffer() else { return tex }
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = tex
            rp.colorAttachments[0].loadAction = .dontCare
            rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                var prm = V4(R, 3.4 / Float(w), mode, 0)
                e.setRenderPipelineState(pso)
                e.setFragmentBytes(&prm, length: 16, index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
            if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: tex); b.endEncoding() }
            cmd.commit()
            cmd.waitUntilCompleted()
            return tex
        }
        cityBlur = try bakeTex(1024, 544, 0.030)
        citySharp = try bakeTex(2048, 1088, 0.0035)
        // the alternates only show inside drops at half resolution (b.w = 1 lod shift)
        lateBlur = try bakeTex(1024, 544, 0.030, 1)
        lateSharp = try bakeTex(1024, 544, 0.0035, 1)
        dayBlur = try bakeTex(1024, 544, 0.030, 2)
        daySharp = try bakeTex(1024, 544, 0.0035, 2)

        var v: [MVert] = [], idx: [UInt32] = []
        func box(_ half: V3, _ r: Float, _ n: Int, _ m: M4, _ mat: Float) {
            var bv: [MVert] = [], bi: [UInt32] = []
            SharedObjects.roundedBox(&bv, &bi, half: half, r: r, n: n, part: 0, offset: .zero)
            RainStop.append(&v, &idx, bv, bi, m, mat)
        }
        // knitted cushion under the mascot
        box(V3(0.19, 0.028, 0.15), 0.026, 10, translation(V3(seat.x + 0.02, 0.029, seat.z)) * rotY(0.12), 5)
        // two books stacked by the left jamb
        func book(_ c: V3, _ yaw: Float, _ half: V3, _ coverMat: Float) {
            let m = translation(c) * rotY(yaw)
            let ct: Float = 0.0024
            box(V3(half.x, ct, half.z), 0.0015, 3, m * translation(V3(0, half.y - ct, 0)), coverMat)
            box(V3(half.x, ct, half.z), 0.0015, 3, m * translation(V3(0, -half.y + ct, 0)), coverMat)
            box(V3(0.004, half.y, half.z), 0.003, 3, m * translation(V3(-half.x + 0.003, 0, 0)), coverMat)
            box(V3(half.x - 0.006, half.y - ct * 1.6, half.z - 0.004), 0.002, 3, m * translation(V3(0.001, 0, 0)), 8)
        }
        book(V3(-0.76, 0.019, 0.20), 0.25, V3(0.115, 0.019, 0.08), 6)
        book(V3(-0.755, 0.054, 0.205), -0.08, V3(0.10, 0.016, 0.07), 7)
        // mug of tea: glazed ceramic, with a handle turned toward the room
        let mugM = translation(mug) * rotY(-0.55)
        let prof: [V2] = [V2(0, 0), V2(0.03, 0), V2(0.036, 0.002), V2(0.039, 0.008), V2(0.041, 0.03), V2(0.042, 0.06),
                          V2(0.042, 0.084), V2(0.0405, 0.0895), V2(0.0385, 0.0895), V2(0.0375, 0.084), V2(0.037, 0.075)]
        let (lv, li) = RainStop.lathe(prof, seg: 48)
        RainStop.append(&v, &idx, lv, li, mugM, 1)
        let (tv, ti) = RainStop.lathe([V2(0, 0.071), V2(0.0372, 0.071)].reversed(), seg: 48)
        RainStop.append(&v, &idx, tv, ti, mugM, 2)
        let (hv, hi) = RainStop.handle()
        RainStop.append(&v, &idx, hv, hi, mugM, 1)

        propVB = gpu.buf(v); propIB = gpu.buf(idx); propCount = idx.count
    }

    // ------------------------------------------------------------------ mesh helpers
    private static func append(_ v: inout [MVert], _ idx: inout [UInt32], _ sv: [MVert], _ si: [UInt32], _ m: M4, _ mat: Float) {
        let base = UInt32(v.count)
        for p in sv {
            let w = m * V4(p.pos.x, p.pos.y, p.pos.z, 1)
            let n4 = m * V4(p.nrm.x, p.nrm.y, p.nrm.z, 0)
            let n = simd_normalize(V3(n4.x, n4.y, n4.z))
            v.append(MVert(pos: V4(w.x, w.y, w.z, mat), nrm: V4(n, 0)))
        }
        idx += si.map { $0 + base }
    }

    /// Surface of revolution around +y from a (radius, height) profile.
    private static func lathe(_ prof: [V2], seg: Int) -> ([MVert], [UInt32]) {
        var v: [MVert] = [], idx: [UInt32] = []
        let n = prof.count
        for i in 0..<n {
            let a = prof[max(i - 1, 0)], b = prof[min(i + 1, n - 1)]
            let tg = simd_normalize(b - a)
            let nn = V2(tg.y, -tg.x)   // (dr, dy) rotated: outward for a profile climbing the outside
            for s in 0...seg {
                let th = Float(s) / Float(seg) * 2 * .pi
                let c = cosf(th), sn = sinf(th)
                v.append(MVert(pos: V4(prof[i].x * c, prof[i].y, prof[i].x * sn, 0), nrm: V4(nn.x * c, nn.y, nn.x * sn, 0)))
            }
        }
        let row = UInt32(seg + 1)
        for i in 0..<(n - 1) {
            for s in 0..<seg {
                let a = UInt32(i) * row + UInt32(s)
                idx += [a, a + row, a + 1, a + 1, a + row, a + row + 1]
            }
        }
        return (v, idx)
    }

    /// Mug handle: a slightly flattened tube bent in a half loop off the +x side.
    private static func handle() -> ([MVert], [UInt32]) {
        var v: [MVert] = [], idx: [UInt32] = []
        let segA = 24, segR = 12
        let cx: Float = 0.040, cy: Float = 0.047, R: Float = 0.024
        for i in 0...segA {
            let th = -1.45 + 2.9 * Float(i) / Float(segA)
            let P = V3(cx + R * cosf(th), cy + R * sinf(th), 0)
            let n1 = V3(cosf(th), sinf(th), 0), n2 = V3(0, 0, 1)
            for j in 0...segR {
                let ph = Float(j) / Float(segR) * 2 * .pi
                let d = n1 * cosf(ph) * 0.0052 + n2 * sinf(ph) * 0.0075
                let nn = simd_normalize(n1 * cosf(ph) / 0.0052 + n2 * sinf(ph) / 0.0075)
                v.append(MVert(pos: V4(P + d, 0), nrm: V4(nn, 0)))
            }
        }
        let row = UInt32(segR + 1)
        for i in 0..<segA {
            for j in 0..<segR {
                let a = UInt32(i) * row + UInt32(j)
                idx += [a, a + 1, a + row, a + 1, a + row + 1, a + row]
            }
        }
        return (v, idx)
    }

    // ------------------------------------------------------------------ per frame
    func step(dt: Float) { t += dt }

    /// Each visit: a soft drizzle some days, a downpour others (heavier in the monsoon), and a different
    /// moment in the mascot's glances.
    private var pour: Float = 1
    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.nap, .hum, .curious])
        guard visit.seed != 0 else { return }
        t = 40 + visit.r(1) * 1200
        let wetSeason = shared.world.season.rain
        pour = 0.55 + 0.45 * visit.r(2) + 0.25 * wetSeason
    }

    /// The cat's walk across two low roofs across the street (in view azimuth/elevation, radians):
    /// in from the tall block on the left, sits a while looking around, hops the alley gap, walks off.
    /// Returns (azimuth, feet elevation, sitting 0…1, head turned toward us 0…1).
    private static func catPath(_ p: Float) -> (Float, Float, Float, Float) {
        let roofA: Float = 0.001, roofB: Float = -0.024     // the two roof lines (near-skyline columns -4, -3)
        var x: Float, y: Float = roofA
        if p < 0.12 {
            x = mixf(-0.664, -0.600, smooth(0, 1, p / 0.12) * 0.3 + 0.7 * p / 0.12)
        } else if p < 0.66 {
            x = -0.600
        } else if p < 0.75 {
            x = mixf(-0.600, -0.540, (p - 0.66) / 0.09)
        } else if p < 0.79 {
            let k = (p - 0.75) / 0.04
            x = mixf(-0.540, -0.486, k)
            y = mixf(roofA, roofB, k) + 0.02 * sinf(.pi * k)
        } else {
            x = mixf(-0.486, -0.380, (p - 0.79) / 0.21)
            y = roofB
        }
        if p >= 0.79 { y = roofB }
        let sit = smooth(0.12, 0.17, p) * (1 - smooth(0.61, 0.66, p))
        let turn = smooth(0.24, 0.30, p) * (1 - smooth(0.46, 0.52, p))
        return (x, y, sit, turn)
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        let narrow = size.x / size.y < 1.4
        // idle camera: from the room, off to the right, looking back across the sill and out of the glass
        var eye = narrow ? V3(0.62, 0.42, 1.35) : V3(0.50, 0.37, 1.10)
        eye += V3(sinf(t * 0.031) * 0.025, sinf(t * 0.043) * 0.012, sinf(t * 0.023) * 0.02)
        var target = V3(-0.30, 0.17, -0.12) + V3(sinf(t * 0.027) * 0.015, 0, 0)
        var fovy: Float = narrow ? 0.84 : 0.64
        var rainK: Float = 1, cloudK: Float = 1, starK: Float = 0.04, dropsK: Float = 1, bokehR: Float = 1

        switch phase {
        case .idle: break
        case .arriving(let a):
            // start pressed up to the rainy glass, then pull back into the room
            let k = powf(ease(clamp01((a - 0.06) / 0.94)), 1.35)
            let e0 = V3(-0.06, 0.60, 0.13), t0 = V3(-0.10, 0.58, -1.0)
            // back away from the glass first and stay high, so the mascot comes into view from a distance
            let kz = powf(k, 0.6), ky = powf(k, 1.6)
            eye = V3(mixf(e0.x, eye.x, k), mixf(e0.y, eye.y, ky), mixf(e0.z, eye.z, kz))
            let kt = powf(k, 1.2), kty = powf(k, 2.4)    // keep looking out at the city until late, then settle down onto the sill
            target = V3(mixf(t0.x, target.x, kt), mixf(t0.y, target.y, kty), mixf(t0.z, target.z, kt))
            fovy = mixf(0.62, fovy, k)
            bokehR = mixf(1.6, 1, k)
        case .leaving(let l):
            // the rain eases; we drift up to the glass and tilt up to a clearing, starry sky
            let k = ease(clamp01(l / 0.85))
            let tilt = ease(clamp01((l - 0.18) / 0.62))
            let e1 = V3(-0.02, 0.74, 0.16)
            let tMid = V3(-0.10, 0.55, -1.0)          // first we face the glass and the city lights
            let t1 = e1 + dirFrom(yaw: -0.05, pitch: 1.0) * 2
            eye = eye + (e1 - eye) * k
            let face = ease(clamp01(l / 0.3))
            target = target + (tMid - target) * face
            target = target + (t1 - target) * tilt
            rainK = 1 - 0.9 * ease(l / 0.55)
            dropsK = 1 - 0.75 * ease((l - 0.15) / 0.6)
            cloudK = 1 - 0.75 * ease((l - 0.15) / 0.55)
            starK = 0.04 + 0.96 * ease((l - 0.25) / 0.5)
            bokehR = mixf(1, 1.25, k)
        }

        rainK *= min(1.2, pour); dropsK *= min(1.15, 0.6 + 0.45 * pour)
        // ---- the hour and the rare moments
        let w = shared.world
        let dayK = w.day, nightK = w.night
        let dawnK: Float = w.morning ? w.dusk : 0
        let lateK = smooth(0.5, 1.5, w.hour) * (1 - smooth(4.5, 5.5, w.hour))
        var look = RainLook()
        let useLate = lateK > 0.001
        look.a = V4(dayK, nightK, dawnK, useLate ? lateK : dayK)
        look.b.z = lateK
        var idle = false
        if case .idle = phase { idle = true }
        if idle, let p = w.moment("rain.lightning", t: t, every: 300, lasts: 10, chance: 0.5, salt: 41) {
            // two soft pulses with a faint flicker before the first, far off behind the buildings
            let f = 0.25 * rainPulse(p, 0.27, 0.012) + rainPulse(p, 0.31, 0.045) + 0.6 * rainPulse(p, 0.45, 0.07)
            look.b.x = min(f, 1.2) * (1 - 0.5 * dayK)
            look.b.y = -0.95 + 0.7 * hash2i(Int32(truncatingIfNeeded: Int(t / 300)), 913)
        }
        if idle, let p = w.moment("rain.cat", t: t, every: 420, lasts: 24, chance: 0.5, salt: 43) {
            let (x, y, sit, turn) = RainStop.catPath(p)
            look.c = V4(x, y, sit, smooth(0, 0.04, p) * (1 - smooth(0.93, 1, p)))
            look.d = V4(x / 0.010 * 2 * .pi, turn, 0, 0)
        }

        var cam = Cam()
        cam.setup(eye: eye, target: target, fovy: fovy, size: size, time: t, near: 0.02, far: 100)
        // the lamp matters less when daylight fills the room
        cam.p0 = V4(lamp, 0.55 * (1 - 0.45 * dayK - 0.15 * dawnK))
        cam.p1 = V4(seat.x, seat.z, 0.16, rainK)
        cam.p2 = V4(mug.x, mug.z, 0.045, cloudK)
        cam.p3 = V4(starK, bokehR, dropsK, 0)

        // mascot: sitting sideways on the cushion, looking out through the glass, now and then glancing back
        var pose = Pose()
        pose.scale = 0.30
        pose.pos = seat + V3(0, 0.002, 0)
        let glance = smooth(0.55, 0.85, sinf(t * 0.045 + 1.3) * 0.5 + 0.5)       // slow turn toward the room
        let peek = smooth(0.7, 0.95, sinf(t * 0.13 + 0.4) * 0.5 + 0.5) * (1 - glance)
        pose.yaw = 1.88 - 0.85 * glance - 0.18 * peek + 0.04 * sinf(t * 0.21)
        pose.pitch = -0.03 + 0.012 * sinf(t * 1.1)          // breathing
        pose.roll = 0.015 * sinf(t * 0.37)
        pose.open = eyeOpen(t)
        pose.look = V2(-0.35 * (1 - glance) + 0.25 * sinf(t * 0.09), 0.15 + 0.15 * sinf(t * 0.07) - 0.2 * glance)
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 1.12 + 0.06 * sinf(t * 0.6 + fi * 1.3) + (i == 1 || i == 2 ? 0.05 : 0)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * (0.05 + 0.02 * sinf(t * 0.4 + fi))
        }
        let mc = seat + V3(0, 0.1, 0)
        let toLamp = lamp - mc
        let lampD2 = simd_length_squared(toLamp)
        let winK = 1 + 2.4 * dayK + 0.5 * dawnK + 1.5 * look.b.x
        var rig = LightRig(keyDir: V4(simd_normalize(toLamp), 0), keyCol: V4(1.0, 0.70, 0.47, 0) * (cam.p0.w / (lampD2 + 0.02)) * 0.95,
                           rimDir: V4(simd_normalize(V3(-0.25, 0.35, -1)), 0),
                           rimCol: V4(0.16, 0.26, 0.40, 0) * (1 - 0.25 * nightK) * winK + V4(0.14, 0.10, 0.04, 0) * dayK,
                           ambTop: V4(0.055, 0.050, 0.055, 0) + V4(0.045, 0.052, 0.062, 0) * dayK,
                           ambBot: V4(0.075, 0.050, 0.035, 0) + V4(0.02, 0.02, 0.02, 0) * dayK, fog: V4(0, 0, 0, 0))

        e.setRenderPipelineState(propPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(propVB, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&look, length: MemoryLayout<RainLook>.stride, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: propCount, indexType: .uint32, indexBuffer: propIB, indexBufferOffset: 0)

        shared.drawMascot(e, cam: &cam, pose: shared.activity(pose, plan: plan, t: t), rig: &rig)

        e.setRenderPipelineState(roomPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentTexture(cityBlur, index: 0)
        e.setFragmentTexture(citySharp, index: 1)
        e.setFragmentTexture(useLate ? lateBlur : dayBlur, index: 2)
        e.setFragmentTexture(useLate ? lateSharp : daySharp, index: 3)
        e.setFragmentBytes(&look, length: MemoryLayout<RainLook>.stride, index: 2)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        e.setRenderPipelineState(steamPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }
}
