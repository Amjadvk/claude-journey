// Clawper — rain on your windows. Drops burst into small crowns along the top edge, the water gathers there, creeps round the
// corners and runs down the sides, holding on and letting go, and drips from the lower corners. Pull a window away and the water
// flies off it.
//
// Rainy Window is different: there the rain is outside, and beads and trickles already cover the pane. A window only gets what the
// pane would give it: beads that gather along its top edge, now and then one that finds its way down the side and goes on down the
// glass below. All of it lies on the pane, behind whatever stands on the sill.
import Foundation
import Metal
import simd

/// A drop, streak or crown for its shaders (struct SettleWet).
struct SettleWetU { var at = V4(), look = V4(), more = V4() }
/// The film of water round one window (struct SettleFilm).
struct SettleFilmU { var rect = V4(), data = V4(), box = V4() }

final class SettleRain: SettleKind {
    static let name = "rain"
    static let needs = SettleNeeds(covers: true)
    /// how hard it rains on the windows: as hard as each place shows it
    static func wants(_ n: SettleNow) -> Float {
        switch n.place {
        case Place.rain: return 1
        case Place.pond, Place.field: return n.snowing ? 0 : n.wet
        case Place.meadow, Place.shore: return n.snowing ? 0 : smooth(0.45, 0.9, n.wet)
        default: return 0
        }
    }
    static let step: Float = 3                             // points between two heights of the film
    static let most = (heights: 8192, films: 48, drops: 1000), slices = 4
    private let filmPSO, dropPSO: MTLRenderPipelineState
    private let heights, films, drops: MTLBuffer
    private var slice = 0

    init(gpu: GPU) throws {
        filmPSO = try Settle.pso(gpu, "settle_rain_film_vs", "settle_rain_film_fs")
        dropPSO = try Settle.pso(gpu, "settle_rain_drop_vs", "settle_rain_drop_fs")
        func room(_ bytes: Int) throws -> MTLBuffer {
            guard let b = gpu.device.makeBuffer(length: bytes * SettleRain.slices, options: .storageModeShared) else { throw JourneyError(description: "no room for rain") }
            return b
        }
        let m = SettleRain.most
        heights = try room(m.heights * 4); films = try room(m.films * MemoryLayout<SettleFilmU>.stride); drops = try room(m.drops * MemoryLayout<SettleWetU>.stride)
    }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { Rainfall(on: s) }

    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) {
        guard let g = guests.first as? Rainfall else { return }
        if g.inside { g.pane = SettlePane(view: s.view, size: s.size) }
        slice = (slice + 1) % SettleRain.slices
        let m = SettleRain.most, oh = slice * m.heights * 4, of = slice * m.films * MemoryLayout<SettleFilmU>.stride, od = slice * m.drops * MemoryLayout<SettleWetU>.stride
        let n = g.fill(heights: (heights.contents() + oh).assumingMemoryBound(to: Float.self), films: (films.contents() + of).assumingMemoryBound(to: SettleFilmU.self),
                       drops: (drops.contents() + od).assumingMemoryBound(to: SettleWetU.self))
        var pane = g.pane?.depth ?? V4()
        if g.pane != nil { e.setDepthStencilState(s.gpu.depthRead) }
        e.setVertexBytes(&pane, length: MemoryLayout<V4>.stride, index: 3)
        e.setFragmentBytes(&pane, length: MemoryLayout<V4>.stride, index: 3)
        if n.films > 0 {
            e.setRenderPipelineState(filmPSO)
            e.setVertexBuffer(films, offset: of, index: 0)
            e.setFragmentBuffer(heights, offset: oh, index: 4); e.setFragmentBuffer(films, offset: of, index: 5)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n.films)
        }
        if n.drops > 0 {
            e.setRenderPipelineState(dropPSO)
            e.setVertexBuffer(drops, offset: od, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: n.drops)
        }
        e.setDepthStencilState(s.gpu.depthOff)
    }
}

