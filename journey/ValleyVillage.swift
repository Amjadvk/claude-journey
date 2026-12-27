// The village by the river (shaders/83_valley_village.metal): where its houses stand, what they look like, its lanterns.
// The layout also goes to the painters of the ground and of the trees, which leave room for it.
import Metal
import simd

final class ValleyVillage {
    /// The layout (ValleyTown in the shaders): houses as x, z, turn, kind and length, width, wall, roof; streets from … to.
    struct Plan { var homes: [(at: V4, size: V4)] = [], ways: [V4] = [], outside = 0 }        // outside: the first of the farms
    /// how far up the valley the bridge stands
    static let bridge: Float = 1704
    private static let most = 64, mostWays = 24, lampRoom = 40
    private static let farms = [V2(529, -2509), V2(640, -1935), V2(15, -2530), V2(821, -2041), V2(-137, -4591), V2(551, -5775), V2(-40, -7330), V2(217, -7341), V2(222, -8420)]

    static func road(_ d: Float) -> Float { ValleyLand.river(d) - 118 - 34 * sinf(d * 0.0043 + 0.8) - 16 * sinf(d * 0.0117) }

    static func layout() -> Plan {
        var P = Plan()
        func r(_ i: Int, _ s: Int32) -> Float { hash2i(Int32(i) + 7000, s) }
        /// a house beside a line that runs up the valley: side −1 left of it, 1 right
        func home(_ i: Int, _ d: Float, _ line: (Float) -> Float, _ off: Float, _ side: Float) {
            let way = V2(line(d + 4) - line(d - 4), -8), turn = atan2f(way.y, way.x) + (r(i, 1) - 0.5) * 0.22 + (r(i, 2) < 0.22 ? .pi / 2 : 0) + (side > 0 ? .pi : 0)
            let n = simd_normalize(V2(-way.y, way.x)), at = V2(line(d), -d) + n * side * (off + 3 * r(i, 3))
            P.homes.append((V4(at.x, at.y, turn, 0), V4(mixf(11, 17, r(i, 4)), mixf(7.6, 9.6, r(i, 5)), r(i, 6) < 0.55 ? 6.2 : 3.6, mixf(2.8, 3.8, r(i, 7)))))
        }
        let quay = { (d: Float) in ValleyLand.river(d) - 58 }
        var i = 0
        for k in 0..<13 { let d = 1556 + Float(k) * 25; i += 1; if abs(d - bridge) > 17 { home(i, d, road, 10, 1) } }
        for k in 0..<14 { let d = 1544 + Float(k) * 25; i += 1; if abs(d - bridge) > 30 { home(i, d, road, 10, -1) } }
        for k in 0..<11 { let d = 1590 + Float(k) * 24; i += 1; if abs(d - bridge) > 20 { home(i, d, quay, 11, -1) } }
        // back gardens on the slope's side
        for k in 0..<8 { i += 1; let d = 1570 + Float(k) * 42; if abs(d - bridge) > 45 { home(i, d + 12 * r(i, 9), road, 34 + 22 * r(i, 8), -1) } }
        // over the bridge
        for (d, off) in [(Float(1686), Float(64)), (1722, 70), (1684, 92), (1728, 100), (1748, 78)] { i += 1; home(i, d, ValleyLand.river, off, 1) }
        // a few farms out in the fields, a house and a barn each (their windows and yard lanterns are what one sees of the valley at night)
        P.outside = P.homes.count
        for (k, f) in farms.enumerated() {
            let turn = 0.5 * Float(k) + 0.2, a = V2(cosf(turn), sinf(turn)), b = V2(-a.y, a.x), q = f + a * 15 + b * 9
            P.homes.append((V4(f.x, f.y, turn, 0), V4(14 + r(k, 71) * 3, 8.6, 6.2, 3.4))); P.homes.append((V4(q.x, q.y, turn + .pi / 2, 0), V4(12, 7.6, 3.6, 3.2)))
        }
        // the temple at the end of the bridge's street
        let t = V2(road(bridge) - 36, -bridge); P.homes.append((V4(t.x, t.y, .pi / 2 + 0.06, 1), V4(22, 14, 8.0, 6.0)))
        // streets: the high road is there already; the quay, and the one from the temple over the bridge
        var d: Float = 1580
        while d < 1850 { P.ways.append(V4(quay(d), -d, quay(d + 45), -(d + 45))); d += 45 }
        P.ways.append(V4(quay(1580), -1580, road(1560), -1560)); P.ways.append(V4(quay(1850), -1850, road(1880), -1880))
        d = 1540; while d < 1890 { P.ways.append(V4(road(d), -d, road(d + 50), -(d + 50))); d += 50 }
        P.ways.append(V4(t.x + 8, -bridge, ValleyLand.river(bridge) + 60, -bridge)); P.ways.append(V4(ValleyLand.river(bridge) + 60, -bridge, ValleyLand.river(bridge) + 150, -bridge - 26))
        return P
    }

