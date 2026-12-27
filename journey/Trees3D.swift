// Real trees: grown once at startup from a few rules (a trunk that forks into boughs, boughs into branches,
// branches into twigs, leaf clumps along the twigs), in the spirit of procedural tree tools like EZ-Tree but
// written for Clawper. Bark is tapered tubes; leaves are clumps drawn on small cards (see shaders/12_trees.metal),
// each branch's leaves lit as a round of their own, swaying in the wind. Shapes: a round broadleaf and a tall narrow
// tree, each grown from two seeds.
import Metal
import simd

struct TreeVert {
    var pos: V4   // xyz in metres (base at the origin, y up), w = 0 bark, 1 leaf card
    var nrm: V4   // xyz normal (leaves: out of the crown), w = how freely it sways (0 trunk foot … 1 twig tip)
    var aux: V4   // bark: (around, along, level, 0); leaf: (card u, card v, how deep in the crown 0…1, seed)
}
struct TreeInst {
    var pos = V4()    // xyz base, w scale
    var rot = V4()    // yaw, sway phase, fade (1 = fully there), 0
}
/// Per draw: the light, the air and the season around the trees.
struct TreeU {
    var sunDir = V4()     // xyz toward the key light, w how much is sun (vs. moon)
    var sunCol = V4()     // rgb, w = translucency strength
    var ambTop = V4()     // rgb sky light from above, w = physical haze share (atmos)
    var ambBot = V4()     // rgb bounce from the ground
    var haze = V4()       // rgb haze colour, w density per metre
    var wind = V4()       // dir x, dir z, strength 0…1, time
    var season = V4()     // autumn colour, bare/wintry, blossom, snow
    var bloom = V4()      // blossom colour rgb, w = 1: grass stands before the foot
    var grass = V4()      // x = how steeply we look down on the brow of the hill, z = haze cap
}

final class TreeMeshes {
    struct Part { let first: Int; let count: Int; let height: Float }
    let vb, ib: MTLBuffer
    let parts: [Part]          // [type * 2 + variant]

    private struct Rng {
        var s: UInt64
        mutating func f() -> Float { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return Float(s % 1_000_000) / 1_000_000 }
        mutating func r(_ a: Float, _ b: Float) -> Float { a + (b - a) * f() }
    }

    struct Shape {
        var height: Float          // trunk length before it forks
        var trunkR: Float
        var children: [Int]        // per level
        var angle: [Float]         // radians from the parent
        var lenK: [Float]          // child length / parent length
        var start: Float           // children begin this far along the parent
        var upward: Float          // + bends toward the sky, - droops outward
        var gnarl: Float
        var leaves: Int            // clumps per twig
        var leafSize: Float
        var spread: Float          // horizontal pull (umbrella)
        var seen: V3               // the way the Meadow looks at it, in its own directions
    }
    static let shapes: [Shape] = [
        // round broadleaf (a mango or an oak)
        Shape(height: 3.0, trunkR: 0.22, children: [6, 4, 4], angle: [0.85, 0.75, 0.7], lenK: [0.72, 0.6, 0.55],
              start: 0.3, upward: 0.25, gnarl: 0.18, leaves: 18, leafSize: 0.62, spread: 0.12, seen: V3(-0.97, 0, -0.24)),
        // tall and narrow (a teak or a poplar)
        Shape(height: 4.5, trunkR: 0.20, children: [8, 3, 3], angle: [0.45, 0.5, 0.55], lenK: [0.45, 0.55, 0.5],
              start: 0.2, upward: 0.6, gnarl: 0.12, leaves: 18, leafSize: 0.58, spread: 0.0, seen: V3(-0.48, 0, 0.88)),
    ]

    init(gpu: GPU) {
        var v: [TreeVert] = [], idx: [UInt32] = []
        var parts: [Part] = []
        for (ti, shape) in TreeMeshes.shapes.enumerated() {
            for variant in 0..<2 {
                let first = idx.count
                var rng = Rng(s: UInt64(0x9E37_79B9 &+ ti * 7919 &+ variant * 104_729))
                let h = TreeMeshes.grow(shape, &rng, &v, &idx)
                parts.append(Part(first: first, count: idx.count - first, height: h))
            }
        }
        vb = gpu.buf(v); ib = gpu.buf(idx)
        self.parts = parts
    }

