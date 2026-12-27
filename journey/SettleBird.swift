// Clawper — a small bird on your windows: it comes in over the scene, flares, and lands on the top edge with a bend of its
// legs. Then it looks about, hops along, preens, wipes its bill, fluffs itself up and rests, and is off with a push of its legs
// when the pointer comes too near.
//
// Three birds: 0 a robin, 1 a tree sparrow, 2 a blue tit. All of its moving is worked out here, in points, as a small body with
// weight on two springy legs; the shape is made in 16_settle_bird.metal. Its own axes: x to its left, y up, z ahead.
import Foundation
import Metal
import simd

/// One bird for its shaders (struct SettleBird).
struct SettleBirdU {
    var at = V4(), side = V4(), up = V4(), ahead = V4(), head = V4(), headSide = V4(), headUp = V4(), headAhead = V4()
    var wing = V4(), beat = V4(), tail = V4()
}

final class SettleBirds: SettleKind {
    static let name = "bird"
    static let needs = SettleNeeds(width: 70, height: 66, still: 30, atMost: 1, corner: 44)
    fileprivate static let quills = 37, blurs = 5          // feathers in a wing; pictures of a beating one

    /// Dry daylight in the Meadow and above the clouds, most of all in the morning. A robin does not mind snow.
    static func wants(_ n: SettleNow) -> Float {
        guard n.place == Place.meadow || n.place == Place.clouds, n.wet < 0.05 || n.snowing else { return 0 }
        let light = smooth(5.8, 6.8, n.hour) * (1 - smooth(17.2, 18.2, n.hour))
        return light * (n.place == Place.meadow ? 0.7 : 0.5) * (n.morning ? 1.35 : 1) * (n.snowing ? 0.5 : 1)
    }

    private let gpu: GPU
    private let bodyPSO, quillPSO, limbPSO: MTLRenderPipelineState
    init(gpu: GPU) throws {
        self.gpu = gpu
        bodyPSO = try Settle.pso(gpu, "settle_bird_body_vs", "settle_bird_body_fs")
        quillPSO = try Settle.pso(gpu, "settle_bird_quill_vs", "settle_bird_quill_fs")
        limbPSO = try Settle.pso(gpu, "settle_bird_limb_vs", "settle_bird_limb_fs")
    }

    /// which bird came last: the next is another one
    private var last: Int?
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? {
        guard let spot else { return nil }
        let look = knobs.int("GUEST_LOOK") ?? last.map { ($0 + (s.roll() < 0.6 ? 1 : 2)) % 3 } ?? min(2, Int(s.roll() * 3))
        last = look
        return Bird(at: spot, look: s.now.snowing ? 0 : look, on: s, settled: settled)
    }

    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) {
        for case let g as Bird in guests { g.shade(on: s) }
        s.drawContacts(e)
        for case let g as Bird in guests {
            var u = g.uniforms(on: s)
            e.setVertexBytes(&u, length: MemoryLayout<SettleBirdU>.stride, index: 3)
            e.setFragmentBytes(&u, length: MemoryLayout<SettleBirdU>.stride, index: 3)
            // Wings and tail go under the body first, so nothing shows through its soft outline, and then once more over it,
            // wherever they are nearer. (The thin pictures of a beating wing only once.)
            e.setRenderPipelineState(quillPSO)
            tail(e)
            let legs = g.limbs(u, on: s)
            e.setRenderPipelineState(limbPSO)
            e.setVertexBytes(legs, length: MemoryLayout<V4>.stride * legs.count, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: legs.count / 2)
            e.setRenderPipelineState(quillPSO)
            wing(e, u, 1, over: false); wing(e, u, -1, over: false)
            e.setRenderPipelineState(bodyPSO); e.setDepthStencilState(gpu.depthWrite)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            e.setRenderPipelineState(quillPSO); e.setDepthStencilState(gpu.depthRead)
            if u.ahead.z < 0.1 { tail(e) }
            wing(e, u, 1, over: true); wing(e, u, -1, over: true)
            e.setDepthStencilState(gpu.depthOff)
        }
    }
    private func tail(_ e: MTLRenderCommandEncoder) { quills(e, V4(0, 1, 1, 0), 10) }
    private func wing(_ e: MTLRenderCommandEncoder, _ u: SettleBirdU, _ side: Float, over: Bool) {
        let open = side > 0 ? u.wing.x : u.wing.y, turn = side > 0 ? u.beat.x : u.beat.y
        // which face of it we see: the back of a folded wing points to the side, of a spread one upward
        let out = (u.side.z * side) * mixf(1, -sinf(turn), open) + u.up.z * open * cosf(turn)
        let blur = open > 0.4 ? smooth(0.06, 0.3, abs(u.beat.w)) : 0
        if blur > 0 {
            guard (u.side.z * side > 0) == over else { return }
            quills(e, V4(side, mixf(1, 0.40, blur), Float(SettleBirds.blurs), out > 0 ? 0 : 1), SettleBirds.quills * SettleBirds.blurs)
        } else {
            quills(e, V4(side, 1, 1, out > 0 ? 0 : 1), SettleBirds.quills)
        }
    }
    private func quills(_ e: MTLRenderCommandEncoder, _ part: V4, _ n: Int) {
        var p = part
        e.setVertexBytes(&p, length: MemoryLayout<V4>.stride, index: 4)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 16, instanceCount: n)
    }
}

// ------------------------------------------------------------------ one bird's life
private final class Bird: SettleGuest {
    private enum Mode { case coming, landing, sitting, going }
    private var mode = Mode.coming
    private let look: Int, own: Float, size: Float
    private var spot: SettleSpot, home: Float              // where it sits now, and where it first did (points from the window's left end)

    /// something with a little weight, pulled toward where it should be
    private struct Spring {
        var x: Float = 0, v: Float = 0
        init(_ x: Float = 0) { self.x = x }
        mutating func go(_ to: Float, _ hz: Float, _ damp: Float, _ dt: Float) {
            let w = 2 * Float.pi * hz
            v += (w * w * (to - x) - 2 * damp * w * v) * dt; x += v * dt
        }
    }
    /// which way something looks
    private struct Aim { var yaw: Float = 0, pitch: Float = 0, roll: Float = 0 }

