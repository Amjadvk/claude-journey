// Clawper — butterflies on your windows: they come fluttering in on a warm day, settle on the top edge of a window, open
// and close their wings, take a few steps, and are off again when the pointer comes too near.
//
// Three species: 0 a plain tiger, 1 a blue one, 2 a swallowtail. The wings are painted once (16_settle_butterfly.metal) into
// a small texture array: fore and hind wing, upper and underside of each.
import Foundation
import Metal
import simd

/// One butterfly for its shaders (struct SettleFly).
struct SettleFlyU {
    var at = V4(), right = V4(), up = V4(), ahead = V4(), wing = V4(), hind = V4()
}

final class SettleButterflies: SettleKind {
    static let name = "butterfly"
    static let needs = SettleNeeds(width: 64, height: 46, still: 20, atMost: 2, corner: 40)

    /// Dry, warm hours of the day, in the Meadow and at the pond, not in winter where there is one.
    static func wants(_ n: SettleNow) -> Float {
        guard n.place == Place.meadow || n.place == Place.pond || n.place == Place.field, n.wet < 0.05, !n.snowing, n.season.snow < 0.1 else { return 0 }
        return smooth(8, 9.5, n.hour) * (1 - smooth(16.8, 17.8, n.hour)) * (n.place == Place.meadow ? 0.9 : 0.7) * (1 - 0.7 * n.season.bare)
    }

    private let wingPSO, bodyPSO, hairPSO: MTLRenderPipelineState
    private let paint: MTLTexture
    private let wingIB, bodyIB: MTLBuffer
    private let wingCount, bodyCount: Int

    init(gpu: GPU) throws {
        wingPSO = try Settle.pso(gpu, "settle_fly_wing_vs", "settle_fly_wing_fs")
        bodyPSO = try Settle.pso(gpu, "settle_fly_body_vs", "settle_fly_body_fs")
        hairPSO = try Settle.pso(gpu, "settle_fly_hair_vs", "settle_fly_hair_fs")
        func net(_ rows: Int) -> [UInt16] {
            (0..<rows).flatMap { j in (0..<12).flatMap { i -> [UInt16] in let a = UInt16(j * 13 + i); return [a, a + 1, a + 14, a, a + 14, a + 13] } }
        }
        let w = net(12), b = net(16)
        wingIB = gpu.buf(w); bodyIB = gpu.buf(b); wingCount = w.count; bodyCount = b.count
        paint = try SettleButterflies.paintWings(gpu)
    }

    /// the one that came last: the next is of another kind and looks the other way
    private weak var last: Butterfly?
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? {
        guard let spot else { return nil }
        let b = Butterfly(at: spot, on: s, settled: settled, after: last)
        last = b
        return b
    }

