// Clawper — studio: the mascot alone on a flat colour with a soft floor shadow. Not part of the journey;
// only used to render the app icon (JOURNEY_STUDIO="r g b [yaw]" adds it as the last place for --snapshot).
import Metal
import simd

final class StudioStop: Stop {
    let name = "Studio"
    let arrives = Channel.dark
    let leaves = Channel.dark
    private let gpu: GPU
    private let shared: SharedObjects
    private let bgPSO: MTLRenderPipelineState
    private let bg: V3          // wanted on-screen colour, sRGB 0…1
    private let yaw: Float
    private var t: Float = 0

    init(gpu: GPU, shared: SharedObjects, spec: String) throws {
        self.gpu = gpu
        self.shared = shared
        bgPSO = try gpu.pso("fsq_vs", "studio_bg_fs")
        let v = spec.split(separator: " ").compactMap { Float($0) }
        bg = V3(v.count > 0 ? v[0] : 0.2, v.count > 1 ? v[1] : 0.5, v.count > 2 ? v[2] : 0.9)
        yaw = v.count > 3 ? v[3] : 0.32
    }

    func step(dt: Float) { t += dt }

    /// linear value that lands on `y` after the engine's exposure (0.82) and ACES curve
    private func preTonemap(_ srgb: Float) -> Float {
        let y = srgb <= 0.04045 ? srgb / 12.92 : powf((srgb + 0.055) / 1.055, 2.4)
        let a = 2.51 - 2.43 * y, b = 0.03 - 0.59 * y, c = -0.14 * y
        let x = (-b + sqrtf(b * b - 4 * a * c)) / (2 * a)
        return x / 0.82
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        let target = V3(0, 0.19, 0)
        let eye = target + V3(0, 0.62, 3.9)
        var cam = Cam()
        cam.setup(eye: eye, target: target, fovy: 0.46, size: size, time: t, near: 0.05, far: 100)
        let flat = V3(preTonemap(bg.x), preTonemap(bg.y), preTonemap(bg.z))
        cam.p0 = V4(flat, -0.19)                 // background, floor height (feet end at -0.19: legs hang 0.26 from a hip 0.07 up)
        cam.sunDir = V4(simd_normalize(V3(-0.5, 0.9, 0.7)), 0)

        var pose = Pose()
        pose.yaw = yaw
        pose.open = 1
        pose.look = V2(-0.25, 0.1)
        // stood up straight, one foot a touch forward
        pose.legPitch = V4(0.05, -0.04, 0.06, -0.05)
        // studio lights: warm key from the upper left, a rim from behind tinted by the backdrop
        var rig = LightRig(keyDir: cam.sunDir, keyCol: V4(1.5, 1.38, 1.22, 0),
                           rimDir: V4(simd_normalize(V3(0.6, 0.5, -0.8)), 0), rimCol: V4(flat * 0.7 + 0.12, 0),
                           ambTop: V4(flat * 0.08 + V3(0.2, 0.18, 0.16), 0), ambBot: V4(flat * 0.06 + V3(0.07, 0.06, 0.05), 0),
                           fog: V4(flat, 0))
        shared.drawMascot(e, cam: &cam, pose: pose, rig: &rig)

        e.setRenderPipelineState(bgPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}