    // the body: its middle, on the screen
    private var b = V3(), v = V3()
    private var yaw = Spring(), pitch = Spring(0.6), roll = Spring()
    private var fluff = Spring(0.25), sink = Spring(0.2), tailUp = Spring(), fan = Spring(), hang = Spring(), lift = Spring()
    // the head: it turns in quick starts and then holds still, whatever the body does
    private var h = V3(), aim = simd_quatf(angle: 0, axis: V3(0, 1, 0)), aimFrom = simd_quatf(angle: 0, axis: V3(0, 1, 0)), aimTo = simd_quatf(angle: 0, axis: V3(0, 1, 0))
    private var aimed = Aim(), aimT: Float = 1, aimLen: Float = 0.1, aimHold: Float = 0
    private var bill = Spring(), lid: Float = 0, blink: Float = 0, untilBlink: Float = 2
    // the wings
    private var open: Float = 0, phase: Float = 0, rate: Float = 12, wide: Float = 1, brake: Float = 0, whirr: Float = 0, trail: Float = 0
    private var flapping = true, flapT: Float = 0
    // the feet: on the edge (points from the window's left end), or in the air
    private struct Foot { var x: Float = 0, z: Float = 0, down = false, at = V3(), open: Float = 1 }
    private var feet = [Foot(), Foot()]
    private var tuck: Float = 0, oneLeg = Spring(), resting = 0
    private var t: Float = 0, shake: Float = 0
    private var left: Float = 0, ledge: Float = -999        // its window's left end and top, as last seen

    // flight
    private var route: [V3] = [], bold: Float = 1, side: Float = 1
    private var landT: Float = 0, landLen: Float = 1, landFrom = V3(), landVel = V3()
    private var stay: Float

    init(at s: SettleSpot, look: Int, on w: Settle, settled: Bool) {
        spot = s; home = s.x; self.look = look
        size = (look == 2 ? 0.92 : 1) * w.roll(0.97, 1.03)
        own = w.roll() * 100
        stay = w.roll(110, 330)
        see(w)
        side = w.roll() < 0.5 ? -1 : 1
        if settled {
            mode = .sitting; yaw.x = knobs.float("GUEST_YAW") ?? side * w.roll(0.6, 1.1); plant(w)
            b = seatAt(); pitch.x = 0.66
            h = headAt(); turn(Aim(yaw: yaw.x, pitch: 0, roll: 0), now: true)
            plan(w)
        } else {
            let from: Float = left + s.x < w.size.x * w.roll(0.4, 0.6) ? -1 : 1
            side = -from
            b = V3(from < 0 ? -50 : w.size.x + 50, min(w.size.y * 0.95, ledge + w.roll(150, 430)), -160)
            v = V3(-from * 520, -30, 40); yaw.x = -from * 1.5; pitch.x = 0.1; open = 1
            h = headAt(); turn(Aim(yaw: yaw.x, pitch: 0, roll: 0), now: true)
        }
    }

    var seat: SettleSeat? { mode == .going ? nil : SettleSeat(window: spot.window, x: spot.x, width: SettleBirds.needs.width) }
    var quick: Bool { mode != .sitting || hop != nil || launch != nil || abs(shake) > 0.002 || t < 0.5 }

    // ------------------------------------------------------------------ its build
    /// how high the middle of the body is over the edge when it stands at ease, and how long a leg is
    private var tall: Float { 22.8 * size }
    private var shin: Float { 11.5 * size }
    private var thigh: Float { 8.5 * size }
    private func see(_ s: Settle) {
        guard let w = s.window(spot.window) else { return }
        left = w.left; ledge = w.top + s.depth(w.id, at: spot.x) * 0.8
    }
    private func axes(_ y: Float, _ p: Float, _ r: Float) -> (side: V3, up: V3, ahead: V3) {
        let f = V3(sinf(y), 0, cosf(y)), a = f * cosf(p) + V3(0, sinf(p), 0), u = V3(0, cosf(p), 0) - f * sinf(p), s = simd_cross(u, a)
        return (s * cosf(r) + u * sinf(r), u * cosf(r) - s * sinf(r), a)
    }
    private var frame: (side: V3, up: V3, ahead: V3) { axes(yaw.x, pitch.x, roll.x + shake) }
    /// where the head belongs, on the neck; a bird that preens or picks bends it there (`neck`, in the body's own axes)
    private var neck = V3(), reach: Float = 0, dip = V3()
    private func headAt() -> V3 {
        let f = frame, air = mode == .sitting ? 0 : 1 - brake * 0.6, k = size * (1 - 0.07 * sink.x)
        let n = simd_mix(V3(0, 12.4, 13.6), V3(0, 8.5, 18.5), V3(repeating: air)) * k + neck * size
        return simd_mix(b + f.side * n.x + f.up * n.y + f.ahead * n.z, dip, V3(repeating: reach))
    }
    private func hip(_ i: Int) -> V3 { let f = frame; return b + (f.side * (i == 0 ? 4.4 : -4.4) - f.up * 9.0 - f.ahead * 1.5) * size }
    /// the middle of its feet
    private var stand: V3 { V3(left + (feet[0].x + feet[1].x) * 0.5, ledge, (feet[0].z + feet[1].z) * 0.5) }
    private func seatAt() -> V3 { let f = V3(sinf(yaw.x), 0, cosf(yaw.x)); return stand + f * 1.8 * size + V3(0, tall, 0) }
    /// where its feet go when it stands at `x` looking along `y`
    private func print(_ i: Int, _ x: Float, _ y: Float) -> (x: Float, z: Float) {
        let k: Float = i == 0 ? 4.6 : -4.6, a: Float = i == 0 ? 1.3 : -1.3
        return (x + (cosf(y) * k + sinf(y) * a) * size, (-sinf(y) * k + cosf(y) * a) * size)
    }
    private func plant(_ s: Settle) {
        for i in 0..<2 { let q = print(i, spot.x, yaw.x); feet[i] = Foot(x: q.x, z: q.z, down: true, at: V3(left + q.x, ledge, q.z)) }
    }