    // ------------------------------------------------------------------ the wings
    /// Outlines of the right wing, seen from above: outward and ahead, half a span = 1. The last number: 1 along the outer margin.
    private static let fore: [[V3]] = [
        [V3(0, 0.05, 0), V3(0.24, 0.31, 0), V3(0.50, 0.555, 0), V3(0.74, 0.725, 0), V3(0.88, 0.775, 1), V3(0.965, 0.745, 1), V3(0.985, 0.65, 1), V3(0.945, 0.48, 1),
         V3(0.895, 0.31, 1), V3(0.835, 0.15, 1), V3(0.755, 0.025, 1), V3(0.60, -0.02, 0), V3(0.34, -0.055, 0), V3(0.12, -0.075, 0), V3(0, -0.05, 0)],
        [V3(0, 0.05, 0), V3(0.24, 0.33, 0), V3(0.48, 0.565, 0), V3(0.70, 0.705, 0), V3(0.845, 0.735, 1), V3(0.94, 0.665, 1), V3(0.955, 0.53, 1), V3(0.925, 0.365, 1),
         V3(0.875, 0.20, 1), V3(0.80, 0.055, 1), V3(0.70, -0.045, 1), V3(0.54, -0.075, 0), V3(0.32, -0.085, 0), V3(0.12, -0.085, 0), V3(0, -0.05, 0)],
        [V3(0, 0.05, 0), V3(0.22, 0.32, 0), V3(0.46, 0.58, 0), V3(0.70, 0.77, 0), V3(0.86, 0.845, 1), V3(0.955, 0.82, 1), V3(0.965, 0.71, 1), V3(0.91, 0.53, 1),
         V3(0.845, 0.35, 1), V3(0.78, 0.19, 1), V3(0.70, 0.065, 1), V3(0.55, 0.01, 0), V3(0.32, -0.035, 0), V3(0.12, -0.065, 0), V3(0, -0.05, 0)],
    ]
    private static let hind: [[V3]] = [
        [V3(0, 0.10, 0), V3(0.20, 0.165, 0), V3(0.42, 0.165, 0), V3(0.59, 0.105, 1), V3(0.70, -0.03, 1), V3(0.735, -0.20, 1), V3(0.69, -0.385, 1), V3(0.585, -0.535, 1),
         V3(0.44, -0.635, 1), V3(0.29, -0.655, 1), V3(0.165, -0.575, 1), V3(0.085, -0.39, 0), V3(0.02, -0.17, 0), V3(0, -0.06, 0)],
        [V3(0, 0.10, 0), V3(0.20, 0.17, 0), V3(0.42, 0.17, 0), V3(0.61, 0.10, 1), V3(0.735, -0.05, 1), V3(0.765, -0.24, 1), V3(0.71, -0.43, 1), V3(0.60, -0.585, 1),
         V3(0.45, -0.69, 1), V3(0.29, -0.715, 1), V3(0.16, -0.63, 1), V3(0.08, -0.42, 0), V3(0.02, -0.18, 0), V3(0, -0.06, 0)],
        [V3(0, 0.10, 0), V3(0.18, 0.165, 0), V3(0.38, 0.15, 0), V3(0.545, 0.07, 1), V3(0.65, -0.08, 1), V3(0.685, -0.26, 1), V3(0.645, -0.43, 1), V3(0.555, -0.565, 1),
         V3(0.475, -0.665, 1), V3(0.455, -0.79, 1), V3(0.475, -0.93, 1), V3(0.435, -1.005, 1), V3(0.375, -0.96, 1), V3(0.360, -0.81, 1), V3(0.335, -0.70, 1),
         V3(0.24, -0.675, 1), V3(0.135, -0.64, 1), V3(0.075, -0.44, 0), V3(0.02, -0.19, 0), V3(0, -0.06, 0)],
    ]
    static let box = [V4(-0.03, -0.32, 1.09, 1.27), V4(-0.03, -1.06, 1.00, 1.34)]
    private struct Paint {
        var box = V4(), look = V4(), cell = V4()
        var rim = [V4](repeating: V4(), count: 96), vein = [V4](repeating: V4(), count: 10)
        var data: [V4] { [box, look, cell] + rim + vein }
    }
    /// A smooth closed line through the points, with small waves along the outer margin.
    private static func outline(_ p: [V3], waves: Float) -> [V4] {
        let n = p.count, count = 96
        func at(_ u: Float) -> V3 {
            let i = Int(u), f = u - Float(i), a = p[(i + n - 1) % n], b = p[i % n], c = p[(i + 1) % n], d = p[(i + 2) % n]
            let x0 = 2 * b, x1 = c - a, x2 = 2 * a - 5 * b + 4 * c - d, x3 = 3 * b - a - 3 * c + d
            var r = (x0 + x1 * f + x2 * (f * f) + x3 * (f * f * f)) * 0.5
            r.z = b.z > 0.5 && c.z > 0.5 ? 1 : (b.z > 0.5 && f < 0.02) || (c.z > 0.5 && f > 0.98) ? 1 : 0
            return r
        }
        return (0..<count).map { k in
            let u = Float(k) / Float(count) * Float(n), q = at(u)
            let t = at(min(u + 0.05, Float(n) - 0.001)) - at(max(u - 0.05, 0)), o = simd_normalize(V2(t.y, -t.x) + V2(1e-5, 0))
            let w = q.z > 0.5 ? waves * cosf(u * 2 * .pi) : 0
            return V4(q.x - o.x * w, q.y - o.y * w, q.z, 0)
        }
    }
    private static func paintWings(_ gpu: GPU) throws -> MTLTexture {
        guard let f = gpu.lib.makeFunction(name: "settle_fly_paint") else { throw JourneyError(description: "missing shader settle_fly_paint") }
        let pso = try gpu.device.makeComputePipelineState(function: f), side = 256
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: side, height: side, mipmapped: true)
        d.textureType = .type2DArray; d.arrayLength = 12; d.usage = [.shaderRead, .shaderWrite]; d.storageMode = .private
        guard let t = gpu.device.makeTexture(descriptor: d) else { throw JourneyError(description: "no room for wings") }
        gpu.once("butterfly wings", pieces: 13) { cmd, k in
            if k == 12 { let b = cmd.makeBlitCommandEncoder()!; b.generateMipmaps(for: t); b.endEncoding(); return }
            let species = k / 4, isHind = k / 2 % 2 == 1
            var p = Paint()
            p.box = box[isHind ? 1 : 0]
            let rim = outline(isHind ? hind[species] : fore[species], waves: species == 0 ? 0.004 : 0.008)
            p.rim = rim
            // the veins spread from the end of a long cell in the middle to the outer margin
            let cell = isHind ? V2(0.33, -0.16) : V2(0.50, 0.33), out = rim.filter { $0.z > 0.5 }, n = isHind ? 7 : 8
            for i in 0..<n {
                let u = (Float(i) + 0.35) / (Float(n) - 0.3), m = out[min(out.count - 1, Int(u * Float(out.count)))], q = V2(m.x, m.y)
                // (each one bends round the cell, on its own side of it)
                let k = Float(i) / Float(n - 1) * 2 - 1, across = simd_normalize(V2(-cell.y, cell.x))
                let b = cell * 0.86 - across * (k * 0.125) + (q - cell) * 0.12
                p.vein[i] = V4(q.x, q.y, b.x, b.y)
            }
            p.look = V4(Float(species), isHind ? 1 : 0, Float(k % 2), Float(rim.count))
            p.cell = V4(cell.x, cell.y, Float(n), 0)
            let e = cmd.makeComputeCommandEncoder()!, data = p.data
            e.setComputePipelineState(pso); e.setTexture(t, index: 0)
            e.setBytes(data, length: MemoryLayout<V4>.stride * data.count, index: 0)
            GPU.slice(e, from: SIMD3(0, 0, 0), MTLSize(width: side, height: side, depth: 1))
            e.endEncoding()
        }
        return t
    }

    // ------------------------------------------------------------------ drawing
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) {
        for case let g as Butterfly in guests { g.shade(on: s) }
        s.drawContacts(e)
        for case let g as Butterfly in guests {
            var u = g.look(on: s)
            e.setVertexBytes(&u, length: MemoryLayout<SettleFlyU>.stride, index: 3)
            e.setFragmentTexture(paint, index: 0)
            // the wing further away, the body, the nearer wing; legs under all of it
            hairs(e, g.legs(u))
            let near: Float = u.right.z > 0 ? 1 : -1
            wings(e, -near, u, g)
            e.setRenderPipelineState(bodyPSO)
            e.drawIndexedPrimitives(type: .triangle, indexCount: bodyCount, indexType: .uint16, indexBuffer: bodyIB, indexBufferOffset: 0)
            hairs(e, g.feelers(u))
            wings(e, near, u, g)
        }
    }
    private func hairs(_ e: MTLRenderCommandEncoder, _ h: [V4]) {
        e.setRenderPipelineState(hairPSO)
        e.setVertexBytes(h, length: MemoryLayout<V4>.stride * h.count, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: h.count / 2)
    }
    /// Beating wings are drawn a few times over the way they turn while one picture is taken, each one thinner, as an eye or a
    /// camera sees them.
    private func wings(_ e: MTLRenderCommandEncoder, _ side: Float, _ u: SettleFlyU, _ g: Butterfly) {
        let whirr = g.whirr
        let rim = g.rim(u, side)
        if !rim.isEmpty { hairs(e, rim) }
        e.setRenderPipelineState(wingPSO)
        // from the back the fore wing lies over the hind wing, from below it is the other way round
        let a = side < 0 ? u.wing.x : u.wing.y
        let back = side * -sinf(a) * u.right.z + cosf(a) * u.up.z > 0
        let n = abs(whirr) > 0.05 ? 4 : 1
        for h in back ? [Float(1), 0] : [Float(0), 1] {
            for k in 0..<n {
                let blur = smooth(0.05, 0.25, abs(whirr))
                var p = V4(side, h, n > 1 ? (Float(k) / Float(n - 1) - 0.5) * whirr : 0, n > 1 ? mixf(1, 0.46, blur) : 1)
                e.setVertexBytes(&p, length: MemoryLayout<V4>.stride, index: 4)
                e.drawIndexedPrimitives(type: .triangle, indexCount: wingCount, indexType: .uint16, indexBuffer: wingIB, indexBufferOffset: 0)
            }
        }
    }
}

