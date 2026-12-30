// Clawper — small guests that belong to one place each: a hermit crab at the Glowing Shore, a frog at the Koi Pond, a brass
// beetle in the Clockwork and a paper crane in Paper Valley. Like the crab of The Deep they come from behind the window and
// go back there (SettleCarve.swift).
import Foundation
import Metal
import simd

// ------------------------------------------------------------------ the hermit crab
/// It hauls its shell along the edge, a few steps at a time. When something frightens it, it is gone inside, the big claw
/// before the door, and the shell drops and rocks to a rest. After a while an eye looks out.
final class SettleHermits: SettleKind {
    static let name = "hermit"
    static let needs = SettleNeeds(width: 64, height: 44, still: 60, atMost: 1, corner: 44)
    static func wants(_ n: SettleNow) -> Float { n.place == Place.shore ? 0.35 + 0.35 * (n.night + n.dusk) : 0 }
    private let pso: MTLRenderPipelineState
    init(gpu: GPU) throws { pso = try Settle.pso(gpu, "settle_carve_vs", "settle_hermit_fs") }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { spot.map { Hermit(at: $0, tall: 26, width: 56, grow: 1.45, on: s, settled: settled) } }
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) { SettleCreeper.draw(e, guests, pso, on: s) }
}
private final class Hermit: SettleCreeper {
    private var feet = [SettleCarveFoot](repeating: SettleCarveFoot(), count: 4)
    private var out = SettleCarveSpring(x: 1), eyes = SettleCarveSpring(x: 1), roll = SettleCarveSpring(), turn = SettleCarveSpring(), lift = SettleCarveSpring(x: 1)
    private var side: Float = 1, inside: Float = 0, goal: Float = 0, rest: Float = 3, stride: Float = 0
    private lazy var home = spot.x
    override var peek: (Float, Float) { (0.55, 3) }
    override var speed: (Float, Float, Float) { (1.6, 0.5, 0.35) }
    override func dives(_ w: SettleWindow, _ s: Settle) -> Bool { if w.moving > 0.08 { inside = max(inside, 6) }; return false }
    override func startled(_ s: Settle) -> Bool { if inside <= 0 { roll.v += (s.pointer.x < ground.x ? -1 : 1) * 1.6 }; inside = max(inside, s.roll(5, 11)); return false }
    override var quick: Bool { super.quick || abs(roll.v) > 0.6 }

