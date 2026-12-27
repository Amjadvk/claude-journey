// Claude Journey — stop 2: deep space. The mascot drifts freely through a nebula past a ringed
// gas giant, with asteroids tumbling by. Arriving: it rises into view. Leaving: it sinks away below.
import Metal
import simd

final class SpaceStop: Stop {
    let name = "Deep Space"
    let arrives = Channel.up
    let leaves = Channel.down
    let pivot: Float = 6, gravity: Float = 0.25
    private let gpu: GPU
    private let shared: SharedObjects
    private let bgPSO, starPSO: MTLRenderPipelineState
    private let nebula: MTLTexture
    private let asteroid: RockMesh
    private let dustVB: MTLBuffer
    private let dustCount: Int
    private var t: Float = 120

    private struct Roid { var pos: V3; var scale: V3; var axis: V3; var spin: Float; var drift: Float; var seed: Float }
    private let roids: [Roid]

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        bgPSO = try gpu.pso("fsq_vs", "space_bg_fs")
        starPSO = try gpu.pso("space_star_vs", "star_fs", blend: .additive)
        asteroid = buildRockMesh(gpu: gpu, subdiv: 4, seed: 11.2, rough: 0.7) { $0 }

        // bake the nebula / galaxy panorama once
        let n = quality.nebula
        let picture = gpu.tex(n, n / 2, GPU.hdr, [.renderTarget, .shaderRead], .private)
        nebula = picture
        let bake = try gpu.pso("fsq_vs", "neb_bake_fs", samples: 1, depth: false)
        gpu.once("nebula", pieces: 16) { cmd, k in
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = picture
            rp.colorAttachments[0].loadAction = k == 0 ? .dontCare : .load
            rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                e.setScissorRect(MTLScissorRect(x: 0, y: n / 32 * k, width: n, height: n / 32))
                e.setRenderPipelineState(bake)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
        }

        var rng = Rng(4242)
        roids = [
            Roid(pos: V3(-5.2, 2.1, -13), scale: V3(0.55, 0.42, 0.5), axis: V3(0.3, 1, 0.2), spin: 0.05, drift: 0.02, seed: 1),
            Roid(pos: V3(2.4, 2.9, -17), scale: V3(0.9, 0.7, 0.8), axis: V3(1, 0.4, 0.1), spin: 0.03, drift: 0.015, seed: 2),
            Roid(pos: V3(-2.6, -2.3, -9.5), scale: V3(0.3, 0.24, 0.28), axis: V3(0.2, 0.3, 1), spin: 0.09, drift: 0.03, seed: 3),
            Roid(pos: V3(-8.5, -1.2, -24), scale: V3(1.6, 1.2, 1.4), axis: V3(0.5, 1, 0.5), spin: 0.02, drift: 0.01, seed: 4),
            Roid(pos: V3(-3.8, 0.6, -30), scale: V3(0.8, 0.6, 0.7), axis: V3(1, 1, 0), spin: 0.03, drift: 0.01, seed: 5),
            Roid(pos: V3(1.0, -3.4, -14), scale: V3(0.4, 0.3, 0.36), axis: V3(0.1, 1, 0.8), spin: 0.07, drift: 0.02, seed: 6),
        ]
        var dust: [PtI] = []
        for _ in 0..<420 {
            dust.append(PtI(pos: V4(rng.range(-10, 10), rng.range(-5, 5), -rng.range(1.0, 22), 0.006),
                            col: V4(0.65, 0.72, 1.0, 2) * rng.range(0.25, 0.8) + V4(0, 0, 0, 2 - 2 * 0)))
        }
        for i in 0..<dust.count { dust[i].col.w = 2 }
        dustVB = gpu.buf(dust); dustCount = dust.count
    }

    /// which part of the real sky lies behind it this time
    private var sky = NightSky.turn(ra: 5.5, dec: 1, to: V3(-0.22, 0.10, -1), roll: 0.35)
    func prepare(_ visit: Visit) {
        guard visit.seed != 0 else { return }
        let s = NightSky.sights[Int(visit.r(11) * 8.99)]
        sky = NightSky.turn(ra: s.x, dec: s.y, to: V3(-0.22, 0.10, -1), roll: (visit.r(12) - 0.5) * 1.2)
    }

    func step(dt: Float) { t += dt }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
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
        let target = eye + dirFrom(yaw: -0.03 + sinf(t * 0.02) * 0.02, pitch: 0.01 + camPitch) * 10
        let fovy: Float = size.x / size.y < 1.4 ? 0.9 : 0.74
        var cam = Cam()
        cam.setup(eye: eye, target: target, fovy: fovy, size: size, time: t, far: 2000)
        let L = simd_normalize(V3(-0.72, 0.32, 0.48))
        cam.sunDir = V4(L, 0)
        cam.sunCol = V4(2.3, 2.15, 1.95, 0)
        cam.p0 = V4(10.5, -6.2, -32, 7.2)
        cam.p1 = V4(simd_normalize(V3(0.38, 1, 0.14)), t * 0.004)
        cam.p2 = V4(t * 0.0012, 1.35, 2.25, 0)
        // rare moments: a slow comet, a small moon crossing the planet
        let w = shared.world
        let comet = w.moment("space.comet", t: t, every: 400, lasts: 28, chance: 0.5, salt: 21)
        let transit = w.moment("space.transit", t: t, every: 540, lasts: 40, chance: 0.5, salt: 22)
        cam.p3 = V4(comet ?? -1, transit ?? -1, 0, 0)

        var rig = LightRig(keyDir: V4(L, 0), keyCol: V4(1.55, 1.42, 1.3, 0),
                           rimDir: V4(simd_normalize(V3(0.7, 0.3, -0.6)), 0), rimCol: V4(0.55, 0.32, 1.0, 0) * 0.9,
                           ambTop: V4(0.035, 0.04, 0.07, 0), ambBot: V4(0.03, 0.02, 0.045, 0), fog: V4(0, 0, 0, 0))

        e.setCullMode(.none)
        for r in roids {
            let x = r.pos.x + sinf(t * r.drift + r.seed) * 0.8
            let model = translation(V3(x, r.pos.y + offY * 0.15, r.pos.z)) * rotAxis(t * r.spin + r.seed, r.axis) * scaling(r.scale)
            var ru = RockU(model: model, contact: V4(), params: V4(0, 0.15, 1.1, r.seed * 7))
            shared.drawRock(e, mesh: asteroid, cam: &cam, u: &ru, rig: &rig)
        }

        var pose = Pose()
        pose.scale = 0.62
        let px = -0.6 + 1.5 * sinf(t * 0.029 + 1.0) + 0.3 * sinf(t * 0.071)
        let py = 0.1 + 0.75 * sinf(t * 0.041 + 0.4) + offY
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
        shared.drawMascot(e, cam: &cam, pose: pose, rig: &rig)

        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentTexture(nebula, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // the real stars, turning slowly with the nebula, behind the planet and its rings
        let a = cam.p2.x, R = M3(rows: [V3(cosf(a), 0, sinf(a)), V3(0, 1, 0), V3(-sinf(a), 0, cosf(a))]) * sky
        var su = StarU(turn: R, bright: 1.1, haze: 0, twinkle: 0)
        su.ball = V4(cam.p0.x - cam.camPos.x, cam.p0.y - cam.camPos.y, cam.p0.z - cam.camPos.z, cam.p0.w)
        shared.sky.draw(e, cam: &cam, u: &su, pso: starPSO)

        shared.drawPoints(e, buffer: dustVB, count: dustCount, cam: &cam)
    }
}
