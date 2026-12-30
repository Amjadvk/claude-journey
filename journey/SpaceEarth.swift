// Clawper — Deep Space, home from orbit: 420 km above India, on a slow track over the sea and the land. The country is the
// real one (SpaceLand.swift); at night it is drawn by the lights of its towns. The sun, the moon and the stars stand where
// they really are at this hour. Shaders: 33_space_earth.metal.
import CoreGraphics
import Foundation
import Metal
import simd

/// struct EarthU in the shaders.
private struct EarthU {
    var mx = V4(), my = V4(), mz = V4()
    var sun = V4(), moon = V4(), look = V4(), cam = V4()
    var flash = (V4(), V4(), V4(), V4())
    var meteorA = V4(), meteorB = V4(), air = V4(1, 0, 0, 0), disc = V4(), low = V4(0, 0, 1, 0)
}
/// struct EarthSeg, EarthSpot in the shaders.
private struct EarthSeg { var ab: V4; var k: V4 }
private struct EarthSpot { var at: V4; var k: V4 }

/// Places on the globe: a sphere of radius 1, x toward 0 N 0 E, z the north pole.
private enum EarthMath {
    static let km: Float = 6371
    static func ball(_ p: V2) -> V3 {
        let a = p.x * .pi / 180, o = p.y * .pi / 180
        return V3(cosf(a) * cosf(o), cosf(a) * sinf(o), sinf(a))
    }
    static func place(_ v: V3) -> V2 { V2(asinf(max(-1, min(1, v.z))), atan2f(v.y, v.x)) * (180 / .pi) }
    static func east(_ v: V3) -> V3 { simd_normalize(simd_cross(V3(0, 0, 1), v)) }
    static func north(_ v: V3) -> V3 { simd_cross(v, east(v)) }
    /// the map's own axes: east, north and up at its middle
    static let up = ball(V2(13, 77.5)), x = east(up), y = north(up)
    static func map(_ v: V3) -> V3 { V3(simd_dot(v, x), simd_dot(v, y), simd_dot(v, up)) }
    /// on the map's flat plane
    static func plane(_ p: V2) -> V2 { let m = map(ball(p)); return V2(m.x, m.y) / (1 + m.z) }
}

final class EarthView: Stop {
    let name = "Deep Space"
    let arrives = Channel.up
    let leaves = Channel.down
    let gravity: Float = 0.25
    private let gpu: GPU
    private unowned let shared: SharedObjects
    private let quality: Quality
    private let skyPSO, starPSO: MTLRenderPipelineState
    private let height: Float = 420 / EarthMath.km
    let pivot: Float = 5.5

    // ------------------------------------------------------------------ the maps, painted once
    private struct Tools {
        var dist, high, ground, spot, store, warm, cloud, shade, most, tile, puff, air: MTLRenderPipelineState
        var segs, spots: MTLBuffer
        var segCount, spotCount: Int
    }
    private struct Maps { var dist, ground, relief, lights, warm, cloud, shade, most, tile, puff, air: MTLTexture }
    private var tools: Tools?, failure: Error?
    private let ready = DispatchGroup()
    private var maps: Maps?
    private var axes = [V4(EarthMath.x, 0), V4(EarthMath.y, 0), V4(EarthMath.up, 0)]

    init(gpu: GPU, shared: SharedObjects, quality: Quality) throws {
        self.gpu = gpu
        self.shared = shared
        self.quality = quality
        skyPSO = try gpu.pso("fsq_vs", "earth_bg_fs")
        starPSO = try gpu.pso("space_star_vs", "star_fs", blend: .additive)
        // the painters and the lists of lights are only needed on the first visit
        // (when the place is built ahead of a trip there is time to paint the maps, too)
        if GPU.isGentle {
            tools = try makeTools()
            maps = paintMaps(tools!)
        } else {
            DispatchQueue.global(qos: .userInitiated).async(group: ready) { [self] in
                do { tools = try makeTools() } catch { failure = error }
            }
        }
    }

    private func makeTools() throws -> Tools {
        func painter(_ fs: String, _ f: MTLPixelFormat) throws -> MTLRenderPipelineState { try gpu.pso("fsq_vs", fs, format: f, samples: 1, depth: false) }
        func pipeline(_ vs: String, _ fs: String, _ f: [MTLPixelFormat], add: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            guard let v = gpu.lib.makeFunction(name: vs), let g = gpu.lib.makeFunction(name: fs) else { throw JourneyError(description: "missing \(fs)") }
            d.vertexFunction = v; d.fragmentFunction = g
            for (i, q) in f.enumerated() {
                let c = d.colorAttachments[i]!
                c.pixelFormat = q
                c.isBlendingEnabled = add
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = add ? .one : .zero
                c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = add ? .one : .zero
            }
            return try gpu.device.makeRenderPipelineState(descriptor: d)
        }
        let segs = EarthLights.segments(), spots = EarthLights.spots()
        return Tools(dist: try painter("earth_dist_fs", .rgba16Float), high: try painter("earth_height_fs", .r16Float),
                     ground: try pipeline("fsq_vs", "earth_ground_fs", [.rgba8Unorm_srgb, .r8Unorm], add: false),
                     spot: try pipeline("earth_spot_vs", "earth_spot_fs", [.rg16Float], add: true),
                     store: try painter("earth_store_fs", lightsFmt), warm: try painter("earth_warm_fs", .r8Unorm),
                     cloud: try painter("earth_cloud_fs", .rgb10a2Unorm), shade: try painter("earth_shade_fs", .rgba8Unorm), most: try painter("earth_most_fs", .rg8Unorm), tile: try painter("earth_tile_fs", .rgba8Unorm), puff: try painter("earth_puff_fs", .rg8Unorm), air: try painter("earth_air_fs", GPU.hdr),
                     segs: gpu.buf(segs), spots: gpu.buf(spots), segCount: segs.count, spotCount: spots.count)
    }

