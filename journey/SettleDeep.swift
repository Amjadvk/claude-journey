// Clawper — guests on your windows in The Deep: bubbles that gather under the lower edge, and a crab, a starfish and anemones
// that settle on the top edge of a window that has stood still for some minutes.
import Foundation
import Metal
import simd

/// Keeps guests on their edge while the water bends the picture (settle_deep_still in 16_settle_deep.metal).
private enum SettleDeep {
    private static var none: MTLTexture?      // still water
    /// 1 in still water: the dark spots under their feet are drawn by the host and do get lifted, so they fade out meanwhile
    private(set) static var calm: Float = 1
    private static var last: Float = 0
    static func still(_ e: MTLRenderCommandEncoder, _ s: Settle) {
        if none == nil {
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: 1, height: 1, mipmapped: false)
            none = s.gpu.device.makeTexture(descriptor: d)
            var zero = SIMD4<UInt16>()
            none?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 8)
        }
        let gone = min(0.1, max(0, s.time - last)); last = s.time
        calm = max(0, min(1, calm + (s.lens == nil ? gone * 1.5 : -gone * 8)))
        let t = s.lens ?? none
        e.setVertexTexture(t, index: Stir.lensIndex); e.setFragmentTexture(t, index: Stir.lensIndex)
    }
}

// ------------------------------------------------------------------ bubbles
/// Air that comes up from the sea floor is caught under your windows. It slides along under the edge, small bubbles run into
/// one another, and the big ones find the corner, slip round it and are off to the surface. Every bubble goes its own way
/// through the water, and the windows are simply in it: drag one and they roll about, close it and they are free.
final class SettleBubbles: SettleKind {
    static let name = "bubbles"
    static let needs = SettleNeeds(covers: true)
    static func wants(_ n: SettleNow) -> Float { n.place == Place.deep ? 1 : 0 }

    static let most = 150
    private let pso: MTLRenderPipelineState, store: [MTLBuffer]
    private var turn = 0
    init(gpu: GPU) throws {
        pso = try Settle.pso(gpu, "settle_bubble_vs", "settle_bubble_fs")
        store = (0..<4).map { _ in gpu.buf([V4](repeating: V4(), count: SettleBubbles.most * 2)) }
    }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { Bubbles(on: s, settled: settled) }
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) {
        guard let g = guests.first as? Bubbles else { return }
        turn = (turn + 1) % store.count
        let n = g.fill(store[turn].contents().assumingMemoryBound(to: V4.self), s)
        guard n > 0 else { return }
        SettleDeep.still(e, s)
        e.setRenderPipelineState(pso)
        e.setVertexBuffer(store[turn], offset: 0, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n)
    }
}

private final class Bubbles: SettleGuest {
    private struct Bubble {
        var p: V2, v = V2(), r: Float
        var full: Float                       // the size it grows to while it is new
        var wob: Float = 0, wobV: Float = 0   // how it quivers
        var swing: Float                      // where it is in its zigzag
        var held: Float = 0                   // 1 under an edge
        var shown: Float = 0, touch: Float = 0, dead = false
    }
    private var all: [Bubble] = []
    private var next: Float = 2, train = (left: 0, x: Float(0), y: Float(0), wait: Float(0)), seen = -1
    /// the free pieces of the lower edges
    private var under: [(window: UInt32, y: Float, from: Float, to: Float)] = []
    private var t: Float = 0, sprout: Float = 0, surge = (wait: Float(25), age: Float(99), way: Float(1))

    init(on s: Settle, settled: Bool) {
        all.reserveCapacity(SettleBubbles.most)
        if settled { edges(s); for _ in 0..<60 * 150 { _ = step(1.0 / 40, on: s) } }
    }
    var seat: SettleSeat? { nil }
    private(set) var quick = false
    func leave(_ why: SettleWhy, on s: Settle) {}

    private func edges(_ s: Settle) {
        seen = s.changes
        under = s.windows.flatMap { w in w.bottom > 26 ? s.free(.bottom, of: w, depth: 14).filter { $0.to - $0.from > 40 }.map { (w.id, w.bottom, $0.from, $0.to) } : [] }
    }
    /// How far outside a window (its corners are round) and which way is out.
    private func out(_ p: V2, _ w: SettleWindow) -> (Float, V2) {
        let r: Float = 17, m = V2((w.left + w.right) * 0.5, (w.top + w.bottom) * 0.5), h = V2(w.right - w.left, w.top - w.bottom) * 0.5 - r
        let d = p - m, sg = V2(d.x < 0 ? -1 : 1, d.y < 0 ? -1 : 1), q = d * sg - h
        if q.x > 0, q.y > 0 { let l = max(simd_length(q), 0.001); return (l - r, q / l * sg) }
        return q.x > q.y ? (q.x - r, V2(sg.x, 0)) : (q.y - r, V2(0, sg.y))
    }