    private func ideal(_ i: Int) -> Float { spot.x + grow * side * [8.0, 14.5][i % 2] }
    override func ready(_ s: Settle) { side = s.roll() < 0.5 ? -1 : 1; turn.x = side; for i in feet.indices { feet[i] = SettleCarveFoot(ideal(i)) }; goal = spot.x; rest = s.roll(1, 4) }
    override func live(_ dt: Float, _ s: Settle, _ w: SettleWindow) {
        inside -= dt
        let hid = inside > 0
        // in at once; out again bit by bit: the eyes first, then the rest of it
        eyes.go(inside > 1.6 ? 0 : 1, inside > 1.6 ? 4 : 0.8, 0.9, dt)
        out.go(hid ? 0 : 1, hid ? 4 : 0.7, 0.95, dt)
        lift.go(hid ? 0 : 1, hid ? 3.2 : 0.8, hid ? 0.35 : 0.9, dt)
        var v: Float = 0
        if !hid, out.x > 0.9, sink.x < 0.1 {
            let d = goal - spot.x
            if abs(d) < 1 || d * side < 0 {
                rest -= dt
                if rest < 0 {
                    rest = s.roll(3, 12)
                    let r = room(home, s), next = spot.x + side * 20
                    if s.roll() < 0.3 || next < r.from || next > r.to { side = -side }
                    goal = max(r.from, min(r.to, spot.x + side * s.roll(20, 70)))
                }
            } else {
                // it leans into its shell and pulls: a heave, a short halt
                stride += dt * 1.5
                v = side * 17 * max(0, sinf(stride * 2 * .pi)) * min(1, abs(d) / 6 + 0.2)
            }
        }
        spot.x += v * dt
        turn.go(side, 0.7, 1, dt)
        // the shell swings: with each heave, and by itself when it is dropped or its window is dragged
        roll.v -= sway.v * 0.05 * dt * 60 * 0.12
        roll.go(hid ? 0 : -v * 0.006 + 0.03 * sinf(t * 0.8 + own), 1.5, hid ? 0.16 : 0.5, dt)
        roll.x = max(-0.55, min(0.55, roll.x))
        for i in feet.indices { feet[i].step(to: ideal(i) + v * 0.12, slack: 3.4, over: 0.18, free: feet[(i + 1) % 4].k >= 1 && feet[(i + 3) % 4].k >= 1, dt) }
    }
    override func touch(_ s: Settle) {
        let k = 1 - min(1, sink.x * 2)
        s.contact(at: ground, width: 26 * zoom(s), dark: 0.36 * k)
        if out.x > 0.7 { for f in feet where f.k >= 1 { s.contact(at: ground + V2((f.x - spot.x) * s.zoom, 0), width: 5 * zoom(s), dark: 0.28 * k) } }
    }
    override func pose(_ u: inout SettleCarveU, _ s: Settle) {
        let falling = mode == .falling, o = max(0, min(1, falling ? 0 : out.x)), e = max(0, min(1, falling ? 0 : eyes.x)), f = turn.x
        // (rocking, it rolls on its round belly: the middle moves the other way)
        let r = roll.x, y = 5.9 + 0.5 * lift.x - sink.x * tall + bob.x * 0.4
        u.body(at: V3(-f * 6.0 - r * 7 + sway.x * 0.8, y, 0), roll: r - f * 0.10 * lift.x, turn: (1 - f) * 0.5 * .pi + (f > 0 ? -0.42 : 0.42) * abs(f))
        u.a = V4(9.8, -2.4, 0.8, 0); u.box = V4(4, 4, 4, 4)
        // a tube that winds up round the shell's axis, narrower with every turn
        func coil(_ a: Float) -> (V3, Float) {
            let k = expf(-0.088 * a), r = 6.0 * k * (1 - 0.5 * smooth(14, 17, a)), high = 13.6 * (1 - k)
            return (u.on(V3(cosf(a) * r * 0.62 - high * 0.42 + 0.6, high, sinf(a) * r * 0.62)), r)
        }
        for k in 0..<14 { let p = coil(Float(k) * 1.2), q = coil(Float(k + 1) * 1.2); rod(p.0, p.1, q.0, q.1) }
        let door = u.on(V3(5.6, -2.2, 0.8)), mouth = u.on(V3(9.0, -2.4, 0.8)), ahead = f >= 0 ? Float(1) : -1
        func pulled(_ p: V3, _ k: Float) -> V3 { simd_mix(door, p, V3(repeating: k)) }
        for i in 0..<4 {
            let z: Float = i < 2 ? 3.6 : -3.2, hip = pulled(mouth + V3(0, 0, z * 0.4), o)
            let foot = pulled(V3((feet[i].x - spot.x) / grow, -0.6 + feet[i].lift * 1.6, z * 1.9), o)
            let knee = simd_mix(door, settleCarveKnee(hip, foot, 6.4, 8.6, V3(ahead * 0.3, 1, 0)), V3(repeating: o))
            rod(hip, 1.10 * (0.4 + 0.6 * o), knee, 0.85 * (0.4 + 0.6 * o)); rod(knee, 0.8 * (0.4 + 0.6 * o), foot, 0.32)
        }
        for k in 0...1 {
            // shut in, the big claw stays in the door
            let big: Float = k == 0 ? 0.92 : 0.7, z: Float = k == 0 ? 2.2 : -2.0, stir = 0.5 * sinf(t * 1.3 + Float(k) * 2 + own)
            let wrist = simd_mix(u.on(V3(6.4, -2.6, 1.8)), mouth + V3(ahead * 2.6, -0.4 + stir * 0.4, z), V3(repeating: o))
            let palm = simd_mix(u.on(V3(k == 0 ? 8.6 : 5.6, -3.2, 2.2)), mouth + V3(ahead * 5.2, -1.0 + stir, z * 1.2), V3(repeating: o)), d = simd_normalize(palm - wrist + V3(0, 0, 0.01))
            rod(wrist, 1.5 * big, palm, 2.1 * big); rod(palm, 1.6 * big, palm + d * (3.6 * big) + V3(0, -0.5 * big, 0), 0.5); rod(palm + V3(0, 0.5 * big, 0), 1.1 * big, palm + d * (3.3 * big) + V3(0, (1.2 + 0.4 * stir) * big, 0), 0.45)
        }
        for z in [Float(1.8), -1.4] {
            // (one a little ahead of the other, so both are seen from the side)
            let look = V3(0.5 * sinf(t * 0.5 + own + z) + (z < 0 ? ahead * 2.6 : 0), z < 0 ? 0.7 : 0, 0)
            rod(simd_mix(door, mouth + V3(ahead * 1.0, 1.8, z), V3(repeating: e)), 0.75, simd_mix(door, mouth + V3(ahead * 4.0, 6.6, z * 1.6) + look, V3(repeating: e)), 0.7)
        }
        for z in [Float(1.0), -1.0] {
            let w = 1.2 * sinf(t * 1.7 + z * 2 + own) + 0.6 * sinf(t * 4.1 + z)
            rod(simd_mix(door, mouth + V3(ahead * 1.6, 0.8, z), V3(repeating: e * o)), 0.34, simd_mix(door, mouth + V3(ahead * (9.5 + 0.3 * w), 4.0 + w, z * 3), V3(repeating: e * o)), 0.2)
        }
    }
}