/// The pane of Rainy Window as it stands on the screen: where it is glass, and how far away.
struct SettlePane {
    /// its depth in the picture: x + y * right + z * up, with right and up -1…1 (w: 1 there is one)
    var depth: V4
    private let back: simd_float3x3, size: V2
    /// `m`: the camera of Rain.swift; its pane stands at z = 0.
    init?(view m: simd_float4x4, size: V2) {
        func shown(_ x: Float, _ y: Float) -> V4 { m * V4(x, y, 0, 1) }
        let a = shown(0, 0.3), b = shown(0.3, 0.3), c = shown(0, 0.8)
        guard a.w > 0.01, b.w > 0.01, c.w > 0.01 else { return nil }
        // (seen in perspective, the depth of a flat thing is a flat thing too)
        let p = simd_float3x3(rows: [V3(1, a.x / a.w, a.y / a.w), V3(1, b.x / b.w, b.y / b.w), V3(1, c.x / c.w, c.y / c.w)])
        guard abs(p.determinant) > 1e-6 else { return nil }
        let d = p.inverse * V3(a.z / a.w, b.z / b.w, c.z / c.w)
        depth = V4(d, 1)
        back = simd_float3x3(V3(m[0].x, m[0].y, m[0].w), V3(m[1].x, m[1].y, m[1].w), V3(m[3].x, m[3].y, m[3].w)).inverse
        self.size = size
    }
    /// is it glass there (points on the screen)
    func has(_ p: V2) -> Bool {
        let q = back * V3(p.x / size.x * 2 - 1, p.y / size.y * 2 - 1, 1)
        guard q.z > 0 else { return false }
        let x = q.x / q.z, y = q.y / q.z
        return abs(x) < 0.87 && y > 0.075 && y < 1.37
    }
}

// ------------------------------------------------------------------ all the water there is
final class Rainfall: SettleGuest {
    static let gravity: Float = 1500
    private let step = SettleRain.step

    /// A drop that hangs at a lower corner or under the bottom edge until it is too heavy.
    private struct Hanging { var x: Float; var r: Float = 0; var fill: Float; var most: Float; var seed: Float; var shake: Float = 0 }
    /// One that runs down a side.
    private struct Runner { var side: Int; var y: Float; var r: Float; var v: Float = 0; var seed: Float; var beads: Float = 0 }
    private struct Bead { var side: Int; var y: Float; var r: Float; var age: Float = 0 }
    /// On the pane: one that has come to stand on the top edge, and grows as others run into it.
    private struct Standing { var x: Float; var r: Float; var most: Float; var seed: Float }
    private struct Film {
        var id: UInt32, left: Float, right: Float, top: Float, bottom: Float
        var h: [Float], v: [Float]
        var vel = V2(), own: Float
        /// what has gathered at each end of the top edge and has yet to run down
        var due: [Float] = [0, 0]
        var runners: [Runner] = [], beads: [Bead] = [], hanging: [Hanging] = [], standing: [Standing] = []
        var full: Float = 0
        /// it is being pulled larger or smaller: the water stays where it is, though the middle of the window moves
        var sized = false, rest: Float = 0
    }
    /// 0 a drop on its way, 1 rain still falling, 2 a crown, 3 one that goes on down the pane
    private struct Drop { var p: V2; var v: V2; var r: Float; var kind: Int; var seed: Float; var age: Float = 0; var life: Float; var aim: UInt32 = 0; var to: Float = 0 }

    private var films: [Film] = [], drops: [Drop] = []
    private var known = -1, open: [SettleStretch] = [], next: Float = 0, shed: Float = 0
    private let hard: Float
    /// kept from the last picture, with the view as it leaned then
    var pane: SettlePane?
    let inside: Bool

    init(on s: Settle) {
        inside = s.now.place == Place.rain
        let k = SettleRain.wants(s.now)
        hard = k > 0 ? k : 1
    }
    var seat: SettleSeat? { nil }
    var quick: Bool { shed > 0 }
    func leave(_ why: SettleWhy, on s: Settle) {}

