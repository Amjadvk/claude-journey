// Volumetric clouds (shaders/06_vclouds.metal): a 3D noise baked once on the GPU, then each frame a quarter-
// resolution march of the cloud layer, blended with the last frame, into a small texture of light amounts that the
// place's sky shader colours with its own palette.
import Metal
import simd

struct VCloudU {
    var invViewProj = matrix_identity_float4x4
    var prevViewProj = matrix_identity_float4x4
    var camPos = V4()
    var sunDir = V4()
    var sunCol = V4()      // w density
    var ambTop = V4()      // w coverage
    var ambBot = V4()      // w cloud base (m)
    var haze = V4()        // w haze distance (m)
    var wind = V4()        // xy direction, z speed, w cloud top (m)
    var view = V4()        // x, y size; z silver lining; w horizon fade
    var frame = V4()       // x frame number, y history weight, z march length cap (m)
}

/// The clouds' tileable 3D noise (billows, wisps, weather), baked once on the GPU and shared by every place.
final class CloudNoise {
    let texture: MTLTexture
    private let pso: MTLComputePipelineState
    private(set) var baked = false

    init(gpu: GPU) throws {
        guard let f = gpu.lib.makeFunction(name: "vcloud_noise") else { throw JourneyError(description: "missing vcloud_noise") }
        pso = try gpu.device.makeComputePipelineState(function: f)
        let d = MTLTextureDescriptor()
        d.textureType = .type3D
        d.pixelFormat = .rgba8Unorm
        d.width = 128; d.height = 128; d.depth = 128
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        guard let n = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "no cloud noise") }
        texture = n
        // baked straight away on its own (~8 ms of GPU) while the engine starts, so it never lands in a frame
        // when a place appears; later command buffers on the queue run after it
        if let cmd = gpu.queue.makeCommandBuffer() {
            bake(cmd)
            cmd.commit()
            // JOURNEY_TIME_BAKE=1 prints how long the GPU took (testing)
            if ProcessInfo.processInfo.environment["JOURNEY_TIME_BAKE"] != nil {
                cmd.waitUntilCompleted()
                print(String(format: "cloud noise bake: %.2f ms", (cmd.gpuEndTime - cmd.gpuStartTime) * 1000))
            }
        }
    }

    func bake(_ cmd: MTLCommandBuffer) {
        guard !baked, let c = cmd.makeComputeCommandEncoder() else { return }
        c.setComputePipelineState(pso)
        c.setTexture(texture, index: 0)
        c.dispatchThreadgroups(MTLSize(width: 32, height: 32, depth: 32), threadsPerThreadgroup: MTLSize(width: 4, height: 4, depth: 4))
        c.endEncoding()
        baked = true
    }
}

final class VClouds {
    /// the fragment slot the sky shaders read the clouds from
    static let texIndex = 12
    /// JOURNEY_CLOUDS=old keeps the painted cloud decks (for comparing)
    static let enabled = ProcessInfo.processInfo.environment["JOURNEY_CLOUDS"] != "old"

    /// What a place says about its clouds this frame.
    struct Look {
        var light = V3(0, 1, 0)     // toward the sun (or the moon)
        var coverage: Float = 0.5   // 0 clear … 1 closed over
        var density: Float = 1
        var base: Float = 1500, top: Float = 3800
        var hazeDist: Float = 26000
        var wind = V2(1, 0.3), speed: Float = 9
        var silver: Float = 1.5
        var horizonFade: Float = 0.06
        var marchCap: Float = 16000     // the most cloud layer a ray goes through (m): low rays would close into a wall
    }

    private let gpu: GPU
    private let pso: MTLRenderPipelineState
    private let noise: CloudNoise
    private let none: MTLTexture
    private var frameNo: Float = 0

    /// One per screen: each screen has its own size and its own view of the scene (the extended view turns the
    /// camera), so each keeps its own clouds and history.
    private final class Slot {
        var targets: [MTLTexture] = []
        var cur = 0
        var prevViewProj: float4x4?
        var lastTime: Float = -1
        var sinceFresh = 0
        var used = 0
    }
    private var slots: [SIMD4<Float>: Slot] = [:]
    private var slot: Slot?
    private var uses = 0

