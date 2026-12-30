// Clawper — fireflies on your windows: on a dry night a few of them come drifting in, one after another, and sit in a loose
// row along the top edge. Their lamps breathe, each at its own pace; sitting together they slowly fall into step, as real ones do.
// The pointer coming near makes the nearest lift off; the others notice; when it is quiet again they come back down.
//
// The whole row is one guest. A beetle's own measures are points: x ahead, y up from its feet, z to its right (16_settle_firefly.metal).
import Foundation
import Metal
import simd

/// One beetle for its shaders (struct SettleGlow).
struct SettleGlowU { var at = V4(), way = V4(), light = V4(), more = V4() }

final class SettleFireflies: SettleKind {
    static let name = "firefly"
    static let needs = SettleNeeds(width: 270, height: 44, still: 40, atMost: 1, corner: 34)

    /// Dry nights at the Meadow, the shore and the pond, not where it is winter.
    static func wants(_ n: SettleNow) -> Float {
        guard n.place == Place.meadow || n.place == Place.shore || n.place == Place.pond || n.place == Place.field, n.wet < 0.05, !n.snowing, n.season.snow < 0.1 else { return 0 }
        return smooth(0.55, 0.9, n.night) * (n.place == Place.pond ? 0.9 : 0.75) * (1 - 0.8 * n.season.bare)
    }

    private let bodyPSO, hairPSO: MTLRenderPipelineState
    init(gpu: GPU) throws {
        bodyPSO = try Settle.pso(gpu, "settle_glow_vs", "settle_glow_fs")
        hairPSO = try Settle.pso(gpu, "settle_glow_hair_vs", "settle_glow_hair_fs")
    }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { spot.map { Row(at: $0, on: s, settled: settled) } }

    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) {
        for case let g as Row in guests {
            let u = g.uniforms(on: s), hair = g.hairs(u)
            guard !u.isEmpty else { continue }
            s.drawContacts(e)
            if !hair.isEmpty {
                e.setRenderPipelineState(hairPSO)
                e.setVertexBytes(hair, length: MemoryLayout<V4>.stride * hair.count, index: 0)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: hair.count / 2)
            }
            e.setRenderPipelineState(bodyPSO)
            e.setVertexBytes(u, length: MemoryLayout<SettleGlowU>.stride * u.count, index: 3)
            e.setFragmentBytes(u, length: MemoryLayout<SettleGlowU>.stride * u.count, index: 3)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: u.count)
        }
    }
}

// ------------------------------------------------------------------ a row of them
private final class Row: SettleGuest {
    private struct Beetle {
        enum Mode { case waiting, coming, sitting, up, going, gone }
        var mode = Mode.waiting, wait: Float = 0
        var p = V3(), v = V3()                         // its feet
        var x: Float = 0                               // its place, points from the window's left end
        var yaw: Float = 1.2, face: Float = 1.2, pitch: Float = 0, open: Float = 0, show: Float = 0
        var own: Float = 0, size: Float = 1
        var breath: Float = 0, pace: Float = 0.15, deep: Float = 1, lamp: Float = 0
        var idle: Float = 5, walk: Float = 0, gone: Float = 0     // until it stirs next, how far it still walks, how far it has walked
        var air: Float = 0, goal = V3(), frights = 0
    }
    private var them: [Beetle] = []
    private let spot: SettleSpot
    private var left: Float = 0, ledge: Float = -999, stay: Float, t: Float = 0, leaving = false

    init(at s: SettleSpot, on w: Settle, settled: Bool) {
        spot = s; stay = w.roll(150, 420)
        see(w)
        let n = 5 + Int(w.roll() * 2.99), wide = SettleFireflies.needs.width * 0.5 - 14
        // a loose row: some close together, some apart
        var gaps = (0..<n).map { _ in 0.45 + powf(w.roll(), 1.6) * 1.9 }
        let k = 2 * wide / max(gaps.reduce(0, +), 5.6)
        gaps = gaps.map { $0 * k }
        var x = s.x - gaps.reduce(0, +) * 0.5
        for i in 0..<n {
            var b = Beetle()
            b.x = x + gaps[i] * 0.5; x += gaps[i]
            b.own = w.roll() * 100; b.size = w.roll(1.14, 1.34); b.breath = w.roll(); b.pace = 1 / w.roll(6.2, 8.4); b.deep = w.roll(0.6, 1); b.idle = w.roll(2, 14)
            b.face = (w.roll() < 0.5 ? -1 : 1) * w.roll(0.95, 1.45); b.yaw = b.face
            if settled { b.mode = .sitting; b.show = 1; b.p = V3(left + b.x, ledge, 0) } else { b.wait = Float(i) * w.roll(0.8, 3.2) + w.roll(0, 2) }
            them.append(b)
        }
        // (they do not come in the order they sit)
        if !settled { for i in 0..<n { let j = min(n - 1, Int(w.roll() * Float(n))); let a = them[i].wait; them[i].wait = them[j].wait; them[j].wait = a } }
    }
    var seat: SettleSeat? { them.contains { $0.mode != .going && $0.mode != .gone } ? SettleSeat(window: spot.window, x: spot.x, width: SettleFireflies.needs.width) : nil }
    var quick: Bool { them.contains { $0.mode == .coming || $0.mode == .up || $0.mode == .going } }
    private func see(_ s: Settle) { if let w = s.window(spot.window) { left = w.left; ledge = w.top } }