    /// The layout as the shaders read it.
    static func town(_ gpu: GPU, _ P: Plan) -> MTLBuffer {
        var all = [V4](repeating: V4(), count: 1 + most * 2 + mostWays)
        all[0] = V4(Float(P.homes.count), Float(P.ways.count), bridge, Float(P.outside))
        for (i, h) in P.homes.enumerated() { all[1 + i * 2] = h.at; all[2 + i * 2] = h.size }
        for (i, w) in P.ways.enumerated() { all[1 + most * 2 + i] = w }
        return gpu.buf(all)
    }

    // ---- what a house is built of ------------------------------------------------------------------
    private struct Brick { var p = V4(), n = V4(), uv = V4() }
    private struct Mason {
        var v: [Brick] = [], idx: [UInt32] = [], home: Float = 0, own: Float = 0
        /// four corners in a row round, what it is made of, their places along and up the wall
        mutating func face(_ a: V3, _ b: V3, _ c: V3, _ d: V3, _ made: Float, _ uv: [V2], open: Float = 0.9) {
            let n = simd_normalize(simd_cross(b - a, d - a)), s = UInt32(v.count)
            for (p, q) in zip([a, b, c, d], uv) { v.append(Brick(p: V4(p, home), n: V4(n, made), uv: V4(q.x, q.y, own, open))) }
            idx += [s, s + 1, s + 2, s, s + 2, s + 3]
        }
        /// walls round a rectangle, from y0 to y1 (m)
        mutating func walls(_ x: Float, _ z: Float, _ w: Float, _ l: Float, _ y0: Float, _ y1: Float, _ made: Float, open: Float = 0.75) {
            let a = [V2(x - w / 2, z + l / 2), V2(x + w / 2, z + l / 2), V2(x + w / 2, z - l / 2), V2(x - w / 2, z - l / 2)]
            for i in 0..<4 {
                let p = a[i], q = a[(i + 1) % 4], s = simd_length(q - p)
                face(V3(p.x, y0, p.y), V3(q.x, y0, q.y), V3(q.x, y1, q.y), V3(p.x, y1, p.y), made, [V2(0, y0), V2(s, y0), V2(s, y1), V2(0, y1)], open: open)
            }
        }
        /// a roof over it with eaves that stand out; hip: how far the ridge stops short of the ends (below 0: a gable that stands over)
        mutating func roof(_ x: Float, _ z: Float, _ w: Float, _ l: Float, _ y: Float, _ rise: Float, hip: Float, made: Float = 1, eave: Float = 0.9) {
            let g = rise / (l / 2), y0 = y - eave * g, W = w / 2 + (hip < 0 ? 0.6 : eave), D = l / 2 + eave, R = w / 2 - hip, up = simd_length(V2(D, y + rise - y0))
            let c = [V3(x - W, y0, z + D), V3(x + W, y0, z + D), V3(x + W, y0, z - D), V3(x - W, y0, z - D)], r0 = V3(x - (hip < 0 ? W : R), y + rise, z), r1 = V3(x + (hip < 0 ? W : R), y + rise, z)
            face(c[0], c[1], r1, r0, made, [V2(0, 0), V2(2 * W, 0), V2(2 * W, up), V2(0, up)], open: 1)
            face(c[2], c[3], r0, r1, made, [V2(0, 0), V2(2 * W, 0), V2(2 * W, up), V2(0, up)], open: 1)
            if hip >= 0 {
                face(c[1], c[2], r1, r1, made, [V2(0, 0), V2(2 * D, 0), V2(D, up), V2(D, up)], open: 1)
                face(c[3], c[0], r0, r0, made, [V2(0, 0), V2(2 * D, 0), V2(D, up), V2(D, up)], open: 1)
            } else {
                for s in [Float(-1), 1] {                              // the gable's wall, under the roof's end
                    let q = x + s * w / 2, a = V3(q, y, z + s * l / 2), b = V3(q, y, z - s * l / 2), top = V3(q, y + rise, z)
                    face(a, b, top, top, 0, [V2(20, 6.1), V2(20.1, 6.1), V2(20.1, 6.2), V2(20, 6.2)], open: 0.7)
                }
            }
            // the shadowed edge under the eaves
            for i in 0..<(hip < 0 ? 1 : 4) { let p = c[i], q = c[(i + 1) % 4], h = V3(0, -0.32, 0); face(p + h, q + h, q, p, 5, [V2(), V2(1, 0), V2(1, 1), V2(0, 1)], open: 0.5) }
        }
    }
    private static func build(_ P: Plan) -> Mason {
        var m = Mason()
        for (i, h) in P.homes.enumerated() {
            m.home = Float(i); m.own = hash2i(Int32(i), 61)
            let L = h.size.x, W = h.size.y, wall = h.size.z, rise = h.size.w
            if h.at.w > 0.5 {                                      // the temple: a white hall on a stone step, and its tower
                let white: Float = 0.86, tiles: Float = 0.30
                m.own = white; m.walls(0, 0, L + 6, W + 6, -3, 1.2, 6)
                m.face(V3(-L / 2 - 3, 1.2, W / 2 + 3), V3(L / 2 + 3, 1.2, W / 2 + 3), V3(L / 2 + 3, 1.2, -W / 2 - 3), V3(-L / 2 - 3, 1.2, -W / 2 - 3), 6, [V2(), V2(9, 0), V2(9, 9), V2(0, 9)])
                m.walls(0, 0, L, W, 1.2, wall, 3); m.own = tiles; m.roof(0, 0, L, W, wall, 3.0, hip: 5.0, eave: 1.6)
                m.own = white; m.walls(0, 0, L * 0.5, W * 0.5, wall + 1.0, wall + 5.5, 3); m.own = tiles; m.roof(0, 0, L * 0.5, W * 0.5, wall + 5.5, 3.2, hip: 3.4, eave: 1.2)
                // the tower: white, a narrow roof round each storey, a gilded tip
                let tx = L / 2 + 9
                for (k, s) in [Float(9.2), 8.2, 7.2, 6.2, 5.2].enumerated() {
                    let y = Float(k) * 7.4; m.own = white; m.walls(tx, 0, s, s, k == 0 ? -3 : y - 0.6, y + 7.4, 3); m.own = tiles
                    m.roof(tx, 0, s, s, y + 7.4, k == 4 ? 6.4 : 1.2, hip: k == 4 ? s / 2 - 0.05 : s / 2 - 0.2 * s, eave: 0.8)
                }
                m.walls(tx, 0, 0.7, 0.7, 42, 48, 4, open: 1)
                continue
            }
            m.walls(0, 0, L, W, -2.5, wall, 0); m.roof(0, 0, L, W, wall, rise, hip: hash2i(Int32(i), 62) < 0.3 ? W * 0.32 : -1)
            if hash2i(Int32(i), 63) < 0.45 {                       // a wing or a shed at one end
                let w: Float = 5.4, l = W * 0.9, s: Float = hash2i(Int32(i), 64) < 0.5 ? -1 : 1, low = max(2.8, wall - 2.6)
                m.walls(s * (L / 2 + w / 2 - 0.2), 0.8, w, l, -2.5, low, 0); m.roof(s * (L / 2 + w / 2 - 0.2), 0.8, w, l, low, rise * 0.72, hip: -1, eave: 0.6)
            }
            m.walls(L * 0.28, 0, 1.0, 0.9, wall + rise * 0.55, wall + rise + 1.1, 6, open: 1)                        // chimney
        }
        // the bridge: three arches, a deck that rises a little to its middle, a low wall on each side. x is a share of its half length.
        m.home = Float(P.homes.count); m.own = 0.4
        let N = 72, wide: Float = 2.7
        func deck(_ x: Float) -> Float { 6.4 + 2.2 * (1 - x * x) }
        func arch(_ x: Float) -> Float { let q = abs(x * 0.86).truncatingRemainder(dividingBy: 0.5) < 0 ? 0 : (x * 0.86 + 1.5 * 0.5).truncatingRemainder(dividingBy: 0.5) / 0.5 * 2 - 1, k = abs(q) / 0.80
            return abs(x) > 0.86 || k >= 1 ? -5 : -0.4 + (deck(x) - 1.6) * sqrtf(1 - k * k) }
        for i in 0..<N {
            let a = Float(i) / Float(N) * 2 - 1, b = Float(i + 1) / Float(N) * 2 - 1, u = [V2(a, 0), V2(b, 0), V2(b, 7), V2(a, 7)]
            for s in [Float(1), -1] {
                let p = s > 0 ? a : b, q = s > 0 ? b : a
                m.face(V3(p, arch(p), s * wide), V3(q, arch(q), s * wide), V3(q, deck(q) + 1.1, s * wide), V3(p, deck(p) + 1.1, s * wide), 8, u, open: 0.75)
                m.face(V3(q, deck(q), s * (wide - 0.5)), V3(p, deck(p), s * (wide - 0.5)), V3(p, deck(p) + 1.1, s * (wide - 0.5)), V3(q, deck(q) + 1.1, s * (wide - 0.5)), 8, u, open: 0.6)
                m.face(V3(p, deck(p) + 1.1, s * wide), V3(q, deck(q) + 1.1, s * wide), V3(q, deck(q) + 1.1, s * (wide - 0.5)), V3(p, deck(p) + 1.1, s * (wide - 0.5)), 8, u, open: 1)
            }
            m.face(V3(a, deck(a), wide), V3(b, deck(b), wide), V3(b, deck(b), -wide), V3(a, deck(a), -wide), 8, u, open: 0.9)
            m.face(V3(a, arch(a), -wide), V3(b, arch(b), -wide), V3(b, arch(b), wide), V3(a, arch(a), wide), 8, u, open: 0.12)
        }
        return m
    }