    // ---- each moment ------------------------------------------------------------------------------
    func step(_ dt: Float, on s: Settle) -> Bool {
        shed = max(0, shed - dt)
        if inside, pane == nil { return true }                  // (known as soon as one picture has been drawn)
        if s.changes != known { known = s.changes; follow(s) }
        for i in films.indices { flow(i, dt, s) }
        if !inside { pour(dt, s) }
        move(dt, s)
        return true
    }
    private func follow(_ s: Settle) {
        open = s.stretches
        for w in s.windows where w.top < s.size.y * 0.97 && w.width > 90 {
            let n = max(4, Int(w.width / step) + 2)
            if let i = films.firstIndex(where: { $0.id == w.id }) {
                let f = films[i], more = w.width - (f.right - f.left), gone = w.left - f.left
                if abs(more) > 0.5 { fit(i, n, w, more, gone); films[i].sized = true } else if abs((w.top - w.bottom) - (f.top - f.bottom)) > 0.5 { films[i].sized = true } else if abs(gone) + abs(w.top - f.top) > 0.01 { films[i].sized = false }
                films[i].left = w.left; films[i].right = w.right; films[i].top = w.top; films[i].bottom = w.bottom
            } else if films.count < 8 {
                let own = Float(w.id % 89) * 57.3 + s.roll() * 40
                var f = Film(id: w.id, left: w.left, right: w.right, top: w.top, bottom: w.bottom, h: [Float](repeating: 0, count: n), v: [Float](repeating: 0, count: n), own: own)
                f.full = smooth(1, 14, w.still)
                f.hanging = hang(w, own, s)
                if inside { f.standing = stand(16, w.width - 16, own, min(1, w.still / 300), s) }
                films.append(f)
            }
        }
        for i in films.indices.reversed() where !s.windows.contains(where: { $0.id == films[i].id && $0.top < s.size.y * 0.97 }) { fling(i, films[i].vel, 1, s); films.remove(at: i) }
    }
    /// Another width (`more` of it, with the left end moved by `gone`): the water stays where it is.
    private func fit(_ i: Int, _ n: Int, _ w: SettleWindow, _ more: Float, _ gone: Float) {
        let f = films[i], off = f.rest + gone, shift = Int((off / step).rounded())
        films[i].rest = off - Float(shift) * step
        func moved(_ a: [Float], _ none: Float) -> [Float] { (0..<n).map { let k = $0 + shift; return k >= 0 && k < a.count ? a[k] : none } }
        films[i].h = moved(f.h, 0.3); films[i].v = moved(f.v, 0)
        films[i].own += Float(shift) * step
        // (the first drops hang at the corners and go with them)
        let ends = inside ? 2 : 4
        films[i].hanging = f.hanging.enumerated().map { k, h in var q = h; q.x += k < ends ? (k % 2 == 1 ? more : 0) : -gone; return q }
            .enumerated().filter { $0.offset < ends || ($0.element.x > 50 && $0.element.x < w.width - 50) }.map(\.element)
        films[i].standing = f.standing.map { var q = $0; q.x -= gone; return q }.filter { $0.x > 13 && $0.x < w.width - 13 }
    }
    /// Where drops hang: one at each lower corner that is fed all the time, a few more along the bottom edge.
    private func hang(_ w: SettleWindow, _ own: Float, _ s: Settle) -> [Hanging] {
        func one(_ x: Float, _ fill: Float) -> Hanging { Hanging(x: x, r: s.roll(0.6, 3.2), fill: fill, most: s.roll(3.5, 4.7), seed: s.roll() * 60) }
        var out = [one(s.roll(17, 21), 1), one(w.width - s.roll(17, 21), 1)]
        if inside { return out }
        out += [one(s.roll(30, 46), 0.45), one(w.width - s.roll(30, 46), 0.45)]
        var x = s.roll(60, 150)
        while x < w.width - 60, out.count < 14 { out.append(one(x, s.roll(0.03, 0.12))); x += s.roll(50, 210) }
        return out
    }