// ------------------------------------------------------------------ one butterfly's life
private final class Butterfly: SettleGuest {
    private enum Mode { case coming, sitting, going }
    private var mode = Mode.coming
    let species: Int
    private let span: Float                            // half its wing span (points)
    private var spot: SettleSpot

    /// something with a little weight, pulled toward where it should be
    private struct Spring {
        var x: Float = 0, v: Float = 0
        mutating func go(_ to: Float, _ hz: Float, _ damp: Float, _ dt: Float) {
            let w = 2 * Float.pi * hz
            v += (w * w * (to - x) - 2 * damp * w * v) * dt; x += v * dt
        }
    }
    private var p = V3(), v = V3()                       // the middle of its chest
    private var yaw = Spring(), pitch = Spring(), roll = Spring(), rest = Spring(), sweep = Spring()
    /// wing beats: where in the beat, how wide, how fast (a second)
    private var phase: Float = 0, beat: Float = 0, wide: Float = 1, rate: Float = 10, glide: Float = 0
    /// how far a wing turns while one picture is taken (radians)
    private(set) var whirr: Float = 0
    private var t: Float = 0, own: Float

    private var stay: Float = 120
    private(set) var side: Float = 1                     // which way it looks: -1 left, 1 right
    private var route: [V3] = [], bold: Float = 1          // where it flies next, and how fast
    private var fright: V2?                              // what startled it, if not the pointer