    func step(_ dt: Float, on s: Settle) -> Bool {
        t += dt
        if seen != s.changes { edges(s) }
        supply(dt, s)
        // the sea itself: a slow swell, to and fro
        var swell = 15 * sinf(t * 0.31) + 9 * sinf(t * 0.83 + 1)
        // now and then a stronger current comes by and sweeps a whole string of them round the corner
        surge.wait -= dt
        if surge.wait < 0 { surge = (s.roll(50, 130), 0, s.roll() < 0.5 ? -1 : 1) }
        surge.age += dt
        if surge.age < 9 { swell += surge.way * 85 * powf(sinf(surge.age / 9 * .pi), 2) }
        let on = SettleBubbles.wants(s.now) > 0
        var free = 0
        for i in all.indices {
            var b = all[i]
            b.shown = min(1, b.shown + dt * 2.5)
            b.r += (b.full - b.r) * min(1, dt * (b.held > 0.5 ? 0.12 : 3))
            b.wobV += (-(900 / max(b.r, 1)) * b.wob - 7 * b.wobV) * dt; b.wob += b.wobV * dt
            // up, the bigger the faster, in a zigzag once it is big enough
            let rise = 52 + 15 * min(b.r, 8), zig = smooth(1.8, 4, b.r)
            b.swing += dt * (7.5 - 0.35 * min(b.r, 9))
            var want = V2(swell * 0.5 + zig * 30 * sinf(b.swing), rise * (1 - 0.10 * zig * cosf(b.swing * 2)))
            let air = s.air(at: b.p) - V2(20 * (vnoise(s.time * 0.23, b.p.x * 0.0011) - 0.35), 0)
            want += air * 0.5
            var hold: Float = 0, slide: Float = 0, along = V2(), wv = V2()
            for w in s.windows where b.p.x > w.left - 40 && b.p.x < w.right + 40 && b.p.y > w.bottom - 40 && b.p.y < w.top + 40 {
                let (d, n) = out(b.p, w), need = b.r * (1 - 0.10 * smooth(2, 7, b.r)) - 0.9
                // water is dragged along beside a moving window
                want += w.vel * (0.35 * w.moving * expf(-max(d, 0) / 22))
                if d < need {
                    if d < -26 { b.dead = d < -40 || w.moving < 0.03; break }                  // (well behind it: nobody sees it)
                    b.p += n * (need - d) * min(1, dt * 30)
                    let into = simd_dot(b.v - w.vel, n)
                    if into < -60 { b.wobV += 2.2 }
                    if into < 0 { b.v -= n * into }
                    hold = max(0, -n.y); along = V2(-n.y, n.x); wv = w.vel
                    // hollows and rises too slight to see: where the small ones gather
                    let q = b.p.x - w.left, k = Float(w.id % 97)
                    slide = (vnoise((q + 4) * 0.016, k) - vnoise((q - 4) * 0.016, k)) * 170 * (1 - 0.85 * smooth(4.6, 6.8, b.r)) + (b.p.x > (w.left + w.right) * 0.5 ? 1 : -1) * (1.8 + 15 * smooth(4.8, 7, b.r))
                }
            }
            b.held += ((hold > 0.05 ? 1 : 0) - b.held) * min(1, dt * 9)
            if hold > 0.05 {
                // it clings: a small one hardly moves, a big one slides at the slightest reason. (Round the corner `rise` takes over.)
                let loose = 0.10 + 0.90 * smooth(1.6, 5.5, b.r), up = V2(0, rise)
                let go = simd_dot(wv, along) * 0.8 + (slide * hold + swell * 0.45 * hold) * loose + simd_dot(up, along) * smooth(0.02, 0.35, 1 - hold) * 0.9 + air.x * along.x * 0.4 * loose
                let v = simd_dot(b.v, along)
                b.v += along * ((go - v) * (1 - expf(-dt * 7)))
            } else { b.v += (want - b.v) * (1 - expf(-dt * 7)); if b.r > 1.4 { free += 1 } }
            b.p += b.v * dt
            if b.p.y > s.size.y + 20 || b.p.x < -40 || b.p.x > s.size.x + 40 || (!on && b.held > 0.5) { b.dead = true }
            all[i] = b
        }
        // those that touch: they make room, and after a while two become one
        for i in all.indices where !all[i].dead {
            for j in (i + 1)..<max(all.count, i + 1) where !all[j].dead {
                let d = all[j].p - all[i].p, reach = (all[i].r + all[j].r) * 1.04
                guard abs(d.x) < reach, abs(d.y) < reach else { continue }
                let far = max(simd_length(d), 0.01)
                guard far < reach else { continue }
                let n = d / far, push = (reach - far) * min(1, dt * 14), a = all[i].r, b = all[j].r, m = a * a / (a * a + b * b)
                all[i].p -= n * (push * (1 - m)); all[j].p += n * (push * m)
                all[i].touch += dt
                if s.roll() < dt * (all[i].touch > 2 ? 0.14 : 0.02) * (a + b < 15 ? 1 : 0.2) {
                    let r = cbrtf(a * a * a + b * b * b), big = a >= b ? i : j, small = a >= b ? j : i, share = min(a, b) / max(a, b)
                    all[big].p += (all[small].p - all[big].p) * (share * share * share * 0.5)
                    all[big].full = cbrtf(powf(all[big].full, 3) + powf(all[small].full, 3)); all[big].r = r
                    all[big].wobV += 5.5 * share * (abs(n.x) > abs(n.y) ? 1 : -1); all[big].touch = 0
                    all[small].dead = true
                }
            }
        }
        all.removeAll { $0.dead }
        // (a few on their way up are fine at any rate; a whole crowd set free is worth every picture)
        quick = free > 24 || (free > 0 && s.windows.contains { $0.moving > 0.1 })
        return on || !all.isEmpty
    }