    private func stand(_ from: Float, _ to: Float, _ own: Float, _ grown: Float, _ s: Settle) -> [Standing] {
        var out: [Standing] = [], x = from + s.roll(0, 14)
        while x < to, out.count < 200 {
            let k = s.roll(), most = 1.7 + 4.6 * k * k * (0.4 + vnoise((x + own) / 60, 7.7))
            out.append(Standing(x: x, r: most * grown, most: most, seed: s.roll() * 90)); x += most * 1.1 + s.roll(1, 5) + 34 * s.roll() * s.roll()
        }
        return out
    }
    /// How deep the water would stand at rest: held together in beads that merge and wander a little.
    private func calm(_ x: Float, _ f: Film, _ t: Float) -> Float {
        let b = vnoise((x + f.own) / 19, t * 0.05), c = vnoise((x + f.own) / 7, 13.3)
        return 0.7 + 2.5 * sqrtf(max(0, b - 0.42) / 0.58) + 0.4 * c
    }
    private func flow(_ i: Int, _ dt: Float, _ s: Settle) {
        guard let w = s.window(films[i].id) else { return }
        // a window pulled along: the water stays behind, or is thrown off when it stops
        if w.moving < 0.03, films[i].sized {
            films[i].sized = false
            if inside {
                let f = films[i], a = f.standing.first?.x ?? w.width - 16, b = f.standing.last?.x ?? w.width - 16
                films[i].standing = Array((stand(16, a - 8, f.own, 0.05, s) + f.standing + stand(b + 8, w.width - 16, f.own, 0.05, s)).prefix(200))
            }
        }
        let want = w.moving > 0.03 && !films[i].sized ? w.vel : V2(), was = films[i].vel, ease = 1 - expf(-dt * 5)
        films[i].vel += (want - was) * ease
        let jerk = simd_length(want - films[i].vel)
        if jerk > 190, films[i].full > 0.12 { let k = min(1, dt * jerk * 0.012); fling(i, films[i].vel, k, s); films[i].full *= 1 - k }
        films[i].full = min(1, films[i].full + dt * (inside ? 0.012 : 0.09) * hard)
        let n = films[i].h.count, full = films[i].full, own = films[i]
        // small waves run along it
        if !inside { for k in 0..<n {
            let a = films[i].h[max(0, k - 1)], b = films[i].h[min(n - 1, k + 1)], h = films[i].h[k]
            films[i].v[k] += ((a + b - 2 * h) * 700 + (calm(Float(k) * step, own, s.time) * full - h) * 160) * dt
            films[i].v[k] *= 1 - 7 * dt
        }
        for k in 0..<n { films[i].h[k] = max(0, films[i].h[k] + films[i].v[k] * dt) } }

        // what runs off at the ends
        let high = w.top - w.bottom
        for e in 0...1 {
            films[i].due[e] += dt * hard * full * (inside ? 0.05 : 1.3) * (0.5 + vnoise(s.time * 0.21, own.own + Float(e) * 9))
            guard films[i].due[e] > 1, w.moving < 0.1, films[i].runners.count < 14 else { continue }
            films[i].due[e] -= s.roll(0.7, 1.5)
            if inside, !(pane?.has(V2(e == 0 ? w.left - 3 : w.right + 3, w.top - 20)) ?? false) { continue }
            films[i].runners.append(Runner(side: e, y: 6, r: s.roll(2.3, 3.8), seed: s.roll() * 80))
        }
        var k = 0
        while k < films[i].runners.count {
            var r = films[i].runners[k]
            // it holds on, swells, lets go, and is braked by the dry places
            let grip = vnoise(r.y * 0.045 + r.seed, s.time * 0.13), pull = 26 + 330 * smooth(0.34, 0.80, grip) * (r.r / 2.4)
            r.v += (pull - r.v) * (1 - expf(-dt * (pull < r.v ? 9 : 4)))
            r.y += r.v * dt * (inside ? 0.5 : 1)
            r.beads -= r.v * dt
            if r.beads < 0 { r.beads = s.roll(9, 30); films[i].beads.append(Bead(side: r.side, y: r.y - r.r * 2, r: s.roll(0.8, 1.7))); r.r = max(2, r.r - 0.03) }
            // it picks up what an earlier one has left
            films[i].beads.removeAll { b in if b.side == r.side, abs(b.y - r.y) < r.r * 1.6, b.age > 0.3 { r.r = min(4.2, r.r + b.r * 0.10); return true }; return false }
            if r.y > high - 9 {
                if let h = films[i].hanging.indices.first(where: { $0 == r.side }) { films[i].hanging[h].r = min(films[i].hanging[h].most, films[i].hanging[h].r + r.r * 0.42); films[i].hanging[h].shake = 1 }
                films[i].runners.remove(at: k)
            } else { films[i].runners[k] = r; k += 1 }
        }
        for b in films[i].beads.indices { films[i].beads[b].age += dt }
        films[i].beads.removeAll { $0.age > 16 }

        for k in films[i].standing.indices where films[i].standing[k].r < films[i].standing[k].most { films[i].standing[k].r += dt * 0.02 * (0.4 + films[i].standing[k].most / 5) }
        // drops at the lower edge
        for j in films[i].hanging.indices {
            var h = films[i].hanging[j]
            h.shake *= expf(-dt * 3)
            h.r += dt * h.fill * hard * full * (inside ? (h.r < 2 ? 0.02 : 0) : 0.45) * (0.6 + 0.8 * vnoise(s.time * 0.3, h.seed))
            if h.r >= h.most {
                let p = V2(w.left + h.x, w.bottom - h.r * 1.9)
                if !inside || (pane?.has(p) ?? false) {
                    drops.append(Drop(p: p, v: V2(want.x, -30), r: h.r * 0.80, kind: inside ? 3 : 0, seed: h.seed, life: inside ? s.roll(2.5, 6) : 3))
                    if !inside { drops.append(Drop(p: p + V2(0, 4), v: V2(0, -8), r: h.r * 0.28, kind: 0, seed: h.seed, life: 3)) }
                }
                h.r *= 0.42; h.most = s.roll(3.5, 4.7); h.shake = 1
                h.x += s.roll(-1.5, 1.5)
                if j < 2 { h.x = j == 0 ? max(15, min(24, h.x)) : max(w.width - 24, min(w.width - 15, h.x)) }
            }
            films[i].hanging[j] = h
        }
    }
    /// The water on a window is thrown off it, `share` of it, with the speed it had.
    private func fling(_ i: Int, _ v: V2, _ share: Float, _ s: Settle) {
        let f = films[i], w = f.right - f.left, high = f.top - f.bottom, all = (w + high) / 4.5 * f.full * share
        shed = 1.2
        var n = Int(all); if s.roll() < all - Float(n) { n += 1 }
        for _ in 0..<min(n, 200) where drops.count < SettleRain.most.drops - 220 {
            var at = s.roll() * (w + 2 * high), p: V2
            if at < w { p = V2(f.left + at, f.top + 1.5) } else { at -= w; p = V2(at < high ? f.left - 1.5 : f.right + 1.5, f.top - at.truncatingRemainder(dividingBy: high)) }
            if inside, at >= 0, !(pane?.has(p) ?? false) { continue }
            let k = s.roll()
            p += V2(s.roll(-2, 2), s.roll(-1, 3))
            drops.append(Drop(p: p, v: v * s.roll(0.7, 1.1) + V2(s.roll(-40, 40), s.roll(-10, 70)), r: 0.6 + 1.7 * k * k * k, kind: 0, seed: k * 70, life: 3))
        }
        for k in f.standing.indices where f.standing[k].r > 0.8 && s.roll() < share { drops.append(Drop(p: V2(f.left + f.standing[k].x, f.top + 2), v: v, r: f.standing[k].r * 0.6, kind: 0, seed: f.standing[k].seed, life: 3)); films[i].standing[k].r = 0.3 }
        // drops that were running or hanging there go too
        for r in f.runners where s.roll() < share { drops.append(Drop(p: V2(r.side == 0 ? f.left - 1 : f.right + 1, f.top - r.y), v: v, r: r.r * 0.8, kind: 0, seed: r.seed, life: 3)) }
        if share > 0.3 || s.roll() < share { films[i].runners.removeAll(); for j in f.hanging.indices where f.hanging[j].r > 1.3 { drops.append(Drop(p: V2(f.left + f.hanging[j].x, f.bottom - 3), v: v, r: f.hanging[j].r * 0.8, kind: 0, seed: f.hanging[j].seed, life: 3)); films[i].hanging[j].r = 0.5 } }
    }