    func step(_ dt: Float, on s: Settle) -> Bool {
        t += dt; stay -= dt
        see(s)
        let w = s.window(spot.window)
        if w == nil || w!.moving > 0.12 { flee(all: true, s) } else if stay < 0, !leaving { leave(.travel, on: s) }
        let hand = s.pointer, fast = simd_length(s.pointerVel), rush = s.rushing
        for i in them.indices {
            // the lamp: up slowly, down more slowly still, then dark for a while; each breath a little different
            let next = i + 1 < them.count ? them[i + 1].breath : them[i].breath, prev = i > 0 ? them[i - 1].breath : them[i].breath, me = them[i].breath
            let pull = sinf(2 * .pi * (next - me)) + sinf(2 * .pi * (prev - me))
            them[i].breath += dt * them[i].pace * (1 + 0.10 * pull)
            if them[i].breath >= 1 { them[i].breath -= 1; them[i].deep = s.roll() < 0.14 ? s.roll(0.08, 0.25) : s.roll(0.55, 1) }
            let f = them[i].breath, up = smooth(0.02, 0.36, f) * (1 - smooth(0.42, 0.90, f))
            let flying = them[i].mode != .sitting
            them[i].lamp += ((flying ? 0.45 : 0.015) + them[i].deep * up * (flying ? 0.7 : 1) - them[i].lamp) * min(1, dt * 5)
            let at = V2(them[i].p.x, them[i].p.y + 4), near = simd_distance(hand, at)
            switch them[i].mode {
            case .waiting:
                them[i].wait -= dt
                if them[i].wait < 0, !leaving {
                    them[i].mode = .coming; them[i].air = 0
                    them[i].p = V3(left + them[i].x + s.roll(-260, 260), min(ledge + s.roll(120, 300), s.size.y * 0.97), -60)
                    them[i].v = V3(s.roll(-40, 40), -10, 0)
                }
            case .sitting:
                sit(i, dt, s)
                if (near < 46 && fast > 10) || (near < 95 && fast > 420) || (rush.map { simd_distance($0, at) < 170 } ?? false) { rise(i, from: near < 100 ? hand : rush ?? hand, s) }
            case .coming, .up, .going: fly(i, dt, s, near)
            case .gone: break
            }
        }
        return them.contains { $0.mode != .gone }
    }

    /// One takes off; those close to it notice, and may follow.
    private func rise(_ i: Int, from: V2, _ s: Settle) {
        guard them[i].mode == .sitting else { return }
        them[i].mode = .up; them[i].frights += 1; them[i].air = s.roll(4, 9)
        let d: Float = them[i].p.x > from.x ? 1 : -1
        them[i].goal = V3(them[i].p.x + d * s.roll(40, 130), min(ledge + s.roll(70, 190), s.size.y * 0.97), s.roll(-50, 10))
        them[i].v = V3(d * 26, 74, 0)
        for j in [i - 1, i + 1] where them.indices.contains(j) && them[j].mode == .sitting && abs(them[j].x - them[i].x) < 60 { them[j].idle = min(them[j].idle, s.roll(0.1, 0.5)); if s.roll() < 0.4 { them[j].walk = 0; them[j].air = -s.roll(0.15, 0.6) } }
    }
    private func flee(all: Bool, _ s: Settle) {
        leaving = true
        for i in them.indices {
            if them[i].mode == .waiting { them[i].mode = .gone }
            if them[i].mode == .gone || them[i].mode == .going { continue }
            if them[i].mode == .sitting { them[i].v = V3(s.roll(-60, 60), s.roll(8, 110), 0) }
            them[i].mode = .going; them[i].air = 0
            them[i].goal = V3(them[i].p.x + s.roll(-320, 320), them[i].p.y + s.roll(140, 420), -320)
        }
    }
    func leave(_ why: SettleWhy, on s: Settle) { if !leaving { flee(all: true, s) } }