    // ---- drawing it --------------------------------------------------------------------------------
    private struct Lamp { var at = V4(), col = V4() }
    private let gpu: GPU, stand, bricks, ib, square: MTLBuffer, count: Int, homes: Int, still: [Lamp]
    private let brickPSO, underPSO, lampPSO, smokePSO: MTLRenderPipelineState

    init(gpu: GPU, plan P: Plan, town: MTLBuffer, land: ValleyLand) throws {
        self.gpu = gpu
        let m = ValleyVillage.build(P)
        bricks = gpu.buf(m.v); ib = gpu.buf(m.idx); count = m.idx.count; homes = P.homes.count
        square = gpu.buf([0, 1, 2, 2, 1, 3] as [UInt16])
        stand = gpu.device.makeBuffer(length: (ValleyVillage.most + 1) * 32, options: .storageModePrivate)!
        brickPSO = try gpu.pso("valley_brick_vs", "valley_brick_fs")
        underPSO = try gpu.valleyOver("valley_under_vs", "valley_under_fs", dst: .sourceAlpha)
        lampPSO = try gpu.valleyOver("valley_lamp_vs", "valley_lamp_fs", dst: .one)
        smokePSO = try gpu.valleyOver("valley_smoke_vs", "valley_smoke_fs")

        // lanterns along the streets, at the temple, on the bridge
        let warm = V3(1.0, 0.50, 0.17); var l: [Lamp] = []
        for k in 0..<9 { let d = 1562 + Float(k) * 38; l.append(Lamp(at: V4(ValleyVillage.road(d) + (k % 2 == 0 ? 4.5 : -4.5), 3.6, -d, 0), col: V4(warm, 13))) }
        for k in 0..<5 { let d = 1604 + Float(k) * 52; l.append(Lamp(at: V4(ValleyLand.river(d) - 53, 3.4, -d, 0), col: V4(warm, 12))) }
        for x in [Float(-20), 0, 20] { l.append(Lamp(at: V4(ValleyLand.river(ValleyVillage.bridge) + x, 10.4, -ValleyVillage.bridge - 2, 1), col: V4(warm, 8))) }
        // on posts at the water's edge: 2 the near bank, 3 the far one
        for (d, side) in [(Float(1588), Float(2)), (1634, 2), (1668, 3), (1744, 2), (1790, 2), (1836, 3), (1880, 2)] { l.append(Lamp(at: V4(ValleyLand.river(d), 3.4, -d, side), col: V4(warm * 1.1, 11))) }
        for z in [Float(-7), 7] { let t = P.homes[P.homes.count - 1].at; l.append(Lamp(at: V4(t.x + 11, 3.5, t.y + z, 0), col: V4(warm * 1.1, 12))) }
        for f in ValleyVillage.farms { l.append(Lamp(at: V4(f.x + 9, 3.6, f.y + 11, 0), col: V4(warm, 11))) }
        still = l

        let c = gpu.lib.makeFunction(name: "valley_stand_cs"); let p = try gpu.device.makeComputePipelineState(function: c!), stand = stand
        gpu.once("valley village", pieces: 1) { cmd, _ in
            guard let c = cmd.makeComputeCommandEncoder() else { return }
            c.setComputePipelineState(p); c.setTexture(land.height, index: 0); c.setBuffer(town, offset: 0, index: 0); c.setBuffer(stand, offset: 0, index: 1)
            c.dispatchThreads(MTLSize(width: ValleyVillage.most + 1, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 13, height: 1, depth: 1))
            c.endEncoding()
        }
    }