// ------------------------------------------------------------------ the frog
/// First two eyes over the edge, then it jumps up and sits. Its throat goes in and out; it blinks as frogs do, eyes and all;
/// now and then a short hop. Come close and it is gone in one long leap.
final class SettleFrogs: SettleKind {
    static let name = "frog"
    static let needs = SettleNeeds(width: 60, height: 60, still: 45, atMost: 1, corner: 40)
    /// Rather in the evening and in the wet, when the butterflies are away; not in the cold.
    static func wants(_ n: SettleNow) -> Float {
        guard n.place == Place.pond || n.place == Place.field, !n.snowing, n.season.snow < 0.1 else { return 0 }
        return min(1, 0.22 + 0.45 * (n.dusk + n.night) + 0.5 * n.wet) * (1 - 0.6 * n.season.bare)
    }
    private let pso: MTLRenderPipelineState
    init(gpu: GPU) throws { pso = try Settle.pso(gpu, "settle_carve_vs", "settle_frog_fs") }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { spot.map { Frog(at: $0, tall: 21, width: 52, grow: 1.6, on: s, settled: settled) } }
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) { SettleCreeper.draw(e, guests, pso, on: s) }
}
private final class Frog: SettleCreeper {
    private var side: Float = 1, turn = SettleCarveSpring(), crouch = SettleCarveSpring(), reach = SettleCarveSpring(), pitch = SettleCarveSpring()
    /// in the air: where from the edge, how fast (points); ready: how long until it lets go
    private var hop: (p: V2, v: V2)?, set: Float = 0, off: V2?, bye = false
    private var next: Float = 8, blink: Float = 3, lid = SettleCarveSpring(), throat: Float = 0, calm: Float = 0
    private lazy var home = spot.x
    override var peek: (Float, Float) { (0.47, 4) }
    override var heavy: (pull: Float, most: Float) { (1500, 1500) }
    override var quick: Bool { super.quick || hop != nil || off != nil }
    override var loose: Bool { hop != nil }
    private lazy var level = Float(1692) * (0.16 + 0.05 * sinf(own))
    /// (only where it falls from well above it, and only once it is off its edge)
    override var water: Float? { drop }
    private var drop: Float?
    override func dives(_ w: SettleWindow, _ s: Settle) -> Bool { if mode == .here, w.moving > 0.12 { jump(away: w.vel.x > 0 ? -1 : 1, s) }; return mode != .here && w.moving > 0.1 }
    override func startled(_ s: Settle) -> Bool { if mode == .here { jump(away: s.pointer.x > ground.x ? -1 : 1, s); return false }; return true }
    override func goes(_ s: Settle) -> Bool { jump(away: ground.x < s.size.x * 0.5 ? -1 : 1, s); return true }
    /// off the edge in one leap, to land behind the window
    private func jump(away want: Float, _ s: Settle) {
        guard !bye, let w = s.window(spot.window) else { return }
        // (it takes the side where the edge goes on, and no longer a leap than that)
        let room = { (d: Float) in (d < 0 ? self.spot.x : w.width - self.spot.x) - 40 }, away = room(want) > 150 || room(want) > room(-want) ? want : -want
        bye = true; side = away; plunge();  off = V2(away * min(330, max(60, room(away) / 0.75)), 560); set = 0.07
    }
    override func plunge() { drop = ground.y > level + 160 ? level : nil }
    override func ready(_ s: Settle) {
        side = s.roll() < 0.5 ? -1 : 1; turn.x = side; next = s.roll(6, 16); bye = false; wet = false; drop = nil
        // from its look-out up onto the edge
        if sink.x > 0.2 { hop = (V2(0, -sink.x * tall * zoom(s)), V2(0, 470)); sink = SettleCarveSpring(); reach.x = 1 }
    }
    override func live(_ dt: Float, _ s: Settle, _ w: SettleWindow) {
        turn.go(side, bye ? 5 : 2.2, 0.9, dt); calm += dt
        if var h = hop {
            // (in the air it goes its own way, whatever the window does under it)
            h.v.y -= 1750 * dt; h.p += (h.v - w.vel) * dt; hop = h
            reach.go(h.v.y > -120 ? 1 : 0.25, 9, 0.8, dt); crouch.go(0, 6, 0.8, dt); pitch.go(max(-0.5, min(0.55, h.v.y * 0.0011)), 6, 0.9, dt)
            if h.v.y < 0, h.p.y <= 0, !bye {
                // down on all fours, and the legs take it up
                spot.x += h.p.x; hop = nil; crouch.v = 14; reach.go(0, 9, 1, dt); calm = 0
            } else if bye, h.p.y < -tall * zoom(s) * 1.1, abs(spot.x + h.p.x - w.width * 0.5) < w.width * 0.5 - 20 || under(ground + h.p, s) {
                // out of sight behind its window (or, if that was pulled away, off the screen)
                spot.x += h.p.x; hop = nil; off = nil; sink.x = 1.06; sink.v = 0; hide(s.roll(25, 80)) }
            return
        }
        if let v = off {
            set -= dt; crouch.go(1, 9, 1, dt)
            if set <= 0 { hop = (V2(), v); off = nil }
            return
        }
        reach.go(0, 8, 0.8, dt); pitch.go(0, 4, 0.7, dt)
        crouch.go(wary * 0.55 + 0.04 * sinf(t * 1.4), 3, 0.55, dt)
        throat += dt * (calm < 3 ? 2.6 : 1.5)
        blink -= dt
        if blink < 0 { blink = s.roll(2.5, 9) }
        lid.go(blink < 0.16 || calm < 0.05 ? 0 : 1, 7, 1, dt)
        next -= dt
        if next < 0, sink.x < 0.05 {
            next = s.roll(12, 40)
            if s.roll() < 0.4 { side = -side } else {
                let r = room(home, s), d = side * s.roll(22, 48)
                if spot.x + d > r.from, spot.x + d < r.to { off = V2(d / 0.30, 262); set = 0.16 } else { side = -side }
            }
        }
    }
    override func touch(_ s: Settle) { if hop == nil { s.contact(at: ground, width: 34 * zoom(s), dark: 0.38 * (1 - min(1, sink.x * 2))) } }
    override func pose(_ u: inout SettleCarveU, _ s: Settle) {
        let f = turn.x, falling = mode == .falling, r = falling ? 0.8 + 0.2 * sinf(t * 9) : max(0, min(1.1, reach.x)), c = max(-0.3, min(1.2, crouch.x))
        let at = (hop?.p ?? V2()) / zoom(s)
        let a = (1 - f) * 0.5 * Float.pi + (f > 0 ? -0.72 : 0.72) * min(1, abs(f))
        u.body(at: V3(at.x, at.y - sink.x * tall, 0), roll: pitch.x * (f > 0 ? 1 : -1), turn: a)
        u.box = V4(4, 0, 4, 17)
        // (its feet stay where they are while the body gives)
        let give = V3(sway.x * f, -1.7 * c + bob.x * 0.6 + 0.12 * sinf(t * 2.1), 0)
        let puff = hop == nil ? 0.5 + 0.5 * sinf(throat * 2 * .pi) : 0.2, open = max(0, min(1, falling ? 1 : lid.x))
        u.a = V4(puff, open, 0, 0); u.b = V4(5.9 + give.x, 12.3 + give.y - 1.2 * (1 - open), 3.3, 1.95)
        func b(_ x: Float, _ y: Float, _ z: Float) -> V3 { u.on(V3(x, y, z) + give) }
        rod(b(-6.2, 4.4, 0), 4.0, b(1.5, 7.2, 0), 4.7); rod(b(4.2, 9.4, 0), 4.1, b(8.2, 9.3, 0), 2.7)
        let z2: [Float] = [1, -1]
        var foot: [V3] = [], ankle: [V3] = [], knee: [V3] = []
        for z in z2 {
            // sitting they are folded like a Z; in a leap they trail straight behind
            let sat = V3(-6.8, 1.6, 6.6 * z), gone = V3(-15.5, 0.2, 3.4 * z)
            ankle.append(u.on(simd_mix(sat, gone, V3(repeating: r)))); knee.append(b(mixf(1.6, -8.6, r), mixf(4.6, 2.6, r), mixf(7.4, 4.4, r) * z))
            foot.append(u.on(simd_mix(V3(0.2, 0.3, 8.0 * z), V3(-22.0, -1.2, 3.8 * z), V3(repeating: r))))
        }
        for k in 0...1 { rod(b(-5.6, 4.2, 3.0 * z2[k]), 2.5, knee[k], 1.9) }
        for k in 0...1 { rod(knee[k], 1.7, ankle[k], 1.15) }
        for k in 0...1 { rod(ankle[k], 1.0, foot[k], 0.75) }
        for k in 0...1 { for j in -1...1 {
            let d = simd_mix(V3(3.6, -0.1, 1.9 * Float(j)), V3(-3.6, -0.6, 1.3 * Float(j)), V3(repeating: r))
            rod(foot[k], 0.55, u.on(own(u, foot[k]) + d), 0.55)
        } }
        var hand: [V3] = [], elbow: [V3] = []
        for z in z2 {
            hand.append(u.on(simd_mix(V3(5.6, 0.4, 4.6 * z), V3(5.5, 2.4, 4.4 * z), V3(repeating: r)))); elbow.append(b(mixf(2.6, 0.4, r), mixf(2.9, 3.6, r), 5.6 * z))
        }
        for k in 0...1 { rod(b(2.8, 6.0, 3.4 * z2[k]), 1.6, elbow[k], 1.2) }
        for k in 0...1 { rod(elbow[k], 1.15, hand[k], 0.8) }
        for k in 0...1 { for j in [Float(-0.8), 1] { rod(hand[k], 0.5, u.on(own(u, hand[k]) + V3(2.1, -0.25, 1.5 * j)), 0.5) } }
    }
    private func own(_ u: SettleCarveU, _ p: V3) -> V3 {
        let q = p - V3(u.ax.w, u.ay.w, u.az.w)
        return V3(q.x * u.ax.x + q.y * u.ax.y + q.z * u.ax.z, q.x * u.ay.x + q.y * u.ay.y + q.z * u.ay.z, q.x * u.az.x + q.y * u.az.y + q.z * u.az.z)
    }
}