    // ------------------------------------------------------------------ each moment
    func step(_ dt: Float, on s: Settle) -> Bool {
        t += dt
        see(s)
        let before = stroke(1)
        switch mode {
        case .coming: fly(dt, s)
        case .landing: land(dt, s)
        case .sitting: sit(dt, s)
        case .going:
            fly(dt, s)
            bold += (1 - bold) * min(1, dt * 0.7)                  // (the fright wears off)
            if b.x < -70 || b.x > s.size.x + 70 || b.y > s.size.y + 70 || b.y < -70 { return false }
        }
        phase += rate * dt * 2 * .pi
        if phase > 1000 * .pi { phase -= 1000 * .pi }
        whirr = (stroke(1) - before) / dt * 0.0085
        legs(dt)
        head(dt, s)
        return true
    }
    /// the angle of a wing: down it pulls, up it comes back half closed
    private func stroke(_ side: Float) -> Float { 0.16 + 0.10 * brake + wide * (1.02 + 0.12 * brake) * sinf(phase) }
    /// how far it is spread just now
    private var spread: Float { ease(open) * (1 - 0.38 * max(0, cosf(phase)) * (1 - 0.6 * brake)) }

    // ---- in the air -------------------------------------------------------------------------------
    private func fly(_ dt: Float, _ s: Settle) {
        let cruise = 540 * bold
        guard mode == .going || s.window(spot.window) != nil else { leave(.startled, on: s); return }
        let seat = V3(left + spot.x, ledge + tall, 0)
        if mode == .coming, route.isEmpty {
            // near enough: from here it is one smooth curve down to its place
            let d = seat - b, far = simd_length(d)
            if far < 440 || (far < 640 && abs(d.x) < 200) {
                mode = .landing; landT = 0; landFrom = b; landVel = v; landLen = max(0.75, far / 300)
                side = d.x > 0 ? 1 : -1
                return
            }
        }
        let goal = route.first ?? seat + V3(b.x < seat.x ? -330 : 330, 170, -20)
        let d = goal - b, far = simd_length(d)
        if !route.isEmpty, far < 110 { route.removeFirst(); if route.isEmpty, mode == .going { route = [b + simd_normalize(v) * 900] }; return }
        // a few strokes, then a short bound with closed wings: up, and down again
        flapT -= dt
        if flapT < 0 { flapping.toggle(); flapT = flapping ? s.roll(0.34, 0.62) : s.roll(0.13, 0.24) }
        let beats = flapping || bold > 1.25
        open += ((beats ? 1 : 0) - open) * (1 - expf(-dt * (beats ? 34 : 26)))
        let air = s.air(at: V2(b.x, b.y))
        let want = d / max(far, 1) * cruise + V3(air.x * 0.4, air.y * 0.4 + (beats ? 75 : -210), 0)
        v += (want - v) * (1 - expf(-dt * (mode == .going ? 3.4 : 2.6)))
        b += v * dt
        rate += (12.5 * (0.75 + 0.25 * bold) - rate) * min(1, dt * 6); wide += (1 - wide) * min(1, dt * 8); brake += (0 - brake) * min(1, dt * 9)
        let turned = yaw.v
        yaw.go(atan2f(v.x, max(-abs(v.x) * 0.45, min(abs(v.x) * 0.5, v.z)) + 1), 2.2, 0.9, dt)
        pitch.go(0.10 + max(-0.35, min(0.75, v.y / 620)), 3, 0.8, dt)
        roll.go(max(-0.6, min(0.6, -turned * 0.18)), 2.4, 0.8, dt)
        settleBody(fluff: 0, sink: 0, tail: -0.02, fan: 0.12, hang: 0, lift: 0, dt)
        tuck += (1 - tuck) * min(1, dt * 7)
        follow(Aim(yaw: yaw.x, pitch: 0.02 + pitch.x * 0.3, roll: 0), dt)
    }
    private func settleBody(fluff a: Float, sink k: Float, tail u: Float, fan f: Float, hang g: Float, lift l: Float, _ dt: Float) {
        fluff.go(a, 0.75, 1, dt); sink.go(k, 1.1, 1, dt); tailUp.go(u, 4.2, 0.42, dt); fan.go(f, 3.2, 0.7, dt); hang.go(g, 2.2, 0.8, dt); lift.go(l, 2.4, 0.9, dt)
    }

    /// Down to the edge: slower and slower, the body upright, wings and tail spread against the air, legs stretched out.
    private func land(_ dt: Float, _ s: Settle) {
        guard let w = s.window(spot.window), w.moving < 0.05 else { leave(.startled, on: s); return }
        landT += dt
        let u = min(1, landT / landLen), L = landLen, end = V3(left + spot.x - side * 2, ledge + tall * 1.08, 0), vEnd = V3(side * 85, -95, 0)
        let u2 = u * u, u3 = u2 * u
        b = landFrom * (2 * u3 - 3 * u2 + 1) + landVel * (L * (u3 - 2 * u2 + u)) + end * (3 * u2 - 2 * u3) + vEnd * (L * (u3 - u2))
        v = landFrom * ((6 * u2 - 6 * u) / L) + landVel * (3 * u2 - 4 * u + 1) + end * ((6 * u - 6 * u2) / L) + vEnd * (3 * u2 - 2 * u)
        let toGo = L - landT, flare = smooth(0.62, 0.20, toGo), arms = toGo > 0.62 && u > 0.12 ? smooth(0.42, 0.55, vnoise(t * 3.1, own)) : 1
        open += (max(arms, flare) - open) * (1 - expf(-dt * 22))
        brake += (flare - brake) * min(1, dt * 14); wide += (mixf(0.85, 1.12, flare) - wide) * min(1, dt * 9); rate += (mixf(11, 13.5, flare) - rate) * min(1, dt * 8)
        yaw.go(mixf(atan2f(v.x, abs(v.x) * 0.25 + 1), side * 0.95, flare), 2.4, 0.9, dt)
        pitch.go(mixf(0.05 + v.y / 900, 1.12, flare), 3.4, 0.8, dt); roll.go(0, 3, 0.8, dt)
        settleBody(fluff: 0, sink: 0, tail: mixf(0, -0.42, flare), fan: 0.15 + 0.85 * flare, hang: 0, lift: 0, dt)
        tuck += ((toGo < 0.42 ? 0 : 1) - tuck) * (1 - expf(-dt * 13))
        follow(Aim(yaw: yaw.x, pitch: mixf(-0.1, -0.35, flare), roll: 0), dt)
        if u >= 1 {
            mode = .sitting
            for i in 0..<2 { let q = print(i, spot.x, yaw.x); feet[i].x = q.x; feet[i].z = q.z; feet[i].down = true }
            home = spot.x
            act = .arrive; actT = 0; actLen = s.roll(1.6, 2.6); aimHold = 0.16
        }
    }