    init(at s: SettleSpot, on w: Settle, settled: Bool, after other: Butterfly?) {
        spot = s
        species = knobs.int("GUEST_LOOK") ?? other.map { ($0.species + (w.roll() < 0.5 ? 1 : 2)) % 3 } ?? min(2, Int(w.roll() * 3))
        span = 23 * w.roll(0.93, 1.05) * (species == 1 ? 0.92 : 1)
        own = w.roll() * 100
        side = other.map { -$0.side } ?? (w.roll() < 0.5 ? -1 : 1)
        stay = w.roll(80, 240)
        rest.x = 0.5; pitch.x = 0.6
        let e = seatAt(w) ?? V3(w.size.x * 0.5, w.size.y * 0.5, 0)
        if settled {
            mode = .sitting; p = e; yaw.x = side * 0.7; hold = 1; beat = 0
            for i in feet.indices { feet[i] = Foot(x: ideal(i, w)) }
            plan(w)
        } else {
            // in from the side it is nearer to, some way up, over the scene
            let from: Float = e.x < w.size.x * w.roll(0.4, 0.6) ? -1 : 1
            p = V3(from < 0 ? -40 : w.size.x + 40, min(w.size.y * 0.94, e.y + w.roll(90, 480)), -260)
            v = V3(-from * 200, 0, 60); yaw.x = -from * 1.2
            beat = 1
        }
    }

    // ---- where it sits ----------------------------------------------------------------------------
    var seat: SettleSeat? { mode == .going ? nil : SettleSeat(window: spot.window, x: spot.x, width: SettleButterflies.needs.width) }
    var quick: Bool { mode != .sitting }
    private func edge(_ s: Settle) -> V2? { s.window(spot.window).map { V2($0.left + spot.x, $0.top) } }
    private var tall: Float { span * 0.39 }
    private func seatAt(_ s: Settle) -> V3? { edge(s).map { V3($0.x, $0.y + tall, 0) } }

    // ---- what it does while it sits ----------------------------------------------------------------
    /// open: basking, wings spread; shut: closed over its back; slow: opening and closing; walk: a few steps, or a turn.
    private enum Act { case open, shut, slow, walk }
    private var act = Act.open, actT: Float = 0, actLen: Float = 5, target: Float = 0.3, wary: Float = 0, to: Float = 0, turn: Float = 0.7, swing: Float = 3
    private func plan(_ s: Settle) {
        actT = 0
        let r = s.roll()
        switch act {
        case .open: act = r < 0.55 ? .slow : r < 0.8 ? .shut : .walk
        case .slow: act = r < 0.45 ? .open : r < 0.8 ? .shut : .walk
        case .shut: act = r < 0.5 ? .slow : r < 0.8 ? .open : .walk
        case .walk: act = r < 0.6 ? .slow : .open
        }
        if let a = knobs["GUEST_ACT"] { act = a == "open" ? .open : a == "shut" ? .shut : a == "walk" ? .walk : .slow }
        switch act {
        case .open: actLen = s.roll(5, 14); target = s.roll(0.18, 0.45)
        case .shut: actLen = s.roll(5, 16); target = s.roll(1.38, 1.47)
        case .slow: actLen = s.roll(9, 24); swing = s.roll(2.6, 4.6)
        case .walk:
            actLen = s.roll(1.2, 3); target = s.roll(0.9, 1.35)
            if s.roll() < 0.4 { side = -side }
            to = max(-spot.free * 0.3, min(spot.free * 0.3, s.roll(-26, 26)))
        }
        turn = side * (act == .open ? s.roll(0.35, 0.75) : s.roll(0.72, 1.05))
    }