    private func texture(_ w: Int, _ h: Int, _ f: MTLPixelFormat, mips: Bool = false) -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: w, height: h, mipmapped: mips)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
        return gpu.device.makeTexture(descriptor: d)!
    }
    /// Paints a texture in strips, each its own piece of work, so the picture on screen never waits long.
    private func paint(_ what: String, _ to: [MTLTexture], with p: MTLRenderPipelineState, strips: Int = 1, _ bind: (MTLRenderCommandEncoder) -> Void) {
        gpu.once("earth " + what, pieces: strips) { cmd, s in
            let rp = MTLRenderPassDescriptor()
            for (i, t) in to.enumerated() {
                rp.colorAttachments[i].texture = t
                rp.colorAttachments[i].loadAction = s == 0 ? .dontCare : .load
                rp.colorAttachments[i].storeAction = .store
            }
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                let h = to[0].height / strips
                e.setScissorRect(MTLScissorRect(x: 0, y: s * h, width: to[0].width, height: s == strips - 1 ? to[0].height - s * h : h))
                e.setRenderPipelineState(p)
                bind(e)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
            if s == strips - 1, to.contains(where: { $0.mipmapLevelCount > 1 }), let b = cmd.makeBlitCommandEncoder() {
                for t in to where t.mipmapLevelCount > 1 { b.generateMipmaps(for: t) }
                b.endEncoding()
            }
        }
    }

    /// (one channel with that curve is a thing of Apple's graphics chips)
    private var lightsFmt: MTLPixelFormat { gpu.apple ? .r8Unorm_srgb : .rgba8Unorm_srgb }

    private func paintMaps(_ T: Tools) -> Maps {
        let k = quality == .low ? 2 : 1, G = 2816 / k, L = 5120 / (gpu.apple ? k : 2)
        let m = Maps(dist: texture(1024, 1024, .rgba16Float), ground: texture(G, G, .rgba8Unorm_srgb, mips: true), relief: texture(G, G, .r8Unorm, mips: true),
                     lights: texture(L, L, lightsFmt, mips: true), warm: texture(1024, 1024, .r8Unorm), cloud: texture(2560 / k, 2560 / k, .rgb10a2Unorm, mips: true),
                     shade: texture(1280 / k, 1280 / k, .rgba8Unorm, mips: true), most: texture(256, 256, .rg8Unorm),
                     tile: texture(1024, 1024, .rgba8Unorm, mips: true), puff: texture(1024, 1024, .rg8Unorm, mips: true), air: texture(96, 256, GPU.hdr))
        var n = UInt32(T.segCount), season = V4(shared.world.season.rain * 0.16 - 0.02, 0, 0, 0)
        let axesSize = MemoryLayout<V4>.stride * 3
        paint("coast", [m.dist], with: T.dist, strips: 4) { e in
            e.setFragmentBuffer(T.segs, offset: 0, index: 0)
            e.setFragmentBytes(&n, length: 4, index: 1)
        }
        let high = texture(G, G, .r16Float)
        paint("heights", [high], with: T.high, strips: 4) { e in
            e.setFragmentTexture(m.dist, index: 0)
            e.setFragmentBytes(&axes, length: axesSize, index: 0)
        }
        paint("ground", [m.ground, m.relief], with: T.ground, strips: 8) { e in
            e.setFragmentTexture(m.dist, index: 0)
            e.setFragmentTexture(high, index: 1)
            e.setFragmentBytes(&axes, length: axesSize, index: 0)
            e.setFragmentBytes(&season, length: MemoryLayout<V4>.stride, index: 1)
        }
        paint("tile", [m.tile], with: T.tile) { _ in }
        paint("small clouds", [m.puff], with: T.puff, strips: 2) { _ in }
        // the lights: added up a square at a time, then stored small
        let N = L / 4, sum = texture(N, N, .rg16Float)
        func spots(_ cmd: MTLCommandBuffer, _ at: V2, _ zoom: Float, _ width: Float) {
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = sum
            rp.colorAttachments[0].loadAction = .clear
            rp.colorAttachments[0].storeAction = .store
            guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
            var tile = V4(at.x, at.y, zoom, width)
            e.setRenderPipelineState(T.spot)
            e.setVertexBuffer(T.spots, offset: 0, index: 0)
            e.setVertexBytes(&tile, length: MemoryLayout<V4>.stride, index: 1)
            e.drawPrimitives(type: .point, vertexStart: 0, vertexCount: T.spotCount)
            e.endEncoding()
        }
        gpu.once("earth lights", pieces: 16) { cmd, i in
            let cx = i % 4, cy = i / 4
            spots(cmd, V2(3 - 2 * Float(cx), -3 + 2 * Float(cy)), 4, Float(L))
            let rp = MTLRenderPassDescriptor()
            rp.colorAttachments[0].texture = m.lights
            rp.colorAttachments[0].loadAction = i == 0 ? .dontCare : .load
            rp.colorAttachments[0].storeAction = .store
            if let e = cmd.makeRenderCommandEncoder(descriptor: rp) {
                e.setScissorRect(MTLScissorRect(x: cx * N, y: cy * N, width: N, height: N))
                e.setRenderPipelineState(T.store)
                e.setFragmentTexture(sum, index: 0)
                e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
                e.endEncoding()
            }
            if i == 15, let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: m.lights); b.endEncoding() }
        }
        gpu.once("earth all lights") { cmd, _ in spots(cmd, V2(), 1, Float(N)) }
        paint("warmth", [m.warm], with: T.warm) { e in e.setFragmentTexture(sum, index: 0) }
        return m
    }

    private func paintClouds() {
        guard let m = maps, let T = tools else { return }
        var w = sky.lines
        paint("clouds", [m.cloud], with: T.cloud, strips: 20) { e in
            e.setFragmentTexture(m.dist, index: 0)
            e.setFragmentBytes(&axes, length: MemoryLayout<V4>.stride * 3, index: 0)
            e.setFragmentBytes(&w, length: MemoryLayout<V4>.stride * w.count, index: 1)
        }
        paint("tallest", [m.most], with: T.most) { e in e.setFragmentTexture(m.cloud, index: 0) }
        airFor = V4(9, 9, 9, 9)
        shadeFor = V4(9, 9, 9, 9)
        shadeStrip = 0
        settled.x = -1
        settle(.idle)
        shadeUniform = u
        paint("light on the clouds", [m.shade], with: T.shade, strips: 4) { e in
            e.setFragmentTexture(m.cloud, index: 0)
            e.setFragmentBytes(&shadeUniform, length: MemoryLayout<EarthU>.stride, index: 0)
        }
        shadeFor = V4(u.sun.x, u.sun.y, u.sun.z, u.low.w)
    }

    /// The sun moves on, and with it the shadows of the clouds: their map is painted again in four strips, one a picture. It has moved so
    /// little by then that nobody sees the change; the lower the sun, the longer the shadows and the smaller the steps.
    private var shadeFor = V4(9, 9, 9, 9), shadeStrip = 4, shadeUniform = EarthU()
    private func followSun(_ cmd: MTLCommandBuffer, _ m: Maps, _ T: Tools) {
        if shadeStrip >= 4 {
            let now = V4(u.sun.x, u.sun.y, u.sun.z, u.low.w), way = simd_abs(now - shadeFor), low = max(u.sun.w, 0.04)
            guard u.look.x > 0, max(simd_length(V3(way.x, way.y, way.z)) / (0.0007 * min(1, max(0.12, low * low * 28))), way.w / 0.004) > 1 else { return }
            shadeUniform = u; shadeFor = now; shadeStrip = 0
        }
        let rp = MTLRenderPassDescriptor(), h = m.shade.height / 4
        rp.colorAttachments[0].texture = m.shade
        rp.colorAttachments[0].loadAction = .load
        rp.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setScissorRect(MTLScissorRect(x: 0, y: shadeStrip * h, width: m.shade.width, height: h))
        e.setRenderPipelineState(T.shade)
        e.setFragmentTexture(m.cloud, index: 0)
        e.setFragmentBytes(&shadeUniform, length: MemoryLayout<EarthU>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
        shadeStrip += 1
        if shadeStrip == 4, let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: m.shade); b.endEncoding() }
    }

    // ------------------------------------------------------------------ a visit
    private var visit = Visit()
    private var plan = ActivityPlan()
    private var t: Float = 60
    /// where the track starts, which way it goes (degrees), how far we look to the side of it, and how long it is (km)
    private var start = V2(5.5, 71.8), bearing: Float = 42, aside: Float = 0, length: Float = 1500
    /// where on that way we start, and where the mascot is in its slow drifting and turning
    private var phase0: Float = 0, phase1: Float = 0
    /// how far across the picture the southern tip of India is held, in the golden hours
    private var gaze: Float?
    private struct Storm { var at: V3; var wide: Float; var seed: Int32 }
    private var storms: [Storm] = []
    private var dust: MTLBuffer?
    private let dustCount = 150

    func prepare(_ v: Visit) {
        visit = v
        plan = ActivityPlan(seed: v.seed, options: [.nap, .hum, .curious])
        t = 40 + v.r(1) * 60
        phase1 = v.r(8) * 400
        let h = shared.world.hour
        subject = subject(of: v, hour: h)
        gaze = nil
        length = 1500
        // the track: in the evening we look north-west, after the setting sun; otherwise north-east, over the land
        if h > 16.2 && h < 17.8 {
            // in the golden hours from the east, slowly, with our eyes on the southern tip of India: the sun's path on the sea is left of it
            let way = [(V2(7.6, 85.4), 285, 0.56), (V2(6.4, 84.8), 298, 0.60), (V2(9.2, 85.2), 268, 0.52)] as [(V2, Float, Float)]
            let w = way[v.pick(3, way.count)]
            (start, bearing, gaze) = (w.0, w.1, w.2)
            length = 380
        } else if h > 16.2 && h < 20.6 {
            let way = [(V2(5.2, 85.6), 316), (V2(8.6, 86.8), 303), (V2(3.6, 83.2), 325)] as [(V2, Float)]
            (start, bearing) = way[v.pick(3, way.count)]
        } else {
            let way = [(V2(5.4, 72.2), 40), (V2(4.4, 73.6), 28), (V2(8.6, 70.2), 48), (V2(3.0, 77.2), 14), (V2(11.5, 73.8), 30)] as [(V2, Float)]
            (start, bearing) = way[[0, 0, 1, 1, 2, 3, 4][v.pick(3, 7)]]
            // (some weathers want to be seen from a certain side)
            if h > 7.2 && h < 17.8 {
                if subject == .front { (start, bearing) = (V2(4.9, 78.3), 16) }
                if subject == .clear { (start, bearing) = v.r(3) < 0.5 ? (V2(10.6, 72.0), 30) : (V2(9.4, 73.0), 22) }
            }
        }
        bearing += (v.r(4) - 0.5) * 8
        // at dawn and dusk we look round to where the sun comes up or went down
        aside = h > 4 && h < 7.0 ? 18 + 16 * v.r(9) : h > 17.8 && h < 20.6 ? -14 - 16 * v.r(9) : 0
        phase0 = v.r(5) * 0.7
        if aside != 0 {                                          // ... and never so that the edge of the picture cuts it
            let s = frame(.idle).sun, x = atan2f(s.x, -s.z) * 180 / .pi
            if s.y < 0.2, abs(x) < 80 { aside += x - max(-26, min(26, x)) }
        }
        makeWeather(v)
        var rng = Rng(v.seed ^ 77)
        dust = gpu.buf((0..<dustCount).map { _ in
            PtI(pos: V4(rng.range(-10, 10), rng.range(-7, 4), -rng.range(1.6, 16), rng.range(0.004, 0.009)), col: V4(V3(0.9, 0.92, 1.0) * rng.range(0.14, 0.55), 2))
        })
        nudge = Nudge()
        ready.wait()
        if maps == nil, let T = tools { maps = paintMaps(T) }
        now = frame(.idle)
        paintClouds()
        settled.x = -1
    }

    // ------------------------------------------------------------------ the weather of a visit
    /// The big things in it, as the painter in the shader wants them (earth_cloud_fs says what the numbers mean).
    private struct Sky {
        var seed = V2(), cloudy: Float = -0.2, ice: Float = 0
        var low = V4(0, 0, 1, 0), streets = V4(0, 0, 1, 0), front = V4(0, 0, 1, 0), stream = V4(0, 0, 1, 0)
        var wind = V2(-0.7, -0.7), jet = V2(0.95, 0.3), fog: Float = 0, home: Float = 1, frontWay: Float = 0
        var towers: [V4] = []
        var lines: [V4] {
            [V4(seed.x, seed.y, cloudy, ice), low, streets, V4(wind.x, wind.y, fog, home), front, V4(jet.x, jet.y, Float(towers.count), frontWay), stream] + towers
        }
    }
    private var sky = Sky()
    private static func km(_ v: V3) -> V2 { let m = EarthMath.map(v); return V2(m.x, m.y) / (1 + m.z) * 2 * EarthMath.km }

    /// What a visit is about: a line of thunderstorms along the Ghats, a low turning off the coast, a front, streets of small clouds, the
    /// jet stream drawing its ice across the sky, a clear winter's day over the land, or storms far apart like islands.
    private enum Subject: Int { case line, low, front, streets, stream, clear, islands }
    private var subject = Subject.line
    private func subject(of v: Visit, hour h: Float) -> Subject {
        let w = shared.world, rainy = w.season.rain > 0.4 || v.wet > 0.5
        guard h > 7.2, h < 17.8 else {                           // in the dark the lights are the subject
            let roll = v.r(23), kinds: [Float] = rainy ? [0.42, 0.72, 0.86] : [0.24, 0.44, 0.80]
            return [.low, .line, .streets, .islands][kinds.firstIndex { roll < $0 } ?? 3]
        }
        // By day they take turns: a visit comes every three to eight legs of the day, and steps of a tenth of the round never bring the same
        // subject twice running. (A visit outside the plan, and every test, takes its place in the round from its seed.)
        let turn = v.leg > 0 && knobs["VISIT"] == nil ? w.dayRandom(77) + Float(v.leg) * 0.1 : Float(Double(v.seed) / 18446744073709551616)
        let k = min(5, Int((turn - turn.rounded(.down)) * 6))
        return (rainy ? [.line, .low, .front, .streets, .islands, .low] : [.line, .low, .front, .streets, .stream, .clear] as [Subject])[k]
    }

    private func makeWeather(_ v: Visit) {
        let rainy = shared.world.season.rain > 0.4 || v.wet > 0.5, from = track(along(t)), look = lookAside(from)
        let light = shared.world.hour > 7.2 && shared.world.hour < 17.8
        let ahead = from.ahead * cosf(look) + simd_cross(from.ahead, from.at) * sinf(look), right = simd_cross(ahead, from.at)
        /// a place so many km ahead of us and to the right
        func spot(_ far: Float, _ side: Float) -> V3 {
            let r = simd_length(V2(far, side)) / EarthMath.km
            return from.at * cosf(r) + simd_normalize(ahead * far + right * side) * sinf(r)
        }
        let kerala = Self.km(EarthMath.ball(V2(9.6, 76.6)))
        var s = Sky()
        s.seed = V2(v.r(21), v.r(22))
        s.cloudy = -0.34 + 0.22 * v.r(6) + (rainy ? 0.12 : 0)
        s.ice = -0.02 + 0.10 * v.r(24)
        s.wind = rainy ? simd_normalize(V2(0.9, 0.4)) : simd_normalize(V2(-0.7, -0.75 + 0.3 * v.r(25)))
        s.jet = simd_normalize(rainy ? V2(-0.95, -0.25) : V2(0.95, 0.10 + 0.4 * v.r(26)))
        s.home = v.r(27) < 0.85 ? 1 : 0.35
        s.fog = !rainy && shared.world.hour < 11.5 ? 0.9 : 0.35 * v.r(28)
        var rng = Rng(v.seed ^ 4099)
        // (at night they are flatter: only their own lightning and the moon show them, and tall ones would look like rocks)
        let grown: Float = shared.world.hour > 5 && shared.world.hour < 17.8 ? 1 : 0.55
        func tower(_ p: V3, _ wide: Float, _ strong: Float) { let k = Self.km(p); s.towers.append(V4(k.x, k.y, wide, strong * grown)) }

        // thunderstorms with lightning in them: one that we see now and others that we come to later, right of the middle. They
        // keep away from the great cities, so that they do not hide them. By day only the weathers that have storms show them.
        storms = []
        let stormy = !light || subject == .line || subject == .low || subject == .islands
        func storm(_ p: V3, _ wide: Float, _ i: Int) {
            storms.append(Storm(at: EarthMath.map(p), wide: wide, seed: Int32(v.r(60 + i) * 9000)))
            if stormy { tower(p, wide * 0.42, 1) }
        }
        for i in 0..<(v.r(7) < 0.25 ? 1 : v.r(7) < 0.7 ? 2 : 3) {
            var best = V3(), least = Float.infinity
            for j in 0..<8 {
                let p = spot(640 + 420 * Float(i) + 360 * v.r(30 + 10 * i + j), (40 + 400 * v.r(100 + 10 * i + j)) * (1 + 0.4 * Float(i))), people = EarthLand.crowd(EarthMath.place(p))
                if people < least { best = p; least = people }
            }
            storm(best, 58 + 30 * v.r(50 + i), i)
        }

        switch subject {
        case .low:                                               // over open water, its bands reaching in over the coast
            var best = V3(), least = Float.infinity
            for _ in 0..<14 {
                let p = spot(rng.range(620, 860), rng.range(200, 470) * (rng.next() < 0.5 ? -1 : 1))
                let bad = (EarthLand.land(EarthMath.place(p)) ? 1.5 : 0) + rng.next() * 0.3 + smooth(620, 330, simd_distance(Self.km(p), kerala)) * 2
                if bad < least { best = p; least = bad }
            }
            let c = Self.km(best)
            s.low = V4(c.x, c.y, 330 + 80 * v.r(41), 0.85 + 0.15 * v.r(42))
            s.cloudy -= 0.05
            if storms.count > 1 { storms[1].at = EarthMath.map(best) }
        case .line:                                              // on the Ghats, north of home; the wind up high draws their anvils out over the sea
            let crest: [V2] = [V2(11.4, 76.4), V2(12.4, 75.6), V2(13.3, 75.2), V2(14.2, 74.9), V2(15.2, 74.4), V2(16.2, 74.0), V2(17.2, 73.9), V2(18.3, 73.6)]
            for c in crest where rng.next() < 0.86 {
                tower(EarthMath.ball(c + V2(rng.range(-0.3, 0.3), rng.range(-0.25, 0.45))), 12 + 24 * powf(rng.next(), 1.6), rng.range(0.75, 1))
            }
            s.jet = simd_normalize(V2(-0.95, -0.1 - 0.4 * v.r(26)))
            s.ice -= 0.05
        case .front:                                             // one long curved edge over the Bay of Bengal, bulging toward the south
            let c = Self.km(EarthMath.ball(V2(9.6 + 1.4 * v.r(43), 83.4 + 1.2 * v.r(44)))), R: Float = 800 + 300 * v.r(45), a = (-146 + 20 * v.r(46)) * Float.pi / 180
            s.front = V4(c.x - R * cosf(a), c.y - R * sinf(a), R, 1)
            s.frontWay = a
            s.jet = simd_normalize(V2(0.9, 0.35))
            s.cloudy -= 0.12
            s.ice -= 0.05
        case .streets:                                           // the dry winter wind off the land
            let c = light ? Self.km(spot(520, -200 + 300 * v.r(43))) : Self.km(spot(520, -120 + 260 * v.r(43)))
            s.streets = V4(c.x, c.y, light ? 900 : 560, 1)
            s.cloudy -= 0.16
            s.ice = light ? -0.12 : s.ice + 0.03
            s.home = 1
        case .stream:                                            // a fan of ice from one edge of the picture to the other, over an almost empty sea
            let c = Self.km(spot(560 + 260 * v.r(43), -60 + 200 * v.r(44)))
            s.jet = simd_normalize(V2(0.93, 0.18 + 0.35 * v.r(26)))
            s.stream = V4(c.x, c.y, 150 + 60 * v.r(45), 0.95)
            s.cloudy -= 0.14
            s.ice = -0.10
            s.home = 0.7
        case .clear:                                             // the land itself, washed clean; fog in its valleys, haze on the great plain
            s.fog = 1
            s.cloudy = -0.52
            s.ice = -0.07
            s.home = 1
        case .islands:
            for _ in 0..<9 {
                let p = spot(rng.range(420, 1500), rng.range(-620, 700))
                if simd_distance(Self.km(p), kerala) > 230 { tower(p, 12 + 26 * powf(rng.next(), 1.6), rng.range(0.7, 1)) }
            }
        }
        sky = s
    }

    /// Out and back again so slowly that nobody sees it turn: at most 1.2 km a second.
    private func along(_ t: Float) -> Float { 0.5 - 0.5 * cosf(phase0 + t * .pi / 1950) }
    /// Where we are along the track, 0…1 out and slowly back, and which way it goes there.
    private func track(_ k: Float) -> (at: V3, ahead: V3) {
        let p = EarthMath.ball(start), a = bearing * .pi / 180, s = k * length / EarthMath.km
        let d = EarthMath.east(p) * sinf(a) + EarthMath.north(p) * cosf(a)
        return (p * cosf(s) + d * sinf(s), d * cosf(s) - p * sinf(s))
    }

    /// How far to the right of the track we look.
    private func lookAside(_ p: (at: V3, ahead: V3)) -> Float {
        guard let g = gaze else { return aside * .pi / 180 }
        let tip = EarthMath.ball(V2(8.1, 77.55)), right = simd_cross(p.ahead, p.at)
        return atan2f(simd_dot(tip, right), simd_dot(tip, p.ahead)) - atanf((g * 2 - 1) * 0.80)
    }

    // ------------------------------------------------------------------ this moment
    private struct Now {
        var at = V3(), rows = (V4(), V4(), V4())
        var high: Float = 0.066, dip: Float = 0.35
        var pitch: Float = 0
        var turn = matrix_identity_float3x3
        var sun = V3(), moon = V3(), moonLit: Float = 0          // in the scene's axes
        var off = V2(), dark: Float = 1
    }
    private var now = Now()

    private func frame(_ phase: Phase) -> Now {
        var n = Now()
        var tilt: Float = 0
        n.high = height
        switch phase {
        case .idle: break
        case .arriving(let a):                                  // up out of the clouds, looking into the stars; then down to the Earth
            let to = 1 - ease((a - 0.31) / 0.67)                // (not before the last place has faded: its stars would shine through)
            tilt = to * 0.62
            n.high *= 1 - 0.35 * to
            n.off.y = -powf(to, 1.5) * 5
        case .leaving(let l):                                   // down toward the dark sea
            tilt = -ease(l / 0.7) * 0.6
            n.high *= 1 - 0.55 * ease(l / 0.75)
            n.off.y = -powf(ease(l / 0.6), 2) * 7
            n.dark = 1 - 0.9 * smooth(0.12, 0.6, l) * shared.world.night      // (by day the sunlit clouds come up to meet us: TripCloud)
        }
        let p = track(along(t))
        let look = lookAside(p), fwd = p.ahead * cosf(look) + simd_cross(p.ahead, p.at) * sinf(look), right = simd_cross(fwd, p.at)
        n.at = p.at
        func row(_ m: V3) -> V4 { V4(simd_dot(m, right), simd_dot(m, p.at), -simd_dot(m, fwd), simd_dot(m, p.at) * (1 + n.high)) }
        n.rows = (row(EarthMath.x), row(EarthMath.y), row(EarthMath.up))
        n.dip = acosf(1 / (1 + n.high))
        n.pitch = idlePitch + tilt
        // the real sky over this point, with the clock of the world telling the time below us
        let place = EarthMath.place(p.at), w = shared.world
        let facing = atan2f(simd_dot(fwd, EarthMath.east(p.at)), simd_dot(fwd, EarthMath.north(p.at))) * 180 / .pi
        let zone = Double(TimeZone.current.secondsFromGMT()) / 3600
        n.turn = shared.sky.turn(latitude: Double(place.x), facing: Double(facing), hours: zone - w.longitude / 15 + (Double(place.y) - 82.5) / 15)
        let s = shared.sky.sunAndMoon
        n.sun = Self.lingering(n.turn * s.sun); n.moon = n.turn * s.moon; n.moonLit = s.lit
        return n
    }

    /// From up here the sun would cross the thin air on the edge in a few minutes. It is held near the edge longer: up to six
    /// degrees lower than it stands, most of all while it is dusk below us.
    private static func lingering(_ d: V3) -> V3 {
        let e = asinf(max(-1, min(1, d.y))) * 180 / .pi, x = (e + 11) / 6, low = (e - 6 * expf(-x * x)) * .pi / 180
        let flat = simd_length(V2(d.x, d.z))
        guard flat > 1e-3 else { return d }
        return V3(d.x / flat * cosf(low), sinf(low), d.z / flat * cosf(low))
    }

    // ---- weightless: a push sends the mascot off, turning over; it paddles and comes back -----------
    private struct Nudge { var x = V2(), v = V2(), turn: Float = 0, spin: Float = 0, paddle: Float = 0 }
    private var nudge = Nudge()
    private func float(_ dt: Float) {
        let d = shared.world.desk
        let c = home.cam.viewProj * V4(seat(0, aspect: home.aspect), 1)
        if d.on, d.over > 0.5, c.w > 0.1, shared.world.perch.away < 0.05, !shared.world.travelling {
            let at = V2(c.x / c.w * 0.5 + 0.5, 0.5 - c.y / c.w * 0.5), r = (d.pointer - at) * V2(d.aspect, 1), v = V2(d.pointerVel.x, -d.pointerVel.y)
            let near = smooth(0.15, 0.05, simd_length(r)), speed = simd_length(v)
            if near > 0, speed > 0.1 {
                let push = v * (min(speed, 2.5) / speed) * near * dt
                nudge.v += push * 3.2
                nudge.spin += (r.x * push.y + r.y * push.x) * 42 + push.x * -0.8
            }
        }
        let fast = simd_length(nudge.v)
        if fast > 1.3 { nudge.v *= 1.3 / fast }
        nudge.spin = max(-1.6, min(1.6, nudge.spin))
        nudge.v += (nudge.x * -0.10 - nudge.v * 0.34) * dt
        nudge.x += nudge.v * dt
        nudge.x = V2(max(-1.1, min(2.1, nudge.x.x)), max(-1.8, min(0.45, nudge.x.y)))      // never out of the picture or under the icons
        nudge.spin += (-0.16 * sinf(nudge.turn) - 0.20 * nudge.spin) * dt
        nudge.turn += nudge.spin * dt
        let want = min(1, simd_length(nudge.x) * 0.7 + abs(nudge.spin) * 1.2)
        nudge.paddle += (want - nudge.paddle) * min(1, dt * 1.2)
    }

    /// Where the mascot floats: held to the view, so it stays in the same part of the picture, and always with black sky
    /// between its feet and the line of airglow. Standing on that line it would look like a toy on a ball.
    private func seat(_ off: Float, aspect: Float) -> V3 {
        let f = dirFrom(yaw: 0, pitch: now.pitch), u = V3(0, cosf(now.pitch), sinf(now.pitch)), wide = min(1, aspect / 1.6)
        let t = t + phase1, far = 5.5 + 0.45 * sinf(t * 0.027 + 2)
        let x = (-1.32 + 0.34 * sinf(t * 0.031 + 1) + 0.12 * sinf(t * 0.071)) * wide
        let y = glowLine(x / far) * far + 0.55 + 0.15 * sinf(t * 0.043 + 0.4) + nudge.x.y + now.off.y * off
        return f * far + V3(1, 0, 0) * (x + nudge.x.x) + u * y
    }
    /// How high the airglow (100 km up, seen edge on) crosses the idle view, this far to the side; both for a distance of 1.
    private func glowLine(_ side: Float) -> Float {
        let up = -sinf(acosf((1 + 100 / EarthMath.km) / (1 + height))), p = idlePitch
        var y: Float = 0
        for _ in 0..<4 { y = (up * (1 + side * side + y * y).squareRoot() - sinf(p)) / cosf(p) }
        return y
    }
    private var idlePitch: Float { -acosf(1 / (1 + height)) - 0.115 }
    /// the main screen's view, which the pointer belongs to
    private var home = (cam: Cam(), aspect: Float(1.78))

    func step(dt: Float) {
        t += dt
        now = frame(.idle)
        float(dt)
    }

    // ------------------------------------------------------------------ drawing
    private var settled = V2(-1, 0)
    private var u = EarthU(), airFor = V4(9, 9, 9, 9)

    /// Lightning: every few seconds a storm lights up from inside, two to four soft strokes, never the same twice.
    private func lightning(_ s: Storm) -> V4 {
        let beat: Float = 6.5, k = (t / beat + Float(s.seed) * 0.37).rounded(.down), i = Int32(k), at = t / beat + Float(s.seed) * 0.37 - k
        if hash3i(i, s.seed, 1) < 0.2 { return V4() }
        var sum: Float = 0
        let first = hash3i(i, s.seed, 2) * 3.6
        for j in 0..<(2 + Int32(hash3i(i, s.seed, 3) * 3)) {
            let x = at * beat - first - Float(j) * (0.16 + 0.42 * hash3i(i, s.seed, 10 + j))
            if x > 0 { sum += (0.35 + 0.65 * hash3i(i, s.seed, 20 + j)) * (1 - expf(-x * 22)) * expf(-x * 5.5) }
        }
        let a = hash3i(i, s.seed, 5) * 2 * .pi, r = s.wide * 0.45 * hash3i(i, s.seed, 6) / EarthMath.km
        let e = simd_normalize(simd_cross(V3(0, 1, 0), s.at)), n = simd_cross(s.at, e)
        return V4(simd_normalize(s.at + (e * cosf(a) + n * sinf(a)) * r), sum * 3.0)
    }

    /// Works out the moment once for each picture, however many passes and screens ask for it.
    private func settle(_ phase: Phase) {
        let key: V2
        switch phase {
        case .idle: key = V2(t, 0)
        case .arriving(let a): key = V2(t, 1 + a)
        case .leaving(let l): key = V2(t, 3 + l)
        }
        if key == settled { return }
        settled = key
        if key.y > 0 { now = frame(phase) }                     // (step has just done it for the idle view)
        let w = shared.world, L = now.sun, se = L.y
        func m(_ v: V3) -> V3 { let r = now.rows; return V3(simd_dot(V3(r.0.x, r.0.y, r.0.z), v), simd_dot(V3(r.1.x, r.1.y, r.1.z), v), simd_dot(V3(r.2.x, r.2.y, r.2.z), v)) }
        u = EarthU()
        (u.mx, u.my, u.mz) = now.rows
        u.sun = V4(m(L), se)
        // the eye opens as the light goes
        let bright = mixf(4.4, 20, smooth(0.20, -0.10, se)) * smooth(-0.52, -0.42, se)
        let night = smooth(0.10, -0.16, se)
        let moonUp = smooth(-0.30, -0.05, now.moon.y)
        u.moon = V4(m(now.moon), powf(now.moonLit, 1.5) * moonUp)
        u.look = V4(bright * now.dark, night * now.dark, night * now.dark, t)
        u.cam = V4(now.high, 1 / (1 + now.high), (1 - now.dark) * smooth(-0.05, 0.25, se), mixf(4.4, 15, smooth(0.05, -0.28, se)) * smooth(-0.52, -0.42, se) * now.dark)
        u.low = V4(sky.low.x, sky.low.y, max(sky.low.z, 1), 0.7 * sinf((t - 100) * 0.0004) * sky.low.w)
        u.air.x = 1 + 0.8 * smooth(0.12, -0.16, se)
        if night > 0.05 {
            let f = storms.map { lightning($0) } + [V4(), V4(), V4(), V4()]
            u.flash = (f[0], f[1], f[2], f[3])
        }
        if now.moon.y > -sinf(now.dip) - 0.02 { u.disc = V4(now.moon, 0.0068) }
        // a rare moment: the moon, large, rising out of the air at the edge of the Earth
        if let p = w.moment("space.transit", t: t, every: 540, lasts: 40, chance: 0.5, salt: 22) {
            u.disc = V4(dirFrom(yaw: 0.20 - 0.06 * p, pitch: -now.dip - 0.035 + 0.15 * p), 0.026)
        }
        // a meteor burning up in the air below us
        let every: Float = 480, k = (t / every).rounded(.down), i = Int32(k), s0 = Int32(truncatingIfNeeded: Int(visit.seed & 0xffff))
        let x = (t - k * every - 440 * hash3i(i, s0, 71)) / 1.3
        if x > 0, x < 1, night > 0.5, hash3i(i, s0, 70) < 0.8 {
            let y0 = -now.dip - 0.03 - 0.20 * hash3i(i, s0, 72), a = -0.45 + 0.9 * hash3i(i, s0, 73), side: Float = hash3i(i, s0, 74) < 0.5 ? 1 : -1
            func at(_ q: Float) -> V3 { dirFrom(yaw: a + side * 0.17 * q, pitch: y0 - 0.045 * q) }
            u.meteorA = V4(at(x), 1.5 * smooth(0, 0.15, x) * smooth(1, 0.6, x) * now.dark)
            u.meteorB = V4(at(max(0, x - 0.8 * smooth(0, 0.8, x))), 0)
        }
    }

    func prepass(_ cmd: MTLCommandBuffer, size: V2, phase: Phase) {
        guard let m = maps, let T = tools else { return }
        settle(phase)
        followSun(cmd, m, T)
        // the air changes slowly: a new table only when the sun or the height has moved a little
        let key = V4(u.sun.w, now.high, 0, 0)
        guard simd_length(key - airFor) > 0.0003, u.look.x > 0 else { return }
        airFor = key
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = m.air
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        e.setRenderPipelineState(T.air)
        e.setFragmentBytes(&u, length: MemoryLayout<EarthU>.stride, index: 0)
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        e.endEncoding()
    }

    /// The light on the mascot: the sun while it stands above the edge of the Earth, the Earth's own light from below, and a
    /// soft light from our side so that it can always be read.
    private func rig() -> LightRig {
        let L = now.sun, up = smooth(-0.37, -0.30, L.y), low = 1 - smooth(-0.32, 0.12, L.y), day = smooth(-0.05, 0.35, L.y), night = u.look.y
        /// the golden hours: 1 while the sun stands low over the sea, 0 before it sinks into the air
        let golden = smooth(0.0, 0.10, L.y) * smooth(0.42, 0.22, L.y), last = smooth(0.0, 0.05, L.y) * smooth(0.28, 0.10, L.y)
        // the sun, warmer as it sinks. It lights what it reaches; the rest is left to the Earth below, blue by day, and by night
        // the faint gold of its towns
        let sun = V3(2.05, 1.92, 1.72) * simd_mix(V3(1, 1, 1), V3(1, 0.60, 0.32), V3(repeating: low)) * up * simd_mix(V3(1, 1, 1), V3(1.95, 1.62, 1.20), V3(repeating: golden))
        // (seen from the lit side, a sun behind him still comes round to the side we see; in the golden hours it comes from its own side)
        let round = simd_normalize(L * V3(1 + 0.5 * golden, 1, 1) + V3(0, 0.05 + 0.10 * golden, 0.5 + 0.9 * golden)), fromSun = up * smooth(-0.95, -0.2, L.z + 0.6 * golden)
        let fill = V3(0.66, 0.55, 0.48) * (0.45 + 0.55 * night)
        let edge = simd_normalize(V3(0.35, -0.35, -0.85))
        var r = LightRig()
        r.keyDir = V4(simd_normalize(simd_mix(simd_normalize(V3(0.75, 0.50, 0.65)), round, V3(repeating: fromSun))), 0)
        r.keyCol = V4(simd_mix(fill, sun * V3(0.47, 0.45, 0.40), V3(repeating: fromSun)), 0)
        // The sun draws his edge when it stands low. By day there is next to none: the felt shines with it at every grazing angle, so a
        // blue one turns his sides to chalk. (It is multiplied by nothing of his own colour, so it has some of that in it.)
        r.rimDir = V4(simd_normalize(simd_mix(simd_mix(edge, L, V3(repeating: up)), V3(0.1, -1, 0.15), V3(repeating: day * 0.85))), 0)
        r.rimCol = V4(sun * V3(0.62, 0.42, 0.26) * 0.75 * (1 - day) + V3(0.10, 0.065, 0.055) * day + V3(0.30, 0.44, 0.40) * night, 0)
        // (in the golden hours the sunlight itself is red; the wide bright sky over the sea keeps his front orange)
        r.ambTop = V4(V3(0.055, 0.06, 0.075) + V3(0.07, 0.065, 0.065) * day + V3(0.30, 0.30, 0.25) * max(golden, 1.5 * last), 0)
        r.ambBot = V4(V3(0.25, 0.225, 0.235) * day + V3(0.20, 0.110, 0.045) * night + V3(0.04, 0.04, 0.05) + V3(0.34, 0.31, 0.25) * max(golden, 1.5 * last), 0)
        return r
    }

    func encode(_ e: MTLRenderCommandEncoder, size: V2, phase: Phase) {
        guard let m = maps else { return }
        settle(phase)
        let aspect = size.x / size.y
        var cam = Cam()
        let sway = V3(sinf(t * 0.05) * 0.10, sinf(t * 0.041) * 0.07, 0)
        let fovy: Float = aspect < 1.4 ? 0.95 : 0.85
        cam.setup(eye: sway, target: sway + dirFrom(yaw: sinf(t * 0.019) * 0.012, pitch: now.pitch) * 10, fovy: fovy, size: size, time: t, far: 2000)
        cam.sunDir = V4(now.sun, 0)
        cam.p3 = V4(shared.world.moment("space.comet", t: t, every: 400, lasts: 28, chance: 0.5, salt: 21) ?? -1, -1, 0, 0)
        if CamView.primary { home = (cam, aspect) }
        var rig = rig()

        var pose = Pose()
        pose.scale = 0.76
        pose.pos = seat(1, aspect: aspect)
        let p = nudge.paddle, slow = t + phase1
        pose.yaw = 0.34 * sinf(slow * 0.037) + 0.10 + nudge.v.x * 0.25
        pose.roll = -0.06 + 0.26 * sinf(slow * 0.053 + 1) + nudge.turn
        pose.pitch = now.pitch * 0.75 + 0.06 + 0.18 * sinf(slow * 0.061)
        pose.open = eyeOpen(t)
        pose.look = V2(0.6 * sinf(t * 0.08), -0.25 + 0.35 * sinf(t * 0.06 + 1))
        for i in 0..<4 {
            let fi = Float(i)
            // the legs dangle, each its own way: nothing to stand on here
            pose.legPitch[i] = 0.3 + 0.40 * sinf(fi * 2.4 + 0.6) + 0.26 * sinf(t * 0.55 + fi * 0.9) + 0.45 * p * sinf(t * 5.2 + fi * 1.6)
            pose.legSwing[i] = (fi < 1.5 ? -1 : 1) * (0.16 + 0.10 * sinf(t * 0.4 + fi * 1.7) + 0.10 * p)
        }
        pose.arms = V2(0.5 + 0.5 * sinf(t * 4.4), 0.5 + 0.5 * sinf(t * 4.4 + 2.4)) * p * 0.8 + V2(0.10, 0.10) * (1 + sinf(t * 0.33))
        // it turns over about its middle, not about its feet
        let mid = V3(0, 0.33 * pose.scale, 0), spin = simd_quatf(angle: nudge.turn, axis: V3(0, 0, 1))
        pose.pos += mid - spin.act(mid)
        shared.drawMascot(e, cam: &cam, pose: shared.activity(pose, plan: plan, t: t), rig: &rig)

        e.setRenderPipelineState(skyPSO)
        e.setDepthStencilState(gpu.depthRead)
        // up here the sun sets late, behind the edge of the Earth; only then do the stars come out
        let edge = -sinf(now.dip)
        var su = StarU(turn: now.turn, bright: mixf(0.20, 1.4, smooth(edge + 0.02, edge - 0.10, now.sun.y)), haze: 0, twinkle: 0)
        // for the stars the Earth is a ball of 60, as in the shader that hides them behind it
        su.ball = V4(0, -60 * (1 + now.high), 0, 60)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<EarthU>.stride, index: 2)
        e.setFragmentBytes(&su, length: MemoryLayout<StarU>.stride, index: 3)
        for (i, x) in [m.ground, m.relief, m.lights, m.warm, m.cloud, m.tile, m.air, shared.sky.milky, m.puff, m.shade, m.most].enumerated() { e.setFragmentTexture(x, index: i) }
        e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)

        e.setVertexTexture(m.warm, index: 0)
        shared.sky.draw(e, cam: &cam, u: &su, pso: starPSO)
        if let d = dust { shared.drawPoints(e, buffer: d, count: dustCount, cam: &cam) }
    }
}