    // ---- on the edge ------------------------------------------------------------------------------
    private enum Act { case arrive, look, hop, fluff, preen, wipe, pick, rest, dip, stretch }
    private var act = Act.look, actT: Float = 0, actLen: Float = 4, count = 0, beatT: Float = 0, beatLen: Float = 0.5, which: Float = 1, before = Act.look
    private struct Hop { var t: Float = 0, crouch: Float = 0.09, air: Float = 0.17, dx: Float, yaw0: Float, yaw1: Float, from: [Foot], up = false }
    private var hop: Hop?, gap: Float = 0, launch: Float?, away = V2(), wary: Float = 0, sinceLook: Float = 0

    private func plan(_ s: Settle) {
        before = act; actT = 0; beatT = 0; count = 0
        let cold: Float = s.now.snowing || s.now.morning ? 1.5 : 1
        let all: [(Act, Float)] = [(.look, 2.6), (.hop, 2.2), (.fluff, 0.7 * cold), (.preen, 1.2), (.wipe, 0.5), (.pick, 0.6), (.rest, 0.9 * cold), (.dip, 0.6), (.stretch, 0.4)]
        var r = s.roll() * all.reduce(0) { $0 + ($1.0 == before ? 0 : $1.1) }
        act = .look
        for (a, k) in all where a != before { if r < k { act = a; break }; r -= k }
        if let a = knobs["GUEST_ACT"] { act = ["look": .look, "hop": .hop, "fluff": .fluff, "preen": .preen, "wipe": .wipe, "pick": .pick, "rest": .rest, "dip": .dip, "stretch": .stretch][a] ?? act }
        // (the side of it that we see, mostly)
        which = (frame.side.z > 0 ? 1 : -1) * (s.roll() < 0.88 ? 1 : -1)
        switch act {
        case .arrive: break
        case .look: actLen = s.roll(3, 8)
        case .hop: count = 1 + Int(s.roll() * 3.99); actLen = 9; gap = 0
        case .fluff: actLen = s.roll(2.6, 3.6)
        case .preen: count = 2 + Int(s.roll() * 3); actLen = 99; beatLen = 0
        case .wipe: count = 3 + Int(s.roll() * 3); actLen = 0.4 + Float(count) * 0.20
        case .pick: count = 1 + Int(s.roll() * 3); actLen = Float(count) * 0.34 + 0.1
        case .rest: actLen = s.roll(12, 34); resting = s.roll() < 0.6 ? (frame.side.z > 0 ? 0 : 1) : -1
            turn(Aim(yaw: yaw.x * s.roll(0.3, 0.9), pitch: s.roll(-0.10, 0.04), roll: s.roll(-0.08, 0.08))); aimHold = s.roll(2, 5)
        case .dip: count = 1 + Int(s.roll() * 2.4); actLen = Float(count) * 0.34 + 0.4
        case .stretch: actLen = s.roll(2.0, 2.6)
        }
    }
    /// how far it may hop: the free piece of the edge it is on, and not too far from where it came down
    private func room(_ s: Settle) -> (Float, Float) {
        let r = s.room(spot.window, at: spot.x, width: SettleBirds.needs.width)
        return (max(home - 110, r.from), min(home + 110, r.to))
    }
    /// One hop by dx points, turning to look along `y`.
    private func jump(_ dx: Float, _ y: Float, _ s: Settle) {
        hop = Hop(crouch: s.roll(0.07, 0.10), air: 0.13 + min(0.07, abs(dx) * 0.003), dx: dx, yaw0: yaw.x, yaw1: y, from: feet)
    }