    /// New ones: a string of them from the sea floor now and then, and tiny ones that form under the edge itself.
    private func supply(_ dt: Float, _ s: Settle) {
        guard SettleBubbles.wants(s.now) > 0 || knobs.has("GUEST"), !under.isEmpty else { return }
        next -= dt
        if next <= 0, train.left == 0, let u = under.randomElement(by: s.roll()) {
            next = s.roll(5, 18)
            let reach = (u.to - u.from) * 0.5 + 20
            train = (Int(s.roll(3, 12)), (u.from + u.to) * 0.5 + reach * s.roll(-1, 1), min(u.y - 60, s.roll(0.02, 0.16) * s.size.y), 0)
        }
        if train.left > 0 {
            train.wait -= dt
            if train.wait <= 0, all.count < SettleBubbles.most {
                train.left -= 1; train.wait = s.roll(0.10, 0.75)
                let r = 1.3 + 4.4 * powf(s.roll(), 2)
                all.append(Bubble(p: V2(train.x + s.roll(-5, 5), train.y), r: r * 0.3, full: r, swing: s.roll(0, 6.28)))
            }
        }
        sprout -= dt
        if sprout <= 0, all.count < SettleBubbles.most - 20, let u = under.randomElement(by: s.roll()), let w = s.window(u.window), w.still > 3 {
            sprout = s.roll(0.1, 0.5) * 900 / max(300, under.reduce(0) { $0 + $1.to - $1.from })
            let x = mixf(u.from + 14, u.to - 14, s.roll()), here = all.reduce(0) { $0 + ($1.held > 0.5 && abs($1.p.x - x) < 60 ? 1 : 0) }
            if here < 12 { all.append(Bubble(p: V2(x, u.y - 0.2), r: 0.25, full: 1.1 + 2.8 * powf(s.roll(), 2), swing: s.roll(0, 6.28), held: 1)) }
        }
    }

    func fill(_ out: UnsafeMutablePointer<V4>, _ s: Settle) -> Int {
        var n = 0
        for b in all.prefix(SettleBubbles.most) {
            let flat = b.held * smooth(1.5, 7, b.r) + (1 - b.held) * 0.7 * smooth(2, 6, b.r)
            let up = 1 - smooth(s.size.y * 0.86, s.size.y, b.p.y)
            out[n * 2] = V4(b.p.x, b.p.y, b.r, flat); out[n * 2 + 1] = V4(max(-0.22, min(0.22, b.wob)), b.shown * up, b.held, 0)
            n += 1
        }
        return n
    }
}
private extension Array where Element == (window: UInt32, y: Float, from: Float, to: Float) {
    /// one of them, the longer the likelier
    func randomElement(by k: Float) -> Element? {
        var left = k * reduce(0) { $0 + $1.to - $1.from }
        for e in self { left -= e.to - e.from; if left <= 0 { return e } }
        return last
    }
}

