// What moves in the valley (shaders/84_valley_life.metal): kites, geese, other balloons, boats, the whale; and rain, snow, a rainbow.
import Metal
import simd

final class ValleyLife {
    private struct Bird { var at = V4(), way = V4() }
    struct Balloon { var at: V3, size: Float, kind: Float, burn: Float, turn: Float }

    private let gpu: GPU
    private let birdPSO, kitePSO, whalePSO, balloonPSO, boatPSO, wakePSO, rainPSO, bowPSO, dropPSO: MTLRenderPipelineState
    private let goose: CloudsGeese, whale: CloudsWhale
    private var fleetFrom: Int?, fleetAt: Float = 0, whaleUp: Bool?, whaleAt: Float = 0
    private let swimming: MTLTexture?

    /// what is there this frame
    private var geese: Bird?, kites: Bird?, swimmer: CloudsWhaleU?, balloons: [Balloon] = [], boats: [V4] = [], wake: [V4] = []

    init(gpu: GPU, noise: MTLTexture?) throws {
        self.gpu = gpu
        birdPSO = try gpu.pso("valley_bird_vs", "valley_bird_fs"); kitePSO = try gpu.pso("valley_kite_vs", "valley_bird_fs")
        whalePSO = try gpu.pso("valley_whale_vs", "valley_whale_fs"); balloonPSO = try gpu.pso("valley_balloon_vs", "valley_balloon_fs")
        boatPSO = try gpu.valleyOver("valley_boat_vs", "valley_boat_fs"); wakePSO = try gpu.valleyOver("valley_wake_vs", "valley_wake_fs")
        rainPSO = try gpu.valleyOver("valley_rain_vs", "valley_rain_fs"); bowPSO = try gpu.valleyOver("fsq_vs", "valley_bow_fs", dst: .one); dropPSO = try gpu.valleyOver("valley_drop_vs", "valley_drop_fs")
        goose = CloudsGeese(gpu: gpu); whale = CloudsWhale(gpu: gpu); swimming = noise
    }

