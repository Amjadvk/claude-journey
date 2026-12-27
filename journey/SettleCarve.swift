// Clawper — what the small creatures on your windows share: the crab, the starfish, the hermit crab, the frog, the beetle.
//
// The window hides everything below its top edge, and they know it: they come up from behind it, look over the edge first, and
// that is also where they go when something frightens them. How each of them walks and what it does is in its own class; here
// is the coming and going, being carried along by a window that is dragged, falling when it is closed, and the drawing
// (16_settle_carve.metal: shapes made of distances, limbs as rods between joints worked out here).
import Foundation
import Metal
import simd

/// One creature for its shader (struct SettleCarve).
struct SettleCarveU {
    var box = V4(), at = V4(), ax = V4(1, 0, 0, 0), ay = V4(0, 1, 0, 0), az = V4(0, 0, 1, 0), a = V4(), b = V4(), c = V4(), size = V4()
    /// the middle of its body, and how it is turned: rolled in the picture, nodding, turned to a side
    mutating func body(at p: V3, roll: Float = 0, nod: Float = 0, turn: Float = 0) {
        let cy = cosf(turn), sy = sinf(turn), cn = cosf(nod), sn = sinf(nod), cr = cosf(roll), sr = sinf(roll)
        func r(_ v: V3) -> V3 {
            let a = V3(v.x, v.y * cn - v.z * sn, v.y * sn + v.z * cn), b = V3(a.x * cy + a.z * sy, a.y, a.z * cy - a.x * sy)
            return V3(b.x * cr - b.y * sr, b.x * sr + b.y * cr, b.z)
        }
        ax = V4(r(V3(1, 0, 0)), p.x); ay = V4(r(V3(0, 1, 0)), p.y); az = V4(r(V3(0, 0, 1)), p.z)
    }
    /// a point of the body, from its own axes
    func on(_ q: V3) -> V3 { V3(ax.w, ay.w, az.w) + V3(ax.x, ax.y, ax.z) * q.x + V3(ay.x, ay.y, ay.z) * q.y + V3(az.x, az.y, az.z) * q.z }
}

/// Something with a little weight, pulled toward where it should be.
struct SettleCarveSpring {
    var x: Float = 0, v: Float = 0
    mutating func go(_ to: Float, _ hz: Float, _ damp: Float, _ dt: Float) {
        let w = 2 * Float.pi * hz
        v += (w * w * (to - x) - 2 * damp * w * v) * dt; x += v * dt
    }
}
/// The joint between two bones of these lengths, bent toward `out`.
func settleCarveKnee(_ a: V3, _ b: V3, _ la: Float, _ lb: Float, _ out: V3) -> V3 {
    let d = b - a, far = max(simd_length(d), 0.01), n = d / far, r = min(far, (la + lb) * 0.995)
    let x = max(-la, min(la, (r * r + la * la - lb * lb) / (2 * r))), h = max(la * la - x * x, 0).squareRoot()
    let o = out - n * simd_dot(out, n)
    return a + n * x + o * (h / max(simd_length(o), 0.01))
}

/// A foot that stays where it was put until the body has moved on, then takes a step.
struct SettleCarveFoot {
    var x: Float = 0, from: Float = 0, to: Float = 0, k: Float = 1
    var lift: Float { sinf(.pi * k) }
    init(_ x: Float = 0) { self.x = x }
    mutating func step(to want: Float, slack: Float, over: Float, free: Bool, _ dt: Float) {
        // (left too far behind, it does not wait for its turn)
        if k >= 1 { if abs(want - x) > (free ? slack : slack * 2.6) { from = x; to = want + (want - x) * 0.7; k = 0 } } else {
            k = min(1, k + dt / over); x = mixf(from, to, ease(k))
        }
        x = max(want - slack * 4, min(want + slack * 4, x))
    }
}

class SettleCreeper: SettleGuest {
    /// peeking: only its eyes over the edge; here: out on the edge; hidden: behind the window; falling: its window is gone
    enum Mode { case hidden, peeking, here, falling }
    final private(set) var mode = Mode.hidden
    final var spot: SettleSpot
    /// how far it sinks until nothing of it shows, how much room it takes, how it falls (points a second a second, and the fastest)
    let tall: Float, width: Float
    var heavy: (pull: Float, most: Float) { (1500, 1600) }
    /// 1 hidden behind the edge … 0 standing on it
    final var sink = SettleCarveSpring(x: 1.05)
    /// the body hangs a little behind when its window is dragged
    final var sway = SettleCarveSpring(), bob = SettleCarveSpring()
    final private(set) var ground = V2(), t: Float = 0, wary: Float = 0
    final let own: Float
    final var stay: Float, wait: Float = 0
    final private var going = false, was = V2(), fall = V2(), spin: Float = 0, known = false
    final private(set) var angle: Float = 0
    final var rods: [V4] = []
    /// points for one of its own units
    final let grow: Float
    final func zoom(_ s: Settle) -> Float { s.zoom * grow }