    private struct Foot { var x: Float = 0, from: Float = 0, to: Float = 0, step: Float = 1 }
    private var feet = [Foot](repeating: Foot(), count: 6), hold: Float = 0          // hold: how firmly the feet are on the edge
    /// where a foot would like to stand (points from the window's left end): front, middle and hind pair, left and right
    private func ideal(_ i: Int, _ s: Settle) -> Float {
        let left = s.window(spot.window)?.left ?? 0
        let along: Float = [0.42, species == 2 ? 0.08 : 0.26, -0.32][i / 2], out: Float = (i % 2 == 0 ? -1 : 1) * [0.12, 0.26, 0.20][i / 2]
        return p.x - left + span * (along * sinf(yaw.x) + out * cosf(yaw.x))
    }

    // ---- each moment --------------------------------------------------------------------------------
    func step(_ dt: Float, on s: Settle) -> Bool {
        t += dt
        let before = angle
        switch mode {
        case .coming: fly(dt, s); if mode == .coming { land(dt, s) }
        case .sitting: sit(dt, s)
        case .going:
            fly(dt, s)
            bold += (1.1 - bold) * min(1, dt * 0.6)                     // (the fright wears off)
            if p.x < -60 || p.x > s.size.x + 60 || p.y > s.size.y + 60 || p.y < -60 { return false }
        }
        // the beat of the wings: a burst, a short glide, another burst
        let flying: Float = mode == .sitting ? 0 : 1
        beat += (flying - beat) * (1 - expf(-dt * (flying > beat ? 30 : 7)))
        phase += rate * dt * 2 * .pi
        if phase > 1000 * .pi { phase -= 1000 * .pi }
        whirr = (angle - before) / dt * 0.011
        return true
    }
    /// the wings' angle: what they do at rest, or the beat
    private var angle: Float { angle(at: phase) }
    private func angle(at f: Float) -> Float { mixf(rest.x, 0.42 + glide * 0.10 + wide * (1 - glide * 0.93) * sinf(f), ease(beat)) }