    /// Rain on its way to the free pieces of the top edges.
    private func pour(_ dt: Float, _ s: Settle) {
        let long = open.reduce(0) { $0 + $1.width }
        guard long > 0 else { return }
        next -= dt * hard * long * 0.055
        while next < 0 {
            next += s.roll(0.2, 1.8)
            guard drops.count < SettleRain.most.drops - 260 else { return }
            var at = s.roll() * long
            for o in open {
                if at > o.width { at -= o.width; continue }
                let k = s.roll(), r = 0.75 + 0.75 * k * k, v = V2(-60, -1150 - 330 * r), from = s.roll(170, 330)
                drops.append(Drop(p: V2(o.from + at - v.x / v.y * -from, o.y + from), v: v, r: r, kind: 1, seed: s.roll() * 90, life: 2, aim: o.window, to: o.y))
                break
            }
        }
    }
    /// One drop bursts on the edge.
    private func burst(_ x: Float, _ w: SettleWindow, _ r: Float, _ s: Settle) {
        guard let i = films.firstIndex(where: { $0.id == w.id }) else { return }
        let k = Int(((x - w.left) / step).rounded()), n = films[i].h.count
        guard k >= 0, k < n else { return }
        let y = w.top + films[i].h[k] * 0.6
        films[i].v[k] -= 26 * r
        for q in [k - 1, k + 1] where q >= 0 && q < n { films[i].v[q] += 15 * r }
        if s.roll() < 0.8 { drops.append(Drop(p: V2(x, y), v: V2(x - w.left, y - w.top), r: r * s.roll(4.2, 7.0), kind: 2, seed: s.roll() * 90, life: 0.13 + 0.06 * r, aim: w.id)) }
        // the harder it falls the more flies up; each drop its own way
        let m = Int(s.roll(1, 3 + 2.6 * r))
        for _ in 0..<m {
            let a = s.roll(-1, 1), up = s.roll(0.35, 1)
            drops.append(Drop(p: V2(x + a * 2, y + 1), v: V2(a * 105 - 8, (90 + 175 * up * r) * (1 - 0.35 * abs(a))), r: s.roll(0.55, 0.85 + 0.55 * r), kind: 0, seed: s.roll() * 90, life: 1.2))
        }
    }