// ------------------------------------------------------------------ the brass beetle
/// Wound up, it walks along the edge in time with the clock, slower and slower as its spring runs down; then it stands, the
/// key turns back by itself with a purr, and on it goes.
final class SettleBeetles: SettleKind {
    static let name = "beetle"
    static let needs = SettleNeeds(width: 60, height: 40, still: 45, atMost: 1, corner: 44)
    static func wants(_ n: SettleNow) -> Float { n.place == Place.clock ? 0.6 : 0 }
    private let pso: MTLRenderPipelineState
    init(gpu: GPU) throws { pso = try Settle.pso(gpu, "settle_carve_vs", "settle_beetle_fs") }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { spot.map { Beetle(at: $0, tall: 24, width: 52, grow: 1.35, on: s, settled: settled) } }
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) { SettleCreeper.draw(e, guests, pso, on: s) }
}
private final class Beetle: SettleCreeper {
    private var feet = [SettleCarveFoot](repeating: SettleCarveFoot(), count: 6)
    private var side: Float = 1, turn = SettleCarveSpring(), nod = SettleCarveSpring(), low = SettleCarveSpring(), key = SettleCarveSpring()
    /// what is left in the spring (1 … 0), the beat, how far the key has turned, how long it stands or winds
    private var force: Float = 1, beat: Float = 0, wound: Float = 0, stand: Float = 0, wind: Float = 0
    private lazy var home = spot.x
    override var peek: (Float, Float) { (0.60, 2.4) }
    private func ideal(_ i: Int) -> Float { spot.x + grow * side * [8.2, 0.6, -8.4][i % 3] }
    override func ready(_ s: Settle) { side = s.roll() < 0.5 ? -1 : 1; turn.x = side; for i in feet.indices { feet[i] = SettleCarveFoot(ideal(i)) }; force = s.roll(0.6, 1); stand = 0.6 }
    override func live(_ dt: Float, _ s: Settle, _ w: SettleWindow) {
        turn.go(side, 1.1, 0.9, dt); key.go(wound, 11, 0.5, dt); low.go(wary, 3, 0.8, dt)
        if wind > 0 {
            wind -= dt; wound -= dt * 15 * smooth(0, 0.4, wind)
            if wind <= 0 { force = 1; stand = s.roll(0.5, 1.4) }
        } else if stand > 0 {
            stand -= dt
            if stand <= 0, force <= 0 { wind = s.roll(1.6, 2.4) }
        } else if sink.x < 0.1, wary < 0.4 {
            // five beats a second at first; each one lets the wheels go a single tooth
            let was = beat; beat += dt * mixf(1.6, 5, force)
            if beat.rounded(.down) != was.rounded(.down) {
                force -= 0.022; wound += 0.34; nod.v += 0.5
                let r = room(home, s)
                if side > 0 ? spot.x >= r.to - 3 : spot.x <= r.from + 3 { side = -side; stand = 0.9 }
                if force <= 0 { force = 0; stand = s.roll(3, 9) }
            }
            let f = beat - beat.rounded(.down)
            spot.x += side * 2.6 * grow * dt * mixf(1.6, 5, force) * 6 * f * (1 - f) * smooth(0.6, 1, abs(turn.x))
        }
        nod.go(0, 5, 0.4, dt)
        for i in feet.indices { feet[i].step(to: ideal(i) + side * 1.5, slack: 2.7, over: 0.09, free: feet[(i + 1) % 6].k >= 1 && feet[(i + 3) % 6].k >= 1, dt) }
    }
    override func touch(_ s: Settle) {
        let k = 1 - min(1, sink.x * 2)
        s.contact(at: ground, width: 32 * zoom(s), dark: 0.40 * k)
        for f in feet where f.k >= 1 { s.contact(at: ground + V2((f.x - spot.x) * s.zoom, 0), width: 5 * zoom(s), dark: 0.3 * k) }
    }
    override func pose(_ u: inout SettleCarveU, _ s: Settle) {
        let f = turn.x, a = (1 - f) * 0.5 * Float.pi + (f > 0 ? -0.36 : 0.36) * min(1, abs(f))
        u.body(at: V3(sway.x * 0.5, 6.4 - low.x * 1.8 - sink.x * tall + bob.x * 0.3, 0), roll: nod.x * 0.25 * f - sway.x * 0.02, nod: 0.30 * cosf(a), turn: a)
        u.box = V4(14, 8, 14, 15.5); u.a = V4(key.x, 0, 0, 0)
        let hang = smooth(0.6, 0.95, sink.x)
        for i in 0..<6 {
            let z: Float = i < 3 ? 1 : -1, k = i % 3, hip = u.on(V3([5.6, 0.2, -6.2][k], -1.7, 4.6 * z))
            var foot = V3((feet[i].x - spot.x) / grow, -0.6 + feet[i].lift * 1.8 - 9 * hang, 8.4 * z)
            if mode == .falling { foot = hip + V3([3, 0, -3][k], -4, 3 * z) }
            let knee = settleCarveKnee(hip, foot, 5.0, 6.4, V3([0.35, 0, -0.35][k] * f, 1, 0.3 * z))
            rod(hip, 1.0, knee, 0.85); rod(knee, 0.75, foot, 0.45)
        }
        for z in [Float(1), -1] {
            let w = 0.5 * nod.x * 4 + 0.4 * sinf(t * 0.9 + z)
            rod(u.on(V3(12.2, 0.4, 1.3 * z)), 0.4, u.on(V3(17.2, 4.2 + w, 3.6 * z)), 0.38)
        }
        rod(u.on(V3(-3.4, 5.6, 0)), 0.95, u.on(V3(-3.4, 9.6, 0)), 0.8)
    }
}

