// Claude Journey — stop: above the clouds. Claude rides the basket of a small hot-air balloon,
// drifting over an endless sea of cloud tops with a few far peaks poking through. The light
// follows the real time of day (soft dusk is the hero look; hazy muted day; moonlit night).
// Arriving: looking up into a high dark sky, the camera tilts down as the balloon sinks into view.
// Leaving: the burner roars, the balloon climbs out of frame and the sky deepens toward space.
import Metal
import simd

private enum CloudsLook {
    struct Pal { var zen: V3; var hor: V3; var light: V3; var shade: V3 }
    static let evening = Pal(zen: V3(0.028, 0.034, 0.095), hor: V3(0.42, 0.22, 0.26),
                             light: V3(2.2, 1.25, 0.70), shade: V3(0.075, 0.060, 0.13))
    static let dawn = Pal(zen: V3(0.040, 0.060, 0.14), hor: V3(0.34, 0.27, 0.38),
                          light: V3(1.75, 1.30, 1.05), shade: V3(0.075, 0.085, 0.16))
    static let day = Pal(zen: V3(0.075, 0.13, 0.25), hor: V3(0.30, 0.34, 0.41),
                         light: V3(1.15, 1.10, 1.02), shade: V3(0.16, 0.19, 0.26))
    static let night = Pal(zen: V3(0.0035, 0.0055, 0.015), hor: V3(0.020, 0.028, 0.052),
                           light: V3(0.30, 0.38, 0.56), shade: V3(0.017, 0.023, 0.044))
    static let moonDir = simd_normalize(V3(0.3326, 0.2010, -0.9214))
    /// where the balloon hangs in front of the camera (basket floor centre)
    static let basket = V3(-1.40, -1.68, -6.2)
    static let mouth: Float = 1.22      // mirrored in 80_clouds.metal
}

private struct CloudsObjU { var model: M4; var params: V4 }

final class CloudsStop: Stop {
    let name = "Above the Clouds"
    let arrives = Channel.up
    let leaves = Channel.up
    private let gpu: GPU
    private let shared: SharedObjects
    private let skyPSO, objPSO: MTLRenderPipelineState
    private let field: MTLTexture
    private let vb, ib: MTLBuffer
    private let count: Int
    private var t: Float = 80
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        skyPSO = try gpu.pso("fsq_vs", "clouds_sky_fs")
        objPSO = try gpu.pso("clouds_obj_vs", "clouds_obj_fs")