// ------------------------------------------------------------------ the lists for the painters
/// Where the lights are: the towns with their arms and suburbs, the roads between them, the villages.
private enum EarthLights {
    static func segments() -> [EarthSeg] {
        var out: [EarthSeg] = []
        func add(_ a: V2, _ b: V2, _ k: V4) {
            let p = EarthMath.plane(a) * 2 * EarthMath.km, q = EarthMath.plane(b) * 2 * EarthMath.km
            if simd_distance(p, q) > 0.01 { out.append(EarthSeg(ab: V4(p.x, p.y, q.x, q.y), k: k)) }
        }
        for ring in EarthLand.coasts { for i in ring.indices { add(ring[i], ring[(i + 1) % ring.count], V4()) } }
        for r in EarthLand.rivers { for (a, b) in zip(r.way, r.way.dropFirst()) { add(a, b, V4(1, r.wide, 0, 0)) } }
        for r in EarthLand.ridges { for (a, b) in zip(r.way, r.way.dropFirst()) { add(a, b, V4(2, r.wide, r.high, 0)) } }
        return out
    }

    /// The coasts once more, drawn into a small picture: is there land?
    private struct Mask {
        static let south: Float = -8, west: Float = 40, step: Float = 0.05
        let w = 1400, h = 1000
        var on: [UInt8]
        init() {
            on = [UInt8](repeating: 0, count: w * h)
            let (w, h) = (w, h)
            on.withUnsafeMutableBytes { p in
                guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                        bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                c.setFillColor(gray: 1, alpha: 1)
                for ring in EarthLand.coasts {
                    c.addLines(between: ring.map { CGPoint(x: Double(($0.y - Mask.west) / Mask.step), y: Double(($0.x - Mask.south) / Mask.step)) })
                    c.closePath()
                    c.fillPath()
                }
            }
        }
        func land(_ p: V2) -> Bool {
            let x = Int((p.y - Mask.west) / Mask.step), y = Int((p.x - Mask.south) / Mask.step)
            return x >= 0 && y >= 0 && x < w && y < h && on[(h - 1 - y) * w + x] > 127
        }
    }

