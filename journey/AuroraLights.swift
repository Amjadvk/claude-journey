// Clawper — the northern lights over Aurora Lake: a few curtains hundreds of kilometres long, laid out by where their lower
// edge should run in the sky, drawn before the scene into a picture a little wider than the view. The sky and the lake both read
// it, and its small copies tell how the light falls on the snow, the mist and the boat (see shaders/71_aurora_lights.metal).
import Metal
import simd

/// The same as aurora_Band in the shader.
struct AuroraBand { var shape = V4(), look = V4(), warm = V4(), phase = V4(), run = V4(), wave = V4() }

/// The same as aurora_Crown in the shader.
private struct AuroraCrown { var at = V4(), look = V4() }

/// How tonight's lights are doing at this moment.
struct AuroraMood {
    var strength: Float = 1, hem: Float = 0, violet: Float = 1
    /// a brightening that runs along the curtains from the horizon: how far it has come (0…1) and how strong it is
    var front: Float = 0, wave: Float = 0
    /// the corona: how far it has opened (0…1), and the point over our heads all its rays run to
    var crown: Float = 0, zenith = V3(0, 1, 0)
    /// their own clock (s): it runs faster when they dance
    var clock: Double = 0
}

final class AuroraLights {
    private let gpu: GPU
    private let pso, crownPSO: MTLRenderPipelineState
    private static let crownRays = 1500
    let rays, ripple, vapour: MTLTexture
    private let area: Float

    /// one curtain: how it runs across the sky and what it is like
    private struct Curtain {
        var points: [V4], fold: Float, thick: Float, strength: Float, hem: Float, tall: Float, rays: Float, red: Float, violet: Float
        var beside: Float = 0, beams: Int, seed: Float, pace: Double, soft: Float = 0
    }
    private var curtains: [Curtain] = []
    private var pointsVB: MTLBuffer
    private static let most = 16                      // points a curtain may have

