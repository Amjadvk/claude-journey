// How a trip from one place to the next is cut. A trip runs from 0 to 1; the place we leave goes through the first four fifths
// of it, the next one comes in from `start` to the end, and between `from` and `to` the picture passes from one to the other.
//
// Two places that meet in the dark overlap: the last lamp of the one still burns while the first light of the other comes up.
// (Laid end to end they left the screen black for ten seconds.) Where both are bright, a sky that turns into another sky,
// they melt into each other slowly.
import Metal
import simd

struct TripCut {
    let start: Float, from: Float, to: Float
    let cloud: Bool

    /// cloud: the trip goes through one (TripCloud), and it is closed round us from 0.45 to 0.54
    init(_ way: Channel, cloud: Bool) {
        self.cloud = cloud
        switch way {
        case .dark: (start, from, to) = (0.36, 0.42, 0.50)
        case .up, .down: (start, from, to) = cloud ? (0.45, 0.46, 0.53) : (0.45, 0.48, 0.60)
        default: (start, from, to) = (0.50, 0.50, 0.82)
        }
    }
    func leaving(_ p: Float) -> Phase { .leaving(clamp01(p / 0.82)) }
    func arriving(_ p: Float) -> Phase { .arriving(clamp01((p - start) / (1 - start))) }
    /// how much of the next place is seen
    func mix(_ p: Float) -> Float { smooth(from, to, p) }
    /// the moment in which nobody sees a clock jump
    func hidden(_ p: Double) -> Bool { let at = Double(from + to) / 2; return p > at && p < at + 0.1 }

    // A jump from the menu to a place that has no way there from here: the view turns away and the light goes, then the other way round.
    static func fadingOut(_ p: Float) -> Phase { .leaving(0.30 * clamp01(p / 0.5)) }
    static func fadingIn(_ p: Float) -> Phase { .arriving(0.70 + 0.30 * clamp01((p - 0.5) / 0.5)) }
}

/// The cloud between the ground and the sky (up from the meadow) and between the sky and the water (down from orbit). One place turns
/// into the other while it is closed round us, so neither is seen through the other.
final class TripCloud {
    private struct U {
        var right = V4(), up = V4(), fwd = V4(), eye = V4(), layer = V4(), light = V4(), sun = V4(), top = V4(), low = V4(), zenith = V4(), horizon = V4()
    }
    private let gpu: GPU, noise: CloudNoise
    private let marchPSO, evenPSO, allPSO, nearPSO: MTLRenderPipelineState
    private let behind, before: MTLDepthStencilState
    private var u = U(), depth: Float = 1, all, near: MTLTexture?

    init?(gpu: GPU, noise: CloudNoise?) {
        guard let noise else { return nil }
        self.gpu = gpu; self.noise = noise
        func made(_ v: String, _ f: String, scene: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            guard let v = gpu.lib.makeFunction(name: v), let f = gpu.lib.makeFunction(name: f) else { throw JourneyError(description: "missing trip shader") }
            d.vertexFunction = v; d.fragmentFunction = f
            d.colorAttachments[0].pixelFormat = GPU.hdr
            if scene {
                let c = d.colorAttachments[0]!
                d.depthAttachmentPixelFormat = GPU.depthFmt; d.rasterSampleCount = GPU.samples
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .sourceAlpha
                c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
            } else { d.colorAttachments[1].pixelFormat = GPU.hdr }
            return try gpu.device.makeRenderPipelineState(descriptor: d)
        }
        func test(_ f: MTLCompareFunction) -> MTLDepthStencilState {
            let d = MTLDepthStencilDescriptor(); d.depthCompareFunction = f; d.isDepthWriteEnabled = false
            return gpu.device.makeDepthStencilState(descriptor: d)!
        }
        do {
            marchPSO = try made("fsq_vs", "trip_march_fs", scene: false); evenPSO = try made("fsq_vs", "trip_even_fs", scene: false)
            allPSO = try made("trip_vs", "trip_all_fs", scene: true); nearPSO = try made("trip_vs", "trip_near_fs", scene: true)
        } catch { NSLog("Clawper: no cloud on the way: %@", "\(error)"); return nil }
        behind = test(.lessEqual); before = test(.greater)
    }

    /// Which trips lead through it.
    static func on(_ from: Int, _ way: Channel) -> Bool { from == Place.meadow && way == .up || from == Place.space && way == .down }

