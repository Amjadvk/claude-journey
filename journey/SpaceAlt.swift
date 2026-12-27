// Clawper — the Deep Space stop. It is a, the flight over India; JOURNEY_SPACE=b|c shows the other candidates.
//   a  Home from orbit: over India, by the lights of its towns or by the sun (all of it in SpaceEarth.swift).
//   b  Nebula: inside a star-forming cloud, dust pillars backlit by a young cluster.
//   c  Rings: skimming just above a ring plane, a giant planet filling the sky.
// Same entry/exit channels and mascot drift as the original SpaceStop.
import Metal
import simd

final class SpaceAltStop: Stop {
    let name = "Deep Space"
    let arrives = Channel.up
    let leaves = Channel.down
    var pivot: Float { earth?.pivot ?? 6 }
    let gravity: Float = 0.25
    private let earth: EarthView?
    private let v: Character
    private let gpu: GPU
    private let shared: SharedObjects
    // (b and c only)
    private var bgPSO, starPSO: MTLRenderPipelineState!
    private var sky: MTLTexture!
    private var rocks: [RockMesh] = []
    private var dustVB: MTLBuffer!
    private var dustCount = 0
    private var t: Float = 120
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()

    private struct Chunk { var pos: V3; var scale: V3; var axis: V3; var spin: Float; var mesh: Int; var tone: Float; var seed: Float }
    private var chunks: [Chunk] = []
    // ring variant geometry
    private var ringP = V3(), ringA = V3(0, 1, 0)

    init(gpu: GPU, shared: SharedObjects, quality: Quality, variant: Character) throws {
        self.v = variant
        self.gpu = gpu
        self.shared = shared
        earth = variant == "a" ? try EarthView(gpu: gpu, shared: shared, quality: quality) : nil
        if earth != nil { return }
        bgPSO = try gpu.pso("fsq_vs", "spx_\(variant)_bg_fs")
        starPSO = try gpu.pso("space_star_vs", "star_fs", blend: .additive)

        // bake the far sky once, in strips so no single GPU pass runs long
        let n = variant == "b" ? (quality == .low ? 2048 : 3072) : quality.nebula
        let picture = gpu.tex(n, n / 2, GPU.hdr, [.renderTarget, .shaderRead], .private)
        sky = picture
        let bake = try gpu.pso("fsq_vs", "spx_\(variant)_bake_fs", samples: 1, depth: false)
        let strips = 16
        gpu.once("far sky", pieces: strips) { cmd, s in
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = picture
            rp.colorAttachments[0].loadAction = s == 0 ? .dontCare : .load
            rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                let h = n / 2 / strips
                e.setScissorRect(MTLScissorRect(x: 0, y: s * h, width: n, height: s == strips - 1 ? n / 2 - s * h : h))
                e.setRenderPipelineState(bake)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
        }
        if variant == "b" {
            // the volume is ray-marched with jitter; soften it so the grain never shows when magnified
            let tmp = gpu.tex(n, n / 2, GPU.hdr, [.renderTarget, .shaderRead], .private)
            let blur = try gpu.pso("fsq_vs", "spx_blur_fs", samples: 1, depth: false)
            for (src, dst, dir) in [(picture, tmp, SIMD2<Float>(1, 0)), (tmp, picture, SIMD2<Float>(0, 1))] {
                gpu.once("softer sky") { cmd, _ in
                    let rp = MTLRenderPassDescriptor()
                    rp.colorAttachments[0].texture = dst
                    rp.colorAttachments[0].loadAction = .dontCare
                    rp.colorAttachments[0].storeAction = .store
                    if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                        var d = dir
                        e.setRenderPipelineState(blur)
                        e.setFragmentTexture(src, index: 0)
                        e.setFragmentBytes(&d, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
                        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                        e.endEncoding()
                    }
                }
            }
        }

        let d = SpaceAltStop.layout(variant: variant, seed: 9191, gpu: gpu)
        rocks = d.rocks; chunks = d.chunks; ringP = d.ringP; ringA = d.ringA
        dustVB = gpu.buf(d.dust); dustCount = d.dust.count
    }