// ------------------------------------------------------------------ the crab
/// No bigger than a coin. It looks over the edge first, hauls itself up, runs along sideways in short bursts, and picks at the
/// edge for something to eat, one claw after the other. Its eyes follow the pointer; if that comes close, it is gone.
final class SettleCrabs: SettleKind {
    static let name = "crab"
    static let needs = SettleNeeds(width: 64, height: 40, still: 150, atMost: 1, corner: 46)
    static func wants(_ n: SettleNow) -> Float { n.place == Place.deep ? 0.45 : 0 }
    private let pso: MTLRenderPipelineState
    init(gpu: GPU) throws { pso = try Settle.pso(gpu, "settle_deep_carve_vs", "settle_crab_fs") }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { spot.map { Crab(at: $0, tall: 22, width: 54, grow: 1.2, on: s, settled: settled) } }
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) { SettleDeep.still(e, s); SettleCreeper.draw(e, guests, pso, on: s) }
}
private final class Crab: SettleCreeper {
    private enum Act { case look, run, eat }
    private var act = Act.look, actT: Float = 0, actLen: Float = 3, to: Float = 0, pace: Float = 0
    private var feet = [SettleCarveFoot](repeating: SettleCarveFoot(), count: 8)
    private var turn = SettleCarveSpring(), roll = SettleCarveSpring(), eyes = SettleCarveSpring(), low = SettleCarveSpring()
    private var reach = [SettleCarveSpring(), SettleCarveSpring()]           // each claw: 0 before its chest, 1 down at the edge, -1 at its mouth
    private var walked: Float = 0
    private let big: Int = 0
    override var heavy: (pull: Float, most: Float) { (320, 78) }
    override var peek: (Float, Float) { (0.62, 3) }