    private func sit(_ i: Int, _ dt: Float, _ s: Settle) {
        var b = them[i]
        // (alarmed by the one next to it: it goes a moment later)
        if b.air < 0 { b.air += dt; if b.air >= 0 { them[i] = b; rise(i, from: V2(b.p.x + s.roll(-1, 1), b.p.y), s); return } }
        b.idle -= dt
        if b.idle < 0 {
            // a few steps, or round to the other side; then a long rest
            b.idle = s.roll(6, 26)
            if s.roll() < 0.55 {
                let ahead: Float = b.face > 0 ? 1 : -1, r = s.roll(4, 13)
                let room = them.indices.contains(i + Int(ahead)) ? abs(them[i + Int(ahead)].x - b.x) - 17 : SettleFireflies.needs.width * 0.5 - abs(b.x + ahead * r - spot.x)
                b.walk = max(0, min(r, room))
            } else { b.face = (b.face > 0 ? -1 : 1) * s.roll(0.95, 1.45) }
        }
        if b.walk > 0, abs(b.yaw - b.face) < 0.3 { let go = min(b.walk, dt * 7.5); b.walk -= go; b.gone += go; b.x += b.face > 0 ? go : -go }
        let turn = max(-2.4 * dt, min(2.4 * dt, b.face - b.yaw))
        b.yaw += turn; b.gone += abs(turn) * 2.4
        b.open += (0 - b.open) * min(1, dt * 7); if b.open < 0.02 { b.open = 0 }
        b.pitch += (0 - b.pitch) * min(1, dt * 6); b.show = min(1, b.show + dt)
        b.p.x = left + b.x; b.p.y += (ledge - b.p.y) * min(1, dt * 20); b.p.z += (0 - b.p.z) * min(1, dt * 6); b.v = V3()
        them[i] = b
    }

    private func fly(_ i: Int, _ dt: Float, _ s: Settle, _ near: Float) {
        var b = them[i]
        b.air += b.mode == .up ? -dt : dt
        let seat = V3(left + b.x, ledge, 0)
        var goal = b.goal, pace: Float = 62
        if b.mode == .up {
            pace = 70
            if b.air < 0 {
                if b.frights > 2 { b.mode = .going; b.air = 0; b.goal = b.p + V3(s.roll(-300, 300), s.roll(120, 300), -260) }
                else if simd_distance(s.pointer, V2(seat.x, seat.y)) > 150 { b.mode = .coming } else { b.air = s.roll(1.5, 4); b.goal = V3(seat.x + s.roll(-120, 120), min(ledge + s.roll(70, 190), s.size.y * 0.97), s.roll(-50, 10)) }
            }
        }
        var loose: Float = 1
        if b.mode == .coming {
            // down on to its place from above
            let d = seat - b.p, flat = abs(d.x)
            goal = seat + V3(0, min(60, flat * 0.55), 0)
            let far = simd_length(d); loose = smooth(6, 90, far); pace = min(66, 9 + far * 1.1)
            if far < 1.6 { b.mode = .sitting; b.air = 0; b.idle = s.roll(3, 9); b.face = b.v.x > 0 ? 1.2 : -1.2; them[i] = b; return }
        }
        let d = goal - b.p, far = simd_length(d), air = s.air(at: V2(b.p.x, b.p.y))
        let n = V3(vnoise(t * 0.55, b.own) - 0.5, vnoise(t * 0.7, b.own + 20) - 0.5 + 0.25 * sinf(t * 2.1 + b.own), 0) * 130 * loose
        let want = d / max(far, 1) * min(pace, far * 1.6 + 6) + n + V3(air.x * 0.45, air.y * 0.45, 0) * loose
        b.v += (want - b.v) * (1 - expf(-dt * mixf(5, 1.9, loose)))
        // (never behind the window)
        if b.p.y < ledge + 6 * loose, w(s, b.p.x) { b.v.y += (ledge + 6 * loose - b.p.y) * 30 * dt }
        b.p += b.v * dt
        if b.mode == .coming || b.mode == .up { b.p.y = max(b.p.y, w(s, b.p.x) ? ledge : -99) }
        b.face = b.v.x > 0 ? 1.25 : -1.25
        b.yaw += (b.face - b.yaw) * min(1, dt * 3); b.pitch += (0.55 * smooth(4, 40, simd_length(b.p - seat)) + 0.1 - b.pitch) * min(1, dt * 4)
        b.open += (1 - b.open) * min(1, dt * 12)
        // one that leaves is lost in the dark a little way off
        if b.mode == .going { b.show -= dt * (b.air > 3.5 ? 0.45 : 0); if b.show <= 0 { b.show = 0; b.mode = .gone } } else { b.show = min(1, b.show + dt * 0.7) }
        them[i] = b
    }
    private func w(_ s: Settle, _ x: Float) -> Bool { s.window(spot.window).map { x > $0.left - 6 && x < $0.right + 6 } ?? false }