    static func spots() -> [EarthSpot] {
        var rng = Rng(560037), out: [EarthSpot] = []
        out.reserveCapacity(400_000)
        let mask = Mask(), cities = EarthLand.cities
        func gauss() -> Float { (rng.next() + rng.next() + rng.next() - 1.5) * 1.41 }
        func add(_ p: V2, _ km: Float, _ light: Float, _ warm: Float, anywhere: Bool = false) {
            guard anywhere || mask.land(p) else { return }
            let q = EarthMath.plane(p)
            out.append(EarthSpot(at: V4(q.x, q.y, km, light), k: V4(warm, 0, 0, 0)))
        }
        func moved(_ p: V2, _ d: V2) -> V2 { p + V2(d.y / 111.2, d.x / (111.2 * cosf(p.x * .pi / 180))) }      // d: km east, north

        // ---- the smaller towns nobody has written down
        var all = cities
        while all.count < cities.count + 900 {
            let p = V2(rng.range(5.5, 34), rng.range(62, 102))
            if mask.land(p), rng.next() < EarthLand.crowd(p) * 0.5 + 0.03 { all.append(EarthLand.City(at: p, size: 0.03 + 0.24 * powf(rng.next(), 2.5))) }
        }
        // ---- towns: a bright middle, arms along the big roads, suburbs that thin out
        for c in all {
            let s = max(c.size, 0.03), R = 4.6 * powf(s, 0.40), warm = 0.25 + 0.65 * rng.next()
            add(c.at, R * 2.6, 0.045 * powf(s, 0.35), 0.75, anywhere: true)                     // its glow in the air
            add(c.at, R * 0.62, 0.30 * powf(s, 0.33), warm)
            let arms = 5 + Int(rng.next() * 4), turn = rng.next() * 6.28
            let ways = (0..<arms).map { turn + (Float($0) + 0.55 * rng.next()) * 6.283 / Float(arms) }
            for _ in 0..<Int(14 + 85 * powf(s, 0.86)) {
                let r = R * 0.95 * powf(-logf(max(1e-3, 1 - rng.next())), 0.85)
                var a = rng.next() * 6.283
                if rng.next() < 0.62 { a = ways[Int(rng.next() * Float(arms)) % arms] + gauss() * 0.42 * R / (r + 0.6 * R) }
                let k = expf(-r / (R * 1.5))
                let wide = 0.75 + 0.85 * rng.next()
                add(moved(c.at, V2(cosf(a), sinf(a)) * r), wide, 0.62 / (wide * wide) * (0.18 + 1.15 * powf(rng.next(), 2.2)) * k * (0.65 + 0.16 * powf(s, 0.4)), clamp01(warm + 0.35 * gauss()))
            }
        }
        // ---- roads from each town to its neighbours, winding a little, with a light here and there
        for (i, c) in all.enumerated() {
            let named = i < cities.count
            let near = (named ? cities.indices : all.indices).filter { $0 != i }.map { j -> (Int, Float) in
                let d = (all[j].at - c.at) * V2(111, 107); return (j, simd_length(d)) }.sorted { $0.1 < $1.1 }.prefix(named ? 4 : 2)
            for (j, far) in near where far < 330 {
                let b = all[j], both = min(c.size, b.size), n = Int(far / 1.5), seed = Float(i * 7 + j)
                let across = simd_normalize(V2(-(b.at.y - c.at.y), b.at.x - c.at.x)) * far / 111
                for k in 0...max(1, n) {
                    let x = (Float(k) + rng.next()) / Float(n + 1), bend = (fbm(x * far / 45 + seed * 3.1, seed, 5) - 0.5) * 0.62 * sinf(x * .pi)
                    let p = c.at + (b.at - c.at) * x + across * bend
                    let edge = expf(-x * far / 26) * powf(c.size, 0.3) + expf(-(1 - x) * far / 26) * powf(b.size, 0.3)
                    let d = V2(gauss(), gauss()) * 1.3
                    if rng.next() < 0.30 + edge { add(moved(p, d), 0.7, (0.05 + 0.06 * powf(both, 0.4) + 0.22 * edge) * (0.2 + 1.6 * powf(rng.next(), 2)), 0.8) }
                }
            }
        }
        // ---- villages, thick where many people live, in clumps
        var tries = 0, made = 0
        func lane(_ p: V2) -> Float { 1 - abs(fbm(p.y * 7.3 + 9, p.x * 7.3, 4) * 2 - 1) }
        while tries < 700_000 && made < 170_000 {
            tries += 1
            let p = V2(rng.range(4, 36), rng.range(60, 104))
            guard mask.land(p) else { continue }
            let much = EarthLand.crowd(p)
            guard rng.next() < much * 0.8 else { continue }
            // they gather along winding lanes, more in some districts than in others
            let clump = fbm(p.y * 3.1, p.x * 3.1 + 40, 3)
            guard rng.next() < smooth(0.62, 0.95, lane(p)) * smooth(0.28, 0.66, clump) + 0.05 else { continue }
            made += 1
            let v = powf(rng.next(), 5)
            // most are a few lamps, some a bazaar: small ones stay small and dim
            let some = powf(rng.next(), 1.8), warm = 0.45 + 0.55 * rng.next()
            let light = (0.02 + (0.17 + 0.10 * min(much, 2)) * some + 0.85 * v * min(1, 0.4 + 0.4 * much)) * powf(0.42 + 0.22 * some + 0.7 * v, 2)
            // houses stand along the lane: a short string of lamps that follows it, bright at the crossing, thin at its ends
            let slope = V2(lane(p + V2(0, 0.012)), lane(p + V2(0.012, 0))) - V2(repeating: lane(p)), steep = simd_length(slope)
            let way = steep > 1e-5 ? V2(-slope.y, slope.x) / steep : V2(1, 0), parts = 2 + Int(rng.next() * 3.4), long = 0.7 + 1.3 * rng.next()
            for k in 0..<parts {
                let along = (Float(k) - Float(parts - 1) * 0.5) * long + gauss() * 0.3, wide = 0.42 + 0.5 * rng.next()
                add(moved(p, way * along + V2(gauss(), gauss()) * 0.22), wide, light / (wide * wide * Float(parts)) * (0.15 + 2.6 * powf(rng.next(), 2)), warm)
            }
            // where village touches village the lights never stop
            if much > 1.1, rng.next() < 0.10 { add(p, 7, 0.0045 * much, 0.8) }
        }
        // ---- the line of floodlights along a border, and the boats fishing at night
        let line = EarthLand.points("23.95 68.75,24.3 70.1,24.4 71.05,25.7 70.6,26.6 70.1,27.2 69.6,28 70.5,27.9 71.9,28.9 72.7,29.95 73.4,30.9 74.4,31.7 74.6,32.1 75.3,32.55 74.7")
        for (a, b) in zip(line, line.dropFirst()) {
            let n = Int(simd_distance(a, b) * 111 / 0.8)
            for k in 0..<n { add(a + (b - a) * (Float(k) / Float(n)), 0.6, 0.22, 1) }
        }
        for _ in 0..<420 {
            let c = [V2(9, 75.6), V2(12.5, 74.2), V2(17.5, 72.3), V2(8.2, 78.9), V2(9.7, 79.7), V2(15, 80.8), V2(20.6, 87.9), V2(6.6, 79.4), V2(20.3, 70.2)][Int(rng.next() * 9) % 9]
            let p = moved(c, V2(gauss(), gauss()) * 42)
            if !mask.land(p) { add(p, 0.6, 0.05 + 0.30 * powf(rng.next(), 3), 0, anywhere: true) }
        }
        return out
    }
}
