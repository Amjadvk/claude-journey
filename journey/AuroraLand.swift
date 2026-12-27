// Clawper — the land around Aurora Lake: fells, a forest heavy with snow, the shore and a cabin, painted once into two
// pictures that run around the horizon (see shaders/72_aurora_land.metal) and lit live by the northern lights and the moon.
import Metal
import simd

final class AuroraLand {
    /// what the land is like, and which way it faces (see the shader)
    let stuff, facing: MTLTexture
    /// the cabin's chimney and its lit window: bearing and height as seen from the boat
    let chimney, window: V2

    private struct Vert { var pos: V4; var nrm: V4 }
    private static let cabinAt = V2(0.300, 9)            // bearing, metres behind the waterline

    init(gpu: GPU, quality: Quality) throws {
        // painted in narrow slices, so that no picture has to wait long for one of them
        let slices = 128, w = quality == .low ? 40 : 80, h = quality == .low ? 296 : 592
        func picture(_ w: Int, _ samples: Int, _ fmt: MTLPixelFormat, _ mode: MTLStorageMode, mips: Bool = false) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: w, height: h, mipmapped: mips)
            if samples > 1 { d.textureType = .type2DMultisample; d.sampleCount = samples }
            d.usage = mips ? .shaderRead : .renderTarget
            d.storageMode = gpu.storage(mode)
            return gpu.device.makeTexture(descriptor: d)!
        }
        stuff = picture(w * slices, 1, .rgba8Unorm, .private, mips: true)
        facing = picture(w * slices, 1, .rgba8Unorm, .private, mips: true)

        func pso(_ vs: String, _ fs: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = gpu.lib.makeFunction(name: vs)
            d.fragmentFunction = gpu.lib.makeFunction(name: fs)
            for i in 0..<2 { d.colorAttachments[i].pixelFormat = .rgba8Unorm }
            d.depthAttachmentPixelFormat = GPU.depthFmt
            d.rasterSampleCount = GPU.samples
            return try gpu.device.makeRenderPipelineState(descriptor: d)
        }
        let ground = try pso("aurora_ground_vs", "aurora_ground_fs"), tree = try pso("aurora_stand_vs", "aurora_tree_fs")
        let stone = try pso("aurora_stand_vs", "aurora_stone_fs"), house = try pso("aurora_cabin_vs", "aurora_cabin_fs")

        // where the cabin stands: turned a little, its window toward the lake
        let at = AuroraLand.cabinAt, r = AuroraLand.shore(at.x) + at.y
        let place = V3(sinf(at.x) * r, 1.05, -cosf(at.x) * r)
        let hut = translation(place) * rotY(-at.x + 0.32)
        let win = hut * V4(0.9, 1.5, 2.4, 1), top = hut * V4(-1.5, 5.3, -0.4, 1)
        func seen(_ p: V4) -> V2 { V2(atan2f(p.x, -p.z), atan2f(p.y - 0.85, simd_length(V2(p.x, p.z)))) }
        chimney = seen(top); window = seen(win)

        let rp = MTLRenderPassDescriptor(), parts = [picture(w, 1, .rgba8Unorm, .private), picture(w, 1, .rgba8Unorm, .private)]
        for i in 0..<2 {
            let c = rp.colorAttachments[i]!
            c.texture = picture(w, GPU.samples, .rgba8Unorm, .memoryless)
            c.resolveTexture = parts[i]
            c.loadAction = .clear; c.storeAction = .multisampleResolve
            c.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        }
        rp.depthAttachment.texture = picture(w, GPU.samples, GPU.depthFmt, .memoryless)
        rp.depthAttachment.loadAction = .clear; rp.depthAttachment.storeAction = .dontCare; rp.depthAttachment.clearDepth = 1

        // what stands on the ground: a mesh, where it stands (bearing, metres behind the waterline, size, turn), how deep it is sunk in
        struct Stand { var pso: MTLRenderPipelineState; var vb: MTLBuffer; var ib: MTLBuffer?; var count: Int; var at: [V4]; var sunk: Float }
        var stands: [Stand] = []
        let (near, far) = AuroraLand.woods()
        for (trees, fine) in [(near, true), (far, false)] {
            for (k, at) in trees.enumerated() {
                let m = AuroraLand.spruce(seed: UInt64(k + 11), fine: fine)
                stands.append(Stand(pso: tree, vb: gpu.buf(m), ib: nil, count: m.count, at: at, sunk: 0.01))
            }
        }
        var rng = Rng(77)
        for k in 0..<3 {
            let m = buildRockMesh(gpu: gpu, subdiv: 3, seed: Float(k) * 3.1 + 2, rough: 0.32) { $0 * V3(1, 0.62, 0.85) }
            let at = (0..<190).map { _ -> V4 in
                let wet = rng.next() < 0.5
                return V4(rng.range(-2, 2), wet ? rng.range(-5, 2) : rng.range(-1.5, 6), 0.35 + 2.9 * powf(rng.next(), 5), rng.range(0, 6.28))
            }
            // and some that stand far out in the water, a few together, with snow on their backs
            let out = AuroraLand.skerries.map { s -> V4 in
                let az = s.x + (Float(k) - 1) * rng.range(0.004, 0.026)
                return V4(az, s.y + rng.range(-9, 9) - AuroraLand.shore(az), s.z * (k == 0 ? 1 : rng.range(0.25, 0.7)), rng.range(0, 6.28))
            }
            stands.append(Stand(pso: stone, vb: m.vb, ib: m.ib, count: m.count, at: at + out, sunk: 0.02))
        }
        let cabin = AuroraLand.cabin(), cb = gpu.buf(cabin)

        try gpu.once("lake land", pieces: slices) { cmd, i in
            guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { throw JourneyError(description: "no encoder") }
            e.setDepthStencilState(gpu.depthWrite)
            e.setCullMode(.none)
            var s = V4((Float(i) + 0.5) / Float(slices) * 4 - 2, 2 / Float(slices), 0, 0)
            e.setVertexBytes(&s, length: 16, index: 5)
            // the ground last: it is the dearest, and much of it is hidden
            var hm = hut
            e.setRenderPipelineState(house)
            e.setVertexBuffer(cb, offset: 0, index: 0)
            e.setVertexBytes(&hm, length: MemoryLayout<M4>.stride, index: 1)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: cabin.count)
            for q in stands {
                let here = q.at.filter { abs($0.x - s.x) < s.y + 0.04 }
                if here.isEmpty { continue }
                var k = V4(q.sunk, 0, 0, 0)
                e.setRenderPipelineState(q.pso)
                e.setVertexBuffer(q.vb, offset: 0, index: 0)
                e.setVertexBuffer(gpu.buf(here), offset: 0, index: 1)
                e.setVertexBytes(&k, length: 16, index: 2)
                if let ib = q.ib { e.drawIndexedPrimitives(type: .triangle, indexCount: q.count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0, instanceCount: here.count) }
                else { e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: q.count, instanceCount: here.count) }
            }
            var g = V4(Float(quality == .low ? 15 : 29), Float(quality == .low ? 260 : 420), win.x, win.z)
            e.setRenderPipelineState(ground)
            e.setVertexBytes(&g, length: 16, index: 0)
            e.setFragmentBytes(&g, length: 16, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 2 * (Int(g.x) + 1), instanceCount: Int(g.y))
            e.endEncoding()
            if let b = cmd.makeBlitCommandEncoder() {
                for (from, to) in zip(parts, [stuff, facing]) {
                    b.copy(from: from, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: w, height: h, depth: 1),
                           to: to, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: i * w, y: 0, z: 0))
                }
                b.endEncoding()
            }
        }
        gpu.once("lake land, smaller", pieces: 2) { cmd, i in if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: i == 0 ? stuff : facing); b.endEncoding() } }
    }

    /// boulders out in the lake: bearing, distance (m), size (m)
    private static let skerries = [V3(-0.60, 88, 1.0), V3(-0.43, 120, 1.5), V3(-0.13, 170, 1.6), V3(0.17, 105, 1.1), V3(0.52, 84, 1.0), V3(0.66, 130, 1.7), V3(-1.05, 100, 1.4), V3(1.15, 110, 1.4), V3(1.5, 90, 1.2)]

    /// The same as aurora_shoreAt in the shader (what stands there needs it here).
    private static func shore(_ az: Float) -> Float {
        func n(_ x: Float, _ y: Float) -> Float { vnoise(x, y) }
        func hill(_ at: Float, _ wide: Float) -> Float { expf(-(az - at) * (az - at) / (wide * wide)) }
        var r = 560 + 190 * (n(az * 2.3 + 5, 1.5) - 0.5) + 60 * (n(az * 9, 4.5) - 0.5)
        r = mixf(r, 150 + 50 * n(az * 6, 9.5), 1 - smooth(-0.66, -0.40, az))
        r = mixf(r, 185 + 40 * n(az * 12, 3.5), smooth(0.13, 0.33, az) * (1 - smooth(0.47, 0.62, az)))
        r = mixf(r, 210 + 60 * n(az * 6, 2.5), smooth(0.80, 1.10, az))
        r -= 270 * hill(-0.335, 0.050) + 210 * hill(0.020, 0.060) + 90 * hill(-0.16, 0.035)
        return r + 5 * (n(az * 60, 6.5) - 0.5)
    }

    /// Where the trees stand: thick on the headland and along the bay, a few alone at the water, none around the cabin.
    private static func woods() -> (near: [[V4]], far: [[V4]]) {
        var near = [[V4]](repeating: [], count: 6), far = near
        var rng = Rng(40412)
        var tried = 0
        while tried < 9000 {
            tried += 1
            let az = rng.range(-1.99, 1.99)
            // on the headland and the points a thick wood; around the bay loose groups with gaps, that climb the slope behind
            let head = 1 - smooth(-0.62, -0.42, az), bay = (1 - head) * (1 - smooth(0.12, 0.24, az))
            let back = 3 + mixf(190, 520, bay) * powf(rng.next(), 1.7)
            let clump = fbm(az * mixf(13, 19, bay) + 40, back * mixf(0.02, 0.007, bay) + 3, 3)
            let end = smooth(-0.56, -0.42, az) * (1 - smooth(-0.38, -0.28, az))           // the headland's wood thins out toward its tip
            guard clump + 0.22 * head + 0.10 * smooth(10, 60, back) > 0.50 + 0.09 * bay + 0.12 * end * rng.next() + mixf(0.35, 0.09, bay) * rng.next() * (1 - head * 0.6) else { continue }
            // two gaps in the wood on the headland, through which the snow behind shows; bare snow on the low tongues
            // (they wander, close higher up, and a few trees stand alone in them)
            let bend = 0.022 * (vnoise(back * 0.035, 3.5) - 0.5), open = 1.25 - 0.85 * smooth(10, 170, back) + 0.5 * (vnoise(az * 90, back * 0.05) - 0.5)
            let gap = head > 0.5 && [V2(-0.655, 0.019), V2(-0.545, 0.013), V2(-1.02, 0.024), V2(-1.41, 0.017)].contains { abs(az - $0.x - bend) < $0.y * open }
            if gap && rng.next() > 0.07 { continue }
            if abs(az - 0.02) < 0.085 && back < 130 || abs(az + 0.335) < 0.05 && back < 60 && rng.next() < 0.75 { continue }
            let c = abs(az - cabinAt.x)
            if c < 0.030 && back < 30 || c < 0.05 && back < 12 { continue }
            let old = powf(rng.next(), mixf(1.5, 2.4, bay))
            // a few old giants stand in front of the wood on the headland
            let giant: Float = head > 0.5 && back > 5 && back < 40 && rng.next() < 0.10 ? 1.55 : 1
            let size = (mixf(6, 5, bay) + mixf(11, 19, bay) * old) * (0.75 + 0.5 * clump) * (back < 9 ? 0.75 : 1) * giant * (1 - 0.45 * end * rng.next()) * mixf(1, 0.50 + 1.0 * vnoise(az * 31, back * 0.02 + 2), head) * (gap ? 0.6 : 1)
            let one = V4(az, back, size, rng.range(0, 6.28)), k = min(5, Int(rng.next() * 6))
            let close = az < -0.42 || az > 0.95
            if close && back < 90 { near[k].append(one) } else { far[k].append(one) }
        }
        return (near, far)
    }

    /// A spruce of the north: tall and narrow, whorls of drooping branches with snow lying on them. Height 1.
    private static func spruce(seed: UInt64, fine: Bool) -> [Vert] {
        var rng = Rng(seed &* 977)
        var v: [Vert] = []
        func tri(_ a: V3, _ b: V3, _ c: V3, _ up: V3, _ snow: Float, _ ao: Float) {
            for p in [a, b, c] { v.append(Vert(pos: V4(p, snow), nrm: V4(up, ao))) }
        }
        // the trunk
        for i in 0..<5 {
            let a = Float(i) / 5 * 2 * .pi, b = Float(i + 1) / 5 * 2 * .pi
            tri(V3(cosf(a), 0, sinf(a)) * 0.012, V3(cosf(b), 0, sinf(b)) * 0.012, V3(0, 1, 0), simd_normalize(V3(cosf(a), 0.1, sinf(a))), 0, 0.5)
        }
        let whorls = fine ? 26 : 14, arms = fine ? 8 : 6, steps = fine ? 6 : 3
        let girth = rng.range(0.105, 0.175), lean = rng.range(-0.02, 0.02)
        for w in 0..<whorls {
            let level = powf(Float(w) / Float(whorls), 0.95)
            for a in 0..<arms {
                if rng.next() < 0.10 { continue }
                // no two branches at the same height, some much longer than their neighbours
                let y0 = 0.05 + 0.93 * min(0.995, level + rng.range(-0.022, 0.022))
                let reach = girth * powf(1 - y0, 0.80) * rng.range(0.62, 1.30) + 0.004
                let ang = (Float(a) + rng.range(-0.45, 0.45) + Float(w) * 0.37) / Float(arms) * 2 * .pi
                let out = V3(cosf(ang), 0, sinf(ang)), side = V3(-out.z, 0, out.x)
                let len = reach, droop = len * rng.range(0.55, 1.0), wide = len * rng.range(0.30, 0.44) + 0.003
                let load = rng.range(0.7, 1)
                func at(_ f: Float) -> V3 { V3(lean * y0, y0, 0) + out * (len * f) + V3(0, 0.10 * len * f - droop * f * f, 0) }
                for layer in 0..<2 {
                    let snow = Float(layer)
                    var last: (V3, V3, V3)?
                    for i in 0...steps {
                        let f = Float(i) / Float(steps)
                        let saw: Float = i % 2 == 0 ? 0.74 : 1.0             // twigs give it a ragged edge
                        let half = wide * powf(sinf(.pi * min(1, 0.16 + 0.84 * f)), 0.7) * (snow > 0 ? 0.80 + 0.14 * load : saw)
                        let lift = snow > 0 ? 0.0035 + 0.010 * (1 - y0) * load * sinf(.pi * min(1, f * 0.9 + 0.1)) : 0
                        let c = at(snow > 0 ? f * 0.93 : f) + V3(0, lift, 0)
                        let sag = V3(0, -half * 0.55, 0)
                        let now = (c - side * half + sag, c, c + side * half + sag)
                        if let l = last {
                            let up = simd_normalize(V3(0, 1, 0) + out * (0.55 + 0.6 * f)), ao: Float = 0.38 + 0.62 * f
                            let nl = simd_normalize(up - side * 0.55), nr = simd_normalize(up + side * 0.55)
                            tri(l.0, now.0, now.1, nl, snow, ao); tri(l.0, now.1, l.1, nl, snow, ao)
                            tri(l.1, now.1, now.2, nr, snow, ao); tri(l.1, now.2, l.2, nr, snow, ao)
                        }
                        last = now
                    }
                }
            }
        }
        return v
    }

    private static func cabin() -> [Vert] {
        var v: [Vert] = []
        func quad(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ mat: Float, _ ao: Float = 0.8) {
            var n = simd_normalize(simd_cross(b - a, d - a))
            if mat == 1 && n.y < 0 { n = -n }
            for p in [a, b, c, a, c, d] { v.append(Vert(pos: V4(p, mat), nrm: V4(n, ao))) }
        }
        let x: Float = 3.6, z: Float = 2.4, y: Float = 2.4, ridge: Float = 4.7, over: Float = 0.55
        quad(V3(-x, -1, z), V3(x, -1, z), V3(x, y, z), V3(-x, y, z), 0)
        quad(V3(-x, -1, -z), V3(-x, -1, z), V3(-x, y, z), V3(-x, y, -z), 0)
        quad(V3(x, -1, z), V3(x, -1, -z), V3(x, y, -z), V3(x, y, z), 0)
        for s: Float in [-1, 1] {                                        // the gables and the thick snow on the roof
            quad(V3(s * x, y, -z), V3(s * x, y, z), V3(s * x, ridge, 0), V3(s * x, ridge, 0), 0)
            quad(V3(s * (x + over), y - 0.2, z + over), V3(s * (x + over), y + 0.35, z + over), V3(s * (x + over), ridge + 0.65, 0), V3(s * (x + over), ridge, 0), 1, 0.7)
            quad(V3(-x - over, y + 0.35, s * (z + over)), V3(x + over, y + 0.35, s * (z + over)), V3(x + over, ridge + 0.65, 0), V3(-x - over, ridge + 0.65, 0), 1, 1)
        }
        quad(V3(-x - over, y - 0.15, z + over), V3(x + over, y - 0.15, z + over), V3(x + over, y + 0.35, z + over), V3(-x - over, y + 0.35, z + over), 1, 0.75)
        // window, frame, door, chimney
        quad(V3(0.25, 0.85, z + 0.03), V3(1.75, 0.85, z + 0.03), V3(1.75, 2.0, z + 0.03), V3(0.25, 2.0, z + 0.03), 3)
        for i in 0..<2 {
            let a = 0.35 + 0.70 * Float(i)
            quad(V3(a, 0.95, z + 0.06), V3(a + 0.6, 0.95, z + 0.06), V3(a + 0.6, 1.9, z + 0.06), V3(a, 1.9, z + 0.06), 2)
        }
        quad(V3(-2.3, -0.2, z + 0.04), V3(-1.4, -0.2, z + 0.04), V3(-1.4, 1.9, z + 0.04), V3(-2.3, 1.9, z + 0.04), 3)
        let c = V3(-1.5, 0, -0.4), k: Float = 0.38
        quad(V3(c.x - k, 3, c.z + k), V3(c.x + k, 3, c.z + k), V3(c.x + k, 5.0, c.z + k), V3(c.x - k, 5.0, c.z + k), 0)
        quad(V3(c.x + k, 3, c.z + k), V3(c.x + k, 3, c.z - k), V3(c.x + k, 5.0, c.z - k), V3(c.x + k, 5.0, c.z + k), 0)
        quad(V3(c.x - k - 0.08, 5.0, c.z + k), V3(c.x + k + 0.08, 5.0, c.z + k), V3(c.x + k + 0.08, 5.25, c.z + k), V3(c.x - k - 0.08, 5.25, c.z + k), 1)
        return v
    }
}