    /// The drifting chunks and grains (variant c) or the dust (b), laid out from a seed.
    private static func layout(variant: Character, seed: UInt64, gpu: GPU, rocks old: [RockMesh] = [])
        -> (rocks: [RockMesh], chunks: [Chunk], dust: [PtI], ringP: V3, ringA: V3) {
        var rng = Rng(seed)
        var dust: [PtI] = []
        var chunks: [Chunk] = []
        var rocks = old
        var ringP = V3(), ringA = V3(0, 1, 0)
        switch variant {
        case "c":
            // the ring plane sits ~1.3 units below the camera, the planet far ahead and to the right
            ringA = simd_normalize(V3(0, 1, 0.05))
            var P = V3(sinf(0.68) * 200, 0, -cosf(0.68) * 200)
            P += ringA * (-1.3 - simd_dot(P, ringA))          // camera height above the plane = 1.3
            ringP = P
            if rocks.isEmpty { rocks = [11.2, 23.7, 41.9].map { s in buildRockMesh(gpu: gpu, subdiv: 4, seed: s, rough: 0.55) { $0 } } }
            let many = 22 + Int(rng.next() * 24)             // some visits the ring is crowded, some sparse
            for _ in 0..<many {
                let x = rng.range(-16, 14), z = -rng.range(4, 46)
                if abs(x + 0.6) < 2.6 && z > -9 { continue }              // keep clear of the mascot's path
                var p = V3(x, 0, z)
                p += ringA * (-1.3 - simd_dot(p, ringA) + rng.range(-0.25, 0.35))
                let s = rng.range(0.08, 0.55) * (rng.next() < 0.12 ? 2.2 : 1)
                chunks.append(Chunk(pos: p, scale: V3(s, s * rng.range(0.6, 0.9), s * rng.range(0.7, 1)),
                                    axis: simd_normalize(V3(rng.range(-1, 1), 1, rng.range(-1, 1))),
                                    spin: rng.range(0.01, 0.06), mesh: Int(rng.next() * 3) % 3,
                                    tone: rng.range(4.5, 7.5), seed: rng.range(0, 20)))
            }
            for _ in 0..<1600 {          // fine ring grains right around us
                var p = V3(rng.range(-10, 10), 0, -rng.range(0.5, 24))
                p += ringA * (-1.3 - simd_dot(p, ringA) + rng.range(-0.15, 0.2))
                dust.append(PtI(pos: V4(p, 0.004), col: V4(V3(0.9, 0.86, 0.8) * rng.range(0.15, 0.6), 3)))
            }
        default:
            for _ in 0..<520 {
                dust.append(PtI(pos: V4(rng.range(-10, 10), rng.range(-5, 5), -rng.range(1.0, 22), 0.006),
                                col: V4(V3(1.0, 0.78, 0.6) * rng.range(0.15, 0.55), 2)))
            }
        }
        if dust.isEmpty { dust.append(PtI(pos: V4(0, 0, 0, 0), col: V4(0, 0, 0, 2))) }
        return (rocks, chunks, dust, ringP, ringA)
    }

    /// Each visit: a different stretch of ring and a different moment in the drift.
    private var yawOff: Float = 0
    func prepare(_ visit: Visit) {
        if let earth { return earth.prepare(visit) }
        plan = ActivityPlan(seed: visit.seed, options: [.nap, .hum, .curious])
        t = 60 + visit.r(1) * 900
        yawOff = (visit.r(2) - 0.5) * 0.08
        if visit.seed != 0 {
            let s = NightSky.sights[Int(visit.r(11) * 8.99)]
            turn = NightSky.turn(ra: s.x, dec: s.y, to: V3(-0.15, 0.14, -1), roll: (visit.r(12) - 0.5) * 1.2)
        }
        if visit.seed != 0 {
            let d = SpaceAltStop.layout(variant: v, seed: visit.seed, gpu: gpu, rocks: rocks)
            chunks = d.chunks
            dustVB = gpu.buf(d.dust); dustCount = d.dust.count
        }
    }

