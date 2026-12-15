// Clawper — stop: the night train, from its roof. The mascot sits near the edge of a carriage roof,
// facing out over a moonlit valley as the train runs slow and steady through the night; the carriages ahead
// glow with warm windows. (JOURNEY_TRAIN=cabin shows the original window seat inside instead.)
// Arriving: the train is still in a tunnel (dark, lamps sweeping over the roof) and slides out into the valley.
// Leaving: rain starts, the camera drifts out past the roof edge toward the valley, and the drops gather on
// the glass between us and the view, ready for the Rainy Window.
import Foundation
import Metal
import simd

/// Layout of the roof scene (metres; same frame as the old compartment: floor y = 0, the window wall at
/// x = -0.75, the train running toward +z). Mirrored in 51_train_roof.metal.
enum RoofGeo {
    static let carX: Float = 0.6            // carriage centre line
    static let halfW: Float = 1.42          // half the carriage width
    static let roofY: Float = 2.62          // the flat top of the roof
    static let carLen: Float = 19.4         // one carriage
    static let pitch: Float = 20.4          // carriage spacing (with the gangway)
    static let speed: Float = 12            // m/s: an unhurried night train
    static let moonDir = simd_normalize(V3(-0.50, 0.19, 0.85))
    static let moonCol = V3(0.30, 0.40, 0.66)
    static let seat = V3(-0.42, roofY, 0.6)
}

final class TrainStop: Stop {
    let name = "The Train"
    let arrives = Channel.dark
    let leaves = Channel.glass
    let viewYawLimit: Float = 0.6
    private let gpu: GPU
    private let shared: SharedObjects
    private let carPSO, bgPSO: MTLRenderPipelineState
    private let carVB, carIB: MTLBuffer
    private let carCount: Int
    private var t: Float = 40
    /// what the mascot gets up to this visit
    private var plan = ActivityPlan()
    /// where along the line the train is (picks the stretch of valley we see)
    private var trackStart: Float = 0

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        carPSO = try gpu.pso("troof_car_vs", "troof_car_fs")
        bgPSO = try gpu.pso("fsq_vs", "troof_bg_fs")