    private func fly(_ dt: Float, _ s: Settle) {
        guard let goal = route.first ?? approach(s) else { leave(.startled, on: s); return }
        let d = goal - p, far = simd_length(d), last = mode == .coming && route.isEmpty
        if !last, far < 90 { route.removeFirst(); if route.isEmpty, mode == .going { route = [p + simd_normalize(v + V3(0, 1, 0)) * 600] }; return }
        // it never flies straight: it tumbles along, less and less as it comes near its place
        let loose = last ? smooth(15, 260, far) : 1, cruise = 270 * bold
        let pace = last ? min(cruise, 16 + far * 1.35) : cruise
        let n = V3(0.45 * (vnoise(t * 0.7, own) - 0.5) + 1.1 * (vnoise(t * 2.3, own + 7) - 0.5), 0.45 * (vnoise(t * 0.8, own + 20) - 0.5) + 1.3 * (vnoise(t * 2.7, own + 27) - 0.5), vnoise(t * 0.5, own + 40) - 0.5)
        let air = s.air(at: V2(p.x, p.y))
        var want = d / max(far, 0.1) * pace + n * V3(380, 520, 200) * loose * min(1.2, bold) + V3(air.x, air.y, 0) * 0.5 * loose
        if last, let e = seatAt(s) { want.y += max(0, e.y + min(150, abs(e.x - p.x) * 0.45) - p.y) * 3.5 }      // (it keeps above the edge it is heading for)
        // short glides on open wings, never while it lands or flees
        let g = smooth(0.62, 0.72, vnoise(t * 1.15, own + 60)) * (last ? smooth(120, 300, far) : 1) * (bold > 1.2 ? 0 : 1)
        glide += (g - glide) * min(1, dt * 14)
        v += (want - V3(0, 90 * glide, 0) - v) * (1 - expf(-dt * (last ? mixf(7, 3, loose) : 3)))
        // (and beats harder before it would dip behind the window)
        if last, let e = seatAt(s) { v.y += max(0, e.y + min(34, abs(e.x - p.x) * 0.8) - p.y) * 70 * dt }
        p += v * dt
        rate += ((bold > 1.2 ? 12.5 : 9.5) + 1.5 * (n.y) - rate) * min(1, dt * 3)
        wide += ((last ? mixf(0.62, 0.92, loose) : 0.95) - wide) * min(1, dt * 5)
        // it heads where it goes, its back a little toward us
        let ahead = atan2f(v.x, max(70, abs(v.x) * 0.35 - v.z * 0.4)), y = last ? mixf(side * 0.75, ahead, smooth(20, 150, far)) : ahead
        let turned = yaw.v
        yaw.go(y, 1.7, 0.85, dt)
        pitch.go(last ? mixf(0.78, 0.55, loose) : 0.50 + max(-0.25, min(0.35, v.y * 0.0012)), 2.2, 0.8, dt)
        roll.go(max(-0.5, min(0.5, turned * 0.16 + n.x * 0.35 * loose)), 2.4, 0.7, dt)
        rest.x += (0.7 - rest.x) * min(1, dt * 4); rest.v = 0
        sweep.go(-0.06, 2, 1, dt)
        hold += ((last && far < 14 ? 0.35 : 0) - hold) * min(1, dt * 9)
    }
    /// down to its place from above, never through the window
    private func approach(_ s: Settle) -> V3? { seatAt(s).map { let x = abs($0.x - p.x); return $0 + V3(0, min(70, x * 0.42) + (x > 6 ? 5 : 0), 0) } }
    private func land(_ dt: Float, _ s: Settle) {
        guard let e = seatAt(s), let w = s.window(spot.window) else { return }
        if w.moving > 0.05 { leave(.startled, on: s); return }
        if route.isEmpty, simd_length(e - p) < 2.2 {
            mode = .sitting; act = .open; plan(s); act = .slow; actT = 0; swing = 1.1; actLen = 3.2
            for i in feet.indices { feet[i] = Foot(x: ideal(i, s)) }
        }
    }

    private func sit(_ dt: Float, _ s: Settle) {
        guard let w = s.window(spot.window), let e = seatAt(s) else { leave(.startled, on: s); return }
        actT += dt; stay -= dt
        hold += (1 - hold) * (1 - expf(-dt * 22))
        // a hand coming near: wings up at first, then it is gone
        let q = s.pointer - V2(p.x, p.y + 8), near = simd_length(q), fast = simd_length(s.pointerVel)
        wary += ((near < 210 && fast > 40 ? 1 : 0) - wary) * min(1, dt * (near < 210 ? 7 : 0.6))
        if (near < 62 && fast > 15) || (near < 135 && fast > 260) || w.moving > 0.12 { leave(.startled, on: s); return }
        if let r = s.rushing, simd_distance(r, V2(p.x, p.y)) < 240 { fright = r; leave(.startled, on: s); return }
        if stay < 0 { leave(.travel, on: s); return }
        if actT > actLen { plan(s) }
        let air = s.air(at: V2(p.x, p.y)), sway = air.x * 0.0016 * (0.5 + vnoise(t * 2.2, own))
        // the wings
        var a = target, hz: Float = 0.55
        if act == .slow {
            // each time a little different, with a rest at either end
            let k = (actT / swing).rounded(.down), u = actT / swing - k, h = hash2i(Int32(k), Int32(own)), c = 0.5 - 0.5 * cosf(u * 2 * .pi)
            a = mixf(1.40 - 0.25 * h, 0.40 + 0.20 * hash2i(Int32(k), Int32(own) + 5), smooth(0.08, 0.92, c)); hz = swing < 2 ? 2.4 : 1.1
        }
        if wary > 0.5 { a = 1.45; hz = 1.8 }
        rest.go(a + 0.02 * sinf(t * 1.3 + own) + (a < 1.2 ? sway * 0.8 : 0), hz, 0.92, dt)
        sweep.go(rest.x > 1.0 ? 0.20 : 0.04, 0.6, 1, dt)
        // a few steps along the edge
        if act == .walk {
            let go = max(-15 * dt, min(15 * dt, to)); to -= go; spot.x += go
        }
        // the body hangs in its legs: it sinks and swings back when it lands, and leans with the air
        p.z += (0 - p.z) * min(1, dt * 4)
        let k = 2 * Float.pi * 3.4, breath = 0.18 * sinf(t * 1.7 + own)
        v.x += (k * k * (e.x - p.x) - 2 * 0.42 * k * (v.x - w.vel.x)) * dt; v.y += (k * k * (e.y + breath - p.y) - 2 * 0.38 * k * (v.y - w.vel.y)) * dt; v.z = 0
        p.x += v.x * dt; p.y += v.y * dt
        yaw.go(turn, 0.45, 1, dt)
        pitch.go(0.62 + 0.10 * (1 - min(1, rest.x)), 0.7, 0.8, dt); roll.go(sway * 1.4, 1.6, 0.35, dt)
        // feet stay where they are until the body has moved on; then one after the other takes a step
        for i in feet.indices {
            let want = ideal(i, s), other = feet[(i + 2) % 6].step < 1 || feet[i ^ 1].step < 1
            if feet[i].step >= 1 { if abs(want - feet[i].x) > 1.3, !other { feet[i].from = feet[i].x; feet[i].to = want + (want - feet[i].x) * 0.5; feet[i].step = 0 } } else {
                feet[i].step = min(1, feet[i].step + dt * 9); feet[i].x = mixf(feet[i].from, feet[i].to, ease(feet[i].step))
            }
        }
    }

