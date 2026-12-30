// Clawper — the Forgotten Field: what grows there. Rice gone wild, and between it grass, clover, herbs and creepers. A few whole plants are built once, each in
// four grades of detail; the field is planted with thousands of them, thick near us, further off in wider tufts, always as many as the picture needs to look
// closed. Wind and light are worked out per point (shaders/88_field_plants.metal), so a leaf costs little to fill.
import Metal
import simd

/// struct FieldPlantV: a point on a leaf's middle line, from the leaf's foot, for a plant 1 high (w: how far along); how far its edge is from there (m; w: which
/// edge); its normal (w: what it is, and its own number); where the leaf stands (parts of the plant's spread)
private struct FieldPlantV { var at = V4(), side = V4(), n = V4(), foot = V4() }
/// struct FieldPlantI: where it stands (y: how far it leans) and how high; yaw (five times that is the way it leans), hue, how dry, how wide it is spread (m)
struct FieldPlantI { var at = V4(), look = V4() }

final class FieldPlants {
    enum Kind: Int, CaseIterable { case rice, grass, seed, clover, herb, creeper }
    private struct Mesh { var first = 0, count = 0, base = 0 }
    private struct Bed { var kind: Kind, grade: Int, part: Int, first: Int, count: Int }
    private let gpu: GPU, pso: MTLRenderPipelineState
    private var meshes: [[Mesh]] = [], beds: [Bed] = []
    private let vb, ib, plants: MTLBuffer

