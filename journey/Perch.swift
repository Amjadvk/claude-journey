// Clawper — the mascot and your desktop: its eyes follow the pointer, it likes being stroked, and every few minutes it
// leaves its seat, hides behind one of your windows and looks out over the edge.
//
// The wallpaper is behind the windows, so whatever is drawn below a window's top edge is hidden by the window itself.
// A visit is therefore only a matter of place: the mascot is drawn close to the camera, exactly at the edge, and moves
// up, down and along it. Its place on screen (0…1 from the top left, heights for sizes) is worked out here; `place` turns
// that into a position in whatever scene is showing, lit by that scene's lights.
import Foundation
import simd

final class Perch {
    private unowned let world: World
    private var desk: Desk { world.desk }
    /// the switch in the menu
    var allowed = true
    /// 0 on its seat … 1 gone from it: places fade its shadow and its mirror image by this (it only ever leaves the main
    /// screen's picture)
    var away: Float { CamView.primary ? gone : 0 }
    private var gone: Float = 0
    /// the stretch of a window's top edge it is using (0…1 across the main screen), so nothing else settles there
    private(set) var ledge: (window: UInt32, x0: Float, x1: Float)?
    /// away from its seat, or about to leave it
    var busy: Bool { phase != .home }
    /// the window it is at, whichever edge
    var window: UInt32? { phase == .home || phase == .notice || spot.window == 0 ? nil : spot.window }

    /// its body's width during a visit, in screen heights
    private let size: Float = 0.125
    private let depth: Float = 0.7

    private enum Phase { case home, notice, crouch, leap, hidden, show, duck, back, land, hang, fall, drop }
    private var phase = Phase.home, t: Float = 0
    /// side: 0 the top edge, -1 the left one, 1 the right one; at: how far along it, 0…1
    private struct Spot { var window: UInt32 = 0, side = 0, at: Float = 0.5, low: Float = 0, high: Float = 1, tall = false }
    private var spot = Spot()
    private var wait: Float = 40, rng: UInt64 = 0x9E37_79B9

    init(world: World) {
        self.world = world
        if let w = knobs.float("PERCH_WAIT") { wait = w }
        rng = UInt64(truncatingIfNeeded: knobs.int("PERCH_SEED") ?? Int(world.wallClock * 1000)) &* 0x9E37_79B9_7F4A_7C15 | 1
    }

    // ---- small tools ------------------------------------------------------------------------------
    private func roll() -> Float {
        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
        return Float(rng >> 40) / Float(1 << 24)
    }
    private func roll(_ a: Float, _ b: Float) -> Float { a + (b - a) * roll() }
    /// Something with weight that is pulled toward where it should be (below 1 it swings past and comes back).
    private struct Spring {
        var x: Float = 0, v: Float = 0
        mutating func go(_ to: Float, _ hz: Float, _ damp: Float, _ dt: Float) {
            let w = 2 * Float.pi * hz
            v += (w * w * (to - x) - 2 * damp * w * v) * dt
            x += v * dt
        }
        mutating func set(_ to: Float) { x = to; v = 0 }
    }
    private var out = Spring(), lean = Spring(), turn = Spring(), nod = Spring(), squash = Spring()
    private var armL = Spring(), armR = Spring(), lids = Spring(), smile = Spring(), lookX = Spring(), lookY = Spring()