    init(at spot: SettleSpot, tall: Float, width: Float, grow: Float = 1, on s: Settle, settled: Bool) {
        self.spot = spot; self.tall = tall; self.width = width; self.grow = grow
        own = s.roll() * 100; stay = s.roll(150, 420); wait = settled ? 0 : s.roll(0.2, 1)
        if let w = s.window(spot.window) { ground = V2(w.left + spot.x, w.top) }
        if settled { mode = .here; sink.x = 0; ready(s) }
    }
    final var seat: SettleSeat? { mode == .falling || going ? nil : SettleSeat(window: spot.window, x: spot.x, width: width) }
    var quick: Bool { mode == .falling || abs(sink.v) > 1.2 }

    // ---- its own part ----
    /// It has just come up, or is there already: put the feet down.
    func ready(_ s: Settle) {}
    /// What it does, each moment (feet too). Only while it is on its edge.
    func live(_ dt: Float, _ s: Settle, _ w: SettleWindow) {}
    /// The window is being dragged: true if it dives behind it. (Others hold on.)
    func dives(_ w: SettleWindow, _ s: Settle) -> Bool { w.moving > 0.10 }
    /// Something came near. True if it dives.
    func startled(_ s: Settle) -> Bool { true }
    /// It is time to go. True if it does so in its own way, and calls `hide` when it is out of sight.
    func goes(_ s: Settle) -> Bool { false }
    /// Its body and limbs for the shader, from `ground`, in its own units. Fills `rods`.
    func pose(_ u: inout SettleCarveU, _ s: Settle) {}
    /// how high it is while it looks over the edge first (as `sink`), and for how long
    var peek: (Float, Float) { (0.6, 2.5) }
    /// how fast it goes behind the edge, comes up to look, and climbs out (times a second)
    var speed: (Float, Float, Float) { (3.2, 0.7, 0.55) }
    /// It is off the edge on its own (a leap), perhaps beside the window: draw all of it.
    var loose: Bool { false }
    /// where it is touched by the edge: contact shadows
    func touch(_ s: Settle) {}

    /// How high on the screen the water stands that it falls into (the pond); nil where there is none.
    var water: Float? { nil }
    /// It lets go of the edge (falls, or leaps off).
    func plunge() {}

    // ---- everybody's ----
    /// It meets the water at `x`: rings, once. True when all of it is under.
    final func under(_ p: V2, _ s: Settle) -> Bool {
        guard let y = water else { return p.y < -60 }
        if p.y < y, !wet { wet = true; s.world.desk.touch(V2(p.x / s.size.x, 1 - y / s.size.y), force: 0.96) }
        return p.y < y - tall * zoom(s) * 1.6
    }
    final var wet = false
    /// Where it may go along the edge just now (points from the window's left end): not too far from `home`, and not where others sit.
    final func room(_ home: Float, _ s: Settle) -> (from: Float, to: Float) {
        let r = s.room(spot.window, at: spot.x, width: width), far = max(12, spot.free * 0.36)
        return (min(spot.x, max(r.from, home - far)), max(spot.x, min(r.to, home + far)))
    }
    final func step(_ dt: Float, on s: Settle) -> Bool {
        t += dt
        guard mode != .falling else { return tumble(dt, s) }
        guard let w = s.window(spot.window) else {
            // its window is closed: down it goes
            if sink.x > 0.8 { return false }
            mode = .falling; plunge(); fall = V2(s.roll(-20, 20), 0); spin = s.roll(-1.4, 1.4)
            return true
        }
        let g = V2(w.left + spot.x, w.top)
        if known {
            let dv = w.vel - was
            sway.v -= dv.x * 0.030; bob.v -= dv.y * 0.022
        }
        ground = g; was = w.vel; known = true
        sway.x = max(-4, min(4, sway.x)); bob.x = max(-3, min(3, bob.x))
        sway.go(0, 2.6, 0.45, dt); bob.go(0, 3.4, 0.5, dt)
        // who is there?
        let q = s.pointer - (g + V2(0, tall * 0.4)), near = simd_length(q), fast = simd_length(s.pointerVel)
        wary += ((near < 190 && fast > 30 ? 1 : 0) - wary) * min(1, dt * (near < 190 ? 6 : 0.5))
        var fright = (near < width * 0.5 + 38 && fast > 12) || (near < 130 && fast > 300)
        if let r = s.rushing, simd_distance(r, g) < 230 { fright = true }
        if fright && mode != .hidden ? startled(s) : dives(w, s) { hide(s.roll(9, 30)) }
        switch mode {
        case .hidden:
            sink.go(1.08, speed.0, 1, dt)
            if going { return sink.x < 0.97 }
            if w.moving > 0.02 || fright || near < 120 { wait = max(wait, 5) }
            wait -= dt
            if wait <= 0 { mode = .peeking; wait = peek.1 * s.roll(0.7, 1.6) }
        case .peeking:
            sink.go(peek.0, speed.1, 1, dt); wait -= dt
            if wait <= 0 { mode = .here; ready(s) }
        case .here:
            sink.go(0, speed.2, 1, dt)
            stay -= dt
            if stay < 0, !going { away(s) }
            if mode == .here { live(dt, s, w) }
        case .falling: break
        }
        return true
    }
    final func hide(_ s: Float) { if mode != .hidden { mode = .hidden }; wait = max(wait, s) }
    final func leave(_ why: SettleWhy, on s: Settle) { if mode != .falling, !going { away(s) } }
    private final func away(_ s: Settle) { going = true; if mode != .here || !goes(s) { hide(0) } }
    private final func tumble(_ dt: Float, _ s: Settle) -> Bool {
        let k = heavy.pull / heavy.most
        fall += (V2(s.air(at: ground).x * 0.4, -heavy.most) - fall) * (1 - expf(-dt * k))
        fall.x += sinf(t * 2.3 + own) * heavy.most * 0.12 * dt
        ground += fall * dt; angle += spin * dt * min(1, abs(fall.y) / 120)
        return !under(ground, s)
    }