    init(gpu: GPU, quality: Quality) throws {
        self.gpu = gpu
        area = quality == .low ? 0.9e6 : 1.5e6
        pso = try gpu.pso("aurora_lights_vs", "aurora_lights_fs", samples: 1, depth: false, blend: .additive)
        crownPSO = try gpu.pso("aurora_crown_vs", "aurora_crown_fs", samples: 1, depth: false, blend: .additive)
        func paint(_ fs: String, _ w: Int, _ h: Int, _ fmt: MTLPixelFormat) throws -> MTLTexture {
            let t = AuroraLights.picture(gpu, w, h, fmt)
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = t
            rp.colorAttachments[0].loadAction = .dontCare; rp.colorAttachments[0].storeAction = .store
            let brush = try gpu.pso("fsq_vs", fs, format: fmt, samples: 1, depth: false)
            gpu.once(fs) { cmd, _ in
                if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                    e.setRenderPipelineState(brush)
                    e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                    e.endEncoding()
                }
                if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding() }
            }
            return t
        }
        rays = try paint("aurora_rays_bake_fs", 2048, 32, .rgba8Unorm)
        ripple = try paint("aurora_ripple_bake_fs", 512, 512, .rgba16Float)
        vapour = try paint("aurora_vapour_bake_fs", 512, 512, .rgba8Unorm)
        pointsVB = gpu.device.makeBuffer(length: MemoryLayout<V4>.stride * AuroraLights.most * 5, options: .storageModeShared)!
    }
    private static func picture(_ gpu: GPU, _ w: Int, _ h: Int, _ fmt: MTLPixelFormat) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: w, height: h, mipmapped: true)
        d.usage = [.renderTarget, .shaderRead]
        d.storageMode = .private
        return gpu.device.makeTexture(descriptor: d)!
    }

    // ------------------------------------------------------------------ where they run
    /// Points as bearing and height of the lower edge in the sky (degrees), and how strong the curtain is there. Its distance follows from the
    /// hem being about 100 km up: low in the sky is far away.
    private static func line(_ p: [(az: Float, el: Float, k: Float)], hem: Float, flip: Bool) -> [V4] {
        var s: Float = 0, last: V2?, out: [V4] = []
        for q in p {
            let az = (flip ? -q.az : q.az) * .pi / 180, r = hem / tanf(q.el * .pi / 180), at = V2(sinf(az), -cosf(az)) * r
            if let l = last { s += simd_distance(at, l) / powf(max(0.12, (r + simd_length(l)) / 600), 0.8) }
            last = at
            out.append(V4(at.x, at.y, s, q.k))
        }
        return out
    }

    /// Tonight's arrangement. The first is the one people should remember: a river of light that comes up from behind the fells on the
    /// left, swings to and fro and goes out over our heads.
    func arrange(_ kind: Int, flip: Bool, seed: Float) {
        let main: [(Float, Float, Float)], second: [(Float, Float, Float)]
        switch kind {
        case 1:      // an arch from shore to shore with a second one inside it
            main = [(-96, 2.0, 0.6), (-74, 2.6, 0.8), (-52, 5, 1), (-34, 10, 1), (-14, 14.5, 1), (4, 15.5, 1), (22, 13, 1.1), (34, 16.5, 1.0), (35, 22, 0.75), (25, 29, 0.6), (16, 42, 0.55), (18, 68, 0.5), (28, 84, 0.4)]
            second = [(118, 6.2, 0.8), (90, 5.2, 0.8), (60, 3.8, 0.9), (34, 4.6, 1), (16, 6.6, 1), (-6, 7.6, 1), (-26, 6.2, 0.9), (-46, 3.6, 0.8), (-66, 2.0, 0.5)]
        case 2:      // a loop hanging over the bay
            main = [(-84, 2.0, 0.5), (-60, 3.0, 0.8), (-38, 5.4, 1), (-14, 8.0, 1), (10, 9.0, 1.05), (29, 11.5, 1.1), (36, 16.0, 1.0), (27, 20.5, 0.78), (12, 22.5, 0.66), (4, 27, 0.60), (9, 36, 0.55), (22, 50, 0.5), (40, 72, 0.4)]
            second = [(124, 6.6, 0.8), (94, 6.0, 0.8), (66, 5.4, 0.9), (44, 5.0, 0.9), (30, 5.6, 0.9), (12, 4.6, 0.9), (-8, 5.0, 0.7), (-30, 3.6, 0.5), (-52, 2.2, 0.4)]
        default:     // the river
            main = [(-124, 5.5, 0.6), (-94, 4.4, 0.7), (-66, 3.2, 0.8), (-44, 3.6, 1), (-25, 5.8, 1), (-8, 8.6, 1), (9, 11.0, 1.05), (24, 13.6, 1.1), (33, 17.5, 1.0), (31, 22.0, 0.72), (23, 27.0, 0.60), (21, 36, 0.55), (30, 52, 0.5), (52, 76, 0.4)]
            second = [(128, 6.4, 0.8), (98, 5.8, 0.8), (70, 4.9, 0.9), (46, 4.2, 1), (28, 5.0, 1), (10, 4.6, 0.9), (-10, 5.4, 0.8), (-32, 4.0, 0.6), (-56, 2.2, 0.4)]
        }
        let veil: [(Float, Float, Float)] = [(-112, 5, 0.3), (-84, 8, 0.6), (-56, 12, 0.8), (-28, 16, 0.9), (0, 19, 1), (28, 22, 1), (54, 28, 0.9), (78, 40, 0.6), (100, 60, 0.4)]
        let glow: [(Float, Float, Float)] = [(-110, 1.3, 1), (-80, 1.5, 1), (-50, 1.9, 1), (-20, 2.4, 1), (10, 2.6, 1), (40, 2.2, 1), (70, 1.7, 1), (100, 1.4, 1)]
        // one more on either side, for whoever has a second screen there: they rise from the horizon beside the picture and fold back once
        let right: [(Float, Float, Float)] = [(38, 2.4, 0), (50, 3.6, 0.1), (62, 6.0, 0.7), (78, 10, 0.9), (94, 14.5, 1), (108, 17, 1), (117, 21, 0.9), (110, 26, 0.75), (97, 30, 0.65), (90, 40, 0.55), (96, 60, 0.4), (110, 80, 0.3)]
        let left: [(Float, Float, Float)] = [(-40, 2.2, 0), (-52, 3.0, 0.1), (-66, 5.4, 0.7), (-80, 9.5, 0.9), (-90, 15, 1), (-86, 21, 0.85), (-74, 25, 0.7), (-70, 31, 0.6), (-80, 40, 0.55), (-98, 52, 0.5), (-120, 72, 0.4)]
        func l(_ p: [(Float, Float, Float)], _ hem: Float) -> [V4] { AuroraLights.line(p.map { (az: $0.0, el: $0.1, k: $0.2) }, hem: hem, flip: flip) }
        seen = (main + second).map { (az: (flip ? -$0.0 : $0.0) * .pi / 180, el: $0.1 * .pi / 180, k: $0.2) }
        curtains = [
            Curtain(points: l(main, 100), fold: 1, thick: 0.75, strength: 0.56, hem: 100, tall: 1, rays: 1, red: 0.62, violet: 1, beside: 9, beams: 3000, seed: seed, pace: 1),
            Curtain(points: l(second, 106), fold: 0.6, thick: 0.8, strength: 0.32, hem: 106, tall: 0.85, rays: 0.8, red: 0.5, violet: 1.1, beams: 1700, seed: seed + 3.7, pace: 0.8, soft: 1.5),
            Curtain(points: l(veil, 112), fold: 0.5, thick: 6, strength: 0.09, hem: 112, tall: 1.2, rays: 0.7, red: 0.9, violet: 1.4, beams: 260, seed: seed + 9.1, pace: 0.7, soft: 22),
            Curtain(points: l(glow, 105), fold: 0.4, thick: 9, strength: 0.17, hem: 105, tall: 0.9, rays: 0.25, red: 0.3, violet: 0.5, beams: 200, seed: seed + 5.3, pace: 0.5, soft: 9)]
        for (k, side) in [right, left].enumerated() {
            curtains.append(Curtain(points: l(side, 103), fold: 0.7, thick: 1.2, strength: 0.30, hem: 103, tall: 0.95, rays: 0.9, red: 0.6, violet: 1.1, beams: 1100, seed: seed + 13.7 + 5 * Float(k), pace: 0.8, soft: 1))
        }
        // a new buffer: the old one may still be being drawn from
        pointsVB = gpu.device.makeBuffer(length: MemoryLayout<V4>.stride * AuroraLights.most * curtains.count, options: .storageModeShared)!
        let to = pointsVB.contents().bindMemory(to: V4.self, capacity: AuroraLights.most * curtains.count)
        for (k, c) in curtains.enumerated() { for (i, p) in c.points.enumerated() { to[k * AuroraLights.most + i] = p } }
    }

    /// where the bright lines run in the sky tonight (bearing, height, strength), for whoever looks for a dark part of it
    private var seen: [(az: Float, el: Float, k: Float)] = []
    func glare(az: Float, el: Float) -> Float {
        seen.reduce(0) { sum, p in
            let x = (az - p.az) / 0.16, y = el - p.el             // the rays stand above the line
            return sum + p.k * expf(-x * x) * (y < 0 ? expf(y / 0.03) : expf(-y / 0.16))
        }
    }

    // ------------------------------------------------------------------ drawing
    /// One picture for each size of screen (kept: two screens take turns).
    private var pictures: [Int: MTLTexture] = [:]
    func picture(for size: V2) -> MTLTexture {
        let aspect = size.x / size.y, h = (area / aspect).squareRoot(), key = Int(aspect * 1000)
        if let t = pictures[key] { return t }
        if pictures.count > 3 { pictures.removeAll() }
        let t = AuroraLights.picture(gpu, Int(h * aspect), Int(h), GPU.hdr)
        pictures[key] = t
        return t
    }

    func draw(_ cmd: MTLCommandBuffer, into picture: MTLTexture, u: inout AuroraU, mood: AuroraMood, more: ((MTLRenderCommandEncoder) -> Void)? = nil) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = picture
        rp.colorAttachments[0].loadAction = .clear; rp.colorAttachments[0].storeAction = .store
        rp.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        if mood.strength > 0.001 {
            e.setRenderPipelineState(pso)
            e.setVertexBytes(&u, length: MemoryLayout<AuroraU>.stride, index: 1)
            e.setVertexTexture(rays, index: 0)
            let m = u.sky, point = 2 / (Float(picture.height) * simd_length(V3(m.columns.0.y, m.columns.1.y, m.columns.2.y)))      // how wide one is in the sky (radians)
            for (k, c) in curtains.enumerated() {
                let t = mood.clock * c.pace, q = Double(c.seed)
                func turn(_ speed: Double, _ off: Double) -> Float { Float((t * speed + off * q).truncatingRemainder(dividingBy: 2 * .pi)) }
                func run(_ speed: Double, _ off: Double) -> Float { Float((t * speed + off * q).truncatingRemainder(dividingBy: 1)) }
                var b = AuroraBand()
                b.shape = V4(Float(c.points.count), Float(c.beams), c.fold, c.thick)
                b.look = V4(c.strength * mood.strength, c.hem, c.tall * (0.9 + 0.2 * min(mood.strength, 1.6)), c.rays)
                b.warm = V4(c.red * 0.42 * mood.violet , mood.hem, c.violet * mood.violet, c.beside)
                b.wave = V4(mood.front, mood.wave, point, k < 3 ? min(1, mood.crown * 2.5) : 0)
                b.phase = V4(turn(0.021, 1.0), turn(0.036, 1.7), turn(0.052, 2.3), c.soft)
                b.run = V4(run(0.00115, 0.31), run(0.00072, 0.47), run(0.00190, 0.83), run(0.0017, 0.19))
                e.setVertexBuffer(pointsVB, offset: MemoryLayout<V4>.stride * AuroraLights.most * k, index: 0)
                e.setVertexBytes(&b, length: MemoryLayout<AuroraBand>.stride, index: 2)
                e.setFragmentBytes(&b, length: MemoryLayout<AuroraBand>.stride, index: 2)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: c.beams + (c.beside > 0 ? c.beams / 2 : 0))
            }
            if mood.crown > 0.001 {
                func run(_ speed: Double) -> Float { Float((mood.clock * speed).truncatingRemainder(dividingBy: 1)) }
                var c = AuroraCrown(at: V4(mood.zenith, mood.crown), look: V4(run(0.0009), run(0.0031), Float((mood.clock * 0.42).truncatingRemainder(dividingBy: 2 * .pi)), point))
                e.setRenderPipelineState(crownPSO)
                e.setVertexBytes(&c, length: MemoryLayout<AuroraCrown>.stride, index: 2)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: AuroraLights.crownRays)
            }
        }
        more?(e)
        e.endEncoding()
        if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: picture); b.endEncoding() }
    }
}
