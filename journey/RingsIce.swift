// Clawper — the ice of the rings: some fifteen thousand pieces, from gravel to boulders, and the big one the mascot sits on. Eight shapes, packed
// from smaller lumps, each in four sizes of mesh. Every frame a compute pass works out where each piece is and which mesh it needs, and the sun's
// own view of the near ones gives the shadows. Shaders: 35_rings_ice.metal.
import Foundation
import Metal
import simd

/// struct RingsPiece in the shaders.
struct RingsPiece { var home: V4, spin: V4, more: V4 }
private struct RingsPlaced { var x = V4(), y = V4(), z = V4(), more = V4(), dust = V4() }
private struct RingsArgs { var indexCount: UInt32 = 0, instanceCount: UInt32 = 0, indexStart: UInt32 = 0; var baseVertex: Int32 = 0; var baseInstance: UInt32 = 0 }
private struct RingsGather { var info = V4(), eye = V4(), caps = (V4(), V4()); var view = matrix_identity_float4x4; var size = (V4(), V4(), V4(), V4(), V4(), V4(), V4(), V4()) }

final class RingsIce {
    private struct Vert { var pos: V4, nrm: V4, more: V4 }
    private let gpu: GPU, quality: Quality
    private let icePSO, rockPSO: MTLRenderPipelineState, shadePSO, mascotShadePSO: MTLRenderPipelineState
    private let resetPSO, gatherPSO: MTLComputePipelineState
    private static let shapes = 8
    /// room for each kind of mesh and shape: large on the screen … tiny, then large and small ones in the sun's map
    private static let room = [40, 400, 2600, 9000, 160, 1500]
    private let verts, index, argsStart, args, placed: MTLBuffer
    private let frost: MTLTexture, shade: MTLTexture
    let gravel: MTLTexture
    /// how far each shape reaches along its axes
    private let sizes: [V4]
    private var pieces: MTLBuffer
    let touch: RingsTouch
    private(set) var count = 0

    init(gpu: GPU, quality: Quality) throws {
        self.gpu = gpu; self.quality = quality
        touch = RingsTouch(gpu: gpu)
        icePSO = try gpu.pso("rings_ice_vs", "rings_ice_fs")
        rockPSO = try gpu.pso("rings_ice_vs", "rings_rock_fs")
        func depthOnly(_ vs: String) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            guard let v = gpu.lib.makeFunction(name: vs) else { throw JourneyError(description: "missing shader \(vs)") }
            d.vertexFunction = v; d.depthAttachmentPixelFormat = .depth16Unorm
            return try gpu.device.makeRenderPipelineState(descriptor: d)
        }
        shadePSO = try depthOnly("rings_shade_vs"); mascotShadePSO = try depthOnly("mascot_vs")
        resetPSO = try gpu.compute("rings_reset_cs"); gatherPSO = try gpu.compute("rings_gather_cs")

        // the shapes
        var reach: [V4] = [], v: [Vert] = [], ix: [UInt32] = [], meshes: [[(start: Int, count: Int, base: Int)]] = []
        let details = [quality == .low ? 4 : 5, 3, 2, 1]
        let balls = details.map(RingsIce.ball)
        for s in 0..<RingsIce.shapes {
            let form = Form(seed: UInt64(s) * 77 + 5, [.lump, .block, .block, .plate, .shard, .block, .lump, .plate][s])
            meshes.append(details.indices.map { l in
                let m = RingsIce.mesh(balls[l], form, form.size)
                if l == 0 { reach.append(m.reduce(V4()) { simd_max($0, simd_abs($1.pos)) }) }
                defer { v += m; ix += balls[l].tris.flatMap { [$0.x, $0.y, $0.z] } }
                return (ix.count, balls[l].tris.count * 3, v.count)
            })
        }
        verts = gpu.buf(v); index = gpu.buf(ix); sizes = reach
        var a: [RingsArgs] = [], first = 0
        for (kind, room) in RingsIce.room.enumerated() {
            for s in 0..<RingsIce.shapes {
                let m = meshes[s][[0, 1, 2, 3, 2, 3][kind]]
                a.append(RingsArgs(indexCount: UInt32(m.count), instanceCount: 0, indexStart: UInt32(m.start), baseVertex: Int32(m.base), baseInstance: UInt32(first)))
                first += room
            }
        }
        argsStart = gpu.buf(a); args = gpu.buf(a)
        placed = gpu.device.makeBuffer(length: first * MemoryLayout<RingsPlaced>.stride, options: .storageModePrivate)!
        pieces = gpu.buf([RingsPiece(home: V4(), spin: V4(), more: V4())])