    private func sit(_ dt: Float, _ s: Settle) {
        guard let w = s.window(spot.window) else {
            // nothing under its feet any more: it opens its wings at once
            leave(.startled, on: s)
            if launch != nil { launch = 0; push(dt, s) }
            return
        }
        actT += dt; stay -= dt; sinceLook += dt
        // ---- what comes near
        let q = s.pointer - V2(b.x, b.y + 6), near = simd_length(q), fast = simd_length(s.pointerVel)
        if launch == nil {
            if (near < 74 && fast > 12) || (near < 165 && fast > 300) || w.moving > 0.12 { leave(.startled, on: s) }
            else if let r = s.rushing, simd_distance(r, V2(b.x, b.y)) < 260 { scare = r; leave(.startled, on: s) }
            else if stay < 0, hop == nil { leave(.travel, on: s) }
        }
        wary += ((near < 260 && fast > 30 ? 1 : 0) - wary) * min(1, dt * (near < 260 ? 6 : 0.35))
        // a hand coming slowly: it hops out of the way
        if wary > 0.6, near < 150, hop == nil, launch == nil, gap <= 0 {
            let d: Float = q.x > 0 ? -1 : 1, r = room(s), dx = d * s.roll(15, 24)
            if spot.x + dx > r.0, spot.x + dx < r.1 { jump(dx, d * s.roll(0.7, 1.1), s); gap = 0.5; act = .look; actT = 0; actLen = 4 }
        }
        gap -= dt

        // ---- how it holds itself, as long as nothing else says so
        var height = tall, lean: Float = 0.62, puff: Float = 0.22, down: Float = 0.15, tail: Float = -0.18, spreadTail: Float = 0.02, droop: Float = 0, raise: Float = 0, eyes: Float = 0
        neck += (neckTo - neck) * (1 - expf(-dt * 16))
        neckTo = V3(); var stoop: Float = 0
        let breath = sinf(t * 2.1 + own)
        height += 0.25 * breath
        var free = true                                     // it looks about as it likes
        switch act {
        case .arrive:
            height = tall * 1.04; puff = 0; down = 0; tail = -0.15 + 0.5 * bump(actT, 0.22, 0.10) - 0.2 * bump(actT, 0.46, 0.10); spreadTail = 0.5 * bump(actT, 0.2, 0.16)
        case .look: break
        case .hop:
            if hop == nil, gap <= 0 {
                if count <= 0 { actT = actLen + 1 } else {
                    count -= 1
                    let r = room(s)
                    var d: Float = yaw.x > 0 ? 1 : -1
                    let dx = s.roll(9, 21)
                    if spot.x + d * dx > r.1 || spot.x + d * dx < r.0 || (count == 0 && s.roll() < 0.3) { d = -d; jump(d * s.roll(2, 6), d * s.roll(0.55, 1.15), s) }
                    else { jump(d * dx, d * s.roll(0.7, 1.3), s) }
                    gap = 0.26 + (s.roll() < 0.35 ? s.roll(0.4, 1.3) : s.roll(0.05, 0.22))
                }
            }
        case .fluff:
            // it swells, shakes itself, and lets the feathers sink back into place
            puff = smooth(0, 0.7, actT) * 1.05 * (1 - 0.72 * smooth(1.5, 2.3, actT)); down = 0.7 * smooth(0, 0.8, actT) * (1 - smooth(1.4, 2.2, actT)); lean = 0.56
            let k = smooth(0.85, 1.0, actT) * (1 - smooth(1.25, 1.55, actT))
            shake = 0.17 * k * sinf((actT - 0.85) * 2 * .pi * 12.5); droop = 0.75 * k; raise = 0.22 * k * (0.5 + 0.5 * sinf(actT * 76)); spreadTail = 0.45 * k
            if k > 0.05 { free = false; eyes = 0.75 }
        case .preen: free = false; preen(dt, s); puff = 0.5; raise = lifted; eyes = beatT > 0.15 ? 0.45 : 0
        case .wipe, .pick:
            free = false
            let n = act == .wipe ? 0.20 : 0.34 as Float, i = Int(max(0, actT - 0.12) / n), u = max(0, actT - 0.12) / n - Float(i)
            let on = smooth(0, 0.11, actT) * (1 - smooth(actLen - 0.12, actLen, actT))
            let f = V3(sinf(yaw.x), 0, cosf(yaw.x))
            stoop = on; lean = mixf(0.62, -0.20, on); height = mixf(tall, tall * 0.84, on); tail = mixf(-0.18, 0.12, on)
            var a: Aim, tip: V3
            if act == .wipe {
                // first one side of the bill, then the other, drawn along the edge
                let k: Float = i % 2 == 0 ? 1 : -1
                a = Aim(yaw: yaw.x, pitch: -0.95, roll: 0.75 * k * smooth(0, 0.3, u)); tip = stand + f * (20 + 7 * ease(u)) * size + V3(0, 0.7 + 2.5 * bump(u, 0, 0.2) + 2.5 * bump(u, 1, 0.2), 0)
            } else {
                let tap = bump(u, 0.42, 0.16)
                a = Aim(yaw: yaw.x, pitch: -1.02, roll: 0.1); tip = stand + f * (22 + 2 * Float(i)) * size + V3(0, 0.4 + 9 * (1 - tap) * size, 0)
                bill.go(0.30 * bump(u, 0.36, 0.10), 9, 0.8, dt)
            }
            follow(a, dt, 18)
            let r = axes(a.yaw, a.pitch, a.roll)
            dip = tip - (r.ahead * 13.8 - r.up * 1.2) * size
        case .rest:
            // round as a ball, on one leg, the eyes closing
            let k = smooth(0, 1.6, actT) * (1 - smooth(actLen - 0.7, actLen, actT))
            puff = mixf(0.22, 0.95 + 0.04 * breath, k); down = k; lean = mixf(0.62, 0.70, k); height = tall * (1 - 0.13 * k); tail = -0.24
            let sleepy = vnoise(t * 0.33, own + 5)
            eyes = k * smooth(0.40, 0.62, sleepy)
            free = eyes < 0.3 && aimHold < 0
            if free, s.roll() > 0.25 { free = false; aimHold = s.roll(1.2, 3.5) }
            if near < 420, fast > 60 { actT = max(actT, actLen - 0.7) }
        case .dip:
            // the quick bow small birds make, with a flick of the tail
            let u = actT / 0.34, i = Float(Int(u)), k = i < Float(count) ? bump(u - i, 0.3, 0.26) : 0
            height = tall * (1 - 0.26 * k); lean = 0.62 - 0.22 * k; tail = -0.18 + 0.75 * k; droop = 0.3 * k; puff = 0.1
        case .stretch:
            // one wing down and back as far as it goes, the tail opened on that side
            let k = smooth(0, 0.7, actT) * (1 - smooth(actLen - 0.5, actLen, actT))
            reachOut = k; lean = 0.62 - 0.22 * k; spreadTail = 0.7 * k; puff = 0.3
            if k > 0.3 { free = false; eyes = 0.3 * k }
        }
        if act != .stretch { reachOut = max(0, reachOut - dt * 4) }
        if act != .fluff { shake *= expf(-dt * 20) }
        if act != .pick { bill.go(0, 8, 0.8, dt) }
        if wary > 0.3 { let k = smooth(0.3, 0.8, wary); puff *= 1 - k; down *= 1 - k; height = mixf(height, tall * 1.08, k * (1 - stoop)); eyes *= 1 - k }
        if actT > actLen, hop == nil { plan(s) }
        reach += ((stoop > 0 ? stoop : 0) - reach) * (1 - expf(-dt * 24))
        oneLeg.go(act == .rest && resting >= 0 && actT > 1.8 && actT < actLen - 0.8 && wary < 0.3 ? 1 : 0, 1.1, 1, dt)

        // ---- looking about
        aimHold -= dt
        let watching = near < 620 && (fast > 8 || sinceLook < 1.4) && s.world.desk.pointer.y > 0.02
        if watching, fast > 8 { sinceLook = 0 }
        if free || (watching && near < 330 && act != .preen && stoop == 0) { if aimHold < 0 { glance(watching ? q : nil, s) } }

        // ---- the body on its legs
        var target = seatAt() + V3(0, height - tall, 0), hz: Float = 4.6, damp: Float = 0.52
        if stoop > 0 { target -= V3(sinf(yaw.x), 0, cosf(yaw.x)) * 4 * stoop * size }
        if launch != nil { push(dt, s); if mode != .sitting { return } ; target.y = ledge + tall * 0.62; lean = 0.42; puff = 0; down = 0; hz = 6; droop = 0.2 }
        var airborne = false
        if var j = hop {
            j.t += dt
            if j.t < j.crouch { target.y -= 6.2 * size; lean -= 0.10; hz = 6.5 } else {
                let u = min(1, (j.t - j.crouch) / j.air)
                if !j.up {
                    // off: as fast as it takes to come down again where it wants to
                    j.up = true; v = V3(j.dx / j.air, 1150 * j.air + 24, 0)
                    spot.x += j.dx
                }
                airborne = true
                for i in 0..<2 {
                    let q = print(i, spot.x, j.yaw1), k = ease(min(1, u * 1.08))
                    feet[i].x = mixf(j.from[i].x, q.x, k); feet[i].z = mixf(j.from[i].z, q.z, k); feet[i].down = u >= 1
                    feet[i].at = V3(left + feet[i].x, ledge + 5.2 * size * sinf(.pi * u), feet[i].z); feet[i].open = 1 - 0.6 * sinf(.pi * u)
                }
                yaw.x = mixf(j.yaw0, j.yaw1, ease(u)); yaw.v = 0
                tail += 0.35 * (1 - u); lean -= 0.12
                if u >= 1 { hop = nil; airborne = false }
            }
            if hop != nil { hop = j }
        }
        if airborne { v.y -= 2300 * dt; b += v * dt; b.z += (target.z - b.z) * min(1, dt * 12) } else {
            let k = 2 * Float.pi * hz, move = V3(w.vel.x, w.vel.y, 0)
            v += ((target - b) * (k * k) - (v - move) * (2 * damp * k)) * dt
            b += v * dt
            // (it never sits down on its belly: the legs give no further)
            let low = ledge + 15.4 * size + move.y * dt
            if b.y < low { b.y = low; v.y = max(v.y, move.y) }
        }
        let air = s.air(at: V2(b.x, b.y))
        pitch.go(lean - 0.0022 * (v.y > 0 ? 0 : v.y) * 0.3, 3.0, 0.62, dt); roll.go(air.x * 0.0006 * sinf(yaw.x + 1.6), 2, 0.6, dt)
        settleBody(fluff: puff, sink: down, tail: tail, fan: spreadTail, hang: droop, lift: raise, dt)
        // wings that have just landed stay up for a moment, then close, one fold after the other
        open += ((act == .arrive && actT < 0.05 ? 0.9 : 0) - open) * (1 - expf(-dt * (act == .arrive ? 11 : 20)))
        if open < 0.004 { open = 0 }
        wide += (0.35 - wide) * min(1, dt * 14); rate += (9 - rate) * min(1, dt * 10); brake += (0 - brake) * min(1, dt * 8); tuck = 0
        lids(dt, eyes, s)
    }
    private var neckTo = V3(), lifted: Float = 0, reachOut: Float = 0, scare: V2?
    /// 1 at `at`, falling to 0 within `wide` on both sides
    private func bump(_ x: Float, _ at: Float, _ wide: Float) -> Float { let k = max(0, 1 - abs(x - at) / wide); return k * k * (3 - 2 * k) }