    /// where a foot would like to stand, from the window's left end
    private func ideal(_ i: Int) -> Float { spot.x + (i < 4 ? -1 : 1) * grow * [13.5, 17.6, 19.4, 17.0][i % 4] }
    override func ready(_ s: Settle) { for i in feet.indices { feet[i] = SettleCarveFoot(ideal(i)) }; act = .look; actT = 0; actLen = s.roll(1.5, 4) }
    private func plan(_ s: Settle) {
        actT = 0
        let r = s.roll()
        switch act {
        case .run: act = r < 0.55 ? .eat : .look
        case .eat: act = r < 0.5 ? .look : r < 0.85 ? .run : .eat
        case .look: act = r < 0.55 ? .run : .eat
        }
        switch act {
        case .look: actLen = s.roll(2, 7)
        case .eat: actLen = s.roll(6, 16)
        case .run:
            let r = room(home, s), d = s.roll(18, 90) * (s.roll() < 0.5 ? -1 : 1)
            to = max(r.from, min(r.to, spot.x + d)); pace = s.roll(30, 74); actLen = 9
        }
    }
    private lazy var home = spot.x
    override func live(_ dt: Float, _ s: Settle, _ w: SettleWindow) {
        guard sink.x < 0.25 else { return }
        actT += dt
        if actT > actLen { plan(s) }
        var v: Float = 0
        if act == .run {
            let d = to - spot.x
            // short bursts: a few quick steps, a halt, on again
            let burst = smooth(0.30, 0.42, vnoise(t * 1.6, own))
            v = max(-pace, min(pace, d * 6)) * burst
            if abs(d) < 0.6 { act = .look; actT = 0; actLen = s.roll(1, 4) }
        }
        spot.x += v * dt; walked += abs(v) * dt
        for i in feet.indices {
            let k = i % 4, side = i / 4 * 4, busy = feet[side + (k + 1) % 4].k < 1 || feet[side + (k + 3) % 4].k < 1
            feet[i].step(to: ideal(i) + v * 0.03, slack: 3.1, over: abs(v) > 8 ? 0.085 : 0.16, free: !busy, dt)
        }
        roll.go(v * 0.0022, 2.5, 0.7, dt)
        turn.go(max(-0.5, min(0.5, v * 0.006)) + 0.22 * (vnoise(t * 0.17, own + 5) - 0.5) * 2, 0.8, 0.9, dt)
        for k in 0...1 {
            var a: Float = 0.12 * sinf(t * 1.1 + Float(k) * 2 + own)
            if act == .eat {
                // down to the edge, up to the mouth: the claws take turns, never quite alike
                let u = actT * (0.42 + 0.04 * Float(k)) + Float(k) * 0.5, n = u.rounded(.down), f = u - n, h = hash2i(Int32(n), Int32(own) + Int32(k))
                if h > 0.25 { a = smooth(0.02, 0.2, f) * (1 - smooth(0.34, 0.46, f)) - 0.95 * smooth(0.5, 0.64, f) * (1 - smooth(0.82, 0.96, f)) }
            }
            reach[k].go(a - 0.5 * wary * (k == 0 ? 1 : 0.6), 2.2, 0.8, dt)
        }
        low.go(wary * 1.6, 1.6, 0.8, dt)
        let d = s.pointer - ground
        eyes.go(wary > 0.15 || simd_length(d) < 260 ? max(-1, min(1, d.x / 130)) : 0.7 * (vnoise(t * 0.35, own + 30) - 0.5) * 2, 1.4, 0.8, dt)
    }
    override func touch(_ s: Settle) {
        guard sink.x < 0.5 else { return }
        s.contact(at: ground, width: 30 * zoom(s), dark: 0.34 * (1 - sink.x * 2) * SettleDeep.calm)
        for f in feet where f.k >= 1 { s.contact(at: ground + V2((f.x - spot.x) * s.zoom, 0), width: 5 * zoom(s), dark: 0.3 * (1 - sink.x * 2) * SettleDeep.calm) }
    }
    override func pose(_ u: inout SettleCarveU, _ s: Settle) {
        let free = mode == .falling, y = 8.6 - sink.x * tall - low.x + bob.x + 0.18 * sinf(t * 1.9 + own) + 0.25 * sinf(walked * 0.5)
        u.body(at: V3(sway.x, y, 0), roll: roll.x - sway.x * 0.03, nod: 0.24, turn: turn.x)
        u.box = V4(13, 9, 13, 9)
        let hang = smooth(0.62, 0.97, sink.x)
        for i in 0..<8 {
            let k = i % 4, sd: Float = i < 4 ? -1 : 1
            let hip = u.on(V3(sd * [6.6, 7.9, 8.0, 6.6][k], -1.4, [3.6, 1.4, -1.0, -3.2][k]))
            var foot = V3((feet[i].x - spot.x) / grow, -0.6 + feet[i].lift * 2.8 - 9 * hang, [6.4, 2.2, -2.4, -6.4][k])
            if free { foot = hip + V3(sd * (8 + Float(k) * 1.2), 3.5 * sinf(t * 7 + Float(i) * 1.7) - 3, foot.z * 0.7) }
            let knee = settleCarveKnee(hip, foot, 8.4, 10.6, V3(sd * 0.55, 1, 0.05))
            rod(hip, 1.45, knee, 1.05); rod(knee, 1.0, foot, 0.42)
        }
        // the arms: folded before its chest; one down to pick, up to the mouth
        for k in 0...1 {
            let sd: Float = k == 0 ? -1 : 1, r = free ? -0.4 : reach[k].x, big: Float = k == self.big ? 1.18 : 0.92
            let shoulder = u.on(V3(sd * 7.2, -0.6, 4.6))
            var wrist = u.on(V3(sd * 10.2, -1.4, 9.6)), tip = u.on(V3(sd * 4.6, 0.6, 12.2))
            let down = max(0, r), up = max(0, -r)
            wrist = simd_mix(wrist, V3(sway.x + sd * 9.6, 4.6, 10), V3(repeating: down)); tip = simd_mix(tip, V3(sway.x + sd * 6.4, 0.6, 12), V3(repeating: down))
            wrist = simd_mix(wrist, u.on(V3(sd * 7.4, -0.2, 9.6)), V3(repeating: up)); tip = simd_mix(tip, u.on(V3(sd * 1.6, -0.6, 9.8)), V3(repeating: up))
            let dir = simd_normalize(tip - wrist), across = simd_normalize(simd_cross(dir, V3(0, 0, 1)) + V3(0, 0.001, 0)) * (dir.x > 0 ? -1 : 1)
            let palm = wrist + dir * (3.0 * big), gape = 0.55 + 0.5 * wary + 0.35 * smooth(0.3, 0.8, down) * (0.5 + 0.5 * sinf(t * 6))
            arms.append((shoulder, wrist, palm, palm + dir * (4.2 * big) - across * 1.0 * big, palm + dir * (3.7 * big) + across * (1.5 + gape) * big, big))
        }
        for a in arms { rod(a.0, 1.35, a.1, 1.6) }
        for a in arms { rod(a.1, 1.9 * a.5, a.2, 2.5 * a.5); rod(a.2, 1.6 * a.5, a.3, 0.55); rod(a.2 + (a.4 - a.2) * 0.25, 1.15 * a.5, a.4, 0.5) }
        arms.removeAll(keepingCapacity: true)
        for sd in [Float(-1), 1] {
            let e = eyes.x * 0.9, duck = 1 - 0.35 * low.x / 1.6
            rod(u.on(V3(sd * 3.0, 3.2, 4.6)), 0.85, u.on(V3(sd * 3.5 + e, 3.2 + 4.2 * duck, 5.4)), 0.8)
        }
    }
    private var arms: [(V3, V3, V3, V3, V3, Float)] = []
}