    func leave(_ why: SettleWhy, on s: Settle) {
        guard mode != .going else { return }
        let from = fright ?? s.pointer, q = V2(p.x, p.y) - from, scared = why == .startled, away: Float
        fright = nil
        if scared { away = q.x > 0 ? 1 : -1 } else { away = p.x < s.size.x * 0.5 ? -1 : 1 }
        bold = scared ? 1.55 : 1.05
        if mode == .sitting {
            // it throws itself off the edge with one hard beat
            v = V3(away * (scared ? 230 : 70), scared ? 430 : 190, -40); phase = 1.45; beat = 0.9; wide = 1.05
        }
        let up = V3(p.x + away * s.roll(120, 260), min(s.size.y * 0.97, p.y + s.roll(170, 300)), -120)
        // sometimes it only looks for another place, well away from what frightened it
        if scared, s.roll() < 0.35, let n = s.spot(for: SettleButterflies.needs, notNear: from) {
            spot = n; mode = .coming; route = [up]; bold = 1.25; side = s.roll() < 0.5 ? -1 : 1; stay = s.roll(60, 160)
            return
        }
        mode = .going
        let out = away < 0 ? -90 : s.size.x + 90
        route = [up, V3(out, min(s.size.y * 1.02, p.y + s.roll(120, 520)), -420)]
    }

    // ------------------------------------------------------------------ as it is drawn
    /// Contact shadows under its feet.
    func shade(on s: Settle) {
        guard hold > 0.3, let e = edge(s) else { return }
        s.contact(at: V2(p.x, e.y), width: span * 0.62, dark: 0.30 * smooth(0.3, 1, hold))
    }
    func look(on s: Settle) -> SettleFlyU {
        let y = yaw.x, x = pitch.x, front = V3(sinf(y), 0, -cosf(y))
        let ahead = front * cosf(x) + V3(0, sinf(x), 0), up0 = V3(0, cosf(x), 0) - front * sinf(x), right0 = simd_cross(ahead, up0)
        let c = cosf(roll.x), n = sinf(roll.x), right = right0 * c - up0 * n, up = up0 * c + right0 * n
        // each beat lifts the body a little
        let bob = -span * 0.13 * cosf(phase - 0.5) * ease(beat) * wide * (1 - glide), scale = 900 / (900 - p.z)
        edgeLeft = s.window(spot.window)?.left ?? edgeLeft
        let a = angle, late = (angle(at: phase - 0.5) - a) * 0.8, k = s.zoom, e = edge(s)?.y ?? -999
        let floor = mode == .sitting || hold > 0.05 ? e : -999
        // (closer up for a test: about its place on the edge)
        let q = k == 1 ? V3(p.x, p.y + bob, p.z) : V3(p.x, (floor > 0 ? floor : p.y) + (p.y + bob - (floor > 0 ? floor : p.y)) * k, p.z)
        let trail = -whirr * 1.6
        return SettleFlyU(at: V4(q, span * scale * k), right: V4(right, Float(species)), up: V4(up, floor), ahead: V4(ahead, 1),
                          wing: V4(a + roll.x * 0.1, a - roll.x * 0.1, trail, sweep.x), hind: V4(a + late * 0.5 - 0.02, a + late * 0.5 - 0.02, trail * 0.7, -0.02))
    }