    /// which part of the real sky lies behind it this time
    private var turn = NightSky.turn(ra: 17.3, dec: -33, to: V3(-0.15, 0.14, -1), roll: 0.4)
    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) { earth?.prepass(cmd, phase: phase) }
    func step(dt: Float) {
        if let earth { return earth.step(dt: dt) }
        t += dt
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        if let earth { return earth.encode(e, size: size, phase: phase) }
        var offY: Float = 0
        var camPitch: Float = 0
        switch phase {
        case .idle: break
        case .arriving(let a):
            offY = -powf(1 - ease(a / 0.9), 1.6) * 7
            camPitch = -(1 - ease(a)) * 0.15
        case .leaving(let l):
            offY = -powf(ease(l / 0.6), 2) * 9
            camPitch = -ease(l / 0.7) * 0.35
        }
        let eye = V3(sinf(t * 0.05) * 0.18, sinf(t * 0.041) * 0.12, 0)
        let basePitch: Float = v == "c" ? 0.03 : 0.01
        let target = eye + dirFrom(yaw: -0.03 + yawOff + sinf(t * 0.02) * 0.02, pitch: basePitch + camPitch) * 10
        let fovy: Float = size.x / size.y < 1.4 ? 0.9 : 0.74
        var cam = Cam()
        cam.setup(eye: eye, target: target, fovy: fovy, size: size, time: t, far: 2000)

        var rig: LightRig
        switch v {
        case "b":
            let L = simd_normalize(V3(42, 30, -110))
            cam.sunDir = V4(L, 0)
            cam.sunCol = V4(1.6, 1.7, 1.9, 0)
            rig = LightRig(keyDir: V4(simd_normalize(V3(0.3, 0.35, 0.7)), 0), keyCol: V4(0.7, 0.8, 0.9, 0),
                           rimDir: V4(L, 0), rimCol: V4(1.1, 1.3, 1.45, 0),
                           ambTop: V4(0.03, 0.05, 0.06, 0), ambBot: V4(0.07, 0.035, 0.025, 0), fog: V4(0, 0, 0, 0))
        default:
            let L = simd_normalize(V3(-0.75, 0.38, -0.45))
            cam.sunDir = V4(L, 0)
            cam.sunCol = V4(2.3, 2.15, 1.95, 0)
            cam.p0 = V4(ringP, 92)
            cam.p1 = V4(ringA, t * 0.0015)
            cam.p2 = V4(1.25, 2.35, t, 0)
            rig = LightRig(keyDir: V4(simd_normalize(V3(-0.35, 0.45, 0.8)), 0), keyCol: V4(1.15, 1.08, 1.0, 0),
                           rimDir: V4(L, 0), rimCol: V4(1.3, 1.2, 1.05, 0),
                           ambTop: V4(0.03, 0.03, 0.035, 0), ambBot: V4(0.09, 0.08, 0.065, 0), fog: V4(0, 0, 0, 0))
        }

        e.setCullMode(.none)
        for c in chunks {
            let drift = simd_cross(ringA, V3(0, 0, 1)) * (t * 0.004)
            let model = translation(c.pos + drift + V3(0, offY * 0.05, 0)) * rotAxis(t * c.spin + c.seed, c.axis) * scaling(c.scale)
            var ru = RockU(model: model, contact: V4(), params: V4(0, 0, c.tone, c.seed * 7))
            shared.drawRock(e, mesh: rocks[c.mesh], cam: &cam, u: &ru, rig: &rig)
        }

        var pose = Pose()
        pose.scale = 0.62
        let px = -0.6 + 1.5 * sinf(t * 0.029 + 1.0) + 0.3 * sinf(t * 0.071)
        let py = 0.1 + 0.75 * sinf(t * 0.041 + 0.4) + offY + (v == "c" ? 0.15 : 0)
        let pz = -6.0 + 1.3 * sinf(t * 0.023 + 2.0)
        pose.pos = V3(px, py, pz)
        pose.yaw = 0.35 * sinf(t * 0.037) - 0.1
        pose.roll = 0.28 * sinf(t * 0.053 + 1)
        pose.pitch = 0.18 * sinf(t * 0.061)
        pose.open = eyeOpen(t)
        pose.look = V2(0.7 * sinf(t * 0.08), 0.3 * sinf(t * 0.06 + 1))
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 0.3 + 0.28 * sinf(t * 0.55 + fi * 0.9)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * (0.12 + 0.08 * sinf(t * 0.4 + fi * 1.7))
        }
        shared.drawMascot(e, cam: &cam, pose: shared.activity(pose, plan: plan, t: t), rig: &rig)

        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentTexture(sky, index: 0)
        var su = StarU(turn: turn, bright: v == "b" ? 0.8 : 1.1, haze: v == "c" ? 0.03 : 0, twinkle: 0)
        e.setFragmentBytes(&su, length: MemoryLayout<StarU>.stride, index: 3)
        e.setFragmentTexture(shared.sky.milky, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // the real stars, behind the planet, its air and its rings
        if v != "b" { su.ball = V4(cam.p0.x - cam.camPos.x, cam.p0.y - cam.camPos.y, cam.p0.z - cam.camPos.z, cam.p0.w) }
        su.more.z = v == "b" ? 2 : 3
        e.setVertexTexture(sky, index: 0)
        shared.sky.draw(e, cam: &cam, u: &su, pso: starPSO)

        shared.drawPoints(e, buffer: dustVB, count: dustCount, cam: &cam)
    }
}