// ------------------------------------------------------------------ the starfish
/// It climbs up from behind the window as slowly as they do, hooks its arms over the edge and stays for a long time. Drag the
/// window and it only holds on tighter.
final class SettleStars: SettleKind {
    static let name = "starfish"
    static let needs = SettleNeeds(width: 60, height: 40, still: 240, atMost: 1, corner: 44)
    static func wants(_ n: SettleNow) -> Float { n.place == Place.deep ? 0.4 : 0 }
    private let pso: MTLRenderPipelineState
    init(gpu: GPU) throws { pso = try Settle.pso(gpu, "settle_deep_carve_vs", "settle_star_fs") }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { spot.map { Starfish(at: $0, tall: 46, width: 60, on: s, settled: settled) } }
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) { SettleDeep.still(e, s); SettleCreeper.draw(e, guests, pso, on: s) }
}
private final class Starfish: SettleCreeper {
    private var tight = SettleCarveSpring(), way: Float = 1, pause: Float = 20
    private lazy var home = spot.x
    private lazy var tilt = Float(0.24) * (hash2i(Int32(own), 3) < 0.5 ? -1 : 1) * (0.5 + 0.8 * hash2i(Int32(own), 4))
    override var heavy: (pull: Float, most: Float) { (150, 46) }
    override var peek: (Float, Float) { (0.62, 12) }
    override var speed: (Float, Float, Float) { (0.20, 0.035, 0.022) }
    override func dives(_ w: SettleWindow, _ s: Settle) -> Bool { false }
    override func startled(_ s: Settle) -> Bool { false }
    override var quick: Bool { mode == .falling }
    override func ready(_ s: Settle) { stay = max(stay, 300) }
    override func live(_ dt: Float, _ s: Settle, _ w: SettleWindow) {
        // it creeps for a while, then rests for longer
        pause -= dt
        if pause < 0 { pause = s.roll(30, 90); way = s.roll() < 0.5 ? -way : way }
        let go = smooth(0, 4, pause) * smooth(26, 20, pause) * (1 - tight.x)
        if go > 0, w.still > 5 {
            let r = room(home, s), x = max(r.from, min(r.to, spot.x + way * go * 0.55 * dt))
            tilt -= (x - spot.x) * 0.011; spot.x = x
        }
        let d = simd_distance(s.pointer, ground)
        tight.go(max(min(1, w.moving * 2), d < 70 && wary > 0.4 ? 0.7 : 0), w.moving > 0.05 ? 1.8 : 0.12, 1, dt)
    }
    override func touch(_ s: Settle) { s.contact(at: ground, width: 44, dark: 0.34 * (1 - min(1, sink.x * 1.6)) * SettleDeep.calm) }
    override func pose(_ u: inout SettleCarveU, _ s: Settle) {
        let m = V3(sway.x * 0.5, 10.2 - sink.x * tall - tight.x * 2.4 + bob.x * 0.4, 1)
        u.body(at: m); u.box = V4(7, 7, 7, 7)
        for k in 0..<5 {
            // straight up a little to one side, two along the edge, two behind the window
            let base = Float.pi / 2 - tilt + Float(k) * 2 * .pi / 5, h = hash2i(Int32(k), Int32(own))
            let len = (22.5 + 3 * h) * (1 - 0.14 * tight.x), slow = sinf(t * (0.10 + 0.05 * h) + h * 6)
            var a = base, tip = base + 0.30 * slow
            // (those that point along the edge bend down until they touch it)
            let lying = smooth(0.30, 0.62, abs(cosf(base))) * smooth(-0.45, -0.1, sinf(base)), left = cosf(base) < 0
            func along(_ y: Float, _ far: Float) -> Float { let k = asinf(max(-0.95, min(0.95, y / far))); return left ? .pi - k : k }
            a = mixf(a, along(6.0 - m.y, len * 0.52), lying * 0.85)
            tip = mixf(tip + (0.28 + 0.35 * tight.x) * (tilt > 0 ? -1 : 1), along(1.2 - (m.y + sinf(a) * len * 0.52), len * 0.5) + 0.05 * slow, lying)
            tip = a + max(-0.55, min(0.55, tip - a))
            let mid = m + V3(cosf(a), sinf(a), 0.05) * (len * 0.52), end = mid + V3(cosf(tip), sinf(tip), 0.10 * (1 - lying)) * (len * 0.50)
            rod(m, 4.6, mid, 3.1); rod(mid, 3.1, end, 1.2)
        }
    }
}

