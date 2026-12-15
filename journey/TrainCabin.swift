// Claude Journey — the original train stop (JOURNEY_TRAIN=cabin): a window seat on a night train. The mascot sits on the edge of a velvet seat,
// a little lamp on the sill, a moonlit valley sliding past outside.
// Arriving: the train is still in a tunnel (dark, lamps sweeping past) and bursts out into the valley.
// Leaving: rain starts on the glass, the view outside blurs, and the camera drifts up to the wet window.
import Metal
import simd

/// Layout of the compartment (metres, carriage frame). Mirrored in 50_train.metal.
enum TrainGeo {
    static let wallX: Float = -0.75          // window wall plane
    static let endZ: Float = -1.12           // compartment end wall
    static let winZ: Float = -0.25           // centre of the window beside the seat
    static let cushionTop: Float = 0.485
    static let cushionFront: Float = -0.495
    static let lampPos = V3(-0.685, 0.80, -0.02)
    static let lampCol = V3(1.0, 0.74, 0.50)
    static let moonDir = simd_normalize(V3(-0.9, 0.11, 0.06))
    static let moonCol = V3(0.30, 0.40, 0.66)
    static let speed: Float = 24              // m/s
}

final class TrainCabinStop: Stop {
    let name = "The Train"
    let arrives = Channel.dark
    let leaves = Channel.glass
    /// the camera sits beside the corridor wall: a second screen may only turn a little
    let viewYawLimit: Float = 1.0
    private let gpu: GPU
    private let shared: SharedObjects
    private let roomPSO, wallPSO: MTLRenderPipelineState
    private let roomVB, roomIB: MTLBuffer
    private let roomCount: Int
    private var t: Float = 40

    private struct Box { var c: V3; var h: V3; var r: Float; var n: Int; var mat: Float }

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        roomPSO = try gpu.pso("train_room_vs", "train_room_fs")
        wallPSO = try gpu.pso("train_wall_vs", "train_wall_fs")