    private static let high: Float = 260, climb: Float = 2700        // how thick it is, and how far we come on a whole trip (m)
    /// How the cloud stands at `p` of the trip from place `a` to place `b`; false: there is none (now).
    func set(from a: Int, to b: Int, p: Float, world w: World) -> Bool {
        var y: Float = 0, closed: Float = 0, blue: Float = 0, foam: Float = 0
        if a == Place.meadow {
            y = (p - 0.415) * Self.climb
            closed = smooth(0.25, 0.40, p) * (1 - smooth(0.54, 0.66, p))
            // out on top into the blue, which thins to black on the way to orbit
            if b == Place.space { blue = 1 - smooth(0.50, 0.70, p) }
        } else if a == Place.space {
            y = Self.high + (0.445 - p) * Self.climb
            closed = smooth(0.27, 0.41, p) * (1 - smooth(0.52, 0.62, p))
            // into the sea: the white of the cloud turns into the white of the water we break, which rises and tears open round us
            foam = b == Place.deep ? smooth(0.46, 0.53, p) : 0
            if foam > 0 { y = mixf(y, 130 - (p - 0.5) * 900, foam); closed = 1 - smooth(0.50, 0.61, p) }
        }
        guard closed > 0 || blue > 0, a == Place.meadow || a == Place.space else { return false }
        let dawn = w.morning ? w.dusk : 0, dusk = w.dusk - dawn
        func at(_ day: V3, _ early: V3, _ late: V3, _ night: V3) -> V3 { day * w.day + early * dawn + late * dusk + night * w.night }
        let full = 0.5 - 0.5 * cosf(2 * .pi * w.moon)
        u.eye = V4(40 * sinf(Float(b) * 2.3), y, 60 * cosf(Float(b) * 1.7), closed)
        u.layer = V4(Self.high, 9, 0, w.night)
        u.light = V4(simd_normalize(V3(0.42, max(0.24, min(0.85, w.sunElev)) * (1 - w.night) + 0.7 * w.night, -0.62)), 0)
        u.sun = V4(at(V3(0.72, 0.71, 0.69), V3(0.98, 0.63, 0.46), V3(1.08, 0.57, 0.33), V3(0.060, 0.077, 0.124) * (0.45 + 0.75 * full)), 0)
        u.top = V4(at(V3(0.30, 0.37, 0.48), V3(0.27, 0.27, 0.36), V3(0.24, 0.22, 0.34), V3(0.018, 0.026, 0.048)), 0)
        // (over the land by night the towns shine up into it)
        let towns: Float = a == Place.space ? 1 : 0.15
        u.low = V4(at(V3(0.105, 0.135, 0.175), V3(0.15, 0.14, 0.18), V3(0.13, 0.11, 0.16), V3(0.010, 0.013, 0.024) + V3(0.030, 0.016, 0.006) * towns), 0)
        if foam > 0 {
            let sea = at(V3(0.62, 0.98, 1.02), V3(0.60, 0.85, 0.95), V3(0.60, 0.80, 0.95), V3(0.70, 1.0, 1.1))
            for k in [\U.sun, \U.top, \U.low] { u[keyPath: k] *= V4(V3(repeating: 1 - foam) + sea * foam, 1) }
        }
        u.layer.z = blue * (1 - 0.75 * w.night)
        u.zenith = V4(at(V3(0.035, 0.105, 0.33), V3(0.050, 0.090, 0.24), V3(0.042, 0.062, 0.20), V3(0.004, 0.007, 0.018)), 0)
        u.horizon = V4(at(V3(0.16, 0.33, 0.62), V3(0.52, 0.34, 0.32), V3(0.62, 0.30, 0.20), V3(0.010, 0.016, 0.032)), 0)
        return true
    }

    /// The march, for the camera `cam` of the place that is drawn next. open: what is near us there (the mascot, a balloon) stands free before
    /// the cloud; else it lies over everything.
    /// gone: how far the place itself is lost behind the cloud.
    func prepass(_ cmd: MTLCommandBuffer, cam: Cam, span: Float, open: Bool, gone: Float, size: V2, _ T: RenderTargets) {
        u.sun.w = gone
        let w = max(1, Int(size.x) / 6), h = max(1, Int(size.y) / 6)
        if T.cloud.first?.width != w || T.cloud.first?.height != h {
            T.cloud = (0..<4).map { _ in gpu.tex(w, h, GPU.hdr, [.renderTarget, .shaderRead], .private) }
        }
        all = T.cloud[2]; near = T.cloud[3]
        let eye = V3(cam.camPos.x, cam.camPos.y, cam.camPos.z), iv = cam.invViewProj
        func ray(_ x: Float, _ y: Float) -> V3 { let p = iv * V4(x, y, 1, 1); return simd_normalize(V3(p.x, p.y, p.z) / p.w - eye) }
        let f = ray(0, 0), r = ray(1, 0), t = ray(0, 1)
        let side = r / simd_dot(r, f) - f, top = t / simd_dot(t, f) - f
        u.right = V4(simd_normalize(side), simd_length(side)); u.up = V4(simd_normalize(top), simd_length(top)); u.fwd = V4(f, cam.camPos.w)
        let q = cam.viewProj * V4(eye + f * u.layer.y, 1)
        depth = open ? q.z / q.w * span : 0
        for (pso, to, from) in [(marchPSO, 0, [noise.texture]), (evenPSO, 2, [T.cloud[0], T.cloud[1]])] {
            let rp = MTLRenderPassDescriptor()
            for i in 0..<2 { rp.colorAttachments[i].texture = T.cloud[to + i]; rp.colorAttachments[i].loadAction = .dontCare; rp.colorAttachments[i].storeAction = .store }
            guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
            e.setRenderPipelineState(pso)
            e.setFragmentBytes(&u, length: MemoryLayout<U>.stride, index: 0)
            e.setFragmentTextures(from, range: 0..<from.count)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
    }

    /// Over the finished place, before its pixels are put together.
    func over(_ e: MTLRenderCommandEncoder, size: V2) {
        e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(size.x), height: Double(size.y), znear: 0, zfar: 1))
        e.setCullMode(.none)
        e.setVertexBytes(&depth, length: 4, index: 0)
        e.setFragmentBytes(&u, length: MemoryLayout<U>.stride, index: 0)
        for (pso, test, tex) in [(allPSO, behind, all), (nearPSO, before, near)] {
            e.setRenderPipelineState(pso)
            e.setDepthStencilState(test)
            e.setFragmentTexture(tex, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
    }
}