// ------------------------------------------------------------------ the paper crane
/// It comes up from behind the window folded flat, and unfolds: neck and tail to either side, the head, then the wings, and
/// its body rounds out. The air plays with its wings. Frighten it and it folds up again and is gone.
final class SettleCranes: SettleKind {
    static let name = "crane"
    static let needs = SettleNeeds(width: 80, height: 70, still: 45, atMost: 1, corner: 44)
    static func wants(_ n: SettleNow) -> Float { n.place == Place.paper && n.wet < 0.05 ? 0.6 : 0 }
    private let pso: MTLRenderPipelineState, gpu: GPU
    init(gpu: GPU) throws { self.gpu = gpu; pso = try Settle.pso(gpu, "settle_crane_vs", "settle_crane_fs") }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { spot.map { Crane(at: $0, tall: 34, width: 66, grow: 1.3, on: s, settled: settled) } }
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) {
        for case let g as Crane in guests where g.shows && g.mode != .falling { g.touch(s) }
        s.drawContacts(e)
        e.setRenderPipelineState(pso)
        // (its pieces pass behind and in front of one another)
        e.setDepthStencilState(gpu.depthWrite)
        for case let g as Crane in guests where g.shows {
            let v = g.pieces(s)
            var u = V4(g.ground.y, 16 * g.zoom(s), 0, 0)
            e.setVertexBytes(&u, length: MemoryLayout<V4>.stride, index: 3); e.setFragmentBytes(&u, length: MemoryLayout<V4>.stride, index: 3)
            e.setVertexBytes(v, length: MemoryLayout<V4>.stride * v.count, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: v.count / 2)
        }
        e.setDepthStencilState(gpu.depthOff)
    }
}
private final class Crane: SettleCreeper {
    /// how far each hinge has opened: neck, tail, head, the two wings, the body
    private var neck = SettleCarveSpring(), tail = SettleCarveSpring(), head = SettleCarveSpring(), wing = [SettleCarveSpring(), SettleCarveSpring()], tips = [SettleCarveSpring(), SettleCarveSpring()], body = SettleCarveSpring()
    private var since: Float = 0, shut: Float = 0, rock = SettleCarveSpring(), side: Float = 1
    private var out: [V4] = []
    override var heavy: (pull: Float, most: Float) { (420, 95) }
    override var peek: (Float, Float) { (0.72, 1.6) }
    override var speed: (Float, Float, Float) { (1.9, 0.6, 0.42) }
    override var quick: Bool { super.quick || (since > 1 && since < 7) || abs(wing[0].v) > 1.2 }
    override func ready(_ s: Settle) {
        side = hash2i(Int32(own), 8) < 0.5 ? -1 : 1; since = 0
        if sink.x < 0.1 { since = 20; neck.x = 1; tail.x = 1; head.x = 1; body.x = 1; for k in 0...1 { wing[k].x = 1; tips[k].x = 1 } }
    }
    override func dives(_ w: SettleWindow, _ s: Settle) -> Bool { if w.moving > 0.10 { fold(w.moving > 0.5 ? 0.25 : 0.4) }; return false }
    override func startled(_ s: Settle) -> Bool { fold(0.4); return false }
    override func goes(_ s: Settle) -> Bool { fold(0.5); return true }
    /// up it folds; when it is flat it slips behind the edge
    private func fold(_ t: Float) { if shut <= 0 { shut = t } }
    override func live(_ dt: Float, _ s: Settle, _ w: SettleWindow) {
        since += dt
        if shut > 0 {
            shut -= dt
            hinges(dt, 0, 0, 0, 0, 0, 5.5)
            if shut <= 0 { hide(s.roll(12, 35)); since = 0; return }
        } else {
            let u = since
            hinges(dt, smooth(1.6, 2.5, u), smooth(2.0, 2.9, u), smooth(3.0, 3.6, u), smooth(3.7, 5.2, u), smooth(3.9, 5.6, u), 1.5)
        }
        // the air gets under its wings
        let air = s.air(at: ground + V2(0, 20)), gust = air.x * 0.0035 + abs(s.pointerVel.x) * 0.00012 * s.world.desk.over * expf(-simd_length_squared(s.pointer - ground) / 40000)
        for k in 0...1 { wing[k].v += (vnoise(t * 0.9, own + Float(k) * 9) - 0.5) * (1.2 + abs(gust) * 14) * dt * wing[k].x }
        rock.go(max(-0.16, min(0.16, gust * 0.25)) * body.x - sway.x * 0.03, 1.3, 0.25, dt)
    }
    private func hinges(_ dt: Float, _ n: Float, _ ta: Float, _ h: Float, _ w: Float, _ b: Float, _ hz: Float) {
        neck.go(n, hz, 0.6, dt); tail.go(ta, hz, 0.6, dt); head.go(h, hz * 1.2, 0.6, dt); body.go(b, hz * 0.8, 0.8, dt)
        for k in 0...1 { wing[k].go(w, hz * (k == 0 ? 0.75 : 0.68), 0.45, dt); if wing[k].x < 0 { wing[k].x = 0; wing[k].v = 0 }; tips[k].go(wing[k].x, hz * 0.9, 0.4, dt) }
    }
    override func touch(_ s: Settle) { s.contact(at: ground, width: (8 + 14 * body.x) * zoom(s), dark: 0.34 * (1 - min(1, sink.x * 2))) }