    private func move(_ dt: Float, _ s: Settle) {
        var i = 0, land: [(Float, SettleWindow, Float)] = []
        while i < drops.count {
            var d = drops[i]
            d.age += dt
            var gone = d.age > d.life || d.p.y < -20
            let before = d.p.y
            switch d.kind {
            case 0:
                d.v.y -= Rainfall.gravity * dt; d.v *= 1 - 0.5 * dt
                d.p += d.v * dt
                // (a splash may fall back where it came from; what comes from higher up bursts again)
                for w in s.windows where d.p.x > w.left && d.p.x < w.right && d.p.y < w.top {
                    if before >= w.top - 1, d.r > 1.3, d.v.y < -350 { land.append((d.p.x, w, min(1.6, d.r * 0.6))) }
                    if d.p.y > w.bottom - 1 { gone = true; break }
                }
            case 1:
                d.p += d.v * dt
                if let w = s.window(d.aim), d.p.y <= w.top, !gone { if before >= w.top - 14, d.p.x > w.left + 3, d.p.x < w.right - 3 { land.append((d.p.x, w, d.r)) }; gone = true }
            case 3:
                // down the pane: slowly, in a crooked line, smaller as it goes
                let grip = vnoise(d.p.y * 0.03 + d.seed, 4.4), v = 18 + 150 * smooth(0.35, 0.75, grip)
                d.v.y += (-v - d.v.y) * (1 - expf(-dt * 5)); d.v.x = d.v.y * 0.5 * (vnoise(d.p.y * 0.05, d.seed) - 0.5)
                d.p += d.v * dt; d.r = max(0.8, d.r - 0.28 * dt)
                if !(pane?.has(d.p) ?? false) || s.windows.contains(where: { d.p.x > $0.left && d.p.x < $0.right && d.p.y < $0.top && d.p.y > $0.bottom + 4 }) { gone = true }
            default:
                // a crown stands on the edge, wherever that goes (its v is its place on the window)
                if let w = s.window(d.aim), d.v.x < w.width { d.p = V2(w.left, w.top) + d.v } else { gone = true }
            }
            if gone { drops.swapAt(i, drops.count - 1); drops.removeLast() } else { drops[i] = d; i += 1 }
        }
        for (x, w, r) in land { burst(x, w, r, s) }
    }