    private struct Limb { var p: V3; var d: V3; var len: Float; var r: Float; var level: Int; var sway: Float; var pad = 0 }

    /// Grows one tree into the buffers; returns its height.
    private static func grow(_ S: Shape, _ rng: inout Rng, _ v: inout [TreeVert], _ idx: inout [UInt32]) -> Float {
        var leafSpots: [(V3, V3, Float, Int)] = []      // position, twig direction, sway, which branch's leaves
        var pads = 0
        var top: Float = 0
        let lean = V3(rng.r(-0.08, 0.08), 1, rng.r(-0.08, 0.08))
        var queue = [Limb(p: V3(0, -0.3, 0), d: simd_normalize(lean), len: S.height + 0.3, r: S.trunkR, level: 0, sway: 0)]
        let maxLevel = S.children.count
        while let L = queue.popLast() {
            // the limb's path: a few sections, wandering and bending toward the sky (or drooping)
            let sections = L.level == 0 ? 8 : max(3, 7 - L.level)
            var pts: [V3] = [L.p], dirs: [V3] = [L.d]
            var p = L.p, d = L.d
            for _ in 0..<sections {
                let seg = L.len / Float(sections)
                p += d * seg
                let wobble = V3(rng.r(-1, 1), rng.r(-1, 1), rng.r(-1, 1)) * S.gnarl
                var bend = V3(0, S.upward * 0.25, 0)
                if S.spread > 0, L.level > 0 {
                    let hz = V3(d.x, 0, d.z)
                    if simd_length(hz) > 1e-3 { bend += simd_normalize(hz) * S.spread * 0.2 - V3(0, S.spread * 0.12, 0) }
                }
                d = simd_normalize(d + wobble + bend * (L.level == 0 ? 0.2 : 1))
                pts.append(p); dirs.append(d)
                top = max(top, p.y)
            }
            // bark tube
            let radial = L.level == 0 ? 9 : (L.level == 1 ? 7 : 5)
            let base = UInt32(v.count)
            var ax = simd_cross(L.d, abs(L.d.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0))
            for (i, c) in pts.enumerated() {
                let f = Float(i) / Float(sections)
                // wider where it leaves the ground, drawn to a point at its end
                let r = L.r * (1 - 0.65 * f) * (L.level == 0 && i == 0 ? 1.5 : i == sections ? 0.12 : 1)
                let dd = dirs[i]
                // each ring turned as the one before it, or the tube would be wrung where the limb turns upright
                ax = simd_normalize(ax - dd * simd_dot(ax, dd))
                let ay = simd_cross(dd, ax)
                let sw = min(1, L.sway + f * (0.25 + 0.1 * Float(L.level)))
                for k in 0...radial {
                    let a = Float(k) / Float(radial) * 2 * .pi
                    let n = ax * cosf(a) + ay * sinf(a)
                    v.append(TreeVert(pos: V4(c + n * r, 0), nrm: V4(n, sw), aux: V4(Float(k) / Float(radial), f * L.len, Float(L.level), 0)))
                }
            }
            let row = UInt32(radial + 1)
            for i in 0..<sections {
                for k in 0..<radial {
                    let a = base + UInt32(i) * row + UInt32(k)
                    idx += [a, a + row, a + 1, a + 1, a + row, a + row + 1]
                }
            }
            // children along the limb (twigs carry the leaves)
            if L.level < maxLevel {
                let n = S.children[L.level]
                for c in 0..<n {
                    let t = S.start + (1 - S.start) * (Float(c) + rng.r(0.2, 0.8)) / Float(n)
                    let fi = t * Float(sections)
                    let i0 = min(sections - 1, Int(fi))
                    let fr = fi - Float(i0)
                    let cp = pts[i0] + (pts[i0 + 1] - pts[i0]) * fr
                    let pd = simd_normalize(dirs[i0] + (dirs[i0 + 1] - dirs[i0]) * fr)
                    // turn away from the parent by the level's angle, around a random axis across it
                    let ref: V3 = abs(pd.y) < 0.9 ? V3(0, 1, 0) : V3(1, 0, 0)
                    let ax = simd_normalize(simd_cross(pd, ref))
                    let spin = Float(c) * 2.39996 + rng.r(-0.4, 0.4)   // golden angle around the parent
                    let axis = simd_quatf(angle: spin, axis: pd).act(ax)
                    var cd = simd_quatf(angle: S.angle[L.level] * rng.r(0.8, 1.15), axis: axis).act(pd)
                    if L.level == 0 { cd = simd_normalize(cd + V3(0, 0.15 + S.upward * 0.3, 0)) }
                    let cl = L.len * S.lenK[L.level] * (1 - 0.45 * t) * rng.r(0.8, 1.15) * (L.level == 0 ? 1.6 : 1)
                    let cr = L.r * (1 - 0.65 * t) * 0.62
                    queue.append(Limb(p: cp, d: cd, len: cl, r: cr, level: L.level + 1, sway: min(1, L.sway + t * 0.3 + 0.12), pad: L.level == 1 ? pads : L.pad))
                    if L.level == 1 { pads += 1 }
                }
            } else {
                for k in 0..<S.leaves {
                    let t = 0.25 + 0.75 * Float(k) / Float(max(S.leaves - 1, 1))
                    let fi = t * Float(sections)
                    let i0 = min(sections - 1, Int(fi))
                    let cp = pts[i0] + (pts[min(i0 + 1, sections)] - pts[i0]) * (fi - Float(i0))
                    leafSpots.append((cp, dirs[i0], min(1, L.sway + 0.3), L.pad))
                }
            }
        }
        // the crown's centre and size, for soft "one crown" lighting and depth in the crown
        var c = V3(repeating: 0)
        for s in leafSpots { c += s.0 }
        c /= Float(max(leafSpots.count, 1))
        var rad: Float = 0.1
        for s in leafSpots { rad = max(rad, simd_length((s.0 - c) * V3(1, 1.3, 1))) }
        // and the same for each branch, whose leaves make a round of their own: lit on top, dark beneath, a gap to the next
        var middle = [V3](repeating: .zero, count: pads), reach = [Float](repeating: 0.1, count: pads), many = [Float](repeating: 0, count: pads)
        for s in leafSpots { middle[s.3] += s.0; many[s.3] += 1 }
        for i in 0..<pads { middle[i] /= max(many[i], 1) }
        for s in leafSpots { reach[s.3] = max(reach[s.3], simd_length((s.0 - middle[s.3]) * V3(1, 1.3, 1))) }
        // gaps right through the crown, along the way it is looked at: sky and boughs show between the leaves
        let across = V3(0.24, 0, -0.97)
        let gaps = (0..<10).map { i -> (V2, Float) in
            let a = Float(i) * 2.39996 + rng.r(-0.3, 0.3), q = 0.16 + 0.58 * Float(i) / 9
            return (V2(cosf(a), sinf(a) * 0.72) * q * rad, rad * rng.r(0.09, 0.145))
        }
        for (sp, td, sw, pad) in leafSpots {
            let inGap = gaps.contains { g in
                let o = V2(simd_dot(sp - c, across), sp.y - c.y) - g.0
                return simd_length(o) < g.1 * rng.r(0.7, 1.15)
            }
            if inGap { continue }
            let off = V3(rng.r(-1, 1), rng.r(-0.6, 1), rng.r(-1, 1)) * S.leafSize * 0.45
            let P = sp + off
            let out = P - c
            let own = (P - middle[pad]) / (reach[pad] + S.leafSize * 0.3)
            let N = simd_normalize(out / rad * 0.7 + own * 1.1 + V3(0, 0.25, 0))
            let depth = clamp01(0.55 * simd_length(out * V3(1, 1.3, 1)) / rad + 0.42 * simd_length(own) + 0.38 * own.y)
            // the card: mostly facing out of the crown, a little random, a little along the twig
            var fn = simd_normalize(N + V3(rng.r(-0.6, 0.6), rng.r(-0.4, 0.6), rng.r(-0.6, 0.6)))
            // none is seen from its edge, where it would only be a streak
            let facing = simd_dot(fn, S.seen)
            if abs(facing) < 0.40 { fn = simd_normalize(fn + S.seen * (facing < 0 ? -0.55 : 0.55)) }
            if abs(fn.y) > 0.95 { fn = simd_normalize(fn + V3(0.3, 0, 0)) }
            let ax = simd_normalize(simd_cross(fn, simd_normalize(td + V3(0, 0.3, 0))))
            let ay = simd_cross(fn, ax)
            let size = S.leafSize * rng.r(0.75, 1.2)
            let seed = rng.f()
            // the last leaves of winter hang on their twig: nothing around them would hide a gap
            let at = seed > 0.75 ? sp + ay * size * 0.40 : P
            let b = UInt32(v.count)
            for (u, w) in [(-1, -1), (1, -1), (1, 1), (-1, 1)] as [(Float, Float)] {
                let q = at + (ax * u + ay * w) * size * 0.5
                v.append(TreeVert(pos: V4(q, 1), nrm: V4(N, sw), aux: V4(u, w, depth, seed)))
            }
            idx += [b, b + 1, b + 2, b, b + 2, b + 3]
            top = max(top, P.y + size * 0.5)
        }
        return top
    }
}