    /// three quarters from the side: neck, tail and both wings show clear of one another
    private lazy var yaw = 0.36 + 0.14 * hash2i(Int32(own), 9)
    /// All its flat pieces, three corners each.
    func pieces(_ s: Settle) -> [V4] {
        out.removeAll(keepingCapacity: true)
        let open = max(0, min(1.1, body.x)), puff = 0.35 + 4.6 * open, turned = side > 0 ? yaw * open : .pi - yaw * open, k = zoom(s)
        var u = SettleCarveU()
        u.body(at: V3(sway.x * 0.4, -sink.x * tall, 0), roll: rock.x + angle, nod: 0.52 * open * (side > 0 ? 1 : -1), turn: turned)
        func at(_ p: V3) -> V3 { let q = u.on(p); return V3(ground.x + q.x * k, ground.y + (q.y - 0.4) * k, q.z * k) }
        /// a piece with its coloured side toward `face`; e: how far each corner is from the gilded edge
        func piece(_ a: V3, _ b: V3, _ c: V3, _ face: V3, _ e: V3, _ deep: V3 = V3()) {
            var n = simd_cross(b - a, c - a); n /= max(simd_length(n), 1e-4)
            if simd_dot(n, face) < 0 { n = -n }
            let m = u.on(n) - V3(u.ax.w, u.ay.w, u.az.w)
            for (p, d, i) in [(a, e.x, deep.x), (b, e.y, deep.y), (c, e.z, deep.z)] { out.append(V4(at(p), d)); out.append(V4(m, i)) }
        }
        let none = V3(9, 9, 9)
        // the body: two sides that bulge apart
        let k1 = V3(-3.2 * open, 0, 0), k2 = V3(3.2 * open, 0, 0), top = V3(0, 13.4 - 1.2 * open, 0)
        for z in [Float(1), -1] {
            // (folded flat, neck and tail lie between the two)
            let f = V3(-6.4, 8.6, 0.6 * max(0, 1 - open) * z), b = V3(6.4, 8.6, f.z)
            let m = V3(0, 6.6, puff * z), o = V3(0, 0, z)
            piece(k1, k2, m, o, none, V3(0.5, 0.5, 0)); piece(k1, m, f, o, none, V3(0.5, 0, 0.3)); piece(k2, b, m, o, none, V3(0.5, 0.3, 0)); piece(f, m, top, o, none, V3(0.3, 0, 0)); piece(m, b, top, o, none, V3(0, 0.3, 0))
        }
        // neck and tail: narrow, folded along their length
        for (dir, a, isNeck) in [(Float(-1), neck.x, true), (Float(1), tail.x, false)] {
            let lean = a * (isNeck ? 0.66 : 0.95), d = V3(dir * sinf(lean), cosf(lean), 0), side = V3(dir * cosf(lean), -sinf(lean), 0)
            let root = V3(dir * 3.4, 4.6, 0), long: Float = isNeck ? 21.5 : 22, wide = 0.1 + 1.3 * a
            func along(_ t: Float, _ x: Float, _ z: Float) -> V3 { root + d * (long * t) + side * x + V3(0, 0, z) }
            let bend: Float = isNeck ? 0.74 : 1, w = 1 - bend * (isNeck ? 0.88 : 1)
            for z in [Float(1), -1] {
                let r0 = along(0, 2.7, 0), r1 = along(bend, 2.7 * w, 0), e0 = along(0, -2.5, wide * z), e1 = along(bend, -2.5 * w, wide * w * z)
                let o = side * 0.4 + V3(0, 0, z)
                if isNeck { piece(r0, r1, e1, o, V3(5, 2, 0)); piece(r0, e1, e0, o, V3(5, 0, 0)) } else { piece(r0, r1, e0, o, V3(5, 0, 0)) }
                if isNeck {
                    // the beak folds down out of the neck
                    let h = head.x * 1.95, q = d * cosf(h) + side * sinf(h), base = (r1 + e1) * 0.5
                    piece(r1, base + q * 6.6, e1, o, V3(3, 0.6, 0))
                }
            }
        }
        // the wings: up against each other at first, then out to both sides, the tips a little behind
        for i in 0...1 {
            let z: Float = i == 0 ? 1 : -1, w = wing[i].x, a = w * 0.98, a2 = a + 0.36 * tips[i].x + (tips[i].x - w) * 0.8
            let up1 = V3(0, cosf(a), sinf(a) * z), up2 = V3(0, cosf(a2), sinf(a2) * z), z0 = V3(0, 0, (0.45 + puff * 0.22) * z), base: Float = 9.4
            let lift = V3(0, 0, 0.12 * z) , bend: Float = 0.52 * 23, valley = 0.9 * open
            let rf = V3(-5.6, base - 0.8, 0) + z0, rb = V3(5.6, base - 0.8, 0) + z0, rm = V3(0, base - valley, 0) + z0
            let mf = V3(-3.9, base, 0) + z0 + up1 * bend, mb = V3(4.3, base, 0) + z0 + up1 * bend, mm = V3(0.2, base - valley * 0.5, 0) + z0 + up1 * bend
            let tip = (mf + mb) * 0.5 + up2 * 11.5 + V3(1.6, 0, 0) + lift
            let o = V3(0, sinf(a) + 0.01, -cosf(a) * z)      // (the coloured side is on top once they are down)
            piece(rf, rm, mm, o, V3(0, 5, 4), V3(0.5, 0.6, 0)); piece(rf, mm, mf, o, V3(0, 4, 0), V3(0.5, 0, 0)); piece(rm, rb, mm, o, V3(5, 0, 4), V3(0.6, 0.5, 0)); piece(rb, mb, mm, o, V3(0, 0, 4), V3(0.5, 0, 0))
            piece(mf, mm, tip, o, V3(0, 4, 0)); piece(mm, mb, tip, o, V3(4, 0, 0))
        }
        return out
    }
}