    private func on(_ u: SettleFlyU, _ q: V3) -> V3 { V3(u.at.x, u.at.y, u.at.z) + (V3(u.right.x, u.right.y, u.right.z) * q.x + V3(u.up.x, u.up.y, u.up.z) * q.y + V3(u.ahead.x, u.ahead.y, u.ahead.z) * q.z) * u.at.w }
    /// Its legs as pairs of points with a thickness: folded under it in the air, on the edge when it sits. (The first two kinds
    /// keep their front pair tucked away and stand on four, as their real family does.)
    func legs(_ u: SettleFlyU) -> [V4] {
        var out: [V4] = []
        let k = u.at.w / span
        for i in (species == 2 ? 0 : 2)..<6 {
            let s: Float = i % 2 == 0 ? -1 : 1, z: Float = [0.13, 0.03, -0.05][i / 2]
            let hip = on(u, V3(s * 0.045, -0.055, z)), tucked = on(u, V3(s * 0.10, -0.26, z - 0.10))
            var foot = tucked
            if u.up.w > 0 {
                let f = feet[i], x = u.at.x + (edgeLeft + f.x - p.x) * k
                foot = simd_mix(tucked, V3(x, u.up.w - 0.5 + sinf(.pi * min(1, f.step)) * 1.5 * k, 1), V3(repeating: smooth(0.3, 1, hold)))
            }
            let knee = (hip + foot) * 0.5 + V3((foot.x - hip.x) * 0.22, 0.13 * u.at.w * (0.3 + 0.7 * hold), 0)
            out += [V4(hip, 0.62 * k), V4(knee, 0.50 * k), V4(knee, 0.46 * k), V4(foot, 0.36 * k)]
        }
        return out
    }
    private var edgeLeft: Float = 0                      // the left end of its window
    /// The stiff front edge of a fore wing: all there is to see of the wing when it is turned edge-on to us.
    func rim(_ u: SettleFlyU, _ side: Float) -> [V4] {
        let a = side < 0 ? u.wing.x : u.wing.y, n = V3(u.right.x, u.right.y, u.right.z) * (-side * sinf(a)) + V3(u.up.x, u.up.y, u.up.z) * cosf(a)
        let k = 0.75 * u.at.w / span * smooth(0.34, 0.12, abs(n.z)) * (1 - smooth(0.05, 0.2, abs(whirr)))
        guard k > 0.02 else { return [] }
        let c = cosf(u.wing.w), s = sinf(u.wing.w)
        let q = [V2(0.02, 0.05), V2(0.26, 0.31), V2(0.52, 0.55), V2(0.78, 0.71), V2(0.94, 0.68)].map { p -> V3 in
            let x = p.x * c + p.y * s, z = p.y * c - p.x * s, b = a + u.wing.z * x * 0.6, w = z - 0.2 * x
            return on(u, V3(side * (0.045 + x * cosf(b)), 0.035 + x * sinf(b) + 0.35 * x * (0.16 - w * w), 0.03 + z))
        }
        return (0..<4).flatMap { [V4(q[$0], k), V4(q[$0 + 1], k * ($0 == 3 ? 0.6 : 1))] }
    }
    /// Two feelers with a small club at the end, a little curved, never quite still.
    func feelers(_ u: SettleFlyU) -> [V4] {
        var out: [V4] = []
        let k = u.at.w / span
        for s in [Float(-1), 1] {
            let stir = 0.03 * sinf(t * 1.9 + s + own) + 0.02 * sinf(t * 5.3 + s * 2) * (0.3 + wary), rise = 0.16 + 0.10 * wary
            let a = V3(s * 0.025, 0.035, 0.285), b = V3(s * (0.10 + stir * 0.5), 0.035 + rise * 0.55, 0.46), c = V3(s * (0.19 + stir), 0.035 + rise + stir, 0.62), d = V3(s * (0.215 + stir), 0.035 + rise * 1.08 + stir, 0.665)
            let q = [a, b, c, d].map { on(u, $0) }
            out += [V4(q[0], 0.46 * k), V4(q[1], 0.42 * k), V4(q[1], 0.42 * k), V4(q[2], 0.40 * k), V4(q[2], 1.05 * k), V4(q[3], 1.05 * k)]
        }
        return out
    }
}