    /// It draws its bill through its feathers: the breast, a shoulder, under a wing, each for a while.
    private var place = 0
    private func preen(_ dt: Float, _ s: Settle) {
        beatT += dt
        if beatT > beatLen {
            if count <= 0 { actT = actLen + 1; lifted = 0; turn(Aim(yaw: yaw.x * 0.7, pitch: 0.05, roll: 0)); aimHold = 0.5; return }
            count -= 1; beatT = 0; beatLen = s.roll(0.9, 2.4); place = (place + 1 + Int(s.roll() * 1.99)) % 3
            if s.roll() < 0.12 { which = -which }
        }
        let u = beatT / beatLen, busy = smooth(0.10, 0.22, beatT) * (1 - smooth(0.86, 0.98, u))
        // small quick nibbles, in bursts, while the bill slides along
        let nib = busy * sinf(t * 2 * .pi * 8.5) * smooth(0.35, 0.55, vnoise(t * 2.7, own + 9)), slide = busy * (u - 0.5)
        var a: Aim
        switch place {
        case 0: a = Aim(yaw: yaw.x + which * (0.35 + 0.3 * slide), pitch: -1.22 - 0.25 * slide, roll: which * 0.25); neckTo = V3(which * 1.5, -1.0 - 3 * slide, 8.5)
        case 1: a = Aim(yaw: yaw.x + which * (1.75 + 0.5 * slide), pitch: -0.78, roll: which * 0.30); neckTo = V3(which * 6.5, 4.4, -5.5 - 3 * slide)
        default: a = Aim(yaw: yaw.x + which * (2.25 + 0.4 * slide), pitch: -0.72 - 0.2 * slide, roll: which * 0.45); neckTo = V3(which * 7.5, 4.0, -10.5 - 3 * slide)
        }
        a.pitch += nib * 0.07; bill.v += nib * 6 * dt
        lifted += ((place == 2 ? 0.55 * busy : place == 1 ? 0.12 * busy : 0) - lifted) * min(1, dt * 7)
        follow(a, dt, 11 + 16 * smooth(0.12, 0.4, beatT))
    }

    /// The push: down on its legs, then up and away. The feet hold on until the legs are straight.
    private func push(_ dt: Float, _ s: Settle) {
        guard let l = launch else { return }
        launch = l - dt
        if l - dt > 0 { return }
        launch = nil; hop = nil; mode = next == nil ? .going : .coming
        if let n = next { spot = n; home = n.x; next = nil }
        v = V3(away.x, away.y, -30); phase = 1.45; flapping = true; flapT = s.roll(0.5, 0.8); reach = 0; neck = V3()
        wide = 1.1; rate = 14; open = max(open, 0.35)
    }