    // ---- drawing ----
    final func rod(_ a: V3, _ ra: Float, _ b: V3, _ rb: Float) { rods.append(V4(a, ra)); rods.append(V4(b, rb)) }
    final func uniforms(_ s: Settle) -> SettleCarveU {
        var u = SettleCarveU()
        rods.removeAll(keepingCapacity: true)
        u.size = V4(0, 16, 16, tall)
        pose(&u, s)
        if angle != 0 {      // (falling: all of it turns about its middle)
            let c = cosf(angle), n = sinf(angle), m = V2(u.ax.w, u.ay.w)
            func turn(_ x: Float, _ y: Float) -> V2 { V2(x * c - y * n, x * n + y * c) }
            for i in rods.indices { let q = turn(rods[i].x - m.x, rods[i].y - m.y) + m; rods[i].x = q.x; rods[i].y = q.y }
            for k in [\SettleCarveU.ax, \.ay, \.az] { let q = turn(u[keyPath: k].x, u[keyPath: k].y); u[keyPath: k].x = q.x; u[keyPath: k].y = q.y }
        }
        u.size.x = Float(rods.count / 2)
        u.at = V4(ground.x, ground.y, zoom(s), 1)
        // the part of the screen it covers: all of its rods, and the body (u.box comes in as its reach left, down, right, up)
        var lo = V2(u.ax.w - u.box.x, u.ay.w - u.box.y), hi = V2(u.ax.w + u.box.z, u.ay.w + u.box.w)
        for r in rods { lo = simd_min(lo, V2(r.x - r.w, r.y - r.w)); hi = simd_max(hi, V2(r.x + r.w, r.y + r.w)) }
        // (what is behind the window need not be drawn at all)
        if mode != .falling, !loose { lo.y = max(lo.y, -2.5) }
        u.box = V4(lowHalf: ground + (lo - V2(1.5, 1.5)) * zoom(s), highHalf: ground + (hi + V2(1.5, 1.5)) * zoom(s))
        if wet, let y = water { u.box.y = max(u.box.y, y) }      // (what is under water is gone)
        return u
    }
    final var shows: Bool { mode == .falling || sink.x < 1 }

    static func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], _ pso: MTLRenderPipelineState, on s: Settle) {
        for case let g as SettleCreeper in guests where g.shows && g.mode != .falling { g.touch(s) }
        s.drawContacts(e)
        e.setRenderPipelineState(pso)
        for case let g as SettleCreeper in guests where g.shows {
            var u = g.uniforms(s)
            guard u.box.w > u.box.y, !g.rods.isEmpty else { continue }
            e.setVertexBytes(&u, length: MemoryLayout<SettleCarveU>.stride, index: 3)
            e.setFragmentBytes(&u, length: MemoryLayout<SettleCarveU>.stride, index: 3)
            e.setFragmentBytes(g.rods, length: MemoryLayout<V4>.stride * g.rods.count, index: 4)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }
}