    // ------------------------------------------------------------------ as it is drawn
    func fill(heights: UnsafeMutablePointer<Float>, films out: UnsafeMutablePointer<SettleFilmU>, drops wet: UnsafeMutablePointer<SettleWetU>) -> (films: Int, drops: Int) {
        var nh = 0, nf = 0, nd = 0
        let m = SettleRain.most
        func add(_ p: V2, _ r: Float, _ kind: Float, dir: V2 = V2(0, -1), long: Float = 1, a: Float = 1, seed: Float = 0, age: Float = 0) {
            guard nd < m.drops else { return }
            wet[nd] = SettleWetU(at: V4(p.x, p.y, r, kind), look: V4(dir.x, dir.y, long, a), more: V4(seed, age, 0, 0)); nd += 1
        }
        for f in films {
            for b in f.standing where b.r > 0.6 && (pane?.has(V2(f.left + b.x, f.top + 2)) ?? false) { add(V2(f.left + b.x, f.top + b.r * 0.15), b.r, 5, seed: b.seed) }
            guard inside || (nh + f.h.count <= m.heights && nf + 4 <= m.films) else { break }
            if !inside {
            f.h.withUnsafeBufferPointer { (heights + nh).update(from: $0.baseAddress!, count: f.h.count) }
            let rect = V4(f.left, f.bottom, f.right, f.top), data = V4(Float(nh), Float(f.h.count), step, f.full), w = f.right - f.left, high = f.top - f.bottom
            nh += f.h.count
            // the top with its corners, the sides, the bottom (from the lower left corner of the window)
            for b in [V4(-4, high - 20, w + 4, high + 16), V4(-4, 18, 6, high - 20), V4(w - 6, 18, w + 4, high - 20), V4(-4, -5, w + 4, 18)] {
                out[nf] = SettleFilmU(rect: rect, data: data, box: b); nf += 1
            }
            }
            for b in f.beads { add(V2(b.side == 0 ? f.left - b.r * 0.15 : f.right + b.r * 0.15, f.top - b.y), b.r, 0, long: 1.25, a: smooth(0, 0.2, b.age) * (1 - smooth(9, 16, b.age))) }
            for r in f.runners { add(V2(r.side == 0 ? f.left - r.r * 0.25 : f.right + r.r * 0.25, f.top - r.y), r.r, 3, long: 1.35 + r.v * 0.004, a: smooth(4, 14, r.y), seed: r.seed, age: r.side == 0 ? -1 : 1) }
            for h in f.hanging where h.r > 0.9 {
                if inside, !(pane?.has(V2(f.left + h.x, f.bottom - 4)) ?? false) { continue }
                add(V2(f.left + h.x + 0.35 * h.shake * sinf(h.seed + h.shake * 14), f.bottom), h.r, 4, long: h.r / h.most, a: smooth(0.9, 1.7, h.r), seed: h.seed)
            }
        }
        for d in drops {
            let v = simd_length(d.v), dir = v > 1 ? d.v / v : V2(0, -1)
            switch d.kind {
            case 0: add(d.p, d.r, 0, dir: dir, long: 1 + min(5, v * 0.0045 / d.r), a: smooth(0, 0.02, d.age))
            case 1: add(d.p, d.r * 0.62, 1, dir: dir, long: 26, a: smooth(0, 0.09, d.age))
            case 2: add(d.p, d.r, 2, seed: d.seed, age: d.age / d.life)
            default: add(d.p, d.r, 3, dir: V2(0, -1), long: 1.45, a: min(1, (d.life - d.age) * 1.5) * smooth(0, 0.1, d.age), seed: d.seed)
            }
        }
        return (nf, nd)
    }
}