        // bake the tiling cloud-top heightfield once (r = cumulus domes, g = slow swell), with mips
        let n = quality == .low ? 512 : 1024
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Unorm, width: n, height: n, mipmapped: true)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        guard let f = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "clouds texture") }
        field = f
        let bake = try gpu.pso("fsq_vs", "clouds_bake_fs", format: .rg16Unorm, samples: 1, depth: false)
        if let cmd = gpu.queue.makeCommandBuffer() {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = field
            rp.colorAttachments[0].loadAction = .dontCare
            rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                e.setRenderPipelineState(bake)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
            if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: field); b.endEncoding() }
            cmd.commit()
            cmd.waitUntilCompleted()
        }

        var v: [MVert] = [], idx: [UInt32] = []
        CloudsStop.buildEnvelope(&v, &idx)
        CloudsStop.buildBasket(&v, &idx)
        vb = gpu.buf(v); ib = gpu.buf(idx); count = idx.count
    }

    func step(dt: Float) { t += dt }

    /// Each visit: the sun from a different bearing, a different stretch of the cloud sea, and the
    /// balloon turned a little differently.
    private var sunYaw: Float = 0.28, yawOff: Float = 0
    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.hum, .curious, .nap])
        guard visit.seed != 0 else { return }
        t = 80 + visit.r(1) * 6000
        sunYaw = 0.28 + (visit.r(2) - 0.5) * 0.5
        yawOff = (visit.r(3) - 0.5) * 0.07
    }

    // ---- geometry ---------------------------------------------------------------------------------
    /// Teardrop envelope with 12 gores that bulge slightly between the load tapes. Material 0.
    private static func buildEnvelope(_ v: inout [MVert], _ idx: inout [UInt32]) {
        let NP = 96, NL = 26, NU = 22
        let R: Float = 0.98, r0: Float = 0.21, yEq: Float = 1.20
        var rows: [(Float, Float, Float)] = []          // (radius, height, s along the profile 0…1)
        for j in 0...NL {
            let u = Float(j) / Float(NL)
            rows.append((r0 + (R - r0) * (1 - powf(1 - u, 1.7)), yEq * u, u * 0.55))
        }
        for j in 1...NU {
            let th = Float(j) / Float(NU) * .pi / 2
            rows.append((R * cosf(th), yEq + 0.93 * R * sinf(th), 0.55 + 0.45 * Float(j) / Float(NU)))
        }
        var P: [[V3]] = []
        for (rr, y, s) in rows {
            var ring: [V3] = []
            for i in 0..<NP {
                let phi = Float(i) / Float(NP) * 2 * .pi - .pi
                let b = powf(abs(sinf(phi * 6)), 0.6)
                let k = 1 + 0.035 * (b - 0.6) * sinf(.pi * min(1, s * 1.15))
                ring.append(V3(cosf(phi) * rr * k, y + CloudsLook.mouth, sinf(phi) * rr * k))
            }
            P.append(ring)
        }
        let base = UInt32(v.count)
        let J = P.count
        for j in 0..<J {
            for i in 0..<NP {
                let p = P[j][i]
                let dphi = P[j][(i + 1) % NP] - P[j][(i + NP - 1) % NP]
                let dy = P[min(j + 1, J - 1)][i] - P[max(j - 1, 0)][i]
                var nrm = simd_cross(dphi, dy)
                if simd_length(nrm) < 1e-6 || j == J - 1 { nrm = V3(0, 1, 0) }
                nrm = simd_normalize(nrm)
                let radial = V3(p.x, 0, p.z)
                if simd_dot(nrm, radial) < 0 && j < J - 1 { nrm = -nrm }
                v.append(MVert(pos: V4(p, 0), nrm: V4(nrm, 0)))
            }
        }
        for j in 0..<(J - 1) {
            for i in 0..<NP {
                let a = base + UInt32(j * NP + i), b = base + UInt32(j * NP + (i + 1) % NP)
                let c = a + UInt32(NP), d = b + UInt32(NP)
                idx += [a, c, d, a, d, b]
            }
        }
    }

    /// Wicker basket with a leather rim, four ropes and the burner. Materials 1–5.
    private static func buildBasket(_ v: inout [MVert], _ idx: inout [UInt32]) {
        func box(_ c: V3, _ h: V3, _ r: Float, _ n: Int, _ m: Float) {
            SharedObjects.roundedBox(&v, &idx, half: h, r: r, n: n, part: m, offset: c)
        }
        let s: Float = 0.40, wt: Float = 0.025, top: Float = 0.46
        box(V3(0, 0.025, 0), V3(s, 0.025, s), 0.02, 4, 1)                                  // floor
        box(V3(0, top / 2, s - wt), V3(s, top / 2, wt), 0.02, 6, 1)                        // front
        box(V3(0, top / 2, -s + wt), V3(s, top / 2, wt), 0.02, 6, 1)                       // back
        box(V3(s - wt, top / 2, 0), V3(wt, top / 2, s - 2 * wt), 0.02, 6, 1)               // right
        box(V3(-s + wt, top / 2, 0), V3(wt, top / 2, s - 2 * wt), 0.02, 6, 1)              // left
        box(V3(0, top + 0.02, s - wt), V3(s + 0.012, 0.03, 0.036), 0.028, 8, 2)            // padded rim
        box(V3(0, top + 0.02, -s + wt), V3(s + 0.012, 0.03, 0.036), 0.028, 8, 2)
        box(V3(s - wt, top + 0.02, 0), V3(0.036, 0.03, s + 0.012), 0.028, 8, 2)
        box(V3(-s + wt, top + 0.02, 0), V3(0.036, 0.03, s + 0.012), 0.028, 8, 2)
        box(V3(0, CloudsLook.mouth - 0.05, 0), V3(0.075, 0.045, 0.075), 0.03, 8, 4)        // burner, tucked in the mouth
        box(V3(0, CloudsLook.mouth + 0.04, 0), V3(0.035, 0.05, 0.035), 0.03, 6, 5)          // flame
        // ropes from the basket corners up to the envelope mouth (and burner frame struts)
        for (sx, sz) in [(Float(1), Float(1)), (-1, 1), (1, -1), (-1, -1)] {
            rope(&v, &idx, V3(sx * (s - 0.03), top + 0.03, sz * (s - 0.03)), V3(sx * 0.16, CloudsLook.mouth + 0.02, sz * 0.16), 0.007, 3)
        }
    }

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
    private struct Light {
        var zen = V3(), hor = V3(), light = V3(), shade = V3(), dir = V3(), sun = V3()
        var sunV: Float = 0, moonV: Float = 0, night: Float = 0
    }

    private func light() -> Light {
        let w = shared.world
        let dusk = w.morning ? CloudsLook.dawn : CloudsLook.evening
        func mix3(_ k: KeyPath<CloudsLook.Pal, V3>) -> V3 {
            CloudsLook.day[keyPath: k] * w.day + dusk[keyPath: k] * w.dusk + CloudsLook.night[keyPath: k] * w.night
        }
        var L = Light()
        L.zen = mix3(\.zen); L.hor = mix3(\.hor); L.light = mix3(\.light); L.shade = mix3(\.shade)
        // the scene keeps its sun low and soft: never overhead, so daytime stays hazy rather than harsh
        let elev = max(-0.3, min(0.42, w.sunElev * 0.6 + 0.055))
        L.sun = dirFrom(yaw: sunYaw, pitch: elev)
        L.night = w.night
        L.dir = simd_normalize(L.sun * (1 - w.night) + CloudsLook.moonDir * w.night)
        L.sunV = (1 - w.night) * smooth(-0.1, 0.01, elev)
        L.moonV = w.night
        return L
    }

    // ---- frame ------------------------------------------------------------------------------------
    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        var lookUp: Float = 0       // extra camera pitch (radians)
        var drop: Float = 0         // balloon offset above its place while arriving
        var climb: Float = 0        // balloon climbing away while leaving
        var alt: Float = 0          // the sky deepening toward space
        var burnTravel: Float = 0
        switch phase {
        case .idle: break
        case .arriving(let a):
            lookUp = (1 - ease(a / 0.85)) * 1.2
            drop = powf(1 - ease(a / 0.9), 2) * 7
            alt = 1 - smooth(0.05, 0.7, a)
        case .leaving(let l):
            burnTravel = smooth(0, 0.06, l) * (1 - smooth(0.35, 0.5, l))
            climb = powf(ease(l / 0.62), 2) * 60
            lookUp = ease(l / 0.55) * 1.15
            alt = smooth(0.25, 0.6, l)
        }

        // burner: a short burn every ~26 s, a gentle lift after it
        let ph = t.truncatingRemainder(dividingBy: 26)
        let burnIdle = smooth(0, 0.25, ph) * (1 - smooth(1.5, 2.3, ph))
        let burn = max(burnIdle, burnTravel)
        let lift = 0.05 * smooth(1, 6, ph) * (1 - smooth(10, 22, ph))

        let bob = 0.06 * sinf(t * 0.31) + 0.03 * sinf(t * 0.17 + 1) + lift
        let bYaw = 0.35 * sinf(t * 0.011) + 0.08 * sinf(t * 0.047)
        let bRoll = 0.012 * sinf(t * 0.4) + 0.006 * sinf(t * 0.93)
        let bPos = CloudsLook.basket + V3(0.05 * sinf(t * 0.07), bob + drop + climb, 0)
        let root = translation(bPos) * rotY(bYaw) * rotZ(bRoll) * rotX(0.008 * sinf(t * 0.29))

        let narrow = size.x / size.y < 1.4
        let eye = V3(0.08 * sinf(t * 0.05), 0.04 * sinf(t * 0.037), narrow ? 1.2 : 0)
        let pitch: Float = -0.07 + 0.006 * sinf(t * 0.045) + lookUp
        let target = eye + dirFrom(yaw: -0.035 + yawOff + 0.01 * sinf(t * 0.023), pitch: pitch) * 10
        var cam = Cam()
        cam.setup(eye: eye, target: target, fovy: narrow ? 0.86 : 0.70, size: size, time: t, far: 12000)

        let L = light()
        cam.sunDir = V4(L.dir, L.night)
        cam.sunCol = V4(L.light, alt)
        cam.p0 = V4(L.zen, t.truncatingRemainder(dividingBy: 40000))
        cam.p1 = V4(L.hor, L.sunV)
        var birds: Float = -1
        if L.night < 0.6, let m = shared.world.moment("clouds.birds", t: t, every: 330, lasts: 34, chance: 0.6, salt: 51) { birds = m }
        cam.p2 = V4(L.shade, birds)
        cam.p3 = V4(L.sun, L.moonV)

        // lights for the balloon and Claude: soft sky fill from our side, the sun/moon as rim, the
        // bright cloud sea bouncing light up from below, the burner warming things when it burns
        let warm = V3(0.30, 0.15, 0.06) * burn
        let fill = L.zen * 1.6 + L.hor * 0.55 + V3(0.012, 0.016, 0.03) + V3(0.03, 0.04, 0.07) * L.night
        var rig = LightRig(keyDir: V4(simd_normalize(V3(-0.35, 0.55, 0.8)), 0), keyCol: V4(fill, 0),
                           rimDir: V4(L.dir, 0), rimCol: V4(L.light * 0.8, 0),
                           ambTop: V4(L.zen * 0.9 + L.hor * 0.25 + warm, 0), ambBot: V4(L.shade * 0.9 + L.light * 0.05, 0),
                           fog: V4(L.hor, 0.0004))

        // ---- Claude, leaning on the basket rim
        var pose = Pose()
        pose.scale = 0.52
        let local = V3(0.02, 0.40, 0.04)
        let wp = root * V4(local, 1)
        pose.pos = V3(wp.x, wp.y, wp.z)
        let g = glance(t)
        pose.yaw = bYaw + mixf(0.42 + 0.12 * sinf(t * 0.05), 0.05, g)
        pose.roll = bRoll + 0.015 * sinf(t * 0.6)
        pose.pitch = 0.01 * sinf(t * 0.5)
        pose.open = eyeOpen(t)
        pose.look = V2(mixf(0.55 + 0.25 * sinf(t * 0.13), 0.0, g), mixf(0.05 + 0.08 * sinf(t * 0.21), 0.12, g))
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 0.1 * sinf(t * 0.7 + fi)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * 0.04
        }
        shared.drawMascot(e, cam: &cam, pose: shared.activity(pose, plan: plan, t: t), rig: &rig)

        // ---- the balloon
        e.setRenderPipelineState(objPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(vb, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        var u = CloudsObjU(model: root, params: V4(burn, 0, 0, 0))
        e.setVertexBytes(&u, length: MemoryLayout<CloudsObjU>.stride, index: 2)
        e.setFragmentBytes(&u, length: MemoryLayout<CloudsObjU>.stride, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)

        // ---- now and then another balloon far away, drifting out of the haze and back into it
        if let m = shared.world.moment("clouds.balloon", t: t, every: 420, lasts: 40, chance: 0.55, salt: 62) {
            let far = translation(V3(25 + 45 * m, -24 + 4 * m, -330)) * rotY(t * 0.02) * scaling(V3(repeating: 4.5))
            let haze = 1 - smooth(0, 0.2, m) * (1 - smooth(0.8, 1, m))
            var fu = CloudsObjU(model: far, params: V4(m > 0.45 && m < 0.5 ? 1 : 0, 1, 0.12 + 0.88 * haze, 0))
            e.setVertexBytes(&fu, length: MemoryLayout<CloudsObjU>.stride, index: 2)
            e.setFragmentBytes(&fu, length: MemoryLayout<CloudsObjU>.stride, index: 2)
            e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)
        }

        // ---- sky and the cloud sea behind everything
        e.setRenderPipelineState(skyPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentTexture(field, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }

    /// 0…1: every so often Claude turns from the view to glance at us for a few seconds.
    private func glance(_ t: Float) -> Float {
        let period: Float = 31
        let k = (t / period).rounded(.down)
        let start = hash2i(Int32(k), 77) * 18
        let ph = t - k * period - start
        return smooth(0, 0.9, ph) * (1 - smooth(4.5, 5.6, ph))
    }
}