    init(gpu: GPU, quality: Quality) throws {
        self.gpu = gpu
        pso = try gpu.pso("field_plant_vs", "field_plant_fs")
        var g = Grower()
        for k in Kind.allCases { meshes.append((0..<4).map { grade in
            let first = g.i.count, base = g.v.count
            g.grow(k, grade)
            return Mesh(first: first, count: g.i.count - first, base: base)
        }) }
        vb = gpu.buf(g.v); ib = gpu.buf(g.i)

        // ---- planting
        let eye = V2(FieldPlan.eye.x, FieldPlan.eye.z), low = quality == .low
        typealias Row = [(key: Int, d: Float, p: FieldPlantI)]
        func sow(_ rows: Int, _ make: @escaping @Sendable (Int, inout Rng, inout Row) -> Void) -> Row {
            var all = [Row](repeating: [], count: rows)
            all.withUnsafeMutableBufferPointer { p in
                nonisolated(unsafe) let out = p
                DispatchQueue.concurrentPerform(iterations: rows) { j in var r = Rng(UInt64(7001 + j * 31)), l: Row = []; make(j, &r, &l); out[j] = l }
            }
            return Row(all.joined())
        }
        @Sendable func plant(_ l: inout Row, _ r: inout Rng, _ k: Kind, _ p: V2, _ h: Float, spread: Float, dry: Float, lean: (way: Float, much: Float)) {
            let q = p - eye, d = simd_length(q), turn = atan2f(q.x, -q.y)
            guard abs(turn) < 1.78 else { return }
            let part = abs(turn) < 0.64 ? 0 : turn < 0 ? 1 : 2, close = FieldLand.hull(p) < 0.6
            // (against the car's light side every corner of a blade would show: there they are drawn finer)
            let grade = d < (close ? 8 : 4.6) ? 0 : d < 9 ? 1 : d < 20 ? 2 : 3
            let hue = 0.85 * FieldLand.hue(p) + 0.15 * r.next() + (k == .grass ? 0.34 : d < 9 ? -0.14 : 0) - 0.5 * smooth(8, 0, FieldLand.wood(p))
            l.append((k.rawValue * 12 + grade * 3 + part, d, FieldPlantI(at: V4(p.x, lean.much, p.y, h), look: V4((lean.way + 2 * .pi * floorf(r.next() * 5)) / 5, clamp01(hue), dry, spread))))
        }
        // near us: plant by plant
        let gap: Float = low ? 0.215 : 0.165, near: Float = 17, side = Int(near / gap)
        var all = sow(side + Int(3.2 / gap)) { j, r, l in
            for i in -side...side {
                let p = eye + V2((Float(i) + 0.9 * (r.next() - 0.5)) * gap, 3.2 - (Float(j) + 0.9 * (r.next() - 0.5)) * gap), d = simd_distance(p, eye)
                if d < 2.2 || r.next() < smooth(10, near, d) { continue }
                let off = FieldLand.hull(p)
                // where the car is low (its nose, the bonnet's far side) nothing may lean in: it would come out through the lid
                let q = FieldLand.inCar(p), nose = off < 0.60 && (q.x < -1.45 || (q.x < 0.1 && q.y < 0))
                if off < (nose ? 0.12 : -0.03) { continue }
                let trod = FieldLand.trodden(p)
                var h = FieldLand.tall(p); let weeds = FieldLand.weedy(p), x = r.next()
                var lean = FieldLand.lean(p); lean.way += r.range(-0.7, 0.7)
                if nose || (off < 0.30 && r.next() < 0.6) {
                    // close to the car many lie against its side, or are pressed outward by its nose
                    let e: Float = 0.05, g = V2(FieldLand.hull(p + V2(e, 0)) - FieldLand.hull(p - V2(e, 0)), FieldLand.hull(p + V2(0, e)) - FieldLand.hull(p - V2(0, e)))
                    lean = nose ? (atan2f(g.y, g.x) + r.range(-0.7, 0.7), r.range(0.10, 0.45)) : (atan2f(-g.y, -g.x) + r.range(-0.5, 0.5), r.range(0.15, 0.50) * min(1, 0.28 / h))
                    if nose && q.x < -1.45 { h = min(h, mixf(0.36, 0.50, smooth(0.1, 0.5, off))) }
                }
                if r.next() < trod {
                    // (its height grows with the way to the bumper: seen from our eye nothing there reaches the grille)
                    let most = min(h, 0.10 + 0.30 * max(0, off)), k = r.next()
                    if k < 0.52 { plant(&l, &r, .clover, p, most * r.range(0.75, 1.1), spread: gap * 1.9, dry: 0, lean: lean) }
                    else if k < 0.64 { plant(&l, &r, .herb, p, most * r.range(0.7, 1.0), spread: gap, dry: 0.04, lean: lean) }
                    else if k < 0.92 { plant(&l, &r, .grass, p, most * r.range(0.9, 1.3), spread: gap * 1.6, dry: 0.3 * r.next(), lean: (lean.way + r.range(-1, 1), r.range(0.3, 0.7))) }
                    continue
                }
                if x > weeds { plant(&l, &r, .rice, p, h * r.range(0.86, 1.20), spread: gap * 1.12, dry: 0.12 * r.next(), lean: lean); continue }
                let broad = off < 0.20 ? 0 : 0.18 + 0.36 * FieldLand.broad(p), wild = nose ? lean : (way: lean.way + r.range(-1.2, 1.2), much: lean.much * 1.2 + 0.10 + 0.25 * r.next())
                switch r.next() {
                case ..<(1 - broad): plant(&l, &r, .grass, p, h * r.range(0.75, 1.20), spread: gap * 1.6, dry: 0.26 * r.next(), lean: wild)
                case ..<(1 - broad * 0.84) where off > 0.35: plant(&l, &r, .seed, p, h * r.range(0.95, 1.25), spread: gap, dry: 0.2, lean: lean)
                case ..<(1 - broad * 0.52): plant(&l, &r, .clover, p, min(0.32, h * 0.76) * r.range(0.55, 1.15), spread: gap * 1.7, dry: 0, lean: lean)
                case let x where x < 1 - broad * 0.27 || off < 0.6: plant(&l, &r, .herb, p, min(0.46, h * 1.0) * r.range(0.6, 1.15), spread: gap, dry: 0.05, lean: lean)
                default: plant(&l, &r, .creeper, p, h * r.range(0.70, 0.95), spread: 1, dry: 0.05, lean: (lean.way, 0.05))
                }
            }
        }
        // further off: tufts that grow wider with the distance, in rings
        var rings: [Float] = [10]
        while rings.last! < 205 { rings.append(rings.last! * (1 + (low ? 1.5 : 1) * mixf(0.021, 0.050, smooth(14, 55, rings.last!)))) }
        let far = rings, step: Float = low ? 0.018 : 0.0125
        all += sow(far.count) { j, r, l in
            var b: Float = -1.78
            while b < 1.78 {
                b += step * (0.6 + 0.8 * r.next())
                // (anywhere between its ring and the next: rings must not show as rows)
                let d = mixf(far[j], j + 1 < far.count ? far[j + 1] : far[j] * 1.05, r.next()), p = eye + V2(sinf(b), -cosf(b)) * d
                if d > FieldLand.edge(b) + 3 || r.next() > smooth(9, 15, d) || FieldLand.hull(p) < 0 { continue }
                plant(&l, &r, .rice, p, (FieldLand.tall(p) + FieldLand.rim(p)) * r.range(0.90, 1.12), spread: d * step * 1.5, dry: 0.08 * r.next(), lean: (r.next() * 2 * .pi, 0.10))
            }
        }
        var lists: [Int: [(d: Float, p: FieldPlantI)]] = [:]
        for a in all { lists[a.key, default: []].append((a.d, a.p)) }
        var sorted: [FieldPlantI] = []
        for key in lists.keys.sorted() {
            let l = lists[key]!.sorted { $0.d < $1.d }
            beds.append(Bed(kind: Kind(rawValue: key / 12)!, grade: key / 3 % 4, part: key % 3, first: sorted.count, count: l.count)); sorted += l.map(\.p)
        }
        beds.sort { $0.grade < $1.grade }                          // (the near ones hide the far ones)
        plants = gpu.buf(sorted)
    }