    func leave(_ why: SettleWhy, on s: Settle) {
        guard mode != .going, launch == nil else { return }
        let from = scare ?? s.pointer, scared = why == .startled
        scare = nil
        let d: Float = scared ? (b.x > from.x ? 1 : -1) : (b.x < s.size.x * 0.5 ? -1 : 1)
        bold = scared ? 1.45 : 1.05
        let up = V3(b.x + d * s.roll(190, 330), min(s.size.y * 0.96, b.y + s.roll(130, 260)), -90)
        route = [up, V3(d < 0 ? -140 : s.size.x + 140, min(s.size.y * 1.02, b.y + s.roll(160, 520)), -620)]
        away = V2(d * (scared ? 330 : 210), scared ? 430 : 330)
        next = nil
        guard mode == .sitting else { mode = .going; return }
        launch = scared ? 0.055 : 0.12; act = .look; actT = 0; actLen = 99
        // now and then it only looks for another place, well away from what frightened it
        if scared, s.roll() < 0.35, let n = s.spot(for: SettleBirds.needs, notNear: from) { next = n; route = [up]; bold = 1.15; stay = s.roll(80, 200) }
    }
    /// the place it is heading for when it has only been frightened off this one
    private var next: SettleSpot?

    // ---- legs -------------------------------------------------------------------------------------
    private func legs(_ dt: Float) {
        let f = frame
        for i in 0..<2 {
            let hp = hip(i)
            if feet[i].down {
                let at = V3(left + feet[i].x, ledge, feet[i].z)
                feet[i].at = at; feet[i].open += (1 - feet[i].open) * min(1, dt * 25)
                if mode != .sitting, simd_length(hp - at) > (shin + thigh) * 0.985 || mode == .landing { feet[i].down = false }
            }
            if !feet[i].down, mode != .sitting {
                // folded into the belly in flight, stretched out ahead to land
                let folded = hp + (f.ahead * -5.5 - f.up * 2.0) * size, out = hp + V3(sinf(yaw.x) * 9.5, -14.5, cosf(yaw.x) * 9.5) * size + f.side * (i == 0 ? 1 : -1)
                let want = simd_mix(out, folded, V3(repeating: ease(tuck)))
                feet[i].at += v * dt
                feet[i].at += (want - feet[i].at) * (1 - expf(-dt * 24)); feet[i].open += ((1 - tuck) - feet[i].open) * min(1, dt * 14)
            }
        }
    }

    // ---- the head ---------------------------------------------------------------------------------
    private func quat(_ a: Aim) -> simd_quatf {
        let r = axes(a.yaw, a.pitch, a.roll)
        return simd_quatf(simd_float3x3(columns: (r.side, r.up, r.ahead)))
    }
    /// A quick turn of the head, then it holds.
    private func turn(_ a: Aim, now: Bool = false) {
        aimed = a; aimFrom = aim; aimTo = quat(a)
        let d = 2 * acosf(min(1, abs(simd_dot(aimFrom.vector, aimTo.vector))))
        aimLen = 0.055 + 0.045 * d; aimT = 0
        if now { aim = aimTo; aimT = aimLen }
    }
    /// The head goes along with something that moves on smoothly.
    private func follow(_ a: Aim, _ dt: Float, _ rate: Float = 14) { aimed = a; aimTo = quat(a); aim = simd_slerp(aim, aimTo, 1 - expf(-dt * rate)); aimT = aimLen }
    private func glance(_ pointer: V2?, _ s: Settle) {
        var a = Aim()
        if let q = pointer {
            // what is new it looks at with one eye, its head on one side; or straight, if it seems harmless
            let y = atan2f(q.x, 190), p = atan2f(q.y, simd_length(V2(q.x, 190)))
            if s.roll() < 0.55 {
                let e: Float = yaw.x > y ? 1 : -1
                a = Aim(yaw: y + e * 0.72, pitch: p * 0.55, roll: -e * (0.12 + 0.30 * s.roll()) - p * 0.4 * e)
            } else { a = Aim(yaw: y, pitch: p * 0.8, roll: s.roll(-0.34, 0.34)) }
            aimHold = s.roll(0.28, 1.1)
            if abs(a.yaw - aimed.yaw) + abs(a.pitch - aimed.pitch) < 0.16 && s.roll() < 0.7 { aimHold = 0.2; return }
        } else {
            let r = s.roll()
            if let m = s.world.perch.ledge, m.window == spot.window, s.roll() < 0.35 {
                // somebody large and orange sits further along
                a = Aim(yaw: (m.x0 + m.x1) * 0.5 * s.size.x > b.x ? s.roll(1.0, 1.35) : -s.roll(1.0, 1.35), pitch: s.roll(0.05, 0.3), roll: s.roll(-0.3, 0.3))
            } else if r < 0.30 { a = Aim(yaw: s.roll(-0.35, 0.35), pitch: s.roll(-0.12, 0.12), roll: s.roll() < 0.5 ? s.roll(-0.42, 0.42) : 0) }           // out at us
            else if r < 0.42 { a = Aim(yaw: yaw.x + s.roll(-0.3, 0.3), pitch: s.roll(-0.65, -0.35), roll: s.roll(-0.2, 0.2)) }                     // down along the edge
            else if r < 0.52 { a = Aim(yaw: yaw.x * 0.6 + s.roll(-0.4, 0.4), pitch: s.roll(0.15, 0.4), roll: s.roll(-0.5, 0.5)) }                   // up at the sky
            else { a = Aim(yaw: yaw.x + s.roll(-1.35, 1.35), pitch: s.roll(-0.15, 0.12), roll: s.roll(-0.1, 0.1)) }
            aimHold = s.roll() < 0.28 ? s.roll(0.10, 0.22) : 0.25 - logf(max(0.02, s.roll())) * (act == .arrive ? 0.25 : 0.95)
        }
        // no further round than its neck goes, and never quite away from us
        a.yaw = max(-1.9, min(1.9, max(yaw.x - 2.0, min(yaw.x + 2.0, a.yaw))))
        let d = abs(a.yaw - aimed.yaw)
        turn(a)
        if d > 0.7, s.roll() < 0.5 { blink = 0.11 }
    }
    private func lids(_ dt: Float, _ closed: Float, _ s: Settle) {
        untilBlink -= dt; blink -= dt
        if untilBlink < 0 { untilBlink = s.roll(1.6, 5.5); blink = 0.11 }
        lid += ((blink > 0 ? 1 : closed) - lid) * (1 - expf(-dt * (blink > 0 ? 60 : closed > lid ? 9 : 26)))
    }
    private func head(_ dt: Float, _ s: Settle) {
        if aimT < aimLen {
            aimT = min(aimLen, aimT + dt)
            let u = aimT / aimLen; aim = simd_slerp(aimFrom, aimTo, u * u * u * (u * (u * 6 - 15) + 10))
        }
        if mode != .sitting { lids(dt, 0, s) }
        // it stays where it is in the air while the body bobs under it, and follows when that goes too far
        let want = headAt(), d = want - h, far = simd_length(d) / size
        let k: Float = mode != .sitting ? 60 : act == .preen || reach > 0.02 ? 30 : 5 + 40 * smooth(0.8, 3.5, far)
        if mode != .sitting { h += v * dt }
        h += (want - h) * (1 - expf(-dt * k))
        let off = h - b, long = simd_length(off), most = 26 * size
        if long > most { h = b + off * (most / long) }
    }

