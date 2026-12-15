// Claude Journey — Aurora Lake. Polar night on a still northern lake: Claude sits in a little wooden
// rowboat with a lantern, drifting on mirror-dark water. Pine forest along the shores, low mist on the
// water, a soft green-teal aurora folding slowly across the sky and mirrored in the lake, and far away
// on the shore one warm cabin window. It is always night here, whatever the clock says.
// Arriving (from darkness): the scene brightens like eyes adjusting while the aurora gathers.
// Leaving (to a starry sky): the camera tilts up past the aurora, which fades, to the dark stars.
import Metal
import simd

private struct AuroraVert { var pos: V4; var nrm: V4; var uv: V4 }   // pos.w material, uv.xy hull params
private struct AuroraBoatU { var model: M4; var info: V4; var lamp: V4; var amb: V4; var rim: V4 }
// info: x mirror (0/1), y brightness, z time; lamp: xyz world, w intensity; amb: sky ambient; rim: aurora light

final class AuroraStop: Stop {
    let name = "Aurora Lake"
    let arrives = Channel.dark
    let leaves = Channel.sky
    let alwaysNight = true   // polar night: by day the trip to the Meadow fades through black
    private let gpu: GPU
    private let shared: SharedObjects
    private let bgPSO, boatPSO, glowPSO: MTLRenderPipelineState
    private let boatVB, boatIB: MTLBuffer
    private let boatCount: Int
    private var t: Float = 30
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()
    private var auroraClock: Float = 200
    private var surge: Float = 0