// ------------------------------------------------------------------ anemones
/// A small family of three or four. They come as closed buds, drifting down through the water, take hold of the edge, and open
/// one after another. When the window is dragged they shut at once; it takes them a good while to trust it again.
final class SettleAnemones: SettleKind {
    static let name = "anemones"
    static let needs = SettleNeeds(width: 132, height: 56, still: 180, atMost: 1, corner: 40)
    static func wants(_ n: SettleNow) -> Float { n.place == Place.deep ? 0.6 : 0 }
    private let pso: MTLRenderPipelineState
    init(gpu: GPU) throws { pso = try Settle.pso(gpu, "settle_anemone_vs", "settle_anemone_fs") }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { spot.map { Anemones(at: $0, on: s, settled: settled) } }
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) {
        SettleDeep.still(e, s)
        for case let g as Anemones in guests { g.touch(s) }
        s.drawContacts(e)
        e.setRenderPipelineState(pso)
        for case let g as Anemones in guests {
            for var u in g.uniforms(s) {
                e.setVertexBytes(&u, length: MemoryLayout<AnemoneU>.stride, index: 3)
                e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 32, instanceCount: Int(u.bend.w))
            }
        }
    }
}
private struct AnemoneU { var at = V4(), pose = V4(), bend = V4() }
private final class Anemones: SettleGuest {
    private struct One {
        var x: Float, size: Float, seed: Float, kind: Float, count: Float
        var p = V2(), v = V2(), turn: Float = 0             // where it is while it drifts
        var held = false, gone = false, late: Float = 0      // late: how long it waits before it sets out
        var open: Float = 0, shut: Float = 4                // shut: how long it stays closed
        var lean = SettleCarveSpring(), tip = SettleCarveSpring()
    }
    private var all: [One] = []
    private let spot: SettleSpot
    private var t: Float = 0, stay: Float, was = V2(), known = false, going = false, edge = V2()