/// Draws grown trees (shared by the places that have them). The place binds its sky (Atmosphere.bind) first.
final class TreeRenderer {
    struct Tree { var type: Int; var variant: Int; var pos: V3; var height: Float; var yaw: Float; var phase: Float; var fade: Float }
    let meshes: TreeMeshes
    private let pso: MTLRenderPipelineState
    private let clumps: MTLTexture
    /// JOURNEY_TREES=old keeps the painted trees (for comparing)
    static let enabled = knobs["TREES"] != "old"

    init(gpu: GPU) throws {
        meshes = TreeMeshes(gpu: gpu)
        pso = try gpu.pso("tree_vs", "tree_fs", alphaToCoverage: true)
        // the leaf clumps, baked once on their own command buffer (see tree_clump_bake)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 256, height: 256, mipmapped: true)
        d.textureType = .type2DArray
        d.arrayLength = 16
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = .private
        guard let tex = gpu.device.makeTexture(descriptor: d), let f = gpu.lib.makeFunction(name: "tree_clump_bake")
        else { throw JourneyError(description: "no tree clumps") }
        clumps = tex
        let bake = try gpu.device.makeComputePipelineState(function: f)
        gpu.once("leaf clumps") { cmd, _ in
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            c.setComputePipelineState(bake)
            c.setTexture(tex, index: 0)
            c.dispatchThreadgroups(MTLSize(width: 32, height: 32, depth: 16), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            c.endEncoding()
            if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: tex); b.endEncoding() }
        }
    }

    func draw(_ e: MTLRenderCommandEncoder, gpu: GPU, cam: inout Cam, trees: [Tree], u: inout TreeU) {
        guard !trees.isEmpty else { return }
        e.setRenderPipelineState(pso)
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(meshes.vb, offset: 0, index: 0)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<TreeU>.stride, index: 3)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setFragmentBytes(&u, length: MemoryLayout<TreeU>.stride, index: 3)
        e.setFragmentTexture(clumps, index: 2)
        for t in trees where t.fade > 0.01 {
            let part = meshes.parts[min(meshes.parts.count - 1, t.type * 2 + t.variant)]
            var inst = TreeInst(pos: V4(t.pos, t.height / part.height), rot: V4(t.yaw, t.phase, t.fade, 0))
            e.setVertexBytes(&inst, length: MemoryLayout<TreeInst>.stride, index: 2)
            e.drawIndexedPrimitives(type: .triangle, indexCount: part.count, indexType: .uint32, indexBuffer: meshes.ib,
                                    indexBufferOffset: part.first * 4)
        }
    }
}