        // the carriages: three behind ours, ours, six ahead; each a long rounded box with a few roof
        // fittings. Material in pos.w (0 body, 1 roof fitting, 2 gangway bellows), carriage centre z in nrm.w
        var v: [MVert] = [], idx: [UInt32] = []
        for k in -3...6 {
            let zc = Float(k) * RoofGeo.pitch + 0.6
            let body = RoofGeo.roofY / 2 - 0.25
            var first = v.count
            SharedObjects.roundedBox(&v, &idx, half: V3(RoofGeo.halfW, RoofGeo.roofY / 2 + 0.25, RoofGeo.carLen / 2),
                                     r: 0.34, n: k == 0 ? 16 : 8, part: 0, offset: V3(RoofGeo.carX, body, zc))
            // roof vents along the centre line
            for j in 0..<4 {
                SharedObjects.roundedBox(&v, &idx, half: V3(0.22, 0.07, 0.3), r: 0.05, n: 4, part: 1,
                                         offset: V3(RoofGeo.carX + 0.35, RoofGeo.roofY + 0.05, zc - 6.5 + Float(j) * 4.3))
            }
            // the gangway bellows between this carriage and the next
            SharedObjects.roundedBox(&v, &idx, half: V3(RoofGeo.halfW * 0.72, RoofGeo.roofY / 2 - 0.1, 0.62), r: 0.12, n: 4, part: 2,
                                     offset: V3(RoofGeo.carX, RoofGeo.roofY / 2 - 0.05, zc + RoofGeo.pitch / 2))
            while first < v.count { v[first].nrm.w = zc; first += 1 }
        }
        carVB = gpu.buf(v); carIB = gpu.buf(idx); carCount = idx.count
    }

    func step(dt: Float) { t += dt }

    // ------------------------------------------------------------------ this visit
    private var mist: Float = 0, glanceSeed: Float = 0
    func prepare(_ visit: Visit) {
        plan = ActivityPlan(seed: visit.seed, options: [.recline, .hum, .nap])
        mist = 0
        guard visit.seed != 0 else { return }
        t = 40 + visit.r(1) * 1200
        trackStart = visit.r(2) * 90_000
        glanceSeed = visit.r(3) * 100
        // after a wet day the valley lies under mist
        mist = min(1, shared.world.season.mist * (0.5 + visit.r(4)) + 0.7 * visit.wet)
    }

    /// The moon's phase today, 0 new … 0.5 full … 1 (from a known new moon and the synodic month).
    private func moonPhase() -> Float {
        let w = shared.world
        guard let d = Calendar.current.date(from: DateComponents(year: w.year, month: w.month, day: w.dayOfMonth, hour: 21)) else { return 0.5 }
        let ref = Date(timeIntervalSince1970: 947_182_440)          // 2000-01-06 18:14 UTC, a new moon
        let days = d.timeIntervalSince(ref) / 86400
        let f = (days / 29.530588).truncatingRemainder(dividingBy: 1)
        return Float(f < 0 ? f + 1 : f)
    }

    /// 0…1: every so often the mascot looks back over its shoulder at us for a few seconds.
    private func glance(_ t: Float) -> Float {
        let period: Float = 41
        let k = ((t + glanceSeed) / period).rounded(.down)
        let start = 12 + hash2i(Int32(k), 23) * 16
        let ph = t + glanceSeed - k * period - start
        return smooth(0, 1.4, ph) * (1 - smooth(4.5, 6.2, ph))
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        var portal: Float = -1e5, rain: Float = 0, blur: Float = 0, town: Float = 0, out: Float = 0, dark: Float = 0
        switch phase {
        case .idle: break
        case .arriving(let a):
            // the tunnel mouth slides back over us around a ≈ 0.55
            portal = RoofGeo.seat.z + (0.55 - a) * 360
            dark = 1 - smooth(0.45, 0.75, a)
        case .leaving(let l):
            rain = smooth(0.02, 0.45, l)
            blur = smooth(0.15, 0.6, l)
            town = smooth(0.1, 0.45, l)
            out = ease(clamp01(l / 0.62))
        }
        var idle = false
        if case .idle = phase { idle = true }
        let trainZ = trackStart + RoofGeo.speed * t

        let world = shared.world
        let day = world.day
        let dawn = world.morning ? world.dusk : 0
        let ph = moonPhase()
        let lit = 0.5 - 0.5 * cosf(2 * .pi * ph)                   // how much of the moon is lit
        let moonI = (1 - day) * (1 - 0.7 * dawn) * (0.3 + 0.7 * lit) * (1 - 0.85 * dark)
        let winI = (1 - 0.8 * day) * (1 - 0.2 * dawn)             // the carriages' warm windows

        // ---- moments: a little station sweeps past, another train passes, (once in a while) shooting stars
        var stationRel: Float = 1e5, passFront: Float = 1e5, passCover: Float = 0, meteors: Float = -1
        if idle, let p = world.moment("train.station", t: t, every: 380, lasts: 10, chance: 0.55, salt: 31) {
            stationRel = RoofGeo.seat.z + (0.5 - p) * RoofGeo.speed * 14
        }
        if idle, let p = world.moment("train.passing", t: t, every: 330, lasts: 8, chance: 0.5, salt: 32) {
            passFront = RoofGeo.seat.z + (0.35 - p) * 8 * 42
            let u = RoofGeo.seat.z - passFront
            passCover = smooth(0, 4, u) * (1 - smooth(196, 200, u))
        }
        if idle, day < 0.5, let p = world.moment("train.meteors", t: t, every: 3600, lasts: 70, chance: 0, salt: 33) { meteors = p }

        // the carriage rocks gently over the joints
        let sway = V3(0.006 * sinf(t * 0.6) + 0.002 * sinf(t * 1.7), 0.003 * sinf(t * 2.3) * sinf(t * 0.37), 0)

        // ---- camera: just off the valley side of the roof, behind the mascot, looking ahead along the
        // straight line: the carriages in front recede to the same point the land streams out of
        let narrow = size.x / size.y < 1.4
        var eye0 = V3(-1.15, 3.22, -2.45) + V3(0.03 * sinf(t * 0.05), 0.015 * sinf(t * 0.043), 0.02 * sinf(t * 0.031))
        if narrow { eye0 += V3(-0.1, 0.08, -0.6) }
        var dir0 = simd_normalize(V3(-0.12, -0.035, 1.0))
        if case .arriving(let a) = phase {
            // look ahead along the line for the tunnel mouth, then turn out to the valley as we leave it
            let k = ease(clamp01((a - 0.45) / 0.45))
            dir0 = simd_normalize(simd_normalize(V3(-0.12, 0.0, 1)) * (1 - k) + dir0 * k)
        }
        // leaving: drift out past the roof edge and turn to face the valley (no roof left in view)
        let eyeL = V3(-2.6, 3.25, 1.6)
        let dirL = simd_normalize(V3(-1, 0.02, 0.18))
        let eye = eye0 + (eyeL - eye0) * out + sway
        let dir = simd_normalize(dir0 + (dirL - dir0) * ease(clamp01(out * 1.3)))
        let fovy: Float = mixf(narrow ? 0.96 : 0.86, 0.7, out)
        var cam = Cam()
        cam.setup(eye: eye, target: eye + dir, fovy: fovy, size: size, time: t, near: 0.03, far: 4000)

        // ---- the mascot, sitting near the edge looking out; now and then it looks back at us
        let g = glance(t)
        var pose = Pose()
        pose.scale = 0.55
        pose.pos = RoofGeo.seat + V3(0, 0.002 + sway.y, 0)
        let toCam = eye0 - pose.pos
        let out0: Float = atan2f(-1, 0.75)                       // facing out over the valley, a little ahead
        pose.yaw = mixf(out0 + 0.08 * sinf(t * 0.11), atan2f(toCam.x, toCam.z) - 0.35, g * 0.85)
        pose.roll = 0.015 * sinf(t * 0.6 + 0.5)
        pose.pitch = -0.02 + 0.01 * sinf(t * 0.9)
        pose.open = eyeOpen(t)
        let stargaze = smooth(0.4, 0.9, sinf(t * 0.047 + 1.1))   // tilts its gaze up to the sky for a while
        pose.look = V2(mixf(0.25 * sinf(t * 0.13), 0.0, g), mixf(0.08 + 0.55 * stargaze + 0.05 * sinf(t * 0.21), 0.1, g))
        for i in 0..<4 {
            let fi = Float(i)
            pose.legPitch[i] = 0.6 + 0.12 * sinf(t * 0.8 + fi * 1.4)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * 0.05
        }

        let tod = V4(day, dawn, world.night, 0)
        cam.sunDir = V4(RoofGeo.moonDir, dark)
        cam.sunCol = V4(RoofGeo.moonCol, 0)
        cam.p0 = V4(0, 0, 0, winI)
        cam.p1 = V4(trainZ.truncatingRemainder(dividingBy: 100_000), -1e5, rain, blur)
        cam.p2 = V4(moonI, 0, 0, town)
        cam.p3 = V4(pose.pos, meteors)
        let sea = world.season
        var x = [tod, V4(stationRel, passFront, passCover, 0),
                 V4(sea.lush, sea.dry, max(mist, sea.mist * 0.5), ph < 0.001 ? 0.001 : ph), V4(1, portal, 0, 0)]

        // ---- light on the mascot and the roof: the moon in front (rim), a cool sky fill from behind,
        // tunnel lamps sweeping over in the tunnel, a soft daylight by day
        var tunnelK: Float = 0
        if portal > -1e4 {
            let lampZ = ((trainZ + RoofGeo.seat.z) / 30).rounded() * 30 - trainZ
            if lampZ < portal { tunnelK = expf(-powf((lampZ - RoofGeo.seat.z) / 3.0, 2)) }
        }
        let skyFill = V3(0.05, 0.07, 0.12) * moonI + V3(0.30, 0.31, 0.33) * day + V3(0.12, 0.15, 0.22) * dawn
        var rig = LightRig(keyDir: V4(simd_normalize(V3(0.55, 0.65, -0.55)), 0),
                           keyCol: V4(skyFill * 1.4 + V3(1.0, 0.78, 0.55) * tunnelK * 0.9, 0),
                           rimDir: V4(RoofGeo.moonDir, 0), rimCol: V4(RoofGeo.moonCol * moonI * 1.6 + V3(0.25, 0.26, 0.28) * day, 0),
                           ambTop: V4(skyFill * 0.5 + V3(0.004, 0.005, 0.009), 0),
                           ambBot: V4(V3(0.02, 0.016, 0.013) * winI * (1 - dark) + V3(0.03, 0.03, 0.03) * day, 0), fog: V4(0, 0, 0, 0))
        rig.keyCol *= 1 - 0.8 * dark * (1 - tunnelK)
        rig.ambTop *= 1 - 0.85 * dark
        cam.p2.y = tunnelK

        e.setCullMode(.none)
        e.setRenderPipelineState(carPSO)
        e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBuffer(carVB, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&x, length: MemoryLayout<V4>.stride * 4, index: 2)
        e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: carCount, indexType: .uint32, indexBuffer: carIB, indexBufferOffset: 0)

        if out < 0.98 { shared.drawMascot(e, cam: &cam, pose: shared.activity(pose, plan: plan, t: t), rig: &rig) }

        // ---- the valley, the sky and the tunnel behind everything
        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&x, length: MemoryLayout<V4>.stride * 4, index: 2)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        // ---- rain arriving as we leave
        if rain > 0.01 {
            var u = FallU(box: V4(eye + dir * 4, 5), vel: V4(V3(0, -8, -RoofGeo.speed * 0.6), 3),
                          col: V4(V3(0.03, 0.035, 0.045) + V3(0.10, 0.10, 0.11) * day, rain * 0.8), extra: V4(t, 0.0022, 0, 9))
            shared.drawFall(e, cam: &cam, u: &u, count: 3000)
        }
    }
}