        // materials: 0 seat cushion, 1 tufted backrest, 2 walnut, 3 carpet, 4 end wall, 5 lamp shade,
        //            6 brass, 7 ceiling, 8 ceramic mug, 9 corridor wall
        let ct = TrainGeo.cushionTop
        let boxes: [Box] = [
            Box(c: V3(-0.265, ct - 0.06, -0.735), h: V3(0.465, 0.06, 0.24), r: 0.05, n: 30, mat: 0),     // cushion
            Box(c: V3(-0.265, 0.19, -0.77), h: V3(0.45, 0.19, 0.2), r: 0.02, n: 6, mat: 2),             // seat base
            Box(c: V3(-0.265, 0.90, -1.02), h: V3(0.465, 0.42, 0.075), r: 0.06, n: 14, mat: 1),          // backrest
            Box(c: V3(-0.265, 1.30, -0.985), h: V3(0.45, 0.065, 0.07), r: 0.055, n: 10, mat: 0),         // headroll
            Box(c: V3(0.215, 0.37, -0.79), h: V3(0.028, 0.37, 0.25), r: 0.02, n: 6, mat: 2),             // aisle side panel
            Box(c: V3(0.215, 0.755, -0.79), h: V3(0.05, 0.03, 0.23), r: 0.028, n: 8, mat: 0),            // armrest
            Box(c: V3(0.10, 1.10, -1.135), h: V3(0.87, 1.11, 0.02), r: 0.01, n: 4, mat: 4),              // end wall
            Box(c: V3(0.10, -0.01, 1.4), h: V3(0.87, 0.01, 2.6), r: 0.005, n: 4, mat: 3),                // floor
            Box(c: V3(0.10, 2.22, 1.4), h: V3(0.87, 0.01, 2.6), r: 0.005, n: 4, mat: 7),                 // ceiling
            Box(c: V3(0.98, 1.10, 1.4), h: V3(0.01, 1.11, 2.6), r: 0.005, n: 4, mat: 9),                 // corridor wall
            Box(c: V3(-0.69, 0.6175, 0.2), h: V3(0.06, 0.0175, 1.33), r: 0.012, n: 6, mat: 2),           // window sill ledge
            Box(c: V3(-0.685, 0.643, -0.02), h: V3(0.042, 0.008, 0.042), r: 0.007, n: 6, mat: 6),       // lamp base
            Box(c: V3(-0.685, 0.70, -0.02), h: V3(0.007, 0.056, 0.007), r: 0.006, n: 4, mat: 6),        // lamp stem
            Box(c: TrainGeo.lampPos, h: V3(0.072, 0.052, 0.072), r: 0.03, n: 10, mat: 5),               // lamp shade
            Box(c: V3(-0.47, 1.90, 0.4), h: V3(0.011, 0.011, 1.52), r: 0.01, n: 4, mat: 6),              // luggage rack rails
            Box(c: V3(-0.60, 1.90, 0.4), h: V3(0.011, 0.011, 1.52), r: 0.01, n: 4, mat: 6),
            Box(c: V3(-0.61, 1.90, -0.95), h: V3(0.14, 0.008, 0.012), r: 0.006, n: 4, mat: 6),          // rack brackets
            Box(c: V3(-0.61, 1.90, 0.65), h: V3(0.14, 0.008, 0.012), r: 0.006, n: 4, mat: 6),
        ]
        var v: [MVert] = [], idx: [UInt32] = []
        for b in boxes { SharedObjects.roundedBox(&v, &idx, half: b.h, r: b.r, n: b.n, part: b.mat, offset: b.c) }
        roomVB = gpu.buf(v); roomIB = gpu.buf(idx); roomCount = idx.count
    }

    func step(dt: Float) { t += dt }

    /// A rail joint: a short, damped knock (d = metres travelled since the joint).
    private func knock(_ z: Float) -> Float {
        let d = z.truncatingRemainder(dividingBy: 25)
        return d < 5 ? expf(-d * 1.1) * sinf(d * 2.4) : 0
    }

    /// 0…1: every so often the mascot turns from the window to glance at us for a few seconds.
    private func glance(_ t: Float) -> Float {
        let period: Float = 27
        let k = (t / period).rounded(.down)
        let start = 8 + hash2i(Int32(k), 21) * 10
        let ph = t - k * period - start
        return smooth(0, 1.1, ph) * (1 - smooth(3.6, 5.0, ph))
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        var lampI: Float = 1, moonI: Float = 1, rain: Float = 0, blur: Float = 0, town: Float = 0, dolly: Float = 0, turn: Float = 0
        var portal: Float = -1e5
        switch phase {
        case .idle: break
        case .arriving(let a):
            // the tunnel mouth sweeps past the window at train speed around a ≈ 0.55
            portal = TrainGeo.winZ + (0.55 - a) * 900
            lampI = mixf(0.12, 1, smooth(0.5, 0.78, a))
            moonI = smooth(0.5, 0.78, a)
        case .leaving(let l):
            rain = smooth(0.02, 0.4, l)
            blur = smooth(0.1, 0.55, l)
            town = smooth(0.1, 0.45, l)
            dolly = ease(clamp01(l / 0.62))
            // turn to face the window first, then move in, so the frame never lands on bare wall
            turn = ease(clamp01(l / 0.5))
        }
        let trainZ = TrainGeo.speed * t
        var idle = false
        if case .idle = phase { idle = true }

        // the hour: day, a cool dawn, or night (the evening look is the original moonlit one)
        let world = shared.world
        let day = world.day
        let dawn = world.morning ? world.dusk : 0
        moonI *= (1 - day) * (1 - 0.7 * dawn)
        lampI *= 1 - 0.35 * day

        // ---- moments: a station platform streaks past; another train rushes by on the next track
        var stationRel: Float = 1e5, passFront: Float = 1e5, passCover: Float = 0
        if idle, let p = world.moment("train.station", t: t, every: 380, lasts: 10, chance: 0.55, salt: 31) {
            stationRel = TrainGeo.winZ + (0.5 - p) * TrainGeo.speed * 10
        }
        if idle, let p = world.moment("train.passing", t: t, every: 330, lasts: 8, chance: 0.5, salt: 32) {
            passFront = TrainGeo.winZ + (0.35 - p) * 8 * 54
            let u = TrainGeo.winZ - passFront
            passCover = smooth(0, 4, u) * (1 - smooth(196, 200, u))
            moonI *= 1 - 0.75 * passCover
        }

        // tunnel lamps: every 30 m on the tunnel wall; the nearest one lights the compartment as it passes
        let k = ((trainZ + TrainGeo.winZ) / 30).rounded()
        let lampRel = k * 30 - trainZ
        var passI: Float = lampRel < portal ? expf(-powf((lampRel - TrainGeo.winZ) / 2.2, 2)) : 0
        var passRel = lampRel
        if stationRel < 1e4 {
            // the platform lamps sweep their light through the compartment as they pass
            let rel0 = stationRel - TrainGeo.winZ
            let k = (rel0 / 15).rounded()
            let lr = TrainGeo.winZ + rel0 - k * 15
            if abs(rel0 - k * 15) < 62 {
                passI = max(passI, 0.45 * (1 - 0.85 * day) * expf(-powf((lr - TrainGeo.winZ) / 2.6, 2)))
                passRel = lr
            }
        }
        if passCover > 0 {
            // warm flicker from the other train's windows
            let flick: Float = 0.75 + 0.25 * sinf(t * 37)
            passI = max(passI, 0.22 * passCover * flick * (1 - 0.7 * day))
            passRel = TrainGeo.winZ
        }

        // the carriage: rail joints under both bogies, and a slow sway
        let bump = knock(trainZ) + knock(trainZ + 2.6) + 0.7 * (knock(trainZ + 17) + knock(trainZ + 19.6))
        let bumpLag = knock(trainZ - 0.8) + knock(trainZ + 1.8) + 0.7 * (knock(trainZ + 16.2) + knock(trainZ + 18.8))
        let sway = V3(0.004 * sinf(t * 0.7) + 0.0015 * sinf(t * 1.9), 0.0022 * bump, 0)

        // camera: across from the mascot, on the opposite seat
        let narrow = size.x / size.y < 1.4
        // seated across and to the right, so the window and the valley outside fill more of the frame
        // beside the mascot near the corridor wall, so Claude is seen almost side-on (~80°)
        // against the window, and the view outside fills most of the frame
        var eye0 = V3(0.94, 1.10, 0.12) + V3(0.012 * sinf(t * 0.05), 0.008 * sinf(t * 0.043), 0)
        if narrow { eye0 += V3(-0.05, 0.04, 0.25) }
        let look0 = V3(-0.70, 0.84, -0.48)
        let dir0 = simd_normalize(look0 - eye0)
        let eyeC = V3(-0.50, 1.06, 0.10)
        let dirC = simd_normalize(V3(-1, -0.02, -0.12))
        let eye = eye0 + (eyeC - eye0) * dolly + sway * (1 - 0.6 * dolly)
        // aim at a point out beyond the glass, so the window stays in frame all the way in
        let winC = V3(TrainGeo.wallX, 1.08, TrainGeo.winZ)
        let lookT = look0 + (winC - look0) * turn
        let toWin = simd_normalize(lookT - eye)
        let dir = turn > 0 ? simd_normalize(toWin + (dirC - toWin) * smooth(0.55, 1, dolly)) : dir0
        let fov0: Float = 0.88
        let fovy = mixf(narrow ? fov0 + 0.08 : fov0, 0.56, dolly)

        var cam = Cam()
        cam.setup(eye: eye, target: eye + dir, fovy: fovy, size: size, time: t, near: 0.03, far: 4000)

        // mascot: sitting on the cushion edge, legs dangling, looking out of the window
        let g = glance(t)
        var pose = Pose()
        pose.scale = 0.55
        pose.pos = V3(-0.33, TrainGeo.cushionTop - 0.012 + 0.0035 * bumpLag, -0.44)
        pose.yaw = mixf(-0.45 + 0.05 * sinf(t * 0.21), 0.18, g)
        pose.roll = 0.012 * sinf(t * 0.7 + 0.5)
        pose.pitch = -0.015 * bumpLag
        pose.open = eyeOpen(t)
        pose.look = V2(mixf(-0.7 + 0.2 * sinf(t * 0.31), 0.0, g), mixf(0.02 + 0.08 * sinf(t * 0.23), 0.12, g))
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 0.98 + 0.2 * sinf(t * 1.25 + (i % 2 == 0 ? 0 : 2.6) + fi * 0.3)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * (0.03 + 0.025 * sinf(t * 0.9 + fi))
        }

        let lampPos = TrainGeo.lampPos
        cam.sunDir = V4(TrainGeo.moonDir, pose.yaw)
        cam.sunCol = V4(TrainGeo.moonCol, 0)
        cam.p0 = V4(lampPos, lampI)
        cam.p1 = V4(trainZ.truncatingRemainder(dividingBy: 100_000), portal, rain, blur)
        cam.p2 = V4(moonI, passI, passRel, town)
        var x = [V4(day, dawn, world.night, 0), V4(stationRel, passFront, passCover, 0), V4(0, 0, 0, 0), V4(0, 0, 0, 0)]
        cam.p3 = V4(pose.pos, pose.scale)

        // lights on the mascot: lamp as key, moonlight (or a passing tunnel lamp) from the window as rim
        let mc = pose.pos + V3(0, 0.2, 0)
        let toLamp = lampPos - mc
        let lampK = lampI * 0.30 / (simd_length_squared(toLamp) + 0.04)
        let tunnelLamp = V3(TrainGeo.wallX - 1.7, 1.9, passRel)
        var rimDir = TrainGeo.moonDir
        var rimCol = TrainGeo.moonCol * moonI * 1.25
        if passI > 0.01 {
            let pd = simd_normalize(tunnelLamp - mc)
            rimDir = simd_normalize(rimDir * moonI + pd * passI * 2)
            rimCol += V3(1.0, 0.8, 0.58) * passI * 1.1
        }
        // daylight from the window: a soft overcast fill (cool at dawn)
        let dayL = day + 0.35 * dawn
        let dayCol = simd_mix(V3(0.16, 0.20, 0.30), V3(0.30, 0.31, 0.32), V3(repeating: dayL > 0 ? day / dayL : 0)) * dayL
        rimDir = simd_normalize(rimDir * (moonI + 0.01) + simd_normalize(V3(-1, 0.25, 0.1)) * dayL * 2)
        rimCol += dayCol * 0.9
        var rig = LightRig(keyDir: V4(simd_normalize(toLamp), 0), keyCol: V4(TrainGeo.lampCol * lampK, 0),
                           rimDir: V4(rimDir, 0), rimCol: V4(rimCol, 0),
                           ambTop: V4(V3(0.030, 0.026, 0.024) * lampI + V3(0.018, 0.024, 0.042) * min(1, lampI * 1.3) + V3(0.004, 0.006, 0.012) * moonI, 0),
                           ambBot: V4(V3(0.016, 0.010, 0.008) * lampI, 0), fog: V4(0, 0, 0, 0))
        rig.ambTop += V4(dayCol * 0.12, 0)
        rig.ambBot += V4(dayCol * 0.05, 0)

        e.setRenderPipelineState(roomPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back)
        e.setFrontFacing(.counterClockwise)
        e.setVertexBuffer(roomVB, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&x, length: MemoryLayout<V4>.stride * 4, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: roomCount, indexType: .uint32, indexBuffer: roomIB, indexBufferOffset: 0)
        e.setCullMode(.none)

        shared.drawMascot(e, cam: &cam, pose: pose, rig: &rig)

        e.setRenderPipelineState(wallPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&x, length: MemoryLayout<V4>.stride * 4, index: 2)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
}