    // ------------------------------------------------------------------ as they are drawn
    func uniforms(on s: Settle) -> [SettleGlowU] {
        var out: [SettleGlowU] = []
        out.reserveCapacity(them.count)
        for (i, b) in them.enumerated() where b.show > 0.003 {
            // what the ones sitting close by send over
            var l: Float = 0, r: Float = 0
            for (j, o) in them.enumerated() where j != i && o.show > 0 {
                let d = V2(o.p.x - b.p.x, o.p.y - b.p.y), k = o.lamp * o.show * 26 / (60 + simd_length_squared(d))
                if d.x < 0 { l += k } else { r += k }
            }
            let k = b.size * s.zoom * 900 / (900 - b.p.z), sits = b.mode == .sitting
            if sits { s.contact(at: V2(b.p.x, ledge), width: 13 * k, dark: 0.24) }
            // (for a close look its place on the edge stays where it is)
            out.append(SettleGlowU(at: V4(left + spot.x + (b.p.x - left - spot.x) * s.zoom, ledge + (b.p.y - ledge) * (s.zoom), b.p.z, k), way: V4(b.yaw, b.pitch, ease(b.open), b.show), light: V4(b.lamp, l, r, ledge), more: V4(far(b), 0, 0, 0)))
        }
        return out
    }
    /// 1 for one out in the night, where only its lamp is seen; 0 for one near its place, a beetle again
    private func far(_ b: Beetle) -> Float { smooth(24, 110, simd_distance(V2(b.p.x, b.p.y), V2(left + b.x, ledge))) }
    /// Legs and feelers as pairs of points: xy, the lamp's light, a thickness.
    func hairs(_ u: [SettleGlowU]) -> [V4] {
        var out: [V4] = [], k = 0
        out.reserveCapacity(them.count * 20)
        for b in them where b.show > 0.003 {
            let g = u[k]; k += 1
            let thin = b.show * (1 - 0.8 * far(b))
            let cy = cosf(b.yaw), sy = sinf(b.yaw), cp = cosf(b.pitch), sp = sinf(b.pitch), z = g.at.w
            // its own axes, turned about its middle as in the shader
            func on(_ q: V3) -> V2 { 
                let y = q.y - 3, across = sy * cp * q.x - sy * sp * y - cy * q.z, up = 3 + sp * q.x + cp * y
                return V2(g.at.x + across * z, g.at.y + up * z)
            }
            func light(_ q: V3) -> Float { b.lamp * 3 / (1 + 0.16 * simd_length_squared(q - V3(-5, 2.7, 0))) }
            func line(_ a: V3, _ b: V3, _ thick: Float) { for q in [a, b] { let p = on(q); out.append(V4(p.x, p.y, light(q), thick * z * thin)) } }
            let stands = 1 - ease(b.open)
            for i in 0..<6 {
                let s: Float = i % 2 == 0 ? -1 : 1, a = [Float(2.5), 0.4, -1.4][i / 2], f = [Float(4.4), 0.7, -3.3][i / 2]
                // three feet stand while the other three swing forward
                let p = (b.gone / 3.2 + ((i / 2 + i % 2) % 2 == 0 ? 0 : 0.5)).truncatingRemainder(dividingBy: 1), swing = p > 0.6
                let step = swing ? mixf(-0.95, 0.95, (p - 0.6) / 0.4) : mixf(0.95, -0.95, p / 0.6), lift = swing ? 0.8 * sinf((p - 0.6) / 0.4 * .pi) : 0
                let hip = V3(a, 2.0, s * 1.1), foot = simd_mix(V3(a - 0.8, 0.4, s * 1.2), V3(f + step, -0.5 + lift, s * 3.0), V3(repeating: stands)), knee = V3((a + foot.x) * 0.5, 2.0 * stands + 0.6, s * 2.5)
                line(hip, knee, 0.60); line(knee, foot, 0.48)
            }
            for s in [Float(-1), 1] {
                let stir = 0.5 * sinf(t * 1.7 + b.own + s) + 0.3 * sinf(t * 4.1 + s * 2 + b.own), a = V3(6.3, 3.6, s * 0.5), m = V3(7.8, 5.0 + stir * 0.4, s * 1.4), e = V3(9.6, 5.3 + stir, s * 2.5)
                line(a, m, 0.42); line(m, e, 0.38)
            }
        }
        return out
    }
}