    // the boat in the world (water is the plane y = 0); local +x is the bow
    private let boatHome = V3(-1.15, 0, -4.9)
    private let boatYaw: Float = -2.27         // bow pointing left and a little toward us
    private let boatScale: Float = 0.8
    private static let seatLocal = V3(-0.02, 0.233, 0)
    private static let lampLocal = V3(0.56, 0.325, 0.02)

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        bgPSO = try gpu.pso("fsq_vs", "aurora_bg_fs")
        boatPSO = try gpu.pso("aurora_boat_vs", "aurora_boat_fs")
        glowPSO = try gpu.pso("aurora_glow_vs", "aurora_glow_fs", blend: .additive)
        let (v, i) = AuroraStop.buildBoat()
        boatVB = gpu.buf(v); boatIB = gpu.buf(i); boatCount = i.count
    }

    /// Each visit: a stronger or fainter display, curtains in a different place, the boat turned a
    /// little differently, and some nights a pink hem. The rare corona turns the tops deep red.
    private var amtK: Float = 1, fringe: Float = 0, yawOff: Float = 0
    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.recline, .nap, .hum])
        guard visit.seed != 0 else { return }
        t = 30 + visit.r(1) * 1200
        auroraClock = visit.r(2) * 3000
        amtK = 0.72 + 0.55 * visit.r(3)
        fringe = visit.r(4) < 0.35 ? 0.5 + 0.5 * visit.r(5) : 0
        yawOff = (visit.r(6) - 0.5) * 0.18
    }

    func step(dt: Float) {
        t += dt
        surge = surgeEnvelope()
        auroraClock += dt * (1 + 1.3 * surge)
    }

    private func surgeEnvelope() -> Float {
        guard let p = shared.world.moment("aurora.surge", t: t, every: 330, lasts: 26, chance: 0.6, salt: 51) else { return 0 }
        let s = sinf(.pi * p)
        return s * s
    }

    // ------------------------------------------------------------------ boat geometry
    private static func halfBeam(_ u: Float) -> Float {
        u >= 0 ? 0.40 * powf(max(0, 1 - u * u), 0.55) : 0.40 * powf(max(0, 1 - powf(-u, 3.5)), 0.45)
    }
    private static func top(_ u: Float) -> Float { 0.30 + 0.05 * u * u + 0.03 * max(u, 0) }
    private static func keel(_ u: Float) -> Float { -0.12 + 0.07 * u * u }
    private static func hull(_ u: Float, _ s: Float) -> V3 {
        let k = keel(u), tp = top(u)
        return V3(u, k + (tp - k) * powf(abs(s), 2.2), halfBeam(u) * s)
    }
    /// half-width of the inside of the hull at height y, at length position u
    private static func insideZ(_ u: Float, _ y: Float) -> Float {
        let k = keel(u), tp = top(u)
        return halfBeam(u) * powf(clamp01((y - k) / (tp - k)), 1 / 2.2)
    }

    private static func buildBoat() -> ([AuroraVert], [UInt32]) {
        var v: [AuroraVert] = [], idx: [UInt32] = []
        // hull shell (drawn double-sided; the shader shades the inside differently)
        let nu = 48, ns = 22
        for j in 0...nu {
            let u = -1 + 2 * Float(j) / Float(nu)
            for i in 0...ns {
                let s = -1 + 2 * Float(i) / Float(ns)
                let p = hull(u, s)
                let e: Float = 0.004
                let pu = hull(min(1, u + e), s) - hull(max(-1, u - e), s)
                let ps = hull(u, min(1, s + e)) - hull(u, max(-1, s - e))
                var n = simd_cross(pu, ps)
                if simd_length(n) < 1e-7 { n = V3(u > 0 ? 1 : -1, 0, 0) }
                n = simd_normalize(n)
                if simd_dot(n, p - V3(u, top(u) - 0.05, 0)) < 0 { n = -n }
                v.append(AuroraVert(pos: V4(p, 0), nrm: V4(n, 0), uv: V4(u, s, 0, 0)))
            }
        }
        let row = UInt32(ns + 1)
        for j in 0..<nu { for i in 0..<ns {
            let a = UInt32(j) * row + UInt32(i)
            idx += [a, a + 1, a + row + 1, a, a + row + 1, a + row]
        } }

        // gunwale rails: a small square section swept along each top edge
        for side: Float in [-1, 1] {
            let n = 40
            var ring: [[V3]] = []
            for j in 0...n {
                let u = -0.985 + 1.97 * Float(j) / Float(n)
                let p = hull(u, side) + V3(0, 0.008, -side * 0.012)
                let q = hull(min(1, u + 0.01), side) - hull(max(-1, u - 0.01), side)
                let T = simd_normalize(q)
                let S = simd_normalize(simd_cross(T, V3(0, 1, 0)))
                let U = simd_cross(S, T)
                let hw: Float = 0.022, hh: Float = 0.018
                ring.append([p + S * hw + U * hh, p - S * hw + U * hh, p - S * hw - U * hh, p + S * hw - U * hh])
            }
            for f in 0..<4 {
                let base = UInt32(v.count)
                for j in 0...n {
                    let a = ring[j][f], b = ring[j][(f + 1) % 4]
                    let fn = simd_normalize((a + b) * 0.5 - (ring[j][0] + ring[j][2]) * 0.5)
                    v.append(AuroraVert(pos: V4(a, 1), nrm: V4(fn, 0), uv: V4(Float(j) / Float(n), 0, 0, 0)))
                    v.append(AuroraVert(pos: V4(b, 1), nrm: V4(fn, 0), uv: V4(Float(j) / Float(n), 1, 0, 0)))
                }
                for j in 0..<n {
                    let a = base + UInt32(j * 2)
                    idx += [a, a + 1, a + 3, a, a + 3, a + 2]
                }
            }
        }

        func box(_ c: V3, _ h: V3, _ mat: Float, rotY ry: Float = 0, rotZ rz: Float = 0) {
            let m = translation(c) * rotY(ry) * rotZ(rz)
            let faces: [(V3, V3, V3)] = [(V3(1, 0, 0), V3(0, 1, 0), V3(0, 0, 1)), (V3(-1, 0, 0), V3(0, 0, 1), V3(0, 1, 0)),
                                         (V3(0, 1, 0), V3(0, 0, 1), V3(1, 0, 0)), (V3(0, -1, 0), V3(1, 0, 0), V3(0, 0, 1)),
                                         (V3(0, 0, 1), V3(1, 0, 0), V3(0, 1, 0)), (V3(0, 0, -1), V3(0, 1, 0), V3(1, 0, 0))]
            for (N, A, B) in faces {
                let base = UInt32(v.count)
                for (sa, sb) in [(Float(-1), Float(-1)), (1, -1), (1, 1), (-1, 1)] {
                    let lp = (N + A * sa + B * sb) * h
                    let w = m * V4(lp, 1)
                    let wn = m * V4(N, 0)
                    v.append(AuroraVert(pos: V4(w.x, w.y, w.z, mat), nrm: V4(wn.x, wn.y, wn.z, 0), uv: V4(lp.x, lp.y, lp.z, 0)))
                }
                idx += [base, base + 1, base + 2, base, base + 2, base + 3]
            }
        }
        // thwarts (seats) spanning the inside of the hull
        for (u, y) in [(Float(0.0), Float(0.215)), (0.55, 0.25), (-0.62, 0.24)] {
            let hx: Float = u == 0 ? 0.085 : 0.075
            let yb = y - 0.018
            let z = min(insideZ(u - hx, yb), insideZ(u + hx, yb)) * 0.96
            box(V3(u, y, 0), V3(hx, 0.018, z), 2)
        }
        // the lantern on the bow seat: base, glass, cap and handle
        let lp = lampLocal
        box(V3(lp.x, 0.272, lp.z), V3(0.045, 0.006, 0.045), 4)
        box(V3(lp.x, lp.y, lp.z), V3(0.036, 0.048, 0.036), 5)
        box(V3(lp.x, 0.381, lp.z), V3(0.048, 0.008, 0.048), 4)
        box(V3(lp.x, 0.398, lp.z), V3(0.012, 0.012, 0.012), 4)
        return (v, idx)
    }

    // ------------------------------------------------------------------ frame
    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        var k: Float = 1          // overall brightness (arriving from darkness)
        var amt: Float = 1        // aurora strength
        var pitch: Float = 0.035
        var kA: Float = 1         // the aurora shows up before the rest, like eyes adjusting
        switch phase {
        case .idle: break
        case .arriving(let a):
            k = powf(smooth(0.05, 0.85, a), 1.4)
            kA = smooth(0.0, 0.55, a)
            amt = smooth(0.0, 0.8, a)
            pitch = mixf(0.42, 0.035, ease(a / 0.92))
        case .leaving(let l):
            pitch = 0.035 + ease((l - 0.04) / 0.62) * 1.12
            amt = 1 - smooth(0.36, 0.78, l)
        }
        amt *= (1 + 0.55 * surge) * amtK
        var red: Float = 0.12 * surge
        if let p = shared.world.moment("aurora.corona", t: t, every: 3600, lasts: 70, chance: 0, salt: 53) {
            let env = smooth(0, 0.2, p) * (1 - smooth(0.8, 1, p))
            red = max(red, env); amt *= 1 + 0.9 * env
        }

        let aspect = size.x / size.y
        let fovy: Float = aspect < 1.4 ? 0.92 : 0.78
        let eye = V3(0.05 * sinf(t * 0.05), 1.0 + 0.010 * sinf(t * 0.41), 0)
        let yaw: Float = 0.03 * sinf(t * 0.021)
        let target = eye + dirFrom(yaw: yaw, pitch: pitch + 0.006 * sinf(t * 0.33)) * 10
        var cam = Cam()
        cam.setup(eye: eye, target: target, fovy: fovy, size: size, time: t, near: 0.05, far: 500)

        // ---- the boat drifts, bobs and rolls gently
        let drift = V3(0.10 * sinf(t * 0.011), 0.010 * sinf(t * 0.63) + 0.004 * sinf(t * 1.07), 0.06 * sinf(t * 0.0083))
        let bpos = boatHome + drift
        let byaw = boatYaw + yawOff + 0.06 * sinf(t * 0.017)
        let boatModel = translation(bpos) * rotY(byaw) * rotX(0.022 * sinf(t * 0.53) + 0.008 * sinf(t * 0.91)) * rotZ(0.012 * sinf(t * 0.41)) * scaling(V3(repeating: boatScale))
        func world(_ p: V3) -> V3 { let w = boatModel * V4(p, 1); return V3(w.x, w.y, w.z) }
        let lamp = world(AuroraStop.lampLocal)
        let flicker = 1 + 0.035 * sinf(t * 6.1) + 0.025 * sinf(t * 9.7 + 1.3)
        let lampI: Float = 1.0 * flicker

        // ---- a rare slow meteor, reflected in the lake
        var meteor = V4(-1, 0, 0, 0)
        var meteorPath = V4()
        if let p = shared.world.moment("aurora.meteor", t: t, every: 420, lasts: 7, chance: 0.55, salt: 52) {
            let slot = Int32(truncatingIfNeeded: Int((t / 420).rounded(.down)))
            let h1 = hash2i(slot, 811), h2 = hash2i(slot, 812), h3 = hash2i(slot, 813)
            let az0: Float = -0.45 + 0.65 * h1, el0: Float = 0.27 + 0.08 * h2
            let dir: Float = h3 < 0.5 ? -1 : 1
            meteorPath = V4(az0, el0, az0 + dir * 0.34, el0 - 0.17)
            meteor = V4(p, 1, 0, 0)
        }

        cam.p0 = V4(k, amt, surge, auroraClock)
        cam.p1 = V4(bpos.x, 0, bpos.z, lampI * k)
        cam.p2 = V4(lamp, meteor.x)
        cam.p3 = meteorPath
        cam.sunCol = V4(min(8, kA / max(k, 1e-3)), red, fringe, 0)

        // ---- lights
        let mist = V3(0.016, 0.030, 0.031) * (0.55 + 0.45 * min(amt, 1.2))
        let amb = V3(0.010, 0.020, 0.021) * (0.6 + 0.4 * min(amt, 1.3))
        let rim = V3(0.035, 0.11, 0.085) * min(amt, 1.4)

        // ---- the mascot on the middle seat, gazing up at the sky now and then
        var pose = Pose()
        pose.scale = 0.52
        pose.pos = world(AuroraStop.seatLocal)
        let toCam = eye - pose.pos
        pose.yaw = atan2f(toCam.x, toCam.z) + 0.12 * sinf(t * 0.043) - 0.05
        pose.pitch = 0.022 * sinf(t * 0.53)
        pose.roll = 0.012 * sinf(t * 0.41)
        pose.open = eyeOpen(t)
        let gaze = smooth(0.2, 0.8, sinf(t * 0.061 + 0.7))
        pose.look = V2(0.35 * sinf(t * 0.083) - 0.15 * gaze, 0.05 + 0.6 * gaze + 0.08 * sinf(t * 0.19))
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 0.66 + 0.16 * sinf(t * 0.9 + fi * 1.4) + 0.05 * sinf(t * 0.31 + fi)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * 0.04
        }
        let body = pose.pos + V3(0, 0.25 * pose.scale, 0)
        let keyDir = simd_normalize(lamp - body)
        let lampDist = simd_distance(lamp, body)
        let keyK = lampI * 1.25 / (1 + lampDist * lampDist * 2.2)
        var rig = LightRig(keyDir: V4(keyDir, 0), keyCol: V4(V3(1.0, 0.60, 0.33) * keyK * k, 0),
                           rimDir: V4(simd_normalize(V3(0.1, 0.55, -0.85)), 0), rimCol: V4(rim * 1.6 * k, 0),
                           ambTop: V4(amb * 1.5 * k, 0), ambBot: V4(V3(0.004, 0.007, 0.008) * k, 0),
                           fog: V4(mist * k, 0.012))

        // ---- opaque: the boat and Claude, then their mirror images in the lake
        var bu = AuroraBoatU(model: boatModel, info: V4(0, k, t, 0), lamp: V4(lamp, lampI),
                             amb: V4(amb, 0), rim: V4(rim, 0))
        drawBoat(e, cam: &cam, u: &bu)
        shared.drawMascot(e, cam: &cam, pose: shared.activity(pose, plan: plan, t: t), rig: &rig)

        bu.info.x = 1
        drawBoat(e, cam: &cam, u: &bu)
        drawMascotReflection(e, cam: &cam, pose: pose, rig: rig)

        // ---- sky, aurora, forest and water behind everything
        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setCullMode(.none)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // ---- the lantern's glow and its reflection
        var g = V4(lamp, lampI * k)
        e.setRenderPipelineState(glowPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&g, length: MemoryLayout<V4>.stride, index: 2)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: 2)
    }

    private func drawBoat(_ e: MTLRenderCommandEncoder, cam: inout Cam, u: inout AuroraBoatU) {
        e.setRenderPipelineState(boatPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(boatVB, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<AuroraBoatU>.stride, index: 2)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<AuroraBoatU>.stride, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: boatCount, indexType: .uint32, indexBuffer: boatIB, indexBufferOffset: 0)
    }

    /// Claude upside down in the water: the same felt body mirrored through the lake surface, lit by
    /// mirrored lights and dimmed by how much the water reflects at this angle.
    private func drawMascotReflection(_ e: MTLRenderCommandEncoder, cam: inout Cam, pose raw: Pose, rig: LightRig) {
        let q = shared.personality(raw, cam: cam)
        var u = MascotU(model: scaling(V3(1, -1, 1)) * q.model, legPitch: q.legPitch, legSwing: q.legSwing,
                        eye: V4(q.open, q.look.x, q.look.y, 0), extra: V4(0.30, 0, 0, 0))
        var r = rig
        r.keyDir.y = -r.keyDir.y
        r.rimDir.y = -r.rimDir.y
        swap(&r.ambTop, &r.ambBot)
        e.setRenderPipelineState(shared.mascotPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back)
        e.setFrontFacing(.clockwise)
        e.setVertexBuffer(shared.mascotVB, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<MascotU>.stride, index: 2)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<MascotU>.stride, index: 2)
        e.setFragmentBytes(&r, length: MemoryLayout<LightRig>.stride, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: shared.mascotCount, indexType: .uint32,
                                indexBuffer: shared.mascotIB, indexBufferOffset: 0)
        e.setFrontFacing(.counterClockwise)
        e.setCullMode(.none)
    }
}