    // ------------------------------------------------------------------ as it is drawn
    /// Contact shadows under its feet.
    func shade(on s: Settle) {
        // (on snow the round of it keeps some of the sky off, too)
        if let w = s.window(spot.window), ledge > w.top + 2, feet[0].down || feet[1].down { s.contact(at: V2(b.x + 2 * s.zoom, ledge - 1.5), width: 46 * size * s.zoom, dark: 0.13) }
        for i in 0..<2 where feet[i].down && !(oneLeg.x > 0.5 && resting == i) { s.contact(at: V2(feet[i].at.x, ledge), width: 13 * size * s.zoom, dark: 0.34) }
    }
    /// From its own points to the screen's: smaller further away. (For a test, `zoom`: larger, about its place on the edge.)
    private func place(_ p: V3, _ zoom: Float) -> (V3, Float) {
        let k = zoom * 900 / (900 - b.z), c = zoom == 1 ? b : V3(b.x, mode == .coming || mode == .going ? b.y : ledge, b.z)
        return (c + (p - c) * k, k)
    }
    func uniforms(on s: Settle) -> SettleBirdU {
        let f = frame, (at, k) = place(b, s.zoom), H = simd_float3x3(aim), hd = (h - b) / size
        // a stretch opens one wing down and back
        let r = ease(reachOut) * 0.62, w = spread
        return SettleBirdU(at: V4(at, k * size), side: V4(f.side, max(0, fluff.x)), up: V4(f.up, ledge), ahead: V4(f.ahead, Float(look)),
                           head: V4(hd, max(0, bill.x)), headSide: V4(H.columns.0, clamp01(lid)), headUp: V4(H.columns.1, 1), headAhead: V4(H.columns.2, act == .preen ? which : 0),
                           wing: V4(max(w, which > 0 ? r : 0), max(w, which < 0 ? r : 0), hang.x, max(0, lift.x)),
                           beat: V4(mixf(stroke(1), -0.95, reachOut), mixf(stroke(-1), -0.95, reachOut), -whirr * 0.9, whirr * (1 - reachOut)),
                           tail: V4(tailUp.x, clamp01(fan.x), 0.10 * sinf(shake * 9), 0.75 * brake))
    }
    /// Its legs as pairs of points with a thickness: shank, foot, three toes ahead and one behind, holding on to the edge.
    func limbs(_ u: SettleBirdU, on s: Settle) -> [V4] {
        var out: [V4] = []
        out.reserveCapacity(48)
        func put(_ a: V3, _ ta: Float, _ b: V3, _ tb: Float) { let (p, k) = place(a, s.zoom), q = place(b, s.zoom).0; out.append(V4(p, ta * k * size)); out.append(V4(q, tb * k * size)) }
        let f = frame, level = V3(sinf(yaw.x), 0, cosf(yaw.x)), across = V3(cosf(yaw.x), 0, -sinf(yaw.x))
        // the one behind first
        for i in f.side.z > 0 ? [1, 0] : [0, 1] {
            let hp = hip(i); var foot = feet[i].at, spreadToes = feet[i].open
            if resting == i, oneLeg.x > 0.01 { let k = ease(clamp01(oneLeg.x)); foot = simd_mix(foot, hp + (f.ahead * 4 + f.up * 1.5) * size, V3(repeating: k)); spreadToes *= 1 - 0.8 * k }
            // the ankle bends backward
            let d = foot - hp, len = min(simd_length(d), (thigh + shin) * 0.995), dir = d / max(simd_length(d), 0.01)
            let a = (thigh * thigh - shin * shin + len * len) / (2 * max(len, 0.5)), out2 = sqrtf(max(0, thigh * thigh - a * a))
            var back = -level - dir * simd_dot(-level, dir)
            back = simd_length(back) > 0.05 ? simd_normalize(back) : f.up
            let ankle = hp + dir * a + back * out2, end = hp + dir * len
            let ground = V3(0, 0.55 * size, 0)
            put(hp, 2.6, ankle, 1.55); put(ankle, 1.55, end + ground, 1.35)
            // toes lie along the edge; in the air they hang and curl
            let limp = 1 - spreadToes, standing = feet[i].down && !(resting == i && oneLeg.x > 0.3)
            let ahead = standing ? level : simd_normalize(level + V3(0, -0.5 - 0.9 * limp, 0)), n = end + ground
            for (k, l, w) in [(Float(0), Float(6.0), Float(1.15)), (0.42, 5.2, 1.05), (-0.42, 5.2, 1.05), (.pi, 4.6, 1.1)] {
                let way = simd_normalize(ahead * cosf(k) + across * sinf(k) * (0.4 + 0.6 * spreadToes)), long = l * size * (1 - 0.35 * limp)
                let knuckle = n + way * long * 0.5 + V3(0, standing ? 0.45 : 0.2, 0) * size, tip = n + way * long - V3(0, standing ? 0.75 : 1.4, 0) * size
                put(n, w, knuckle, w * 1.02); put(knuckle, w, tip, 0.6)
            }
        }
        return out
    }
}