        // the pictures: old ice and frost close up, gravel from above, and the sun's map
        func picture(_ n: Int, _ f: MTLPixelFormat, layers: Int) -> MTLTexture {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: f, width: n, height: n, mipmapped: true)
            if layers > 1 { d.textureType = .type2DArray; d.arrayLength = layers }
            d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
            return gpu.device.makeTexture(descriptor: d)!
        }
        frost = picture(1024, .rgba8Unorm, layers: 2); gravel = picture(1024, .rgba8Unorm, layers: 1)
        for (what, name, t, layers) in [("ring ice", "rings_frost_cs", frost, 2), ("ring gravel", "rings_gravel_cs", gravel, 1)] {
            let p = try gpu.compute(name), strips = 8
            gpu.once(what, pieces: layers * strips) { cmd, i in
                guard let c = cmd.makeComputeCommandEncoder() else { return }
                c.setComputePipelineState(p); c.setTexture(t, index: 0)
                GPU.slice(c, from: SIMD3(0, UInt32(i % strips * 1024 / strips), UInt32(i / strips)), MTLSize(width: 1024, height: 1024 / strips, depth: 1))
                c.endEncoding()
                if i == layers * strips - 1, let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding() }
            }
        }
        let n = quality == .low ? 1024 : 2048
        shade = gpu.tex(n, n, .depth16Unorm, [.renderTarget, .shaderRead], .private)
    }

    // ------------------------------------------------------------------ shapes
    static func ball(_ detail: Int) -> (pts: [V3], tris: [SIMD3<UInt32>]) {
        let g: Float = (1 + sqrtf(5)) / 2
        var p = [V3(-1, g, 0), V3(1, g, 0), V3(-1, -g, 0), V3(1, -g, 0), V3(0, -1, g), V3(0, 1, g), V3(0, -1, -g), V3(0, 1, -g), V3(g, 0, -1), V3(g, 0, 1), V3(-g, 0, -1), V3(-g, 0, 1)].map(simd_normalize)
        var t: [SIMD3<UInt32>] = [[0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11], [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8], [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9], [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1]]
        for _ in 0..<detail {
            var mid: [UInt64: UInt32] = [:]
            func half(_ a: UInt32, _ b: UInt32) -> UInt32 {
                let k = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
                if let m = mid[k] { return m }
                p.append(simd_normalize(p[Int(a)] + p[Int(b)])); mid[k] = UInt32(p.count - 1)
                return UInt32(p.count - 1)
            }
            var n: [SIMD3<UInt32>] = []
            n.reserveCapacity(t.count * 4)
            for f in t { let a = half(f.x, f.y), b = half(f.y, f.z), c = half(f.z, f.x); n += [[f.x, a, c], [f.y, b, a], [f.z, c, b], [a, b, c]] }
            t = n
        }
        return (p, t)
    }

    /// A piece of ice: a few lumps that froze together, broken along planes, with soft hollows.
    private struct Form {
        var soft: Float = 0.075, rough: Float = 1            // how far the snow fills the creases, how uneven it is
        var lumps: [(at: V3, r: Float)] = [], bits: [(at: V3, r: Float)] = [], cuts: [(n: V3, far: Float)] = [], size = V3(1, 1, 1), shift: Float = 0
        enum Kind { case lump, block, plate, shard }
        init(seed: UInt64, _ kind: Kind) {
            var rng = Rng(seed &* 7919 &+ 13)
            shift = rng.range(0, 60)
            lumps.append((V3(), 0.62))
            func strew(_ n: Int, _ size: ClosedRange<Float>, _ out: ClosedRange<Float>) -> [(at: V3, r: Float)] {
                (0..<n).map { i in
                    let y = 1 - 2 * (Float(i) + 0.5) / Float(n), a = Float(i) * 2.39996 + rng.range(-0.6, 0.6), w = sqrtf(max(0, 1 - y * y))
                    return (simd_normalize(V3(cosf(a) * w, y, sinf(a) * w) + V3(rng.range(-0.2, 0.2), rng.range(-0.2, 0.2), rng.range(-0.2, 0.2))) * rng.range(out.lowerBound, out.upperBound), rng.range(size.lowerBound, size.upperBound))
                }
            }
            lumps += strew(3 + Int(rng.next() * 4), 0.40...0.68, 0.30...0.50)
            let half = strew(kind == .lump ? Int(rng.next() * 3) : 0, 0.10...0.16, 1...1)
            for _ in 0..<(kind == .lump ? 4 : kind == .block ? 12 : 11) + Int(rng.next() * 4) {
                cuts.append((simd_normalize(V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)) + 0.01), rng.range(kind == .lump ? 0.66 : 0.54, 0.84)))
            }
            switch kind {
            case .lump: size = V3(rng.range(0.90, 1.18), rng.range(0.74, 0.98), rng.range(0.82, 1.08))
            case .block: size = V3(rng.range(1.00, 1.30), rng.range(0.70, 0.95), rng.range(0.80, 1.05)); soft = 0.05
            case .plate: size = V3(rng.range(1.15, 1.40), rng.range(0.34, 0.48), rng.range(0.80, 1.10)); rough = 0.6
            case .shard: size = V3(rng.range(1.30, 1.55), rng.range(0.46, 0.62), rng.range(0.46, 0.66)); rough = 0.6
            }
            // (the small ones sit half sunk in the surface)
            bits = half.map { let d = simd_normalize($0.at); return (d * (radius(d).far - $0.r * 0.35), $0.r) }
        }
        /// how far the surface is in a direction, and whether it broke off there
        func radius(_ d: V3) -> (far: Float, broken: Float) {
            var r: Float = 0.3, broken: Float = 0
            for l in lumps {
                let b = simd_dot(l.at, d), q = l.r * l.r - simd_length_squared(l.at) + b * b
                guard q > 0 else { continue }
                let x = b + q.squareRoot(), h = clamp01(0.5 + 0.5 * (x - r) / soft)
                r = mixf(r, x, h) + soft * h * (1 - h) * 0.5            // (where two meet the snow has filled the crease a little)
            }
            r += rough * 0.15 * (fbm3(d * 2.3 + shift, 3) - 0.5) + rough * 0.055 * (fbm3(d * 6.5 + shift, 3) - 0.5)
            // the break is not quite flat, and its edge is chipped
            let uneven = 0.055 * (fbm3(d * 3.1 + shift + 40, 3) - 0.5) + 0.010 * (vnoise3(d * 11 + shift) - 0.5)
            for c in cuts {
                let k = simd_dot(d, c.n)
                guard k > 0.1 else { continue }
                let x = (c.far + uneven) / k, h = clamp01(0.5 + 0.5 * (r - x) / 0.03)
                r = mixf(r, x, h) - 0.03 * h * (1 - h) * 0.6
                broken = max(broken * (1 - 0.5 * h), h)
            }
            for l in bits {
                let b = simd_dot(l.at, d), q = l.r * l.r - simd_length_squared(l.at) + b * b
                guard q > 0, b > 0 else { continue }
                let x = b + q.squareRoot(), h = clamp01(0.5 + 0.5 * (x - r) / 0.03)
                r = mixf(r, x, h); broken *= 1 - h
            }
            r += 0.03 * (fbm3(d * 17 + shift, 2) - 0.5) * (1 - 0.92 * broken)
            return (r - 0.10 * smooth(0.62, 0.90, vnoise3(d * 3.4 + shift + 20)) * (1 - broken), broken)
        }
    }

    /// The points moved to where the form puts them, with normals, how open each lies to the light, how thin the ice is there and where it broke.
    private static func mesh(_ ball: (pts: [V3], tris: [SIMD3<UInt32>]), _ form: Form, _ size: V3, carve: ((inout [V3]) -> Void)? = nil) -> [Vert] {
        let n = ball.pts.count
        var p = ball.pts, broken = [Float](repeating: 0, count: n)
        p.withUnsafeMutableBufferPointer { q in broken.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let q = q, b = b
            DispatchQueue.concurrentPerform(iterations: 16) { k in
                for i in (k * n / 16)..<((k + 1) * n / 16) { let r = form.radius(q[i]); q[i] = r.far * q[i] * size; b[i] = r.broken }
            }
        } }
        carve?(&p)
        return finish(p, ball.tris, broken)
    }
    private static func spread(_ p: [V3], _ tris: [SIMD3<UInt32>], _ many: [Float]) -> [V3] {
        var q = [V3](repeating: V3(), count: p.count)
        for t in tris { let (a, b, c) = (Int(t.x), Int(t.y), Int(t.z)); q[a] += p[b] + p[c]; q[b] += p[a] + p[c]; q[c] += p[a] + p[b] }
        for i in q.indices { q[i] /= many[i] }
        return q
    }
    private static func neighbours(_ n: Int, _ tris: [SIMD3<UInt32>]) -> [Float] {
        var many = [Float](repeating: 0, count: n)
        for t in tris { many[Int(t.x)] += 2; many[Int(t.y)] += 2; many[Int(t.z)] += 2 }
        return many
    }
    private static func finish(_ p: [V3], _ tris: [SIMD3<UInt32>], _ broken: [Float]) -> [Vert] {
        let n = p.count, many = neighbours(n, tris)
        var nrm = [V3](repeating: V3(), count: n)
        for t in tris {
            let (a, b, c) = (Int(t.x), Int(t.y), Int(t.z)), f = simd_cross(p[b] - p[a], p[c] - p[a])
            nrm[a] += f; nrm[b] += f; nrm[c] += f
        }
        // the shape smoothed over: what lies below it is a hollow, what stands out is thin
        var s = p
        for _ in 0..<(n > 20000 ? 26 : n > 5000 ? 12 : n > 500 ? 4 : 1) { s = spread(s, tris, many) }
        return (0..<n).map { i in
            let m = simd_normalize(nrm[i]), out = simd_dot(p[i] - s[i], m)
            return Vert(pos: V4(p[i], smooth(0.0, 0.09, out)), nrm: V4(m, 1 - 0.75 * smooth(0.0, 0.085, -out)), more: V4(broken[i], 0, 0, 0))
        }
    }

    // ------------------------------------------------------------------ the pile it sits on
    private var rock: (vb: MTLBuffer, ib: MTLBuffer, count: Int)?, rockFor: UInt64 = .max
    private var relief: [Float] = []
    private static let cells = 128, dot: Float = 0.016
    private static let big = ball(6), middling = ball(5), small = ball(3)
    /// where on the uppermost block it sits (in the pile's own axes): at the front edge
    static let place = V3(0.05, 0, 0.46)
    /// where the pile stands, and how high the dust stands round it
    private var pile = RingsPlaced()
    /// the height of the seat above the middle of that block
    private(set) var top: Float = 0

    /// Another pile: a wide broken block on top, and under it and beside it what froze to it on the way, down to rubble. `seed` gives the shapes; the
    /// worn seat is always in the same spot.
    func carve(seed: UInt64) {
        guard seed != rockFor else { return }
        rockFor = seed
        var rng = Rng(seed &* 31 &+ 7)
        var form = Form(seed: seed &+ 900, .block)
        form.cuts.removeAll { $0.n.y > 0.35 }
        form.cuts.append((simd_normalize(V3(0.05, 1, 0.06)), 0.60))
        let block = RingsIce.mesh(RingsIce.big, form, V3(1.64, 0.96, 1.16)) { self.wear(&$0) }
        top = level
        measure(block)

        // the others: where, how large
        var parts: [(at: V3, r: Float)] = [
            (V3(-1.02, -0.66, 0.00), 0.74), (V3(0.98, -0.72, 0.06), 0.80), (V3(0.10, -0.92, 0.46), 0.80), (V3(-0.10, -0.80, -0.55), 1.05), (V3(-0.95, -1.42, 0.62), 0.78), (V3(0.92, -1.48, 0.60), 0.76),
            (V3(-1.40, -0.42, -0.28), 0.40), (V3(1.42, -0.40, -0.25), 0.44), (V3(-1.72, -1.45, 0.10), 0.66), (V3(1.75, -1.55, 0.05), 0.62), (V3(0.05, -1.75, 0.95), 0.72), (V3(-0.42, -1.25, 0.20), 0.66), (V3(0.45, -1.35, 0.25), 0.60), (V3(-0.45, -1.30, -0.45), 1.00), (V3(0.55, -1.30, -0.45), 1.00)]
        for i in parts.indices { parts[i].at += V3(rng.range(-0.16, 0.16), rng.range(-0.10, 0.10), rng.range(-0.10, 0.10)); parts[i].r *= rng.range(0.85, 1.12) }
        let chunks = parts.count
        for _ in 0..<26 {
            let a = rng.range(-0.3, .pi + 0.3), y = rng.range(-1.9, -0.75), w = 0.80 - 0.55 * y
            parts.append((V3(cosf(a) * w * 1.15, y, sinf(a) * w * 0.80 - 0.05), rng.range(0.08, 0.24)))
        }
        var v = block, ix = RingsIce.big.tris.flatMap { [$0.x, $0.y, $0.z] }
        for (i, p) in parts.enumerated() {
            let ball = i < chunks ? RingsIce.middling : RingsIce.small
            let f = Form(seed: seed &* 97 &+ UInt64(i) &+ 300, i % 4 == 1 || i == 7 ? .lump : i % 5 == 3 ? .plate : .block)
            let q = simd_quatf(angle: rng.range(0, 6.28), axis: simd_normalize(V3(rng.range(-0.5, 0.5), 1, rng.range(-0.5, 0.5)))), first = UInt32(v.count), own = 0.1 + 0.9 * rng.next()
            v += RingsIce.mesh(ball, f, f.size * p.r).map { w in
                let at = q.act(V3(w.pos.x, w.pos.y, w.pos.z)) + p.at, m = q.act(V3(w.nrm.x, w.nrm.y, w.nrm.z))
                return Vert(pos: V4(at, w.pos.w), nrm: V4(m, w.nrm.w), more: V4(w.more.x, own, 0, 0))
            }
            ix += ball.tris.flatMap { [$0.x + first, $0.y + first, $0.z + first] }
        }
        // little light gets in between them
        let shades = [(at: V3(0, -0.05, -0.05), r: Float(0.86))] + parts.map { (at: $0.at, r: $0.r * 0.88) }, many = v.count, own = [RingsIce.big.pts.count] + parts.indices.map { $0 < chunks ? RingsIce.middling.pts.count : RingsIce.small.pts.count }
        var owner = [Int32](), k: Int32 = 0
        owner.reserveCapacity(many)
        for n in own { owner += [Int32](repeating: k, count: n); k += 1 }
        v.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let b = b
            DispatchQueue.concurrentPerform(iterations: 16) { j in
                for i in (j * many / 16)..<((j + 1) * many / 16) {
                    let p = V3(b[i].pos.x, b[i].pos.y, b[i].pos.z), m = V3(b[i].nrm.x, b[i].nrm.y, b[i].nrm.z)
                    var open: Float = 1
                    for (s, q) in shades.enumerated() where s != Int(owner[i]) {
                        let way = q.at - p, d2 = max(simd_length_squared(way), 1e-4), d = d2.squareRoot()
                        guard d < q.r * 3 else { continue }
                        let inside = smooth(q.r * 1.02, q.r * 0.80, d), c = clamp01(simd_dot(m, way) / d * 0.75 + 0.25)
                        open *= 1 - max(inside * 0.9, 0.85 * c * min(1, q.r * q.r / d2))
                    }
                    b[i].nrm.w *= max(0.10, open)
                }
            }
        }
        rock = (gpu.buf(v), gpu.buf(ix), ix.count)
    }
    private var level: Float = 0
    /// Worn level where one sits, broken off in front, with a dent in the frost.
    private func wear(_ p: inout [V3]) {
        let seat = RingsIce.place, tris = RingsIce.big.tris, n = p.count, before = p
        func off(_ v: V3) -> Float { simd_length(V2((v.x - seat.x) / 0.58, (v.z - seat.z) / (v.z > seat.z ? 0.34 : 0.36))) }
        var sum: Float = 0
        level = 0
        for v in p where v.y > 0 && off(v) < 1 { level += v.y; sum += 1 }
        level /= max(sum, 1)
        for i in 0..<n where p[i].y > 0.2 {
            let k = smooth(1.45, 0.90, off(p[i]))
            p[i].y += (level + 0.012 * (fbm3(p[i] * 7, 3) - 0.5) - p[i].y) * k * 0.97
            let aside = p[i].x - seat.x, rim = seat.z + 0.23 - 0.24 * aside * aside + 0.14 * (fbm3(p[i] * 2.6 + 4, 3) - 0.4) * smooth(0.35, 0.7, abs(aside)), wide = smooth(1.55, 1.05, abs(aside))
            guard p[i].z > rim else { continue }
            var q = p[i]
            for _ in 0..<40 {                                          // (back to the face of the break, the shortest way)
                let o = max(0, q.z - rim), above = q.y - (level + 0.02 - 1.05 * o * o / (o + 0.05) - o * 0.45)
                if above < 0.001 { break }
                q += V3(0, -0.51, -0.86) * min(0.03, above * 0.5)
            }
            p[i] += (q - p[i]) * wide
        }
        // where the ice was moved its points are spread evenly again, so that nothing looks drawn out
        let many = RingsIce.neighbours(n, tris)
        var near = (0..<n).map { V3(repeating: smooth(0.01, 0.06, simd_distance(p[$0], before[$0]))) }
        for _ in 0..<8 { near = RingsIce.spread(near, tris, many) }               // (and what lies beside it, or its edge would get teeth)
        let moved = near.map { smooth(0.02, 0.5, $0.x) }
        for _ in 0..<12 {
            let q = RingsIce.spread(p, tris, many)
            for i in 0..<n where moved[i] > 0 { p[i] = simd_mix(p[i], q[i], V3(repeating: moved[i])) }
        }
        for i in 0..<n where p[i].y > level - 0.6 {
            p[i] += simd_normalize(p[i]) * (0.17 * (fbm3(p[i] * V3(2.6, 3.4, 2.6) + 3, 3) - 0.5) * moved[i] * smooth(0.9, 1.5, off(p[i])))
            let e = simd_length(simd_max(simd_abs(V2(p[i].x - seat.x, p[i].z - seat.z)) - V2(0.36, 0.13), V2())), flat = smooth(0.24, 0.12, p[i].z - seat.z)
            p[i].y += (0.030 * expf(-(e - 0.105) * (e - 0.105) / 0.0014) - 0.016 * smooth(0.07, 0.02, e)) * flat * smooth(0.2, 0.05, abs(p[i].y - level))
        }
    }
    /// its top as a map of heights, for the feet
    private func measure(_ v: [Vert]) {
        let c = RingsIce.cells
        var h = [V2](repeating: V2(), count: c * c)
        for w in v where w.nrm.y > 0.15 {
            let q = (V2(w.pos.x, w.pos.z) - RingsIce.corner) / RingsIce.dot
            guard q.x > -1, q.y > -1, q.x < Float(c), q.y < Float(c) else { continue }
            for y in max(0, Int(q.y) - 1)..<max(1, min(c, Int(q.y) + 3)) { for x in max(0, Int(q.x) - 1)..<max(1, min(c, Int(q.x) + 3)) {
                let k = max(0, 1 - simd_distance_squared(V2(Float(x), Float(y)), q) / 3.2)
                h[y * c + x] += V2(w.pos.y, 1) * (k * k)
            } }
        }
        relief = h.map { $0.y > 1e-4 ? $0.x / $0.y : level - 0.6 }
    }
    private static var corner: V2 { V2(place.x, place.z) - V2(repeating: Float(cells) * dot / 2) }
    /// how high the block is at a spot, in its own axes
    func height(_ at: V2) -> Float {
        let c = RingsIce.cells, p = simd_clamp((at - RingsIce.corner) / RingsIce.dot, V2(), V2(repeating: Float(c) - 1.01)), x = Int(p.x), y = Int(p.y), f = p - V2(Float(x), Float(y))
        let a = mixf(relief[y * c + x], relief[y * c + x + 1], f.x), b = mixf(relief[(y + 1) * c + x], relief[(y + 1) * c + x + 1], f.x)
        return mixf(a, b, f.y)
    }

    // ------------------------------------------------------------------ where the pieces lie
    /// Strews the pieces over the plane as far as they can be told apart, the largest first. `packed` says how closely they lie at a distance from
    /// our own lane, `middle` is the planet's, `clear` a spot kept free with its radius.
    func strew(seed: UInt64, middle: V2, clear: (at: V2, r: Float), open: [(at: V2, r: Float)], packed: (Float) -> Float) {
        var rng = Rng(seed &+ 41)
        var out: [RingsPiece] = []
        out.reserveCapacity(60000)
        var grid: [SIMD2<Int32>: [V4]] = [:]
        let r0 = simd_length(middle), thin: Float = quality == .low ? 2 : quality == .med ? 1.4 : 1
        let fine: Float = 560 / thin                          // a piece is drawn as far as this many times its radius
        func fits(_ p: V3, _ r: Float) -> Bool {
            let c = SIMD2<Int32>(Int32((p.x / 3).rounded(.down)), Int32((p.z / 3).rounded(.down)))
            for y in -1...1 { for x in -1...1 { for q in grid[c &+ SIMD2(Int32(x), Int32(y))] ?? [] where simd_distance_squared(V3(q.x, q.y, q.z), p) < (q.w + r) * (q.w + r) * 1.02 { return false } } }
            return true
        }
        func add(_ p: V3, _ r: Float) {
            let axis = simd_normalize(V3(rng.range(-1, 1), rng.range(-1, 1), rng.range(-1, 1)) + 0.01)
            let spin = (rng.next() < 0.5 ? -1 : 1) * rng.range(0.004, 0.035) / (0.35 + r * 2.2)
            out.append(RingsPiece(home: V4(p, r), spin: V4(axis, spin), more: V4(Float(Int(rng.next() * 7.99)), rng.next(), rng.next(), min(0.05, r * 0.4))))
            if r > 0.07 { grid[SIMD2<Int32>(Int32((p.x / 3).rounded(.down)), Int32((p.z / 3).rounded(.down))), default: []].append(V4(p, r)) }
        }
        // They keep company: lanes where many lie, lanes with next to none, and more of them round the large ones.
        let lane = rng.range(0, 90)
        func crowd(_ off: Float) -> Float { smooth(0.40, 0.72, 0.62 * vnoise(off / 6.5 + lane, 3.5) + 0.38 * vnoise(off / 1.9 + lane, 7.5)) }
        var large: [V3] = []
        var r: Float = 1.2
        while r > 0.011 {
            let mean = r * 1.36, cover: Float = r > 1 ? 0.010 : r > 0.5 ? 0.032 : r > 0.25 ? 0.050 : r > 0.1 ? 0.075 : 0.100
            let far = min(mean * fine, 200), cell = mean * sqrtf(.pi / (cover * 2.2)), n = Int(far / cell) + 1
            for iz in -n...n { for ix in -n...n {
                let x = (Float(ix) + rng.next()) * cell, z = (Float(iz) + rng.next()) * cell, d = sqrtf(x * x + z * z), roll = rng.next() * 2.2
                guard d < far, z < 6 || d < 9 else { continue }
                if d > 12, z > d * 0.45 { continue }
                let at = V2(x, z), off = simd_distance(at, middle) - r0, k = packed(off)
                guard roll < 2.2 * k * min(1, powf(11 / max(d, 1), r > 0.5 ? 0.5 : 1.5)) else { continue }
                var many = 0.12 + 1.1 * crowd(off)
                if r < 0.15 {                                   // (the smallest gather in streaks along the lanes)
                    let along = atan2f((x - middle.x) * -middle.y + (z - middle.y) * middle.x, (x - middle.x) * -middle.x + (z - middle.y) * -middle.y) * r0
                    many *= 0.15 + 1.9 * smooth(0.42, 0.75, 0.6 * vnoise(off / 0.7 + lane, along / 4.5) + 0.4 * vnoise(off / 0.25 + lane, along / 1.6 + 40))
                }
                if r < 0.4 { for l in large { let e = simd_distance(V2(l.x, l.y), at) / l.z; if e < 3.2 { many += 1.3 * (1 - e / 3.2) } } }
                guard roll < k * many else { continue }
                let s = r * powf(2, rng.next())
                // nothing in our face, nothing in front of the one who sits there
                if d < 1.6 + s * 3.2 || simd_distance(at, clear.at) < clear.r + s * 0.9 { continue }
                if open.contains(where: { simd_distance($0.at, at) < $0.r + s }) { continue }
                if s > 0.45, d < 7 + s * 6 || (d < 16 && x < 1) { continue }
                let lift = (rng.next() - 0.42) * (s < 0.25 ? 0.24 : 0.20) - s * 0.10
                let p = V3(x, lift, z)
                if fits(p, s) { add(p, s); if s > 0.4 { large.append(V3(x, z, s)) } }
            } }
            r /= 2
        }
        // those the pointer can push come first: in view, near, not dust
        func far(_ p: RingsPiece) -> Float { p.home.z > -4 || abs(p.home.x) > 1 - p.home.z * 0.9 || p.home.w > 0.8 || p.home.w < 0.024 ? 99 : simd_length(V2(p.home.x, p.home.z)) - 14 * p.home.w }
        out = out.map { ($0, far($0)) }.sorted { $0.1 < $1.1 }.map { $0.0 }
        touch.settle(out.prefix(RingsTouch.most).filter { far($0) < 24 }.map { $0.home }, pile: (clear.at, clear.r - 0.35))
        count = out.count
        pieces = gpu.buf(out)
        if knobs.has("TIME_START") { print("  rings: \(count) pieces") }
    }

    // ------------------------------------------------------------------ each frame
    /// Works out where every piece is and draws the sun's map. `cam` is the view, `mascot` draws itself into the map.
    func prepass(_ cmd: MTLCommandBuffer, cam: Cam, u: inout RingsU, t: Float, rock model: M4, dust: Float, lanes: MTLTexture, mascot: (MTLRenderCommandEncoder, MTLRenderPipelineState) -> Void) {
        let rows = model.transpose
        pile = RingsPlaced(x: rows.columns.0, y: rows.columns.1, z: rows.columns.2, more: V4(0.62, 0.23, 1, 1), dust: V4(1, 1, 1, dust))
        guard let c = cmd.makeComputeCommandEncoder() else { return }
        var g = RingsGather()
        g.info = V4(Float(count), Float(RingsIce.shapes), t, cam.viewport.y * cam.viewport.z * 0.5)
        g.eye = V4(cam.camPos.x, cam.camPos.y, cam.camPos.z, Float(touch.count))
        let m = RingsIce.room.map(Float.init)
        g.caps = (V4(m[0], m[1], m[2], m[3]), V4(m[4], m[5], 0, 0))
        g.view = cam.viewProj
        g.size = (sizes[0], sizes[1], sizes[2], sizes[3], sizes[4], sizes[5], sizes[6], sizes[7])
        let bins = RingsIce.room.count * RingsIce.shapes
        c.setComputePipelineState(resetPSO)
        c.setBuffer(argsStart, offset: 0, index: 0); c.setBuffer(args, offset: 0, index: 1)
        c.dispatchThreads(MTLSize(width: bins, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: bins, height: 1, depth: 1))
        c.setComputePipelineState(gatherPSO)
        c.setBuffer(pieces, offset: 0, index: 0); c.setBuffer(args, offset: 0, index: 1); c.setBuffer(placed, offset: 0, index: 2)
        c.setBytes(&g, length: MemoryLayout<RingsGather>.stride, index: 3); c.setBytes(&u, length: MemoryLayout<RingsU>.stride, index: 4)
        c.setBuffer(touch.buffer, offset: 0, index: 5)
        c.setBuffer(argsStart, offset: 0, index: 6)
        c.setTexture(lanes, index: 0)
        c.dispatchThreads(MTLSize(width: count, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
        c.endEncoding()

        let rp = MTLRenderPassDescriptor()
        rp.depthAttachment.texture = shade
        rp.depthAttachment.loadAction = .clear; rp.depthAttachment.clearDepth = 1; rp.depthAttachment.storeAction = .store
        guard let e = cmd.makeRenderCommandEncoder(descriptor: rp) else { return }
        guard u.map.z > 0 else { e.endEncoding(); return }
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back); e.setFrontFacing(.counterClockwise)
        e.setDepthBias(1.0, slopeScale: 1.5, clamp: 0.01)
        e.setVertexBytes(&u, length: MemoryLayout<RingsU>.stride, index: 1)
        e.setRenderPipelineState(shadePSO)
        draw(e, kinds: 4..<6)
        drawRock(e)
        mascot(e, mascotShadePSO)
        e.endEncoding()
    }
    private func draw(_ e: MTLRenderCommandEncoder, kinds: Range<Int>) {
        e.setVertexBuffer(verts, offset: 0, index: 0); e.setVertexBuffer(placed, offset: 0, index: 2)
        for k in (kinds.lowerBound * RingsIce.shapes)..<(kinds.upperBound * RingsIce.shapes) {
            e.drawIndexedPrimitives(type: .triangle, indexType: .uint32, indexBuffer: index, indexBufferOffset: 0, indirectBuffer: args, indirectBufferOffset: k * MemoryLayout<RingsArgs>.stride)
        }
    }
    private func drawRock(_ e: MTLRenderCommandEncoder) {
        guard let r = rock else { return }
        e.setVertexBuffer(r.vb, offset: 0, index: 0)
        e.setVertexBytes(&pile, length: MemoryLayout<RingsPlaced>.stride, index: 2)
        e.drawIndexedPrimitives(type: .triangle, indexCount: r.count, indexType: .uint32, indexBuffer: r.ib, indexBufferOffset: 0)
    }

    /// The boulder (before the mascot), then all the others. The caller has bound the camera (1) and the light (2, fragment).
    func drawBoulder(_ e: MTLRenderCommandEncoder, lanes: MTLTexture) {
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back); e.setFrontFacing(.counterClockwise)
        e.setFragmentTexture(frost, index: 0); e.setFragmentTexture(shade, index: 1); e.setFragmentTexture(lanes, index: 2); e.setFragmentTexture(gravel, index: 3)
        e.setRenderPipelineState(rockPSO)
        e.setFragmentBytes(&pile, length: MemoryLayout<RingsPlaced>.stride, index: 3)
        drawRock(e)
        e.setCullMode(.none)
    }
    var shades: MTLTexture { shade }
    func drawPieces(_ e: MTLRenderCommandEncoder, lanes: MTLTexture) {
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.back); e.setFrontFacing(.counterClockwise)
        e.setFragmentTexture(frost, index: 0); e.setFragmentTexture(shade, index: 1); e.setFragmentTexture(lanes, index: 2); e.setFragmentTexture(gravel, index: 3)
        e.setRenderPipelineState(icePSO)
        e.setFragmentBuffer(placed, offset: 0, index: 3)
        draw(e, kinds: 0..<4)
        e.setCullMode(.none)
    }
}