    init(at spot: SettleSpot, on s: Settle, settled: Bool) {
        self.spot = spot; stay = s.roll(420, 900)
        let n = s.roll() < 0.5 ? 3 : 4, tint = Float(Int(s.roll() * 3)), sizes: [Float] = [31, 22, 17, 25].map { $0 * s.roll(0.92, 1.1) }
        // the tallest somewhere in the middle, the others close by, never at even distances
        let at: [Float] = [s.roll(-9, 9), s.roll(24, 31), -s.roll(22, 28), s.roll(46, 55)], flip: Float = s.roll() < 0.5 ? -1 : 1
        if let w = s.window(spot.window) { edge = V2(w.left + spot.x, w.top) }
        for k in 0..<n {
            var a = One(x: at[k] * flip, size: sizes[k], seed: s.roll(0, 90), kind: k == 2 ? (tint + 1).truncatingRemainder(dividingBy: 3) : tint, count: [41, 35, 29, 37][k])
            if settled { a.held = true; a.open = 1; a.shut = 0 } else {
                a.late = Float(k) * s.roll(5, 11); a.turn = s.roll(-1.5, 1.5)
                a.p = edge + V2(a.x + flip * s.roll(60, 150), s.roll(150, 260)); a.p.y = min(a.p.y, s.size.y * 0.97)
            }
            all.append(a)
        }
    }
    var seat: SettleSeat? { going ? nil : SettleSeat(window: spot.window, x: spot.x, width: SettleAnemones.needs.width) }
    func leave(_ why: SettleWhy, on s: Settle) {
        guard !going else { return }
        going = true
        for i in all.indices { all[i].late = Float(i) * 0.6 + 0.5 }
    }
    func step(_ dt: Float, on s: Settle) -> Bool {
        t += dt
        let w = s.window(spot.window)
        if w == nil, !going { going = true; for i in all.indices { all[i].late = 0 } }
        stay -= dt; if stay < 0 { leave(.travel, on: s) }
        if let w { edge = V2(w.left + spot.x, w.top) }
        let vel = w?.vel ?? V2(), dv = known ? vel - was : V2(); was = vel; known = true
        let swell = 0.20 * sinf(t * 0.42) + 0.10 * sinf(t * 1.03 + 2), fast = simd_length(s.pointerVel)
        for i in all.indices where !all[i].gone {
            var a = all[i]
            let at = a.held ? edge + V2(a.x, 0) : a.p, air = s.air(at: at + V2(0, 20)).x
            // the water bends it, the tips follow late
            a.lean.v -= dv.x * 0.004; a.tip.v -= dv.x * 0.006
            a.lean.go(swell + 0.08 * sinf(t * 0.6 + a.seed) + max(-0.7, min(0.7, air * 0.004)), 0.55, 0.6, dt)
            a.tip.go(a.lean.x + max(-0.9, min(0.9, a.lean.v * 0.35)), 0.42, 0.5, dt)
            a.lean.x = max(-1, min(1, a.lean.x)); a.tip.x = max(-1.3, min(1.3, a.tip.x))
            let near = simd_distance(s.pointer, at + V2(0, a.size * 0.6))
            let fright = (w?.moving ?? 0) > 0.06 || (near < 44 && fast > 20) || (s.rushing.map { simd_distance($0, at) < 160 } ?? false) || going
            if fright { a.shut = max(a.shut, 7 + 9 * hash2i(Int32(i), Int32(a.seed) + Int32(t))) } else { a.shut -= dt }
            // shut in a moment; open again slowly, slower toward the end
            let to: Float = a.shut > 0 || !a.held ? 0 : 1
            a.open += (to - a.open) * (1 - expf(-dt * (to == 0 ? 6.5 : 0.11)))
            if !a.held {
                a.late -= dt
                if a.late <= 0 || going {
                    // a bud adrift: it sinks, rocking, and is drawn to the edge; or it is carried off
                    let goal = edge + V2(a.x, 0), d = goal - a.p
                    // (each has its own weight and its own way of tumbling)
                    let own = V2(hash2i(Int32(a.seed * 8), Int32(i)), hash2i(Int32(a.seed * 8), Int32(i) + 9)), roll = (0.35 + 0.9 * own.x) * (own.y < 0.5 ? -1 : 1)
                    let want = going ? V2(-22 + 62 * own.x + swell * 60 + 12 * sinf(t * 1.3 + a.seed), w == nil ? -30 - 38 * own.y : 11 + 10 * own.y) : V2(max(-22, min(22, d.x * 0.22)) + swell * 26, max(-19, min(6, d.y * 0.5 - 2)))
                    a.v += (want - a.v) * (1 - expf(-dt * 1.6)); a.p += a.v * dt
                    a.turn += ((going ? a.turn + roll : 0.5 * sinf(t * 0.7 + a.seed) * min(1, abs(d.y) / 60)) - a.turn) * min(1, dt * 0.9)
                    if !going, abs(d.y) < 1.2 || a.p.y < goal.y, abs(d.x) < 3 { a.held = true; a.x += -d.x; a.turn = 0; a.shut = s.roll(4, 12) }
                    if going, a.p.y < -40 || a.p.x > s.size.x + 40 || a.p.y > s.size.y + 40 { a.gone = true }
                }
            } else if going {
                a.late -= dt
                if a.late <= 0 { a.held = false; a.p = at + V2(0, 1); a.v = V2(0, w == nil ? 0 : 10) }
            }
            all[i] = a
        }
        return all.contains { !$0.gone }
    }
    func touch(_ s: Settle) { for a in all where a.held { s.contact(at: edge + V2(a.x * s.zoom, 0), width: a.size * 0.95 * s.zoom, dark: 0.36 * SettleDeep.calm) } }
    func uniforms(_ s: Settle) -> [AnemoneU] {
        all.filter { !$0.gone && ($0.held || $0.late <= 0 || going) }.map { a in
            let p = a.held ? edge + V2(a.x * s.zoom, 0) : a.p
            return AnemoneU(at: V4(p.x, p.y, a.size * s.zoom, 1), pose: V4(a.open, a.seed, a.kind, a.held ? 0 : a.turn), bend: V4(a.lean.x, a.tip.x, a.held ? edge.y : a.p.y - 20, a.count + (a.held ? 1 : 1.5)))
        }
    }
}