    init(gpu: GPU, noise: CloudNoise) throws {
        self.gpu = gpu
        self.noise = noise
        pso = try gpu.pso("fsq_vs", "vcloud_fs", format: .rgba16Float, samples: 1, depth: false)
        none = gpu.tex(1, 1, .rgba16Float, [.shaderRead], .private)
    }

    /// The texture this screen's clouds were just drawn into (nil before the first frame).
    var texture: MTLTexture? { slot.flatMap { $0.targets.isEmpty ? nil : $0.targets[$0.cur] } }

    /// Marches the clouds for this frame's camera into the small texture.
    func render(_ cmd: MTLCommandBuffer, size: V2, cam: Cam, look: Look) {
        noise.bake(cmd)
        // keyed by the screen's shape, not its exact size: dynamic resolution changes the size in small steps,
        // and the clouds should keep their history through them
        let key = SIMD4<Float>((size.x / max(size.y, 1) * 64).rounded(), 0, CamView.screensX, CamView.screensY)
        let sl: Slot
        if let s = slots[key] { sl = s } else {
            if slots.count >= 4, let old = slots.min(by: { $0.value.used < $1.value.used }) { slots[old.key] = nil }
            sl = Slot(); slots[key] = sl
        }
        uses += 1; sl.used = uses
        slot = sl
        // a quarter of the screen, but never more than ~800 across: the clouds are soft and the march is costly
        let div = max(4, Int((size.x / 800).rounded(.up)))
        let w = max(8, Int(size.x) / div), h = max(8, Int(size.y) / div)
        var fresh = false
        if let t = sl.targets.first, abs(Float(t.width - w)) < Float(w) * 0.3 {
            // close enough: keep the texture (the clouds are soft, and it is sampled by position on screen)
        } else {
            sl.targets = (0..<2).map { _ in gpu.tex(w, h, .rgba16Float, [.renderTarget, .shaderRead], .private) }
            fresh = true
        }
        // a jump in time (a snapshot, a wake, a new place) starts afresh rather than smearing the old sky in
        let t = cam.camPos.w
        if sl.lastTime < 0 || abs(t - sl.lastTime) > 1 { fresh = true }
        let drift = fresh ? 0 : t - sl.lastTime
        sl.lastTime = t

        let prev = sl.targets[sl.cur]
        sl.cur ^= 1
        var u = VCloudU()
        u.invViewProj = cam.invViewProj
        u.prevViewProj = fresh ? cam.viewProj : (sl.prevViewProj ?? cam.viewProj)
        u.camPos = cam.camPos
        u.sunDir = V4(simd_normalize(look.light), 0)
        u.sunCol = V4(0, 0, 0, look.density)
        u.ambTop = V4(0, 0, 0, look.coverage)
        u.ambBot = V4(0, 0, 0, look.base)
        u.haze = V4(drift, 0, 0, look.hazeDist)          // x: seconds since the last frame (the wind's drift)
        u.wind = V4(look.wind.x, look.wind.y, look.speed, look.top)
        u.view = V4(Float(w), Float(h), look.silver, look.horizonFade)
        frameNo += 1
        // every pixel each frame until the picture has settled (a dozen frames), then a quarter of them in turn
        sl.sinceFresh = fresh ? 0 : sl.sinceFresh + 1
        u.frame = V4(frameNo.truncatingRemainder(dividingBy: 1024), fresh ? 0 : 0.82, look.marchCap, sl.sinceFresh < 12 ? 0 : 1)
        sl.prevViewProj = cam.viewProj

        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = sl.targets[sl.cur]
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setRenderPipelineState(pso)
        e.setFragmentBytes(&u, length: MemoryLayout<VCloudU>.stride, index: 0)
        e.setFragmentTexture(noise.texture, index: 0)
        e.setFragmentTexture(prev, index: 1)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// Binds the clouds (or a 1x1 stand-in that tells the shader to paint its own clouds).
    func bind(_ e: MTLRenderCommandEncoder, on: Bool = true) {
        e.setFragmentTexture(on ? (texture ?? none) : none, index: VClouds.texIndex)
    }
}