    // ---- where things are -------------------------------------------------------------------------
    /// its seat as the main screen sees it (from the last frame drawn): where, how far, how large, which way it faces
    private var home = (at: V2(0.35, 0.6), depth: Float(5), size: Float(0.18), rot: simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), seen: false, awake: Float(1))
    /// where its feet's line is on the edge now, and how that window moves
    private func edge() -> (at: V2, vel: V2, moving: Float)? {
        guard let w = desk.windows.first(where: { $0.id == spot.window }) else { return nil }
        let r = w.rect
        let p = spot.side == 0 ? V2(r.x + spot.at * w.width, r.y) : V2(spot.side < 0 ? r.x : r.z, r.y + spot.at * w.height)
        return (p, w.vel, w.moving)
    }
    private var hiding: Float { spot.side == 0 ? (world.partyHat ? -1.12 : -0.95) : -0.8 }      // (with its paper hat on it is taller)
    /// the bottom middle of its body for an edge and how far it has come out
    private func body(_ e: V2, _ o: Float) -> V2 {
        spot.side == 0 ? V2(e.x, e.y - o * size) : V2(e.x + Float(spot.side) * o * size / desk.aspect, e.y + 0.33 * size)
    }

    /// The stretches of window edges it could look over: open desktop beyond them, wide enough, away from the screen's
    /// edges and the icons on the right.
    private func spots(anyAge: Bool) -> [Spot] {
        let a = desk.aspect, ws = desk.windows
        var found: [Spot] = []
        func free(_ lo: Float, _ hi: Float, _ blocked: [(Float, Float)], need: Float) -> (Float, Float)? {
            var best: (Float, Float)?, from = lo
            for b in blocked.sorted(by: { $0.0 < $1.0 }) + [(hi, hi)] {
                let to = min(b.0, hi)
                if to - from >= need, to - from > (best.map { $0.1 - $0.0 } ?? 0) { best = (from, to) }
                from = max(from, b.1)
            }
            return best
        }
        for w in ws where (anyAge || w.age > 10) && w.moving < 0.05 {
            let r = w.rect, others = ws.filter { $0.id != w.id }
            if r.y > 0.10, r.y < 0.93 {
                let tall = r.y > 0.145, top = r.y - (tall ? 0.115 : 0.085)
                let b = others.filter { $0.rect.y < r.y && $0.rect.w > top }.map { ($0.rect.x, $0.rect.z) }
                if let (x0, x1) = free(max(r.x, 0.02), min(r.z, 0.84), b, need: size * 1.5 / a) {
                    let m = size * 0.62 / a
                    found.append(Spot(window: w.id, side: 0, at: 0, low: (x0 + m - r.x) / w.width, high: (x1 - m - r.x) / w.width, tall: tall))
                }
            }
            for s in [-1, 1] {
                let x = s < 0 ? r.x : r.z, reach = size * 0.95 / a
                guard x - reach > 0.01 || s > 0, x > 0.02, x + (s > 0 ? reach : 0) < 0.84 else { continue }
                let b = others.filter { s > 0 ? $0.rect.x < x + reach && $0.rect.z > x : $0.rect.z > x - reach && $0.rect.x < x }.map { ($0.rect.y, $0.rect.w) }
                if let (y0, y1) = free(max(r.y, 0.05) + 0.02, min(r.w, 0.9), b, need: size) {
                    let m = size * 0.45
                    found.append(Spot(window: w.id, side: s, at: 0, low: (y0 + m - r.y) / w.height, high: (y1 - m - r.y) / w.height))
                }
            }
        }
        return found
    }
    private func choose(anyAge: Bool) -> Spot? {
        let s = spots(anyAge: anyAge)
        guard !s.isEmpty else { return nil }
        let weight = s.map { $0.side == 0 ? ($0.tall ? 3 : 2) : 0.7 as Float }
        var pick = roll() * weight.reduce(0, +)
        var c = s[s.count - 1]
        for (x, w) in zip(s, weight) { if pick < w { c = x; break }; pick -= w }
        if let f = knobs.int("PERCH_SIDE"), let x = s.first(where: { $0.side == f }) { c = x }
        if knobs["PERCH_NEWEST"] != nil, let y = desk.windows.min(by: { $0.age < $1.age })?.id, let x = s.first(where: { $0.window == y }) { c = x }
        c.at = mixf(c.low, c.high, roll(0.12, 0.88))
        return c
    }

    // ---- when it goes -----------------------------------------------------------------------------
    /// There is a window it could look over right now, and nothing keeps it where it is.
    var canVisit: Bool { phase == .home && desk.on && world.perches && !world.travelling && home.seen && !spots(anyAge: true).isEmpty }
    /// Sets off for a window now, if there is one to look over.
    func visit() {
        guard phase == .home, let s = choose(anyAge: true) else { return }
        spot = s; begin(.notice)
    }
    /// For the Sightings: each thing once a visit.
    private var noted: Set<String> = []
    private func note(_ k: String) { if noted.insert(k).inserted { world.onSighting?("desk." + k) } }
    /// Back on its seat at once (a new place, or the desktop is no longer watched).
    func reset() {
        phase = .home; t = 0; gone = 0; ledge = nil; spot = Spot(); wait = max(wait, 30); pet = 0; gaze = V2(); gazeK = 0; landing = 9
    }
    private func begin(_ p: Phase) { phase = p; t = 0 }

    private func mayGo() -> Bool {
        allowed && desk.on && world.perches && !world.travelling && world.encore == nil && world.doze < 0.1 && world.greet < 0.01 && home.seen && home.awake > 0.4
            && world.idleSeconds < 90 && pet < 0.1
    }

    // ---- what it does there -----------------------------------------------------------------------
    private enum Act { case look, chin, wave, stand, walk, sit, nap, shift, peep, side }
    private var acts: [Act] = [], act = Act.look, actT: Float = 0, actLen: Float = 0
    private var goal: Float = 0, gait: Float = 0, glance = V2(), glanceT: Float = 0, startled: Float = 0
    private var grip: Float = 1, sway: Float = 9
    // a leap: from … to in screen terms, how high it arches, whether it turns over on the way
    private var from = V2(), arch: Float = 0.2, flight: Float = 1, flip = false, speed = V2(), spin: Float = 0, spun: Float = 0

    private func plan() {
        if spot.side != 0 { acts = [.peep, .side] + (roll() < 0.4 ? [.peep] : []) } else {
            acts = [.look, .chin]
            let r = roll()
            if r < 0.18 { acts += [.wave, .chin] }
            if spot.tall {
                if r > 0.62 { acts += [.stand, .walk, .sit] } else if r > 0.4 { acts += [.sit, .chin] } else if r > 0.25 { acts += [.stand, .walk, .stand] } else { acts += [.shift, .look, .chin] }
            } else if r > 0.45 { acts += [.shift, .look, .chin] }
        }
        if let f = knobs["PERCH_ACTS"] {            // testing: look+sit+walk
            let all: [String: Act] = ["look": .look, "chin": .chin, "wave": .wave, "stand": .stand, "walk": .walk, "sit": .sit, "nap": .nap, "shift": .shift, "peep": .peep, "side": .side]
            acts = f.split(separator: "+").compactMap { all[String($0)] }
        }
    }
    private func next() {
        guard !acts.isEmpty else { begin(.duck); return }
        act = acts.removeFirst(); actT = 0
        switch act {
        case .look: actLen = roll(2.0, 2.8)
        case .chin: actLen = roll(6, 13)
        case .wave: actLen = 2.4
        case .stand: actLen = roll(1.6, 3.4)
        case .sit: actLen = roll(8, 16)
        case .nap: actLen = roll(25, 50)
        case .walk: goal = mixf(spot.low, spot.high, spot.at > (spot.low + spot.high) * 0.5 ? roll(0.03, 0.4) : roll(0.6, 0.97)); actLen = 20
        case .shift: actLen = 0.95; goal = mixf(spot.low, spot.high, roll())
        case .peep: actLen = roll(1.6, 2.4)
        case .side: actLen = roll(4, 8)
        }
    }

    // ---- each frame -------------------------------------------------------------------------------
    func step(dt: Float) {
        guard dt > 0 else { return }
        var left = min(dt, 0.1)
        while left > 0.0001 { let h = min(left, 1.0 / 90); left -= h; tick(h) }
        // the air (or the water) swirls behind it as it flies
        if phase == .leap || phase == .back {
            desk.swish(arc(clamp01(t / flight), to: phase == .leap ? (edge().map { body($0.at, hiding) } ?? from) : home.at) - V2(0, 0.3 * size), dt: dt)
        } else if phase == .fall { desk.swish(from, dt: dt) }
    }
    private func tick(_ dt: Float) {
        t += dt; landing += dt
        follow(dt)
        // the trip to the next place begins, or the desktop is no longer ours to watch: back to its seat
        let mustLeave = world.travelling || !allowed || !desk.on
        switch phase {
        case .home:
            gone = 0
            guard mayGo() else { return }
            wait -= dt
            if wait <= 0 { if let s = choose(anyAge: false) { spot = s; begin(.notice) } else { wait = 15 } }
        case .notice:                                   // it has seen something over there
            if mustLeave || edge() == nil { reset(); return }
            if t > 0.9 { begin(.crouch) }
        case .crouch:
            guard let e = edge() else { reset(); return }
            if t > 0.34 {
                out.set(hiding); squash.set(0.2); squash.v = 1; plan()
                fly(from: home.at, to: body(e.at, hiding), size: home.size)
                begin(.leap)
            }
        case .leap:
            let u = t / flight
            gone = smooth(0, 0.3, u)
            if u >= 1 { begin(.hidden); wait = roll(0.45, 1.1) }
        case .hidden:
            gone = 1
            if edge() == nil { hangOn(); return }
            if mustLeave { goHome(); return }
            if t > wait { settle(); noted = []; next(); if phase != .duck { begin(.show) } }
        case .show:
            show(dt, mustLeave)
        case .duck:
            act = .shift
            pose(dt, out: hiding, hz: 3.4, damp: 0.95)
            if t > 0.42 { goHome() }
        case .back:
            let u = t / flight
            gone = 1 - smooth(0.72, 1, u)
            if u >= 1 { reset(); wait = roll(180, 480); landing = 0 }
        case .hang:                                     // the window is gone from under it: for a moment, so far, nothing happens
            sway += dt
            pose(dt, out: out.x, hz: 4, damp: 1)
            if t > 0.75 { begin(.fall); speed = V2(roll(-0.12, 0.12), -0.35); spin = roll(1.5, 3) * (roll() < 0.5 ? -1 : 1); spun = 0 }
        case .fall:
            speed.y += 3.4 * max(0.3, world.gravity) * dt
            from += V2(speed.x / desk.aspect, speed.y) * dt
            spun += spin * dt
            if from.y > 1.25 || from.x < -0.2 || from.x > 1.2 { begin(.drop); wait = roll(0.5, 1.0) }
        case .drop:                                     // …and it comes down on its seat from above
            flight = 0.55 / max(0.35, world.gravity).squareRoot()
            let u = (t - wait) / flight
            gone = 1 - smooth(0.6, 1, u)
            if u >= 1 { reset(); wait = roll(240, 540); landing = -0.06 }
        case .land: break
        }
        if phase == .show || phase == .hidden || phase == .duck, spot.side == 0, let e = edge() {
            ledge = (spot.window, e.at.x - size * 0.8 / desk.aspect, e.at.x + size * 0.8 / desk.aspect)
        } else { ledge = nil }
    }

    private func settle() { out.set(hiding); lean.set(0); turn.set(0); nod.set(0); squash.set(0); armL.set(0); armR.set(0); lids.set(1); smile.set(0); lookX.set(0); lookY.set(0); grip = 1; sway = 9; startled = 0 }

    private func goHome() {
        let e = edge()?.at ?? home.at
        fly(from: body(e, hiding), to: home.at, size: home.size)
        begin(.back)
    }
    private func hangOn() {
        // it stays where it was in mid-air, in full view
        from = lastAt; begin(.hang); lids.set(1.45); sway = 0; note("fall")
    }

    private func show(_ dt: Float, _ mustLeave: Bool) {
        guard let e = edge() else { hangOn(); return }
        actT += dt; sway += dt; startled = max(0, startled - dt)
        let v = simd_length(e.vel) * e.moving
        // carried along while the window is dragged: it holds on, leaning back against the motion; shaken too hard, it lets go
        if v > 2.6 { grip -= (v - 2.6) * dt * 0.9 } else { grip = min(1, grip + dt * 0.5) }
        if grip <= 0 {
            from = body(e.at, max(out.x, -0.2)); speed = V2(e.vel.x * 0.55, min(-0.5, e.vel.y * 0.4)); spin = e.vel.x > 0 ? -7 : 7; spun = 0; lids.set(1.4)
            begin(.fall); note("fall"); return
        }
        if e.moving > 0.25 {
            if out.x > -0.4 { note("ride") }
            sway = 0; lids.v = 0
            pose(dt, out: spot.side == 0 ? -0.2 : -0.05, hz: 3, damp: 0.7, lean: max(-0.5, min(0.5, e.vel.x * 0.2)), arms: V2(0.62, 0.62), open: 1.35,
                 look: V2(max(-1, min(1, e.vel.x * 0.8)), max(-1, min(1, -e.vel.y * 0.8))), squash: max(-0.2, min(0.2, -e.vel.y * 0.08)))
            return
        }
        if mustLeave || (Int(t * 90) % 45 == 0 && !stillOpen()) { begin(.duck); return }
        // the pointer rushing at it: down, and a careful look a moment later
        let c = middle(e.at), d = simd_length((desk.pointer - c) * V2(desk.aspect, 1))
        if d < size * 0.9, simd_length(desk.pointerVel) > 1.7, startled <= 0, act != .shift, pet < 0.3 {
            startled = roll(1.0, 1.7)
            if act == .walk || act == .stand || act == .sit || act == .nap { acts.insert(.chin, at: 0); acts.insert(.look, at: 0); actT = actLen - startled }
        }
        if startled > 0 { pose(dt, out: hiding, hz: 4.5, damp: 1, open: 1.3); return }
        if world.doze > 0.4, spot.side == 0, spot.tall, act != .nap { acts = [.nap] ; next() }       // nobody there: it falls asleep where it is
        // being stroked holds it where it is
        if pet > 0.35 && act != .shift { actT = min(actT, actLen - 1) }
        if actT > 1, act != .shift { note(act == .nap ? "nap" : "peek") }
        if actT > actLen { next(); if phase != .show { return } }
        play(dt)
    }
    /// The open desktop beyond its edge is still open.
    private func stillOpen() -> Bool { spots(anyAge: true).contains { $0.window == spot.window && $0.side == spot.side && spot.at > $0.low - 0.05 && spot.at < $0.high + 0.05 } }

    private func play(_ dt: Float) {
        let u = actT, dizzy = max(0, 1.3 - sway), wobble = dizzy * 0.16 * sinf(sway * 9)
        let s = Float(spot.side)
        switch act {
        case .look:
            // eyes over the edge: one way, the other, then you
            let x: Float = u < 0.35 ? 0 : u < 0.95 ? -1 : u < 1.6 ? 1 : 0
            pose(dt, out: -0.29, hz: 2.4, damp: 0.75, lean: wobble, look: V2(x, 0.1), stare: true, turn: x * 0.16)
        case .chin:
            pose(dt, out: -0.17, hz: 2.6, damp: 0.6, lean: 0.05 * sinf(u * 0.6) + wobble, arms: V2(0.5, 0.5), nod: 0.03 * sinf(u * 1.1))
        case .wave:
            pose(dt, out: -0.10, hz: 2.8, damp: 0.55, lean: 0.06, arms: V2(0.45, 0.82 + 0.16 * sinf(u * 13)), look: V2(0, 0.1), stare: true, smile: smooth(0.3, 0.6, u) * (1 - smooth(1.9, 2.3, u)))
        case .stand:
            pose(dt, out: 0.19, hz: 2.3, damp: 0.5, lean: wobble, arms: V2(repeating: 0.25 * exp(-u * 3)))
        case .walk:
            let w = desk.windows.first { $0.id == spot.window }?.width ?? 0.3, d = goal - spot.at, dir: Float = d > 0 ? 1 : -1
            let go = smooth(0.15, 0.6, u) * min(1, abs(d) * w * desk.aspect / 0.03)
            spot.at += dir * go * 0.085 / (w * desk.aspect) * dt
            gait += dt * 11 * go
            // the body rides on the planted foot: highest as it passes under, lowest with the legs apart
            pose(dt, out: 0.175 + 0.02 * abs(cosf(gait)) * go, hz: 7, damp: 0.9, lean: 0.045 * sinf(gait) * go, look: V2(dir * 0.7, -0.1), stare: true, turn: dir * 0.8 * go, squash: 0)
            if abs(d) * w * desk.aspect < 0.004 { actT = actLen }
        case .sit:
            pose(dt, out: 0.03, hz: 2.4, damp: 0.6, lean: 0.035 * sinf(u * 0.9) + wobble, arms: V2(0.08, 0.08), nod: 0.02 * sinf(u * 0.7))
        case .nap:
            let b = 0.5 + 0.5 * sinf(u * 0.9)
            pose(dt, out: 0.02 + 0.012 * b, hz: 1.6, damp: 1, lean: 0.10, open: 0.04, look: V2(0, -0.4), stare: true, nod: 0.09 + 0.03 * b)
        case .shift:
            // ducks, and comes up somewhere else along the edge
            pose(dt, out: hiding, hz: 3.4, damp: 0.95)
            if u > 0.5 { spot.at = goal }
        case .peep:
            pose(dt, out: -0.06, hz: 2.2, damp: 0.7, lean: -s * 0.20, look: V2(s * 0.9, 0), stare: u < 1)
        case .side:
            pose(dt, out: 0.27, hz: 2.4, damp: 0.6, lean: -s * (0.27 + 0.02 * sinf(u * 1.3)), arms: s > 0 ? V2(0, 0.5 + (u < 2.2 ? 0.2 * sinf(u * 12) : 0)) : V2(0.5 + (u < 2.2 ? 0.2 * sinf(u * 12) : 0), 0),
                 smile: u < 2.2 ? smooth(0.2, 0.5, u) * (1 - smooth(1.7, 2.1, u)) : 0)
        }
    }

    /// Pulls every part of it toward a pose. Unless told where to look, it watches the pointer, or glances about.
    private func pose(_ dt: Float, out o: Float, hz: Float, damp: Float, lean l: Float = 0, arms: V2 = V2(), open: Float = 1, look: V2 = V2(), stare: Bool = false,
                      turn y: Float = 0, nod n: Float = 0, squash q: Float = 0, smile s: Float = 0) {
        let before = out.v
        out.go(o, hz, damp, dt)
        // rising fast stretches it, stopping squashes it
        squash.go(q + max(-0.22, min(0.25, out.v * 0.07)) - max(-0.1, min(0.1, (out.v - before) * 0.02)), 5, 0.55, dt)
        var to = look, bodyTurn = y, bodyNod = n
        if !stare && (o > hiding + 0.1) {
            glanceT -= dt
            if glanceT <= 0 { glanceT = roll(0.9, 3); glance = roll() < 0.35 ? V2() : V2(roll(-0.9, 0.9), roll(-0.5, 0.4)) }
            to = gazeK > 0.3 ? gaze : glance
            bodyTurn += to.x * 0.24; bodyNod -= to.y * 0.10
        }
        let k = pet
        lookX.go(to.x, 5, 1, dt); lookY.go(to.y, 5, 1, dt)
        lean.go(l + petLean, 2.6, 0.65, dt); turn.go(bodyTurn * (1 - 0.5 * k), 2.2, 0.9, dt); nod.go(bodyNod, 2.2, 0.9, dt)
        armL.go(arms.x, 4, 0.7, dt); armR.go(arms.y, 4, 0.7, dt)
        lids.go(open, 7, 0.9, dt)
        smile.go(max(s, smooth(0.3, 0.7, k)), 4, 1, dt)
    }

    // ---- the pointer: watched with the eyes, and felt when it strokes the mascot --------------------
    private var headTurn = Spring(), wantTurn: Float = 0
    private var gaze = V2(), gazeK: Float = 0, sincePointer: Float = 99, pet: Float = 0, petLean: Float = 0, landing: Float = 9
    private var lastAt = V2(0.5, 0.5)
    private func middle(_ e: V2) -> V2 { body(e, out.x + 0.33) }

    private func follow(_ dt: Float) {
        let there = phase == .show || phase == .hang, seated = phase == .home
        sincePointer = simd_length(desk.pointerVel) > 0.03 && desk.over > 0.5 ? 0 : sincePointer + dt
        let on: Float = desk.on && sincePointer < 2.5 && (there || (seated && home.seen && !world.travelling)) ? 1 : 0
        gazeK += (on - gazeK) * (1 - expf(-dt * (on > gazeK ? 4 : 1.5)))
        if phase == .leap || phase == .back || phase == .drop || world.travelling { wantTurn = 0 }
        headTurn.go(wantTurn, phase == .home ? 1.1 : 2.2, 0.8, dt)
        let b = seated ? home.size : size
        let c = seated ? home.at - V2(0, 0.33 * b) : (edge().map { middle($0.at) } ?? lastAt)
        let d = (desk.pointer - c) * V2(desk.aspect, 1)
        gaze = V2(d.x, -d.y) / max(0.22, simd_length(d))
        let v = simd_length(desk.pointerVel)
        let touching = (there || seated) && desk.over > 0.6 && abs(d.x) < b * 0.56 && abs(d.y) < b * 0.42
        if pet > 0.6 { note("stroke") } else if pet == 0, seated { noted.remove("stroke") }
        // slow strokes only; resting the pointer there keeps it content for a while
        if touching && v > 0.02 && v < 1.6 { pet = min(1, pet + dt * 0.9) } else { pet = max(0, pet - dt * (touching && v < 0.05 ? 0.12 : 0.7)) }
        petLean += ((touching ? -d.x / b * 0.22 * smooth(0.1, 0.5, pet) : 0) - petLean) * min(1, dt * 7)
    }

    // ---- its light --------------------------------------------------------------------------------
    /// By day the place's own light is plenty. In the dark the window next to it lights it a little, as a screen does.
    func light(_ r: LightRig) -> LightRig {
        func lum(_ c: V4) -> Float { 0.3 * c.x + 0.6 * c.y + 0.1 * c.z }
        let need = max(0, 0.30 - lum(r.ambTop) - 0.5 * lum(r.keyCol) - 0.3 * lum(r.ambBot)) * gone * (0.4 + 0.6 * desk.glow)
        var q = r
        q.ambBot += V4(0.98, 0.98, 1.0, 0) * need * 0.9
        q.ambTop += V4(0.90, 0.95, 1.0, 0) * need * 0.55
        q.fog.w = 0
        return q
    }

    // ---- leaps ------------------------------------------------------------------------------------
    private func fly(from a: V2, to b: V2, size: Float) {
        from = a
        let dist = simd_length((b - a) * V2(desk.aspect, 1))
        flight = (0.62 + 0.42 * dist) / max(0.3, world.gravity).squareRoot()
        // over the higher of the two ends, but never out of the picture
        let top = max(0.10, min(a.y, b.y) - 0.10 - 0.06 * dist), D = b.y - a.y, up = a.y - min(top, min(a.y, b.y) - 0.02)
        let m = D / 2 + up
        arch = (m + max(0, m * m - D * D / 4).squareRoot()) / 2
        flip = roll() < 0.4
    }
    private func arc(_ u: Float, to b: V2) -> V2 { V2(mixf(from.x, b.x, u), from.y + (b.y - from.y) * u - 4 * arch * u * (1 - u)) }

    /// The mascot's pose for the screen being drawn: on its seat with an eye on the pointer, or wherever its visit has taken it.
    func place(_ p: Pose, cam: Cam) -> Pose {
        guard CamView.primary, CamView.screensX == 0, CamView.screensY == 0 else { return p }
        if world.travelling && phase == .home { return p }
        let m = cam.viewProj
        let R = simd_normalize(V3(m[0][0], m[1][0], m[2][0])), U = simd_normalize(V3(m[0][1], m[1][1], m[2][1])), F = simd_normalize(V3(m[0][3], m[1][3], m[2][3]))
        let py = cam.viewport.z, px = py * cam.viewport.y / cam.viewport.x, eye = V3(cam.camPos.x, cam.camPos.y, cam.camPos.z)
        let view = simd_quatf(simd_float3x3(columns: (R, U, -F)))
        let c = m * V4(p.pos, 1)
        guard c.w > 0.01 else { home.seen = false; return p }
        // at a window it is close to the eye, but never closer than this place's camera can see (the Clockwork is built in bigger units)
        let zs = V4(m[0][2], m[1][2], m[2][2], m[3][2]), near = -simd_dot(zs, V4(eye, 1)) / simd_dot(V3(zs.x, zs.y, zs.z), F)
        let depth = max(self.depth, near * 1.6)
        let turnHome = simd_quatf(angle: p.yaw, axis: V3(0, 1, 0)) * simd_quatf(angle: p.pitch, axis: V3(1, 0, 0)) * simd_quatf(angle: p.roll, axis: V3(0, 0, 1))
        home.at = V2(c.x / c.w * 0.5 + 0.5, 0.5 - c.y / c.w * 0.5)
        home.depth = c.w; home.size = p.scale * py / (2 * c.w); home.rot = view.inverse * turnHome * simd_quatf(angle: p.lying ? 0 : headTurn.x, axis: V3(0, 1, 0))
        home.seen = p.fade > 0.99 && home.at.x > 0.02 && home.at.x < 0.98 && home.at.y > 0.1 && home.at.y < 1.05
        home.awake += (min(1, p.open) - home.awake) * 0.01
        var q = p

        /// puts it at a place on the screen, `d` away from the camera, `b` screen heights wide
        func put(_ at: V2, _ d: Float, _ b: Float, _ rot: simd_quatf) {
            let w = eye + F * d + R * ((at.x * 2 - 1) * d / px) + U * ((1 - at.y * 2) * d / py)
            q.placed = translation(w) * M4(view * rot) * scaling(V3(repeating: b * 2 * d / py))
            q.legLong = V4(repeating: 1); q.ground = [V4](repeating: V4(), count: 4)
        }
        func turned(_ y: Float, _ x: Float, _ z: Float) -> simd_quatf {
            simd_quatf(angle: y, axis: V3(0, 1, 0)) * simd_quatf(angle: x, axis: V3(1, 0, 0)) * simd_quatf(angle: z, axis: V3(0, 0, 1))
        }

        switch phase {
        case .home, .notice, .crouch, .land:
            // which way the pointer is from where it sits: a point in front of it, in its own terms
            var to = V2(), k = gazeK * (1 - world.doze) * (p.open > 0.3 ? 1 : 0), turnBy: Float = 0
            var target = desk.pointer
            if phase != .home, let e = edge() { target = e.at; k = smooth(0, 0.3, t + (phase == .crouch ? 1 : 0)) }
            if k > 0.001 {
                let ray = F + R * ((target.x * 2 - 1) / px) + U * ((1 - target.y * 2) / py)
                let n = simd_normalize(turnHome.inverse.act(eye + ray * c.w * 0.55 - (p.pos + V3(0, 0.33 * p.scale, 0))))
                to = n.z > -0.3 ? V2(max(-1.25, min(1.25, n.x * 2.2)), max(-1.2, min(1.4, n.y * 2.2))) : V2(n.x > 0 ? 1.25 : -1.25, 0.2)
                // the head has no neck: it turns with its whole body, a moment after the eyes
                let a = atan2f(n.x, max(n.z, 0.15)) * (phase == .home ? 0.5 : 0.4)
                turnBy = max(-0.5, min(0.5, a))
            }
            q.look += (to - q.look) * k * 0.9
            if !p.lying { q.yaw += headTurn.x; q.roll += petLean; wantTurn = turnBy * k }
            let s = smooth(0.3, 0.7, pet)
            q.smile = max(q.smile, s)
            q.stretch += -0.045 * s + 0.012 * s * sinf(world.time * 5)
            if phase == .crouch { let u = smooth(0, 0.26, t); q.stretch -= 0.24 * u; q.arms = V2(repeating: 0.15 * u); q.open = 1.15 }
            if landing < 1.2 { q.stretch -= landing < 0 ? 0 : 0.30 * expf(-landing * 6.5) * cosf(landing * 17); q.arms = V2(repeating: 0.5 * expf(-max(0, landing) * 5)); if landing < 0.12 { q.open = 0.1 } }
        case .leap, .back:
            let going = phase == .leap, u = clamp01(t / flight)
            let goal = going ? (edge().map { body($0.at, hiding) } ?? from) : home.at
            let at = arc(u, to: goal), dir: Float = goal.x > from.x ? 1 : -1
            // out in front of the scene almost at once, so nothing in it is in the way
            let k = going ? smooth(0.02, 0.3, u) : 1 - smooth(0.72, 0.98, u)
            let d = expf(mixf(logf(home.depth), logf(depth), k)), b = mixf(home.size, size, going ? ease(u) : 1 - ease(u))
            let over = flip ? -dir * 2 * .pi * smooth(0.12, 0.88, u) : -dir * 0.22 * sinf(u * .pi)
            let mid = turned(dir * 0.55, -0.1, 0), r = going ? smooth(0, 0.3, u) : 1 - smooth(0.7, 1, u)
            put(at, d, b, simd_quatf(angle: over, axis: V3(0, 0, 1)) * simd_slerp(home.rot, mid, r))
            let air = sinf(u * .pi)
            q.stretch = 0.16 * (1 - air) * smooth(0, 0.08, u) - 0.02
            q.arms = V2(repeating: 0.75 * smooth(0, 0.12, u) * (1 - 0.5 * smooth(0.8, 1, u)))
            for i in 0..<4 { q.legPitch[i] = mixf(-0.7, 0.6, u) + 0.25 * sinf(t * 14 + Float(i) * 1.7) * air; q.legSwing[i] = (i < 2 ? -1 : 1) * 0.12 * air }
            q.open = 1.2; q.smile = 0; q.look = V2(dir * 0.6, going ? 0.3 : -0.3)
            lastAt = at
        case .hidden, .show, .duck:
            let e = edge()?.at ?? lastAt, at = body(e, out.x)
            lastAt = at
            // leaning turns it about the edge it holds on to, not about its feet
            let z = lean.x, up = spot.side == 0 ? -out.x : 0.33
            let shift = V2(sinf(z) * up, up - cosf(z) * up)
            put(at + V2(shift.x / desk.aspect, -shift.y) * size, depth, size, turned(turn.x, nod.x, z))
            act(on: &q)
        case .hang:
            put(from, depth, size, turned(0.12 * sinf(t * 21) * smooth(0.45, 0.6, t), 0, 0.05 * sinf(t * 17)))
            // looks down, then at you
            q.open = 1.45; q.smile = 0; q.look = t < 0.4 ? V2(0, -1) : V2(0, 0.15)
            q.arms = V2(repeating: 0.35 + 0.35 * smooth(0.4, 0.6, t)); q.stretch = 0.04 * smooth(0.5, 0.75, t)
            for i in 0..<4 { q.legPitch[i] = 0.5 * sinf(t * 26 + Float(i) * 1.6) * smooth(0.25, 0.5, t); q.legSwing[i] = 0 }
        case .fall:
            put(from, depth, size, turned(0, 0.2, spun))
            q.open = 1.4; q.smile = 0; q.look = V2(0, -0.6); q.arms = V2(repeating: 0.95); q.stretch = min(0.2, abs(speed.y) * 0.06)
            for i in 0..<4 { q.legPitch[i] = 0.4 * sinf(t * 18 + Float(i) * 1.6) }
        case .drop:
            let u = clamp01((t - wait) / flight), y = mixf(-0.3, home.at.y, u * u)
            put(V2(home.at.x, y), home.depth, home.size, home.rot)
            q.open = 1.3; q.smile = 0; q.look = V2(0, -0.7); q.arms = V2(repeating: 0.9 * (1 - 0.4 * u)); q.stretch = 0.14 * u
        }
        return q
    }
    /// The parts it moves while it visits.
    private func act(on q: inout Pose) {
        q.open = max(0.02, lids.x) * (lids.x > 0.5 ? eyeOpen(world.time) : 1)
        q.look = V2(lookX.x, lookY.x)
        q.smile = clamp01(smile.x); q.arms = V2(clamp01(armL.x), clamp01(armR.x)); q.stretch = squash.x
        let walking = act == .walk && phase == .show
        for i in 0..<4 {
            q.legPitch[i] = walking ? 0.55 * sinf(gait + (i % 2 == 0 ? 0 : .pi)) : 0
            q.legSwing[i] = 0
        }
    }
}
