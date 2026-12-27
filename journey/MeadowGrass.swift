// The meadow's grass: tufts of blades that lean together, plumes and wildflowers on their stems. Where everything grows and
// how much of each blade can ever be seen is worked out once; the wind and the light are the GPU's work, once a frame
// (shaders/21_meadow_grass.metal). The field goes all the way round, in three parts: the outer two are planted only when a
// second screen looks that way.
import Foundation
import Metal
import simd

struct MeadowBladeI { var posH: V4; var shape: V4; var look: V4 }

final class MeadowGrass {
    /// near: with a blade's own relief. far: a few pixels wide, just its colour.
    private enum Kind: Int { case near, far }
    /// blades drawn with the same number of sections share a mesh
    private struct Sheaf { var kind: Kind; var sections: Int; var first: Int; var count: Int }
    private static let maxSections = 7
    private static let args = MemoryLayout<MTLDrawIndexedPrimitivesIndirectArguments>.stride

    /// One part of the field.
    private final class Plot {
        let middle: Float                                // its bearing
        var sheaves: [Sheaf] = []
        let blades, ready: MTLBuffer
        let bladeCount: Int
        /// how many blades of each sheaf to draw, counted by the GPU: a few of these in turn, one per picture drawn
        let counts: [MTLBuffer]
        let tops: MTLBuffer?, topsReady: MTLBuffer?
        let topCount: Int
        var turn = 0
        init(gpu: GPU, middle: Float, sheaves: [Sheaf], blades b: [MeadowBladeI], tops t: [MeadowBladeI]) throws {
            self.middle = middle; self.sheaves = sheaves
            blades = gpu.buf(b); bladeCount = b.count
            guard let r = gpu.device.makeBuffer(length: max(1, b.count) * 80, options: .storageModePrivate) else { throw JourneyError(description: "no memory for the grass") }
            ready = r
            counts = (0..<6).compactMap { _ in gpu.device.makeBuffer(length: max(1, sheaves.count) * MeadowGrass.args, options: .storageModeShared) }
            topCount = t.count
            tops = t.isEmpty ? nil : gpu.buf(t)
            topsReady = t.isEmpty ? nil : gpu.device.makeBuffer(length: t.count * 80, options: .storageModePrivate)
        }
    }
    private let gpu: GPU
    private let nearPSO, farPSO, topPSO: MTLRenderPipelineState
    private let bladesPSO, topsPSO, springsPSO: MTLComputePipelineState
    private let meshVB, meshIB: MTLBuffer
    private var meshes: [(first: Int, count: Int, base: Int)] = []
    private var plots: [Int: Plot] = [:]
    private var showing: [Plot] = []
    private let plumes, flowers: MTLTexture
    private let count: Int
    private let seat: V3
    /// how far the grass is swung aside, over the picture (meadow_springs_cs)
    private let springs: MTLBuffer
    private var swinging: Float = 0, sprungAt: Float = -1

    init(gpu: GPU, count: Int, seat: V3) throws {
        self.gpu = gpu; self.count = count; self.seat = seat
        nearPSO = try gpu.pso("meadow_blade_vs", "meadow_blade_fs")
        farPSO = try gpu.pso("meadow_blade_vs", "meadow_blade_far_fs")
        topPSO = try gpu.meadowBlend("meadow_top_vs", "meadow_top_fs")
        bladesPSO = try gpu.meadowCompute("meadow_blades_cs")
        topsPSO = try gpu.meadowCompute("meadow_tops_cs")
        springsPSO = try gpu.meadowCompute("meadow_springs_cs")
        springs = gpu.buf([V4](repeating: V4(), count: 96 * 54))
        var corners: [V2] = [], idx: [UInt16] = []
        for n in 1...MeadowGrass.maxSections {
            let m = MeadowGrass.blade(n)
            meshes.append((idx.count, m.1.count, corners.count))
            corners += m.0; idx += m.1
        }
        meshVB = gpu.buf(corners); meshIB = gpu.buf(idx)
        plumes = try MeadowGrass.paint(gpu, "meadow_plume_bake", 128, 512, 4)
        flowers = try MeadowGrass.paint(gpu, "meadow_flower_bake", 128, 128, 8)
        plots[0] = try plant(0)
    }