    /// `parts`: 0 what stands ahead, 1 to the left, 2 to the right.
    func draw(_ e: MTLRenderCommandEncoder, parts: [Int]) {
        e.setRenderPipelineState(pso)
        e.setVertexBuffer(vb, offset: 0, index: 0); e.setVertexBuffer(plants, offset: 0, index: 4)
        for b in beds where parts.contains(b.part) && b.count > 0 {
            let m = meshes[b.kind.rawValue][b.grade]
            e.drawIndexedPrimitives(type: .triangle, indexCount: m.count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: m.first * 4, instanceCount: b.count, baseVertex: m.base, baseInstance: b.first)
        }
    }

    // ------------------------------------------------------------------ the plants themselves
    private struct Grower {
        var v: [FieldPlantV] = [], i: [UInt32] = [], r = Rng(77)
        private var from = 0
        enum Shape { case blade, stalk, round, heart, oval }
        /// A leaf: it leaves its foot `up` from the upright (radians) and has bent to `down` at its tip; `wide` in metres from its middle to its edge. mat: 0 a blade, 1 seeds, 2 a stem, 3 a broad leaf.
        mutating func leaf(_ foot: V2, _ start: V3 = V3(), way: Float, long: Float, up: Float, down: Float, wide: Float, _ n: Int, mat: Float, _ shape: Shape = .blade, twist: Float = 0, curve: Float = 1.6) {
            let d = V3(cosf(way), 0, sinf(way)), own = r.next() * 0.98, base = UInt32(v.count - from), flat = V3(-d.z, 0, d.x)
            var p = start
            for k in 0...n {
                let t = Float(k) / Float(n), a = up + (down - up) * powf(t, curve)
                if k > 0 { for s in 0..<4 { let q = (Float(k - 1) + (Float(s) + 0.5) / 4) / Float(n), b = up + (down - up) * powf(q, curve); p += (V3(0, cosf(b), 0) + d * sinf(b)) * (long / Float(n) / 4) } }
                let along = V3(0, cosf(a), 0) + d * sinf(a), turn = twist * t, nrm = simd_normalize(simd_cross(flat, along)), side = flat * cosf(turn) + nrm * sinf(turn), m = nrm * cosf(turn) - flat * sinf(turn)
                let w: Float
                switch shape {
                case .blade: w = (0.50 + 0.50 * smooth(0, 0.30, t)) * powf(max(0, 1 - powf(t, 2.4)), 0.8)
                case .stalk: w = 1 - 0.4 * t
                case .round: w = powf(max(0, 1 - powf(abs(t * 2 - 1.05), 2.2)), 0.6)
                case .heart: w = t < 0.22 ? mixf(0.62, 1, t / 0.22) : powf(max(0, 1 - powf((t - 0.22) / 0.78, 1.35)), 0.95)
                case .oval: w = powf(sinf(.pi * min(1, 0.05 + 0.93 * t)), 0.85)
                }
                for s: Float in [-1, 1] { v.append(FieldPlantV(at: V4(p, t), side: V4(side * wide * w * s, s), n: V4(m, mat + own), foot: V4(foot.x, foot.y, 0, 0))) }
            }
            for k in 0..<UInt32(n) { let a = base + k * 2; i += [a, a + 1, a + 2, a + 1, a + 3, a + 2] }
        }
        mutating func grow(_ kind: Kind, _ grade: Int) {
            from = v.count
            func n(_ a: Int, _ b: Int, _ c: Int, _ d: Int? = nil) -> Int { [a, b, c, d ?? c][grade] }
            func spot(_ k: Int, _ tight: Float) -> V2 { let a = Float(k) * 2.39996 + r.next(), d = 0.62 * powf(r.next(), tight); return V2(cosf(a), sinf(a)) * d }
            switch kind {
            case .rice:
                let many = n(34, 22, 12, 10)
                for k in 0..<many {
                    // young leaves stand in the middle, old ones lean out and bend over near their tips
                    let age = (Float(k) + r.next()) / Float(many), way = Float(k) * 2.39996 + r.next(), long = mixf(1.10, 0.92, age) * r.range(0.72, 1.12)
                    leaf(spot(k, 0.7), way: way, long: long, up: 0.02 + 0.26 * age * r.next(), down: mixf(0.30, 1.55, age * r.range(0.6, 1.1)), wide: r.range(0.0062, 0.0105), n(8, 4, 3, 2), mat: 0, twist: r.range(-0.7, 0.7), curve: 2.1)
                }
            case .grass:
                for k in 0..<n(58, 30, 10, 8) {
                    let way = Float(k) * 2.4 + r.next()
                    leaf(spot(k, 0.55), way: way, long: r.range(0.65, 1.30), up: r.range(0.05, 0.65), down: r.range(1.0, 2.7), wide: r.range(0.0031, 0.0060), n(8, 4, 3, 2), mat: 0, twist: r.range(-0.6, 0.6), curve: 1.5)
                }
            case .seed:
                for k in 0..<n(12, 8, 4) { leaf(spot(k, 0.6), way: Float(k) * 2.4, long: r.range(0.6, 0.9), up: r.range(0.05, 0.4), down: r.range(0.6, 1.6), wide: 0.0042, n(7, 4, 2), mat: 0, twist: r.range(-0.6, 0.6)) }
                for k in 0..<n(3, 2, 1) {
                    // a thin stem with a loose, drooping head of small dark seeds
                    let way = Float(k) * 2.1 + r.next(), f = spot(k, 0.5), d = V3(cosf(way), 0, sinf(way)), lean: Float = 0.10 + 0.12 * r.next()
                    leaf(f, way: way, long: 0.98, up: lean, down: lean + 0.12, wide: 0.0013, n(4, 3, 2), mat: 2, .stalk)
                    let top = (V3(0, cosf(lean + 0.05), 0) + d * sinf(lean + 0.05)) * 0.97
                    for q in 0..<n(16, 9, 4) { let f2 = Float(q) / 16; leaf(f, top - (V3(0, cosf(lean), 0) + d * sinf(lean)) * 0.26 * f2, way: way + r.range(-1.3, 1.3), long: r.range(0.06, 0.12), up: r.range(0.4, 0.9), down: r.range(1.4, 2.4), wide: 0.0018, n(3, 2, 1), mat: 1, .oval) }
                }
            case .clover:
                for k in 0..<n(20, 14, 6) {
                    let f = spot(k, 0.5), way = Float(k) * 2.4 + r.next(), up = r.range(0.05, 0.5), h = r.range(0.55, 1.05), d = V3(cosf(way), 0, sinf(way)), turn = r.next() * 6.28
                    leaf(f, way: way, long: h, up: up * 0.5, down: up, wide: 0.0010, n(3, 2, 1), mat: 2, .stalk)
                    let top = (V3(0, cosf(up * 0.72), 0) + d * sinf(up * 0.72)) * h, big = r.range(0.75, 1.2)
                    for q in 0..<3 { leaf(f, top, way: turn + Float(q) * 2.094, long: 0.088 * big, up: r.range(0.75, 1.35), down: r.range(1.5, 2.2), wide: 0.0094 * big, n(5, 4, 2), mat: 3, .round) }
                }
            case .herb:
                // an upright stem with pairs of oval leaves, each pair across the one below
                for k in 0..<n(3, 2, 2) {
                    let f = spot(k, 0.6), way = Float(k) * 2.2 + r.next(), h = r.range(0.7, 1.05), lean = r.range(0.0, 0.22), d = V3(cosf(way), 0, sinf(way)), up = V3(0, cosf(lean), 0) + d * sinf(lean), turn = r.next() * 3
                    leaf(f, way: way, long: h, up: lean, down: lean, wide: 0.0018, n(2, 1, 1), mat: 2, .stalk)
                    for q in 0..<n(7, 5, 3) {
                        let t = 1 - Float(q) / 7 * 0.80, a = turn + Float(q) * 1.57, size = 0.55 + 0.45 * smooth(1, 0.6, t)
                        for s in 0..<2 { leaf(f, up * h * t, way: a + Float(s) * .pi + r.range(-0.2, 0.2), long: 0.165 * size, up: r.range(0.7, 1.2), down: r.range(1.6, 2.3), wide: 0.0125 * size, n(6, 4, 2), mat: 3, .oval) }
                    }
                }
            case .creeper:
                // it crawls over the others: a thin runner, along it hearts on short stalks (its foot is spread over 1 m, its height is the green it lies on)
                let bend = r.range(-1, 1), m = n(15, 11, 6)
                func at(_ t: Float) -> V2 { V2(-0.5 + t, 0.16 * sinf(t * 4 + bend * 3) + 0.10 * bend * t) }
                for k in 0..<m {
                    let t = (Float(k) + 0.5 * r.next()) / Float(m), f = at(t), g = at(t + 1 / Float(m)), y = 0.70 + 0.22 * sinf(t * 7 + bend), way = atan2f(g.y - f.y, g.x - f.x)
                    leaf(f, V3(0, y, 0), way: way, long: 0.17, up: 1.5, down: 1.62, wide: 0.0014, 1, mat: 2, .stalk)
                    let a = way + (k % 2 == 0 ? 1.1 : -1.1) + r.range(-0.4, 0.4), big = r.range(0.7, 1.15) * (1.1 - 0.4 * t), d = V3(cosf(a), 0, sinf(a))
                    leaf(f, V3(0, y, 0), way: a, long: 0.10, up: 0.6, down: 0.9, wide: 0.0010, 1, mat: 2, .stalk)
                    leaf(f, V3(0, y + 0.07, 0) + d * 0.07, way: a, long: 0.135 * big, up: r.range(0.8, 1.35), down: r.range(1.7, 2.4), wide: 0.0215 * big, n(7, 5, 3), mat: 3, .heart)
                }
            }
        }
    }
}