    /// Where everything is at `t`; what throws a shadow on the land goes into `u`.
    func prepare(_ u: inout ValleyU, world: World, visit: Visit, flight: Flight, t: Float, night: Float) {
        let way = flight.way(), here = Flight.at(way), eye = V3(u.eye.x, u.eye.y, u.eye.z), h = world.hour, dry = 1 - smooth(0.2, 0.5, u.weather.x), base: Float = 600
        // a thin moonlit mist lies on the river all night
        u.day.y = max(u.day.y, 0.34 * smooth(0.4, 1, night))
        // geese in a long skein: up from below on the left, close past the balloon, away over the valley
        geese = nil
        if night < 0.6, let p = world.moment("clouds.birds", t: t, every: 330, lasts: 34, chance: 0.6, salt: 51) {
            let way = simd_normalize(V3(385, 50, -130))
            geese = Bird(at: V4(eye + V3(-125 + 385 * p, -40 + 50 * p + 2 * sinf(9 * p), -120 - 130 * p), t), way: V4(way, 1))
        }
        // (over the fields by the village, then over the lake, then over the river: always the ones ahead of us)
        let over = here.z > -1100 ? V3(430, 335, -1580) : here.z > -3770 ? V3(230, 380, -4250) : V3(330, 380, -6950)
        kites = night < 0.3 && h > 7.5 && h < 18 && dry > 0.5 && u.season.y < 0.5 ? Bird(at: V4(over.x, base + over.y, over.z, t), way: V4(0, 9, 0, 1)) : nil

        // one or two others are up in the mornings and evenings, when the air is still. They come down the valley from afar and leave the
        // same way (never out of a hillside: their ways were tried against the height map, with a clear view of the basket all along).
        // They fly up the valley with us, the nearer one along its bends, or it would meet the slope on the right
        balloons = []
        let up = max(smooth(6.2, 7.2, h) * smooth(10.8, 9.8, h), smooth(15.4, 16.4, h) * smooth(19.6, 18.8, h))
        if up > 0.01, visit.wet < 0.05, !visit.snowing {
            let s = t * 0.0021 + visit.r(61) * 6, away = powf(1 - up, 1.5), turnOff = smooth(0, 0.55, 1 - up)
            for k in 0..<(visit.r(62) < 0.5 ? 2 : 1) {
                let f = Float(k), a = mixf(0.30 - 0.19 * f + 0.06 * sinf(s + f * 2.1), 0.050 + 0.020 * f, turnOff), far = mixf(2450 + 1500 * f + 260 * sinf(s * 0.7 + f), 9500, away)
                let high = mixf(330 + 200 * f + 60 * sinf(s * 1.7 + f * 3), 620, away)
                let ph = (t + 11 * f).truncatingRemainder(dividingBy: 31), burn = smooth(0, 0.3, ph) * smooth(3.4, 2.4, ph)
                let near = (1 - away) * (1 - away), D = cosf(a) * far, deep = D - here.z * near; var x = sinf(a) * far, more: Float = 0
                if k == 0 { let off = x - ValleyLand.bends(D); x = ValleyLand.bends(D) + (ValleyLand.bends(deep) - ValleyLand.bends(D)) * near + off * (1 - 0.75 * min(1, 2 * way) * near); more = (110 * sinf(.pi * min(0.5, way)) + 140 * smooth(0.5, 1, way)) * near }
                else { x += (here.x - 500 * smooth(0.4, 1, way)) * near; more = 250 * smooth(0.3, 1, way) * near }
                balloons.append(Balloon(at: V3(x, base + high + more, -deep), size: 14 * smooth(0, 0.10, up), kind: 1 + (visit.r(63 + k) * 3.99).rounded(.down), burn: burn, turn: s * 3))
            }
        }
        // now and then a small fleet fills on the fields behind the wood, rises, and drifts over the valley and out of the picture on the right
        // (high enough to stand clear of the slope there all the way: the ridge takes them only beyond the picture's edge). When we have
        // flown past those fields it fills on others: before the lake, beyond it, or further on by the river, and then it goes up the valley round the next spur
        if let p = world.moment("clouds.balloon", t: t, every: 420, lasts: 110, chance: 0.55, salt: 62) {
            if abs(p - fleetAt) > 0.05 { fleetFrom = nil }
            let gone = flight.way(ago: p * 110) * ValleyLand.way, field = fleetFrom ?? (gone < 850 ? 0 : gone < 1600 ? 1 : gone < 3600 ? 2 : 3)
            fleetFrom = field; fleetAt = p          // (the same field for as long as it lasts)
            for k in 0..<8 {
                let f = Float(k), late = 0.036 * f, q = clamp01((p - late) / (1 - 0.036 * 7)), full = smooth(0, 0.10, q), climb = smooth(0.09, 0.52, q)
                if q <= 0 { continue }
                let h1 = hash2i(Int32(k), 71), h2 = hash2i(Int32(k), 72), h3 = hash2i(Int32(k), 73), u = powf(q, 1.9)
                let from = [V2(150 + 300 * h1, -(2060 + 420 * h2)), V2(-150 + 350 * h1, -(2950 + 380 * h2)), V2(480 + 380 * h1, -(6250 + 420 * h2)), V2(54 + 260 * h1, -(7200 + 330 * h2))][field]
                let to = [V2(2230 + 45 * f, -(2120 + 260 * h3)), V2(1750 + 45 * f, -(2980 + 260 * h3)), V2(-800 - 30 * f, -9100), V2(1700 + 30 * f, -9500)][field]
                let by = field < 2 ? (from + to) / 2 : field == 2 ? V2(120, -7550 - 150 * h3) : V2(250, -8300 - 150 * h3), a = from + (by - from) * u, b = by + (to - by) * u
                let at = a + (b - a) * u, ph = (t + 7.3 * f).truncatingRemainder(dividingBy: 17), burn = max(smooth(0, 0.3, ph) * smooth(3, 2, ph), smooth(0.05, 0.08, q) * smooth(0.22, 0.14, q))
                balloons.append(Balloon(at: V3(at.x, base + 6 + ([464, 680, 640, 540][field] + 190 * hash2i(Int32(k), 74)) * climb - (field == 0 ? 130 * smooth(1750, 2300, at.x) : 0), at.y), size: (13 + 3 * hash2i(Int32(k), 75)) * full, kind: Float(k % 5), burn: burn, turn: f + t * 0.03))
            }
        }

        // a boat or two under sail on the lake
        boats = (0..<2).map { k in
            let f = Float(k), a = t * (0.0034 - 0.0011 * f) + f * 2.6 + visit.r(66) * 6, d = 4650 + 640 * sinf(a)
            return V4(ValleyLand.river(d) + 60 + 210 * cosf(a * 1.7 + f), -d, cosf(a) > 0 ? 1 : -1, 1)
        }

        swimmer = nil; wake = []; u.whale = V4(); u.whaleWay = V4()
        if let p = world.moment("clouds.whale", t: t, every: 540, lasts: 60, chance: 0.5, salt: 73) {
            if abs(p - whaleAt) > 0.05 { whaleUp = nil }
            let upper = whaleUp ?? (flight.way(ago: p * 60) * ValleyLand.way > 1800), W = CloudsWhale.pose(p, upper: upper, t: t, night: night)
            whaleUp = upper; whaleAt = p
            swimmer = W.u; u.whale = V4(W.at, CloudsWhale.long); u.whaleWay = V4(W.way, 1)
            for k in 1...12 {
                let ago = Float(k) * 0.0135, q = p - ago - 0.055; if q < 0.02 { break }
                let a = CloudsWhale.path(q, upper: upper)
                wake.append(V4(a.at + V3(0, -10 + 16 * sinf(Float(k) * 2.4), 0), 46 + 11 * Float(k))); wake.append(V4(a.way, 0.26 * smooth(0, 3, Float(k)) * (1 - Float(k) / 13)))
            }
        }
        wake.reverse(); for i in stride(from: 0, to: wake.count, by: 2) { wake.swapAt(i, i + 1) }
    }