    private static func paint(_ gpu: GPU, _ kernel: String, _ w: Int, _ h: Int, _ layers: Int) throws -> MTLTexture {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.textureType = .type2DArray; d.arrayLength = layers
        d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
        guard let t = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "no meadow pictures") }
        try gpu.once(kernel) { cmd, _ in
            if let c = cmd.makeComputeCommandEncoder() {
                c.setComputePipelineState(try gpu.meadowCompute(kernel))
                c.setTexture(t, index: 0)
                c.dispatchThreads(MTLSize(width: w, height: h, depth: layers), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
                c.endEncoding()
            }
            if let b = cmd.makeBlitCommandEncoder() { b.generateMipmaps(for: t); b.endEncoding() }
        }
        return t
    }

    // ------------------------------------------------------------------ planting
    /// The part of the field at `n` (-1 left, 0 in front, 1 right).
    private func plant(_ n: Int) throws -> Plot {
        let half: Float = n == 0 ? 0.84 : 0.62, middle = Float(n) * (0.84 + 0.62)
        let eye = MeadowWorld.eye
        func dist(_ g: MeadowBladeI) -> Float { simd_distance(V3(g.posH.x, g.posH.y, g.posH.z), eye) }
        var (all, tops) = grow(middle: middle, half: half, count: Int(Float(count) * 1.10 * half / 0.84), seed: UInt64(0xA11CE + n * 7717))
        all.sort { dist($0) < dist($1) }
        tops.sort { dist($0) > dist($1) }                // blended: the furthest first
        MeadowGrass.findHidden(&all, eye: eye, middle: middle, half: half)
        // Each blade gets as many sections as the part of it that can be seen needs to bend smoothly.
        var groups: [Int: [MeadowBladeI]] = [:]
        for g in all where g.look.w < 0.93 {
            let d = dist(g), section: Float = d < 4.5 ? 0.15 : d < 6 ? 0.21 : d < 9 ? 0.28 : d < 16 ? 0.36 : 0.5
            // (a stem gets them all: they crowd at its top, so that it still has its width where the flower sits)
            let s = g.shape.w > 2.5 ? MeadowGrass.maxSections : max(d < 12 ? 2 : 1, min(MeadowGrass.maxSections, Int(((1 - g.look.w) / section).rounded(.up))))
            groups[(d < 5.5 ? Kind.near : .far).rawValue * 16 + s, default: []].append(g)
        }
        var grass: [MeadowBladeI] = [], sheaves: [Sheaf] = []
        grass.reserveCapacity(all.count)
        for (key, list) in groups.sorted(by: { ($0.key / 16, $1.key) < ($1.key / 16, $0.key) }) {
            let sheaf = Float(sheaves.count)             // which sheaf it is in travels with the blade's own random number
            sheaves.append(Sheaf(kind: Kind(rawValue: key / 16)!, sections: key % 16, first: grass.count, count: list.count))
            for var g in list { g.look.z = min(g.look.z, 0.998) + sheaf; grass.append(g) }
        }
        return try Plot(gpu: gpu, middle: middle, sheaves: sheaves, blades: grass, tops: tops)
    }

    /// The lie of the grass: low swells a metre or two across, 0 in a hollow, 1 on top (= meadow_relief in the shader).
    private static func relief(_ x: Float, _ z: Float) -> Float {
        smooth(0.26, 0.74, vnoise(x * 0.27 + 11, z * 0.27 + 4) * 0.42 + vnoise(x * 0.66 + 2, z * 0.66 + 31) * 0.38 + vnoise(x * 1.45 + 23, z * 1.45 + 8) * 0.20)
    }

    /// How tall the grass stands at a spot.
    private static func canopy(_ x: Float, _ z: Float) -> Float {
        let n = smooth(0.25, 0.75, fbm(x * 0.21 + 3, z * 0.21, 3))
        // a lower, softer lawn in front of the boulder; the tall grass begins to the right of it and further back
        let r = sqrtf(x * x + z * z), right = smooth(0.2, 3.2, x + 0.25 * (z + 4))
        let front = smooth(5.2, 2.0, r) * (1 - right)
        return (0.26 + 0.26 * n + 0.13 * right) * (1 - 0.30 * front) * (1 + 0.12 * smooth(9, 16, r)) * (0.80 + 0.36 * relief(x, z))
    }

    private func grow(middle: Float, half: Float, count: Int, seed: UInt64) -> ([MeadowBladeI], [MeadowBladeI]) {
        var rng = Rng(seed)
        var out: [MeadowBladeI] = [], tops: [MeadowBladeI] = []
        out.reserveCapacity(count + 40)
        let eye = MeadowWorld.eye
        let mDepth = eye.z - seat.z, legBottom = seat.y - 0.12
        let wind = MeadowWorld.wind
        /// the tallest something may stand at a spot without covering the mascot; softly less toward the middle of it
        func room(_ x: Float, _ z: Float, _ gy: Float) -> Float {
            let depth = eye.z - z
            guard depth > 0.3, depth < mDepth + 0.3 else { return 9 }
            let off = abs(x / depth - seat.x / mDepth)
            let sight = eye.y + depth * (legBottom - eye.y) / mDepth - gy
            return sight + 9 * smooth(0.17, 0.42, off)
        }
        var tries = 0
        while out.count < count && tries < count {
            tries += 1
            let d: Float = 0.75 + 27 * powf(rng.next(), 1.35)
            let a = middle + (rng.next() * 2 - 1) * half
            let cx = sinf(a) * d, cz = eye.z - cosf(a) * d
            let tall = MeadowGrass.canopy(cx, cz)
            let hue = rng.next()
            // tufts lean together: neighbours nearly the same way, the way turning slowly across the field
            let turn = (vnoise(cx * 0.33 + 40, cz * 0.33) - 0.5) * 4.4 + (vnoise(cx * 0.8 + 12, cz * 0.8 + 5) - 0.5) * 1.5 + (rng.next() - 0.5) * 0.7
            let way = V2(wind.x * cosf(turn) - wind.y * sinf(turn), wind.x * sinf(turn) + wind.y * cosf(turn))
            // close by, where each can be seen, they are longer and arch right over
            let close = smooth(10, 4.5, d)
            let leanBy = 0.18 + 0.20 * vnoise(cx * 0.9 + 80, cz * 0.9) + 0.38 * vnoise(cx * 0.5, cz * 0.5 + 60) + 0.16 * rng.next() + 0.62 * close
            let n = 9 + Int(rng.next() * 15 * (1 + 0.9 * close))
            let cr: Float = (0.05 + 0.09 * rng.next()) * (1 + 0.05 * d)
            let own = tall * (0.74 + 0.50 * rng.next()) * (1 + 0.28 * close)
            // how high the tops of the grass stand here
            let bent = 1.45 * (leanBy + 0.2) / (1 + 0.55 * (leanBy + 0.2)), tops_ = tall * (1 + 0.28 * close) * (1 - 0.31 * bent * bent)
            for k in 0..<n {
                let ang = Float(k) * 2.39996 + rng.next() * 0.8
                let rr = cr * sqrtf((Float(k) + rng.next()) / Float(n)) * 1.5
                let o = V2(cosf(ang), sinf(ang))
                let x = cx + o.x * rr, z = cz + o.y * rr
                if hypotf(x - eye.x, z - eye.z) < 0.62 { continue }
                if MeadowRock.covers(x, z, 0.92) { continue }
                let gy = MeadowWorld.height(x, z), dist = hypotf(x - eye.x, z - eye.z)
                let short = rng.next()
                var h = own * (0.62 + 0.55 * (1 - short * short))
                h *= 1.10                                        // a length, not a height: it arches over
                h = min(h, max(0.07, room(x, z, gy) * 1.05))
                // the outer blades of a tuft fall outward
                let fall = 0.04 + (0.30 - 0.16 * close) * (rr / (cr * 1.5)) * (0.5 + rng.next())
                let bend = way * leanBy + o * fall + V2(rng.next() - 0.5, rng.next() - 0.5) * 0.14
                var width: Float = (0.0058 + 0.0060 * rng.next()) * (1 - 0.22 * close)
                width *= 1 + 0.75 * smooth(3, 22, dist)
                out.append(MeadowBladeI(posH: V4(x, gy - 0.02, z, h), shape: V4(width, bend.x, bend.y, 0),
                                        look: V4(clamp01(hue + (rng.next() - 0.5) * 0.10), max(0.10, tops_), rng.next(), 0)))
            }
        }
        // Low grass crowds round the boulder's foot, most of it on our side and to the right, so that no stone shows between the
        // taller blades (its own dice: the field stays as it is without it).
        if abs(middle) < 0.1 {
            var dice = Rng(seed ^ 0x57)
            for i in 0..<6400 {
                // (the last of them fill the notch at the right of its front, where the stone steps back)
                let notch = i >= 5200, a = notch ? 0.05 + 1.05 * dice.next() : dice.next() * 2 * .pi, c = cosf(a), s = sinf(a)
                if !notch, dice.next() > 0.25 + 0.75 * smooth(-0.5, 0.4, s + 0.5 * c) { continue }
                let k = notch ? 0.70 + 0.27 * dice.next() : 0.95 + 0.42 * powf(dice.next(), 1.3)
                let x = MeadowWorld.rockXZ.x + c * k * MeadowWorld.rockR.x, z = MeadowWorld.rockXZ.y + s * k * MeadowWorld.rockR.y, gy = MeadowWorld.height(x, z)
                let tall = MeadowGrass.canopy(x, z), h = min(tall * (0.50 + 0.45 * dice.next()), max(0.07, room(x, z, gy) * 0.9))
                let lean = wind * (0.30 + 0.35 * dice.next()) + V2(c, s) * 0.18 + V2(dice.next() - 0.5, dice.next() - 0.5) * 0.35
                out.append(MeadowBladeI(posH: V4(x, gy - 0.02, z, h), shape: V4(0.0085 + 0.0060 * dice.next(), lean.x, lean.y, 0),
                                        look: V4(0.35 + 0.2 * dice.next(), max(0.10, tall), dice.next(), 0)))
            }
        }
        // plumes: a few loose stands of them, tallest in the middle, most of them near the brow where the evening sun is behind
        // them, and open grass between; and wildflowers, each kind in its own patches
        func stem(_ x: Float, _ z: Float, _ h: Float, _ bend: V2, _ own: Float, _ hue: Float, _ width: Float, _ kind: Float) {
            out.append(MeadowBladeI(posH: V4(x, MeadowWorld.height(x, z) - 0.02, z, h), shape: V4(width, bend.x, bend.y, 3 + kind),
                                    look: V4(hue, MeadowGrass.canopy(x, z), own, 0)))
        }
        func spot(_ far: Float, _ p: Float) -> (Float, Float, Float)? {
            let d: Float = 1.5 + far * powf(rng.next(), p), a = middle + (rng.next() * 2 - 1) * half
            let x = sinf(a) * d, z = eye.z - cosf(a) * d
            return MeadowRock.covers(x, z, 1.08) ? nil : (x, z, d)
        }
        let share = half / 0.84
        /// whether something this tall would stand in front of the boulder's face
        let face = MeadowWorld.rockXZ, faceY = MeadowWorld.height(face.x, face.y)
        func hidesRock(_ x: Float, _ z: Float, _ h: Float) -> Bool {
            let depth = eye.z - z, front = eye.z - face.y - MeadowWorld.rockR.y
            guard depth < front + 0.4, abs(x / depth - face.x / (front + 0.7)) < 1.12 / (front + 0.7) else { return false }
            return (eye.y - MeadowWorld.height(x, z) - h) / depth < (eye.y - faceY - 0.10) / front
        }
        struct Stand { var bearing: Float, far: Float, wide: Float, count: Int, kind: Float, tall: Float }
        let stands: [Stand] = abs(middle) < 0.1
            ? [.init(bearing: 0.325, far: 8.6, wide: 1.05, count: 30, kind: 2, tall: 1.12), .init(bearing: 0.165, far: 12.5, wide: 1.5, count: 28, kind: 3, tall: 1.10),
               .init(bearing: 0.44, far: 11.5, wide: 1.3, count: 24, kind: 0, tall: 1.15), .init(bearing: 0.05, far: 15.5, wide: 1.5, count: 18, kind: 2, tall: 1.2),
               .init(bearing: 0.375, far: 4.7, wide: 0.42, count: 9, kind: 3, tall: 1.10), .init(bearing: -0.47, far: 13.5, wide: 1.5, count: 18, kind: 1, tall: 1.05)]
            : (0..<5).map { _ in Stand(bearing: middle + (rng.next() * 2 - 1) * half, far: 7 + 8 * rng.next(), wide: 1.3, count: 24, kind: (rng.next() * 4).rounded(.down), tall: 1.1) }
        for g in stands {
            for _ in 0..<g.count {
                let a = rng.next() * 2 * .pi, r = sqrtf(rng.next()) * (0.75 + 0.5 * rng.next())
                let x = sinf(g.bearing) * g.far + cosf(a) * r * g.wide * 1.25, z = eye.z - cosf(g.bearing) * g.far + sinf(a) * r * g.wide
                let tall = MeadowGrass.canopy(x, z)
                var h = (0.28 + 0.55 * tall) * g.tall * (1.62 - 0.62 * r * r) * (0.82 + 0.36 * rng.next())
                h = max(h, tall * (1 + 0.28 * smooth(10, 4.5, g.far)) * 1.30 + 0.06)              // (the head clear of the blades round it)
                if h > room(x, z, MeadowWorld.height(x, z)) || hidesRock(x, z, h) { continue }
                let kind = rng.next() < 0.8 ? g.kind : 3 - g.kind
                let bend = wind * (0.10 + 0.22 * rng.next()) + V2(cosf(a), sinf(a)) * 0.20 * r + V2(rng.next() - 0.5, rng.next() - 0.5) * 0.24
                let own = rng.next(), len = (kind > 1.5 ? 0.195 : 0.135) * (0.62 + 0.62 * rng.next())
                stem(x, z, h, bend, own, 0.7, 0.0042, kind)
                tops.append(MeadowBladeI(posH: V4(x, MeadowWorld.height(x, z) - 0.02, z, h), shape: V4(len, bend.x, bend.y, kind),
                                         look: V4(rng.next(), tall, own, len / (5.8 + 2.0 * rng.next()))))
            }
        }
        for _ in 0..<Int(1500 * share) {
            guard let (cx, cz, d) = spot(15, 0.9) else { continue }
            // in a few loose drifts with open grass between them; hardly any at our feet on the right, where the grass is what
            // one looks at
            let bare = smooth(8.5, 5.5, d) * smooth(-0.1, 0.8, cx)
            if rng.next() > smooth(0.55 + 0.09 * bare, 0.70 + 0.05 * bare, fbm(cx * 0.24 + 31, cz * 0.24 + 7, 3)) { continue }
            let season = rng.next() < 0.42
            let pick = vnoise(cx * 0.4 + 15, cz * 0.4) + 0.24 * (rng.next() - 0.5)
            let kind: Float = season ? 11 : pick < 0.44 ? 4 : pick < 0.60 ? 6 : pick < 0.76 ? 7 : 5
            // each plant has a few heads close together, and its seedlings round it
            let n = 1 + Int(rng.next() * rng.next() * (kind == 5 ? 5 : 12)), reach = 0.10 + 0.05 * Float(n), hue = rng.next()
            for _ in 0..<n {
                let a = rng.next() * 2 * .pi, r = reach * rng.next() * 1.6, x = cx + cosf(a) * r, z = cz + sinf(a) * r
                if MeadowRock.covers(x, z, 1.08) { continue }
                let tall = MeadowGrass.canopy(x, z)
                let h = min(tall * (1 + 0.28 * smooth(10, 4.5, d)) * (1.08 + 0.34 * rng.next()), room(x, z, MeadowWorld.height(x, z)) * 1.02)
                if h < 0.12 || hidesRock(x, z, h) { continue }
                let bend = wind * 0.1 + V2(rng.next() - 0.5, rng.next() - 0.5) * 0.5
                let own = rng.next(), size = (kind == 5 ? 0.0195 : kind == 4 ? 0.0155 : 0.0125) * (0.60 + 0.74 * rng.next()) * (1 + 0.03 * d)
                stem(x, z, h, bend, own, 0.3, 0.0036, kind)
                tops.append(MeadowBladeI(posH: V4(x, MeadowWorld.height(x, z) - 0.02, z, h), shape: V4(size, bend.x, bend.y, kind),
                                         look: V4(clamp01(vnoise(x * 0.3 + 90, z * 0.3) * 1.3 - 0.15 + 0.2 * (hue - 0.5)), tall, own, size)))
            }
        }
        return (out, tops)
    }

    /// The curve of a blade (= meadow_curve in the shader).
    private static func curve(_ foot: V3, _ H: Float, _ bend: V2) -> (V3, V3) {
        let A = simd_length(bend), a = min(1.45 * A / (1 + 0.55 * A), 1.45), dir = bend / max(A, 1e-4)
        let out = H * (0.66 * a - 0.115 * a * a * a), up = H * (1 - 0.31 * a * a)
        return (foot + V3(dir.x * out * 0.16, H * (0.60 - 0.09 * a * a), dir.y * out * 0.16), foot + V3(dir.x * out, up, dir.y * out))
    }

    /// Most of the grass stands behind other grass. Goes through the blades from the nearest to the furthest, adding up how
    /// densely each patch of the view is already covered, and notes for every blade where along it the part begins that can
    /// be seen (look.w, 0 = at its foot). The wind moves things about, so a patch counts as covered only if the patches
    /// beside it are too, and only well past the point where nothing shows through.
    private static func findHidden(_ blades: inout [MeadowBladeI], eye: V3, middle: Float, half: Float) {
        let full: Float = 3.4                            // blades thick: one in thirty would still show between them
        let across: Float = 0.008, left = middle - half - 0.1
        let cols = Int((half * 2 + 0.2) / across), up = 50, rows = 160       // rows get finer toward the horizon, where the far grass is
        var cover = [Float](repeating: 0, count: cols * rows)
        let steps = 9
        var at = [Int](repeating: 0, count: steps), area = [Float](repeating: 0, count: steps)
        cover.withUnsafeMutableBufferPointer { cover in
            for i in blades.indices {
                let g = blades[i]
                // about how it stands in a middling wind
                let foot = V3(g.posH.x, g.posH.y, g.posH.z)
                let (mid, tip) = curve(foot, g.posH.w, V2(g.shape.y, g.shape.z) + MeadowWorld.wind * 0.22)
                var start: Float = 0, open = false
                for k in stride(from: steps - 1, through: 0, by: -1) {
                    area[k] = 0
                    let y = (Float(k) + 0.5) / Float(steps), o = 1 - y
                    let p = foot * (o * o) + mid * (2 * o * y) + tip * (y * y) - eye
                    let flat = sqrtf(p.x * p.x + p.z * p.z), e = atan2f(p.y, flat)
                    let c = Int((atan2f(p.x, -p.z) - left) / across)
                    let r = up - Int((e < 0 ? -1 : 1) * logf(1 + 15 * abs(e)) / 0.03)
                    guard c >= 2, c < cols - 2, r >= 1, r < rows - 1 else { open = true; continue }
                    let j = r * cols + c
                    if !open && start == 0 {
                        let least = min(min(min(cover[j - 2], cover[j - 1]), min(cover[j], cover[j + 1])), min(cover[j + 2], cover[j - cols]))
                        if least > full { start = y }
                    }
                    let w = g.shape.x * min(1, 0.62 + 1.4 * y) * (1 - y * y * (0.55 + 0.45 * y)) * 0.75
                    at[k] = j
                    area[k] = w * g.posH.w / Float(steps) / ((flat * flat + p.y * p.y) * across * (0.002 + 0.03 * abs(e)))
                }
                for k in 0..<steps where area[k] > 0 { cover[at[k]] += area[k] }
                blades[i].look.w = open ? 0 : start
            }
        }
    }

    private static func blade(_ seg: Int) -> ([V2], [UInt16]) {
        var v: [V2] = []
        for i in 0..<seg {
            let y = Float(i) / Float(seg)
            v.append(V2(-0.5, y)); v.append(V2(0.5, y))
        }
        v.append(V2(0, 1))
        var idx: [UInt16] = []
        for i in 0..<(seg - 1) {
            let a = UInt16(i * 2)
            idx += [a, a + 1, a + 2, a + 1, a + 3, a + 2]
        }
        let l = UInt16((seg - 1) * 2)
        idx += [l, l + 1, UInt16(seg * 2)]
        return (v, idx)
    }

    // ------------------------------------------------------------------ each frame
    /// Swings the grass with the air the pointer and the windows push: once a frame, on the main screen.
    /// Returns whether it is still moving.
    func swing(_ c: MTLComputeCommandEncoder, desk: Desk, t: Float) -> Bool {
        if desk.alive { swinging = 5 }
        let dt = sprungAt < 0 || t < sprungAt || t - sprungAt > 0.5 ? 0 : min(t - sprungAt, 1.0 / 20)
        sprungAt = t
        guard swinging > 0 else { return false }
        swinging -= dt
        var u = V4(swinging > 0 ? dt : 0, 0, 0, 0)
        c.setComputePipelineState(springsPSO)
        c.setBuffer(springs, offset: 0, index: 0)
        c.setBytes(&u, length: 16, index: 1)
        c.dispatchThreads(MTLSize(width: 96, height: 54, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        return true
    }

    /// Bends and lights what is in view (the caller has bound the camera, lights, season, sky and air). `bearing`: where the
    /// camera looks, `reach`: half of what it sees across.
    func bend(_ c: MTLComputeCommandEncoder, bearing: Float, reach: Float) {
        showing = []
        for n in -1...1 {
            let middle = Float(n) * (0.84 + 0.62), half: Float = n == 0 ? 0.84 : 0.62
            if abs(bearing - middle) > reach + half - 0.02 { continue }
            if plots[n] == nil { plots[n] = try? plant(n) }
            if let p = plots[n] { showing.append(p) }
        }
        c.setBuffer(springs, offset: 0, index: 6)
        for p in showing {
            p.turn = (p.turn + 1) % p.counts.count
            let a = p.counts[p.turn].contents().bindMemory(to: MTLDrawIndexedPrimitivesIndirectArguments.self, capacity: p.sheaves.count)
            for (i, s) in p.sheaves.enumerated() {
                let m = meshes[s.sections - 1]
                a[i] = MTLDrawIndexedPrimitivesIndirectArguments(indexCount: UInt32(m.count), instanceCount: 0, indexStart: UInt32(m.first),
                                                                 baseVertex: Int32(m.base), baseInstance: UInt32(s.first))
            }
            c.setComputePipelineState(bladesPSO)
            c.setBuffer(p.blades, offset: 0, index: 0)
            c.setBuffer(p.ready, offset: 0, index: 2)
            c.setBuffer(p.counts[p.turn], offset: 0, index: 4)
            c.dispatchThreads(MTLSize(width: p.bladeCount, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
            if let t = p.tops, let r = p.topsReady {
                c.setComputePipelineState(topsPSO)
                c.setBuffer(t, offset: 0, index: 0)
                c.setBuffer(r, offset: 0, index: 2)
                c.dispatchThreads(MTLSize(width: p.topCount, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 1, depth: 1))
            }
        }
    }

    /// Draws the blades `bend` found in view.
    func draw(_ e: MTLRenderCommandEncoder) {
        e.setDepthStencilState(gpu.depthWrite)
        e.setCullMode(.none)
        e.setVertexBuffer(meshVB, offset: 0, index: 0)
        for p in showing {
            e.setVertexBuffer(p.ready, offset: 0, index: 4)
            var kind: Kind?
            for (i, s) in p.sheaves.enumerated() {
                if s.kind != kind { e.setRenderPipelineState(s.kind == .near ? nearPSO : farPSO); kind = s.kind }
                e.drawIndexedPrimitives(type: .triangle, indexType: .uint16, indexBuffer: meshIB, indexBufferOffset: 0,
                                        indirectBuffer: p.counts[p.turn], indirectBufferOffset: i * MeadowGrass.args)
            }
        }
    }

    /// The plumes and the flowers, over the finished field and sky.
    func drawTops(_ e: MTLRenderCommandEncoder) {
        e.setRenderPipelineState(topPSO)
        e.setDepthStencilState(gpu.depthRead)
        e.setFragmentTexture(plumes, index: 0)
        e.setFragmentTexture(flowers, index: 1)
        for p in showing where p.topCount > 0 {
            e.setVertexBuffer(p.topsReady, offset: 0, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 14, instanceCount: p.topCount)
        }
    }
}

extension GPU {
    func meadowCompute(_ name: String) throws -> MTLComputePipelineState {
        guard let f = lib.makeFunction(name: name) else { throw JourneyError(description: "missing \(name)") }
        return try device.makeComputePipelineState(function: f)
    }
    /// Laid over what is there by its own alpha (colours already multiplied by it).
    func meadowBlend(_ vs: String, _ fs: String) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        guard let v = lib.makeFunction(name: vs), let f = lib.makeFunction(name: fs) else { throw JourneyError(description: "missing \(vs)/\(fs)") }
        d.vertexFunction = v; d.fragmentFunction = f
        let c = d.colorAttachments[0]!
        c.pixelFormat = GPU.hdr
        c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
        c.sourceAlphaBlendFactor = .zero; c.destinationAlphaBlendFactor = .one
        d.depthAttachmentPixelFormat = GPU.depthFmt
        d.rasterSampleCount = GPU.samples
        return try device.makeRenderPipelineState(descriptor: d)
    }
}