    /// Shadows on the ground and the houses; the caller has bound the light of the land (sky 2, ValleyU 3, air 4, slow noise 5).
    func draw(_ e: MTLRenderCommandEncoder, _ u: inout ValleyU, land: ValleyLand) {
        e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 1); e.setVertexBuffer(stand, offset: 0, index: 2); e.setVertexBuffer(land.air, offset: 0, index: 3)
        e.setRenderPipelineState(underPSO); e.setDepthStencilState(gpu.depthRead)
        for (i, t) in ([land.height] + land.shadows + [land.noise]).enumerated() { e.setVertexTexture(t, index: i) }
        e.drawIndexedPrimitives(type: .triangle, indexCount: 6, indexType: .uint16, indexBuffer: square, indexBufferOffset: 0, instanceCount: homes)
        e.setRenderPipelineState(brickPSO); e.setDepthStencilState(gpu.depthWrite)
        e.setVertexBuffer(bricks, offset: 0, index: 0)
        for (i, t) in (land.shadows + [land.noise]).enumerated() { e.setVertexTexture(t, index: i) }
        e.drawIndexedPrimitives(type: .triangle, indexCount: count, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0)
    }

    /// Smoke and lanterns, after everything solid. dark: 0 by day … 1 when the lanterns are lit; smoke 0…1; px: how much a pixel covers at 1 m.
    func drawAir(_ e: MTLRenderCommandEncoder, _ u: inout ValleyU, land: ValleyLand, dark: Float, smoke: Float, px: Float) {
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 1); e.setVertexBuffer(land.air, offset: 0, index: 3)
        if smoke > 0.01 {
            var much = V4(smoke, Float(homes), 0, 0)
            e.setRenderPipelineState(smokePSO); e.setVertexBuffer(stand, offset: 0, index: 2); e.setVertexBytes(&much, length: 16, index: 4)
            for (i, t) in (land.shadows + [land.noise]).enumerated() { e.setVertexTexture(t, index: i) }
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 26, instanceCount: 7)
        }
        guard dark > 0.01 else { return }
        var l = still
        // a late cart on the high road, slowly up the valley, its lantern swinging; then the next one down
        let t = u.eye.w, k = (t / 520).rounded(.down), p = t / 520 - k, d = k.truncatingRemainder(dividingBy: 2) == 0 ? 1330 + 1500 * p : 2830 - 1500 * p
        l.append(Lamp(at: V4(ValleyVillage.road(d) + 0.4 * sinf(t * 1.1), 2.2, -d, 0), col: V4(V3(1.0, 0.62, 0.28) * smooth(0, 0.03, p) * smooth(1, 0.97, p), 16)))
        for i in l.indices { l[i].col *= V4(V3(repeating: smooth(0, 0.35, dark - 0.5 * hash2i(Int32(i), 9)) * (0.92 + 0.08 * sinf(t * 1.7 + Float(i) * 2.3))), 1) }
        var view = V4(px, 0, 0, 0)
        e.setRenderPipelineState(lampPSO)
        e.setVertexBytes(&l, length: l.count * MemoryLayout<Lamp>.stride, index: 2); e.setVertexBytes(&view, length: 16, index: 4); e.setVertexTexture(land.height, index: 0)
        e.drawIndexedPrimitives(type: .triangle, indexCount: 6, indexType: .uint16, indexBuffer: square, indexBufferOffset: 0, instanceCount: l.count * 3)
    }
}