    /// The solid ones, with the land; the caller has bound its light (sky 2, ValleyU 3, air 4, noise 5).
    func draw(_ e: MTLRenderCommandEncoder, _ u: inout ValleyU, land: ValleyLand, cam: inout Cam, rig: inout LightRig, atmos: Atmosphere, balloon: (vb: MTLBuffer, ib: MTLBuffer, count: Int), lamp: Float) {
        e.setDepthStencilState(gpu.depthWrite); e.setCullMode(.none)
        e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 1)
        for (b, pso, n) in [(geese, birdPSO, 13), (kites, kitePSO, 2)] {
            guard var b = b else { continue }
            e.setRenderPipelineState(pso)
            e.setVertexBuffer(goose.vb, offset: 0, index: 0); e.setVertexBytes(&b, length: 32, index: 2); e.setFragmentBytes(&b, length: 32, index: 5)
            e.drawIndexedPrimitives(type: .triangle, indexCount: goose.count, indexType: .uint32, indexBuffer: goose.ib, indexBufferOffset: 0, instanceCount: n)
        }
        if var w = swimmer, let noise = swimming {
            e.setRenderPipelineState(whalePSO)
            e.setVertexBuffer(whale.vb, offset: 0, index: 0); e.setVertexBytes(&w, length: MemoryLayout<CloudsWhaleU>.stride, index: 2); e.setVertexBuffer(land.air, offset: 0, index: 3)
            e.setFragmentBytes(&w, length: MemoryLayout<CloudsWhaleU>.stride, index: 5)
            for (i, t) in (land.shadows + [land.noise]).enumerated() { e.setVertexTexture(t, index: i) }
            e.setFragmentTexture(noise, index: 0); atmos.bind(e)
            e.drawIndexedPrimitives(type: .triangle, indexCount: whale.count, indexType: .uint32, indexBuffer: whale.ib, indexBufferOffset: 0)
            // the fin on its other side
            e.drawIndexedPrimitives(type: .triangle, indexCount: whale.fin.count, indexType: .uint32, indexBuffer: whale.ib, indexBufferOffset: whale.fin.first * 4, instanceCount: 1, baseVertex: 0, baseInstance: 1)
        }
        guard !balloons.isEmpty else { return }
        e.setRenderPipelineState(balloonPSO)
        e.setVertexBuffer(balloon.vb, offset: 0, index: 0); e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1)
        e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 3); e.setVertexBuffer(land.air, offset: 0, index: 4)
        e.setFragmentBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1); e.setFragmentBytes(&rig, length: MemoryLayout<LightRig>.stride, index: 6)
        for b in balloons {
            var o = CloudsObjU(model: translation(b.at) * rotY(b.turn) * scaling(V3(repeating: b.size)), params: V4(max(b.burn, 0.12 * lamp), b.kind, 0, lamp))
            e.setVertexBytes(&o, length: MemoryLayout<CloudsObjU>.stride, index: 2); e.setFragmentBytes(&o, length: MemoryLayout<CloudsObjU>.stride, index: 5)
            e.drawIndexedPrimitives(type: .triangle, indexCount: balloon.count, indexType: .uint32, indexBuffer: balloon.ib, indexBufferOffset: 0)
        }
    }

    /// What one can see through, after the sky.
    func drawAir(_ e: MTLRenderCommandEncoder, _ u: inout ValleyU, land: ValleyLand, size: V2) {
        e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 1); e.setVertexBuffer(land.air, offset: 0, index: 3)
        for (i, t) in (land.shadows + [land.noise]).enumerated() { e.setVertexTexture(t, index: i) }
        e.setRenderPipelineState(boatPSO)
        e.setVertexBytes(&boats, length: boats.count * 16, index: 2)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: boats.count * 2)
        if !wake.isEmpty {
            e.setRenderPipelineState(wakePSO); e.setVertexBytes(&wake, length: wake.count * 16, index: 2)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: wake.count / 2)
        }
        if u.weather.x > 0.02 { e.setRenderPipelineState(rainPSO); e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 5) }
        if u.day.z > 0.02 {
            // it hangs in the shower 2.2 km off: before the far slopes, behind the near ones and the balloon
            func depth(_ z: Double) { e.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(size.x), height: Double(size.y), znear: z, zfar: z == 0.9 ? 1 : z)) }
            depth(0.9933); e.setRenderPipelineState(bowPSO); e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3); depth(0.9)
        }
    }

    /// Drops or flakes close to us, among the balloon's own things.
    func drawNear(_ e: MTLRenderCommandEncoder, _ u: inout ValleyU, land: ValleyLand, cam: inout Cam, sky: inout CloudsU) {
        guard u.weather.x > 0.05 || u.weather.y > 0.05 else { return }
        e.setRenderPipelineState(dropPSO); e.setDepthStencilState(gpu.depthRead)
        e.setVertexBytes(&cam, length: MemoryLayout<Cam>.stride, index: 1); e.setVertexBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 2); e.setVertexBuffer(land.air, offset: 0, index: 3)
        e.setFragmentBytes(&sky, length: MemoryLayout<CloudsU>.stride, index: 2); e.setFragmentBytes(&u, length: MemoryLayout<ValleyU>.stride, index: 3)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 420)
    }
}
