// Clawper — snow on your windows. While a window stands still a cap of snow grows on its top edge: a dusting at first, then
// patches that grow together, after about ten minutes a thick soft body with rounded ends. Snow has weight: pull the window away
// and it stays behind, cracks, slides over the end of the edge and falls, in pieces that crumble into clumps and powder. The
// pointer wipes it off as a hand would. At the lake icicles grow under the bottom edge.
//
// The snow on a window is a row of heights, `Cap.h`, one every two points. A piece that has broken off (`Chunk`) takes its own
// stretch of that row with it and is drawn by the same shader, so nothing changes in the moment it comes loose.
import Foundation
import Metal
import simd

/// A body of snow for its shaders (struct SettleDrift): a cap or a piece of one.
struct SettleDriftU { var at = V4(), box = V4(), data = V4(), look = V4(), more = V4() }
/// Small things: clumps, powder, flakes (struct SettleBit).
struct SettleBitU { var at = V4(), look = V4() }
struct SettleIceU { var at = V4(), look = V4() }

final class SettleSnow: SettleKind {
    static let name = "snow"
    static let needs = SettleNeeds(covers: true)
    /// Where it can be seen snowing, and always at the lake, where it is cold enough for the snow of the forest to stay.
    static func wants(_ n: SettleNow) -> Float { n.place == Place.aurora || (n.place == Place.meadow && n.snowing) ? 1 : 0 }

    static let step: Float = 2                             // points between two heights
    static let most = (heights: 16384, drifts: 160, bits: 1000, ice: 400), slices = 4
    private let driftPSO, bitPSO, icePSO: MTLRenderPipelineState
    private let heights, drifts, bits, ice: MTLBuffer
    private var slice = 0

    init(gpu: GPU) throws {
        driftPSO = try Settle.pso(gpu, "settle_snow_vs", "settle_snow_fs")
        bitPSO = try Settle.pso(gpu, "settle_snow_bit_vs", "settle_snow_bit_fs")
        icePSO = try Settle.pso(gpu, "settle_snow_ice_vs", "settle_snow_ice_fs")
        func room(_ bytes: Int) throws -> MTLBuffer {
            guard let b = gpu.device.makeBuffer(length: bytes * SettleSnow.slices, options: .storageModeShared) else { throw JourneyError(description: "no room for snow") }
            return b
        }
        let m = SettleSnow.most
        heights = try room(m.heights * 4); drifts = try room(m.drifts * MemoryLayout<SettleDriftU>.stride)
        bits = try room(m.bits * MemoryLayout<SettleBitU>.stride); ice = try room(m.ice * MemoryLayout<SettleIceU>.stride)
    }
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest? { Snowfall(on: s) }

    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle) {
        guard let g = guests.first as? Snowfall else { return }
        slice = (slice + 1) % SettleSnow.slices
        let m = SettleSnow.most, oh = slice * m.heights * 4, od = slice * m.drifts * MemoryLayout<SettleDriftU>.stride
        let ob = slice * m.bits * MemoryLayout<SettleBitU>.stride, oi = slice * m.ice * MemoryLayout<SettleIceU>.stride
        let n = g.fill(heights: (heights.contents() + oh).assumingMemoryBound(to: Float.self), drifts: (drifts.contents() + od).assumingMemoryBound(to: SettleDriftU.self),
                       bits: (bits.contents() + ob).assumingMemoryBound(to: SettleBitU.self), ice: (ice.contents() + oi).assumingMemoryBound(to: SettleIceU.self), on: s)
        func quads(_ pso: MTLRenderPipelineState, _ b: MTLBuffer, _ at: Int, _ count: Int) {
            guard count > 0 else { return }
            e.setRenderPipelineState(pso)
            e.setVertexBuffer(b, offset: at, index: 0)
            e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        }
        // the lamp in the boat is far from here: at the lake the snow has its light from the sky
        var air = s.now.place == Place.aurora ? V4(0.10, 1.5, 0.62, 1) : V4(1, 1.15, 0, 1.12)
        e.setFragmentBytes(&air, length: MemoryLayout<V4>.stride, index: 5)
        e.setVertexBytes(&air, length: MemoryLayout<V4>.stride, index: 5)
        quads(icePSO, ice, oi, n.ice)
        e.setFragmentBuffer(heights, offset: oh, index: 3); e.setFragmentBuffer(drifts, offset: od, index: 4)
        quads(driftPSO, drifts, od, n.drifts)
        quads(bitPSO, bits, ob, n.bits)
    }
}

// ------------------------------------------------------------------ all the snow there is
private final class Snowfall: SettleGuest {
    /// how fast things fall here (points a second, a second), the same as for rain
    static let gravity: Float = 1500
    /// as deep as it gets, more or less
    static let deep: Float = 14
    private let step = SettleSnow.step

    private struct Icicle { var x: Float; var long: Float; var wide: Float; var seed: Float; var from: Float }
    /// What lies on one window.
    private struct Cap {
        var id: UInt32
        var left: Float, right: Float, top: Float, bottom: Float
        var h: [Float]
        /// where in the endless pattern of snow this one lies
        var own: Float
        /// for how long snow has been falling on it
        var laid: Float
        /// the snow's own speed: it follows the window as well as it can hold on
        var vel = V2()
        var strained: Float = 0
        var bare: Float = 0, slide: Float = 60
        var ice: [Icicle] = []
        /// the icicles' own clock: they stay when the snow above goes
        var frozen: Float = 0
        /// the pattern under each of its points, remembered (see lie), for this `own`
        var mound: [Float] = [], patch: [Float] = [], steep: [Float] = [], patternOf: Float = .nan
        /// it is being pulled larger or smaller: the edge stays where it is under the snow, though the middle of the window moves
        var sized = false, rest: Float = 0
    }
    /// A piece that has come loose. `x`, `y`: where its left end at the height of the edge is, before it turns about its middle.
    private struct Chunk {
        var p: V2, v: V2, turn: Float = 0, spin: Float = 0
        var h: [Float], own: Float, endL = false, endR = false
        var from: UInt32, held = true, age: Float = 0, free: Float = 0, rest: Float = 0, worn: Float = 0, splits: Float
        /// it creeps off the end of the edge by itself, this much faster every second
        var pull: Float = 0
        var width: Float { Float(h.count - 1) * SettleSnow.step }
    }
    /// 0 clump, 1 grain, 2 powder, 3 flake, 4 a piece of ice
    private struct Bit { var p: V2; var v: V2; var r: Float; var kind: Int; var seed: Float; var turn: Float = 0; var spin: Float = 0; var age: Float = 0; var life: Float; var long: Float = 0 }

    private var caps: [Cap] = [], chunks: [Chunk] = [], bits: [Bit] = []
    private var known = -1, tick: Float = 0, flake: Float = 0
    private var open: [SettleStretch] = []
    private var swept = V2(-999, -999)
    private let icy: Bool

    init(on s: Settle) { icy = s.now.place == Place.aurora; swept = s.pointer }

    var seat: SettleSeat? { nil }
    private(set) var quick = false
    func leave(_ why: SettleWhy, on s: Settle) {}
    func depth(_ window: UInt32, at x: Float) -> Float { caps.first { $0.id == window }.map { height($0, x) } ?? 0 }

    // ---- how it lies ------------------------------------------------------------------------------
    private func height(_ c: Cap, _ x: Float) -> Float {
        let u = max(0, min(Float(c.h.count) - 1.001, x / step)), i = Int(u)
        return mixf(c.h[i], c.h[i + 1], u - Float(i))
    }
    /// how deep it would be on a flat place after `t` seconds: quick at first, about 14 points after ten minutes
    private func fallen(_ t: Float) -> Float { Snowfall.deep * (1 - expf(-t / 330)) * 1.19 }
    /// How high it lies at `u` in the pattern once `m` points have fallen: soft mounds, and only patches as long as it is thin.
    private func lie(_ u: Float, _ m: Float) -> Float { lie(m, mound: mound(u), patch: patch(u)) }
    private func lie(_ m: Float, mound: Float, patch: Float) -> Float { max(0, m * mound - (1 - smooth(0.12, 0.50, m / Snowfall.deep)) * patch) }
    private func mound(_ u: Float) -> Float { 0.60 + 0.66 * vnoise(u / 104, 3.7) + 0.30 * (vnoise(u / 37, 11.2) - 0.5) + 0.10 * (vnoise(u / 13, 5.1) - 0.5) }
    private func patch(_ u: Float) -> Float { 2.6 * vnoise(u / 27, 21.4) + 1.2 * vnoise(u / 8, 2.2) }
    private func fresh(_ w: SettleWindow, _ s: Settle) -> Cap {
        let own = Float(w.id % 97) * 131.7 + s.roll() * 60, n = max(2, Int((w.width / step).rounded(.up)) + 1), m = fallen(w.still)
        var c = Cap(id: w.id, left: w.left, right: w.right, top: w.top, bottom: w.bottom, h: (0..<n).map { lie(Float($0) * step + own, m) }, own: own, laid: w.still)
        c.slide = s.roll(50, 160)
        c.frozen = w.still
        if icy { c.ice = freeze(26, w.width - 26, own, 0, s) }
        return c
    }
    /// Icicles hang in loose groups, a long one here and there.
    private func freeze(_ from: Float, _ to: Float, _ own: Float, _ now: Float, _ s: Settle) -> [Icicle] {
        var out: [Icicle] = [], x = from
        while x < to, out.count < 60 {
            let g = vnoise((x + own) / 74, 40.3), k = s.roll()
            if g > 0.40 {
                let long = (4 + 21 * k * k * k + 4 * s.roll()) * smooth(0.36, 0.62, g)
                if long > 3 { out.append(Icicle(x: x, long: long, wide: 1.25 + 0.075 * long + s.roll(0, 0.5), seed: s.roll() * 50, from: now + s.roll(60, 240))) }
            }
            x += s.roll(4, 21) + (g > 0.40 ? 0 : 8)
        }
        return out
    }

    // ---- each moment ------------------------------------------------------------------------------
    func step(_ dt: Float, on s: Settle) -> Bool {
        if s.changes != known { known = s.changes; follow(s) }
        for i in caps.indices { carry(i, dt, s) }
        wipe(dt, s)
        tick += dt
        if tick > 0.12 { for i in caps.indices { grow(i, tick, s) }; tick = 0 }
        move(dt, s)
        flakes(dt, s)
        quick = !chunks.isEmpty || bits.contains { $0.kind != 3 }
        return true
    }

    /// The windows have changed: new ones, closed ones, others somewhere else or of another size.
    private func follow(_ s: Settle) {
        open = s.stretches
        for w in s.windows where w.top < s.size.y * 0.97 && w.width > 40 {
            guard let i = caps.firstIndex(where: { $0.id == w.id }) else { if caps.count < 8 { caps.append(fresh(w, s)) }; continue }
            let c = caps[i], to = V2(w.left, w.top), jump = simd_distance(to, V2(c.left, c.top)), sized = abs(w.width - (c.right - c.left)) > 0.5, taller = abs((w.top - w.bottom) - (c.top - c.bottom)) > 0.5
            if jump > 160, !sized, !taller { drop(i, s) }                          // it is somewhere else all at once: the snow stays where it was
            if sized { fit(i, w, s); caps[i].sized = true } else if taller { caps[i].sized = true } else if jump > 0.01 { caps[i].sized = false }
            caps[i].left = w.left; caps[i].right = w.right; caps[i].top = w.top; caps[i].bottom = w.bottom
        }
        for i in caps.indices.reversed() where !s.windows.contains(where: { $0.id == caps[i].id && $0.top < s.size.y * 0.97 }) { drop(i, s); caps.remove(at: i) }
    }
    /// Another width: the snow stays where it lies; what lay beyond the new end falls.
    private func fit(_ i: Int, _ w: SettleWindow, _ s: Settle) {
        let c = caps[i], n = max(2, Int((w.width / step).rounded(.up)) + 1), off = c.rest + w.left - c.left, shift = Int((off / step).rounded())
        caps[i].rest = off - Float(shift) * step
        for (a, b) in [(0, min(max(shift, 0), c.h.count - 1)), (max(0, min(n + shift - 1, c.h.count - 1)), c.h.count - 1)] where b > a {
            if b - a > 4, c.h[a...b].reduce(0, +) > 2.2 * Float(b - a + 1) {
                let before = chunks.count
                release(i, a, b, s)
                if chunks.count > before { chunks[before].endL = false; chunks[before].endR = false }      // (the lip round the corner stays with the window)
                continue
            }
            // only a little at a time: it trickles off the end
            let x = c.left + Float(a + b) * 0.5 * step, h = c.h[a...b].max() ?? 0
            if h > 1 { crumbs(V2(x - 3, c.top + 1), V2(x + 3, c.top + h), V2(), count: 1 + Int(h / 5), size: 2.2, s) }
        }
        caps[i].h = (0..<n).map { let k = $0 + shift; return k >= 0 && k < c.h.count ? c.h[k] : 0 }
        caps[i].own += Float(shift) * step
        if icy { caps[i].ice = caps[i].ice.map { var q = $0; q.x -= w.left - c.left; return q }.filter { $0.x > 20 && $0.x < w.width - 20 } }
    }
    /// How fast the edge itself goes: a window that is pulled larger or smaller does not carry its snow along.
    private func pace(_ w: SettleWindow) -> V2 { w.moving < 0.03 || caps.contains { $0.id == w.id && $0.sized } ? V2() : w.vel }
    /// Nothing holds it any more.
    private func drop(_ i: Int, _ s: Settle) {
        caps[i].vel = V2()
        snap(i, s, all: true)
        for (a, b) in pieces(caps[i]) { release(i, a, b, s) }
        caps[i].laid = 0
    }

    /// The snow goes with the window as long as it can hold on: it rubs on the edge and sticks a little, but it can only be
    /// pushed up, never pulled down faster than it falls.
    private func carry(_ i: Int, _ dt: Float, _ s: Settle) {
        guard let w = s.window(caps[i].id) else { return }
        if w.moving < 0.03 {
            caps[i].laid += dt; caps[i].frozen += dt
            if caps[i].sized {
                caps[i].sized = false
                if icy {
                    // the new part of its lower edge gets icicles too
                    let c = caps[i], a = c.ice.first?.x ?? w.width - 26, b = c.ice.last?.x ?? w.width - 26
                    caps[i].ice = Array((freeze(26, a - 14, c.own, c.frozen, s) + c.ice + freeze(b + 14, w.width - 26, c.own, c.frozen, s)).prefix(60))
                }
            }
        }
        let want = pace(w), was = caps[i].vel
        if want == was, was == V2() { return }
        var v = was
        let hold: Float = 1100
        v.x += max(-hold * dt, min(hold * dt, want.x - v.x))
        v.y = want.y > v.y ? want.y : max(want.y, v.y - Snowfall.gravity * dt)
        caps[i].vel = v
        let gap = simd_length(want - v)
        caps[i].strained = max(caps[i].strained * expf(-dt * 3), gap)
        // some places hold better than others: so it goes piece by piece
        if gap > 60 {
            for (a, b) in pieces(caps[i]) {
                let grip = 70 + 420 * hash2i(Int32(a), Int32(caps[i].own))
                if gap > grip { release(i, a, b, s) }
            }
            if gap > 200 { snap(i, s, all: false) }
        }
    }
    /// Where it would crack: at its thinnest places, some 24 to 90 points apart. (As indices of heights; bare stretches are left out.)
    private func pieces(_ c: Cap) -> [(Int, Int)] {
        var out: [(Int, Int)] = [], a = 0
        let n = c.h.count
        while a < n - 1 {
            let r = hash2i(Int32(a), Int32(c.own) &+ 77), long = 7 + Int(38 * r * r)
            var b = min(n - 1, a + long)
            if n - 1 - b < 9 { b = n - 1 } else if b - a > 6 {
                var low = c.h[b]
                for k in (b - 5)...(b + 5) where c.h[k] < low { low = c.h[k]; b = k }
            }
            if c.h[a...b].reduce(0, +) > 2.2 * Float(b - a + 1) { out.append((a, b)) }
            a = b
        }
        return out
    }
    /// A piece comes loose; a ragged crust stays behind.
    private func release(_ i: Int, _ a: Int, _ b: Int, _ s: Settle) {
        guard chunks.count < 110, b - a > 2 else { return }
        let c = caps[i]
        var q = Chunk(p: V2(c.left + Float(a) * step, c.top), v: c.vel, h: Array(c.h[a...b]), own: c.own + Float(a) * step, from: c.id, splits: s.roll(0.10, 0.34))
        q.endL = a == 0; q.endR = b == c.h.count - 1
        q.v += V2(s.roll(-14, 14), s.roll(0, 26))
        chunks.append(q)
        for k in a...b {
            let crust = max(0, 2.6 * vnoise((c.own + Float(k) * step) / 9, 60.5) - 0.9)
            caps[i].h[k] = min(caps[i].h[k], crust)
        }
        caps[i].laid = min(c.laid, 12); caps[i].slide = s.roll(60, 160)
        let n = 2 + Int(q.width / 14)
        for _ in 0..<1 + Int(q.width / 20) { puff(V2(q.p.x + s.roll() * q.width, c.top + s.roll(0, 5)), c.vel * 0.9, s.roll(3, 6), s) }
        crumbs(V2(q.p.x, c.top + 2), V2(q.p.x + q.width, c.top + 6), c.vel * 0.7, count: n, size: 1.6, s)
    }
    /// Icicles are brittle.
    private func snap(_ i: Int, _ s: Settle, all: Bool) {
        let c = caps[i]
        for k in c.ice.indices where all || s.roll() < 0.14 {
            let l = length(c.ice[k], c)
            guard l > 0 else { continue }
            caps[i].ice[k].from = c.frozen + s.roll(80, 260)
            if l > 2.5 { add(Bit(p: V2(c.left + c.ice[k].x, c.bottom - l * 0.5), v: c.vel + V2(s.roll(-20, 20), -10), r: c.ice[k].wide, kind: 4, seed: c.ice[k].seed, spin: s.roll(-3, 3), life: 4, long: l)) }
        }
    }
    private func length(_ i: Icicle, _ c: Cap) -> Float { i.long * smooth(i.from, i.from + 420, c.frozen) }

    // ---- growing ----------------------------------------------------------------------------------
    private func grow(_ i: Int, _ dt: Float, _ s: Settle) {
        let still = s.window(caps[i].id).map { $0.moving < 0.03 } ?? false
        if caps[i].patternOf != caps[i].own || caps[i].mound.count != caps[i].h.count {
            let own = caps[i].own, at = caps[i].h.indices.map { Float($0) * step + own }
            caps[i].patternOf = own
            caps[i].mound = at.map(mound); caps[i].patch = at.map(patch); caps[i].steep = at.map { step * (0.30 + 0.55 * vnoise($0 / 9, 33.3)) }
        }
        let c = caps[i], m = fallen(c.laid)
        var lies = c.h
        // a mascot sitting there has pressed it down
        var gap: (Float, Float)?
        if let l = s.world.perch.ledge, l.window == c.id { gap = (l.x0 * s.size.x - c.left, l.x1 * s.size.x - c.left) }
        let n = c.h.count
        if still {
            for o in open where o.window == c.id {
                let a = max(0, Int(((o.from - c.left) / step).rounded(.up))), b = min(n - 1, Int((o.to - c.left) / step))
                guard a <= b else { continue }
                for k in a...b {
                    let want = lie(m, mound: c.mound[k], patch: c.patch[k]), h = lies[k]
                    if want > h { lies[k] = min(want, h + max(0.05, (want - h) * 0.05) * dt) }
                }
            }
        }
        if let (l, r) = gap {
            // (the stretch it keeps free is wider than what it sits on)
            let a = l + (r - l) * 0.14, b = r - (r - l) * 0.14
            // (it may sit past the end for a moment, while the window is pulled smaller)
            let from = max(0, Int((a - 18) / step)), to = min(n - 1, Int((b + 18) / step))
            if from <= to { for k in from...to {
                let x = Float(k) * step, d = min(x - a, b - x), h = lies[k]
                let want = 3.4 + 0.9 * vnoise((x + c.own) / 11, 91.2) + 13 * smooth(3, -11, d)
                if h > want {
                    lies[k] = h + (want - h) * min(1, dt * 7)
                    if s.roll() < (h - want) * 0.02 { crumbs(V2(c.left + x, c.top + h), V2(c.left + x, c.top + h), V2(), count: 1, size: 1.8, s) }
                }
            } }
        }
        // too steep: it slumps until it lies quietly
        for _ in 0..<3 {
            for k in 1..<n {
                let d = lies[k] - lies[k - 1], over = abs(d) - c.steep[k]
                if over > 0 { let q = over * 0.3 * (d > 0 ? 1 : -1); lies[k] -= q; lies[k - 1] += q }
            }
        }
        // a sharp point does not last: it settles into a round heap
        if n > 2 { for _ in 0..<2 { for k in 1..<n - 1 {
            let over = 2 * lies[k] - lies[k - 1] - lies[k + 1] - 0.7
            if over > 0 { let q = min(over * 0.22, lies[k] * 0.5); lies[k] -= q; lies[k - 1] += q * 0.5; lies[k + 1] += q * 0.5 }
        } } }
        // (and so does a narrow one)
        if n > 8 { let h = lies; for k in 3..<n - 3 {
            let over = h[k] - (h[k - 3] + h[k + 3]) * 0.5 - 1.3
            if over > 0 { let q = min(over * 0.16, lies[k] * 0.4), e = q * 0.25; lies[k] -= q; lies[k - 3] += e; lies[k - 2] += e; lies[k + 2] += e; lies[k + 3] += e }
        } }
        caps[i].h = lies
        // now and then a little of it slides off an end by itself
        caps[i].slide -= dt
        if caps[i].slide < 0 {
            caps[i].slide = s.roll(70, 200)
            let right = s.roll() < 0.5, w = 7 + Int(s.roll() * 6), a = right ? n - 1 - w : 0
            if still, m > 9, n > 40, open.contains(where: { $0.window == c.id && (right ? $0.endR : $0.endL) }) {
                let before = chunks.count
                release(i, a, a + w, s)
                if chunks.count > before { chunks[before].pull = right ? 620 : -620; chunks[before].v = V2() }
                caps[i].laid = c.laid
            }
        }
    }
    /// Snow that lands on a window lies there.
    private func deposit(_ id: UInt32, _ x: Float, _ area: Float) {
        guard let i = caps.firstIndex(where: { $0.id == id }) else { return }
        let half = max(3, min(16, sqrtf(area) * 1.3)), high = area / half * 0.6
        let mid = Int((x - caps[i].left) / step), r = Int(half / step) + 1
        for k in max(0, mid - r)...max(0, min(caps[i].h.count - 1, mid + r)) where k < caps[i].h.count {
            let q = (Float(k) * step - (x - caps[i].left)) / half
            if abs(q) < 1 { caps[i].h[k] = min(17, caps[i].h[k] + high * (1 - q * q)) }
        }
    }

    /// The pointer goes through it like a finger.
    private func wipe(_ dt: Float, _ s: Settle) {
        let p = s.pointer, a = swept
        swept = p
        let d = p - a, far = simd_length(d)
        guard far > 0.3, far < 500 else { return }
        for i in caps.indices {
            let c = caps[i]
            guard min(p.x, a.x) < c.right + 8, max(p.x, a.x) > c.left - 8, min(p.y, a.y) < c.top + 24, max(p.y, a.y) > c.top - 6 else { continue }
            let parts = max(1, Int(far / 4))
            for j in 0..<parts {
                let q = a + d * (Float(j) + 0.5) / Float(parts), x = q.x - c.left
                guard q.y > c.top - 6, q.y < c.top + height(c, x) + 5, x > -8, x < c.right - c.left + 8 else { continue }
                let share = min(1, abs(d.x) / far + 0.25), low = max(0, q.y - c.top - 6)
                var lost: Float = 0
                for k in max(0, Int((x - 9) / step))...max(0, min(c.h.count - 1, Int((x + 9) / step))) where k < c.h.count {
                    let o = (Float(k) * step - x) / 9, h = caps[i].h[k], cut = max(0, h - low) * max(0, 1 - o * o) * share * 0.6
                    caps[i].h[k] = h - cut; lost += cut * step
                }
                if lost > 0.5 {
                    caps[i].laid = min(caps[i].laid, 240)
                    let v = d / max(dt, 0.002), sp = min(520, simd_length(v)) * 0.55, dir = simd_normalize(d)
                    crumbs(V2(q.x - 5, c.top + 3), V2(q.x + 5, c.top + 10), dir * sp + V2(0, 90 + sp * 0.25), count: 1 + Int(lost / 7), size: 2.2, s)
                    if s.roll() < lost * 0.10 { puff(q, dir * sp * 0.6 + V2(0, 40), s.roll(3, 6), s) }
                }
            }
        }
    }

    // ---- what is in the air -----------------------------------------------------------------------
    private func add(_ b: Bit) { if bits.count < SettleSnow.most.bits { bits.append(b) } }
    private func puff(_ p: V2, _ v: V2, _ r: Float, _ s: Settle) {
        if s.roll() < 0.5 { return }        // (they are wide, and what falling snow costs is mostly them)
        add(Bit(p: p + V2(s.roll(-7, 7), s.roll(-7, 5)), v: v + V2(s.roll(-50, 50), s.roll(-60, 24)), r: r * s.roll(1.2, 2.3), kind: 2, seed: s.roll() * 90, turn: s.roll(0, 6), spin: s.roll(-0.5, 0.5), life: s.roll(0.6, 1.8)))
    }
    private func crumbs(_ a: V2, _ b: V2, _ v: V2, count: Int, size: Float, _ s: Settle) {
        for _ in 0..<count {
            let k = s.roll(), small = s.roll() < 0.6
            add(Bit(p: V2(s.roll(a.x, b.x), s.roll(a.y, b.y)), v: v * s.roll(0.5, 1.1) + V2(s.roll(-46, 46), s.roll(-20, 70)), r: small ? s.roll(0.7, 1.2) : size * (0.6 + 1.2 * k * k),
                    kind: small ? 1 : 0, seed: s.roll() * 90, turn: s.roll(0, 6), spin: s.roll(-7, 7), life: 6))
        }
    }
    /// A piece has come to rest on its edge: it is part of what lies there again, `keep` of it.
    private func lay(_ q: Chunk, _ keep: Float, _ s: Settle) {
        guard let c = caps.firstIndex(where: { $0.id == q.from }) else { return }
        for (k, h) in q.h.enumerated() {
            let j = Int(((q.p.x - caps[c].left) / step + Float(k)).rounded()), e = min(k, q.h.count - 1 - k)
            guard j >= 0, j < caps[c].h.count else { continue }
            let rough = keep > 0.8 ? 1 : 0.4 + 1.1 * vnoise((q.own + Float(k) * step) / 7, 80.1)
            caps[c].h[j] = min(17, max(caps[c].h[j], h * keep * rough * min(1, 0.4 + 0.2 * Float(e))))
        }
        if keep > 0.8 { crumbs(V2(q.p.x, caps[c].top + 2), V2(q.p.x + q.width, caps[c].top + 5), V2(), count: 3, size: 1.4, s) }
    }
    /// It falls apart for good.
    private func crumble(_ q: Chunk, _ s: Settle, v: V2, share: Float = 1) {
        let c = cosf(q.turn), n = sinf(q.turn), w = q.width, mid = middle(q), area = q.h.reduce(0, +) * step * share
        for _ in 0..<min(16, 3 + Int(area / 22)) {
            let o = V2((s.roll() - 0.5) * w, (s.roll() - 0.5) * 6), p = mid + V2(o.x * c - o.y * n, o.x * n + o.y * c), k = s.roll()
            add(Bit(p: p, v: v + V2(o.x * 2 + s.roll(-30, 30), s.roll(-30, 50)), r: 1.8 + 3.6 * k * k * k, kind: 0, seed: s.roll() * 90, turn: s.roll(0, 6), spin: s.roll(-6, 6), life: 6))
        }
        crumbs(mid - V2(w * 0.4, 4), mid + V2(w * 0.4, 4), v, count: 4 + Int(w / 5), size: 1.4, s)
        for _ in 0..<1 + Int(w / 16) { puff(mid + V2((s.roll() - 0.5) * w, s.roll(-3, 5)), v * 0.7, s.roll(4, 8), s) }
    }
    /// the point a piece turns about
    private func middle(_ q: Chunk) -> V2 { q.p + V2(q.width * 0.5, 4.5) }

    private func move(_ dt: Float, _ s: Settle) {
        let g = Snowfall.gravity
        var i = 0
        while i < chunks.count {
            var q = chunks[i]
            q.age += dt
            var gone = false
            let mid = middle(q)
            if let w = s.window(q.from), q.held, mid.x > w.left - 1, mid.x < w.right + 1, q.p.y > w.top - 14, q.p.y < w.top + 5 {
                // still on the edge it lay on: it slides along it, breaking up at its foot
                q.v.y -= g * dt
                q.p += q.v * dt
                if q.p.y <= w.top {
                    let hit = pace(w).y - q.v.y
                    q.p.y = w.top; q.v.y += hit
                    let slip = pace(w).x - q.v.x
                    q.v.x += q.pull != 0 ? q.pull * dt : max(-520 * dt, min(520 * dt, slip))
                    q.worn = min(0.75, q.worn + dt * abs(slip) * 0.004)
                    if abs(slip) > 60, s.roll() < dt * abs(slip) * 0.03 { puff(V2(q.p.x + s.roll() * q.width, w.top + 1), q.v * 0.6, s.roll(2.5, 5), s) }
                    if abs(slip) > 60, s.roll() < dt * abs(slip) * 0.03 { crumbs(V2(q.p.x, w.top + 1), V2(q.p.x + q.width, w.top + 5), q.v * 0.5, count: 1, size: 1.7, s) }
                    q.rest = q.pull == 0 && abs(slip) < 20 && w.moving < 0.2 ? q.rest + dt : 0
                    if q.rest > 0.12 { lay(q, 0.9, s); gone = true }
                    // half over the end: it tips
                    let over: Float = mid.x > w.right - 3 ? -1 : mid.x < w.left + 3 ? 1 : 0
                    q.spin += over * 9 * dt; q.v.x -= over * 60 * dt
                    q.turn += q.spin * dt
                    // what came down slanting falls flat, or breaks its corner
                    if over == 0 {
                        if abs(q.turn) > 0.12, s.roll() < dt * 40 { crumbs(V2(q.p.x, w.top + 1), V2(q.p.x + q.width, w.top + 6), q.v * 0.5, count: 1, size: 2, s) }
                        q.spin *= expf(-dt * 20); q.turn *= expf(-dt * 16)
                    }
                }
            } else {
                if q.free == 0, q.spin == 0 { q.spin = s.roll(-1.5, 1.5) }
                q.free += dt
                q.v.y -= g * dt; q.v.x *= expf(-dt * 0.5)
                let before = mid.y
                q.p += q.v * dt; q.turn += q.spin * dt
                q.worn = min(1, q.worn + dt * 4)
                let now = middle(q)
                if s.roll() < dt * 13 { puff(mid + V2((s.roll() - 0.5) * q.width, s.roll(-4, 5)), q.v * 0.75, s.roll(3, 6), s) }
                if s.roll() < dt * 34 { crumbs(mid - V2(q.width * 0.4, 4), mid + V2(q.width * 0.4, 4), q.v * 0.9, count: 1, size: 1.6, s) }
                // onto a window: it bursts, and some of it stays there
                if let w = s.windows.first(where: { now.x > $0.left - 2 && now.x < $0.right + 2 && before >= $0.top + 3 && now.y < $0.top + 5 }) {
                    let hit = pace(w).y - q.v.y
                    if hit < 170, w.id == q.from { q.held = true; q.p.y = min(q.p.y, w.top + 4) } else {
                        q.p.y = w.top; q.from = w.id; lay(q, 0.45, s)
                        crumble(q, s, v: V2(q.v.x * 0.5, pace(w).y + min(110, hit * 0.16)), share: 0.6); gone = true
                    }
                } else if q.free > q.splits {
                    q.held = false
                    if q.h.count > 11 {
                        // it breaks in two
                        let k = max(4, min(q.h.count - 5, Int(Float(q.h.count) * s.roll(0.28, 0.72)))), c = cosf(q.turn), n = sinf(q.turn)
                        func part(_ a: Int, _ b: Int) -> Chunk {
                            var r = q
                            r.h = Array(q.h[a...b]); r.own += Float(a) * step
                            let o = Float(a + b - q.h.count + 1) * 0.5 * step, m = middle(q) + V2(o * c, o * n)
                            r.p = m - V2(r.width * 0.5, 4.5)
                            r.v += V2(-o * n, o * c) * q.spin + V2(o * 0.9 + s.roll(-16, 16), s.roll(-30, 30)); r.spin = q.spin + s.roll(-3.2, 3.2)
                            r.endL = q.endL && a == 0; r.endR = q.endR && b == q.h.count - 1; r.free = 0.001; r.splits = s.roll(0.08, 0.34)
                            return r
                        }
                        if chunks.count < 120 { chunks.append(part(k, q.h.count - 1)); q = part(0, k) }
                        for _ in 0..<3 { puff(mid, q.v * 0.8, s.roll(4, 7), s) }
                        crumbs(mid - V2(5, 4), mid + V2(5, 4), q.v * 0.95, count: 4, size: 2.2, s)
                    } else { crumble(q, s, v: q.v); gone = true }
                }
            }
            if q.p.y < -60 { gone = true }
            if gone { chunks.swapAt(i, chunks.count - 1); chunks.removeLast() } else { chunks[i] = q; i += 1 }
        }
        i = 0
        while i < bits.count {
            var b = bits[i]
            b.age += dt
            var gone = b.age > b.life || b.p.y < -30
            let before = b.p.y
            switch b.kind {
            case 0, 4: b.v.y -= g * dt; b.v *= 1 - 0.35 * dt
            case 1: b.v.y -= g * dt; b.v *= expf(-dt * 2.2)
            case 2:
                let air = s.air(at: b.p)
                b.v += (V2(air.x, air.y - 44) - b.v) * (1 - expf(-dt * 2.6))
            default:
                let air = s.air(at: b.p)
                b.v.x += (air.x * 0.7 + 13 * sinf(b.age * 1.3 + b.seed) - b.v.x) * (1 - expf(-dt * 2)); b.v.y += (-30 - 5 * b.r + air.y - b.v.y) * (1 - expf(-dt * 2))
            }
            b.p += b.v * dt; b.turn += b.spin * dt
            if b.kind != 2 {
                for w in s.windows where b.p.x > w.left && b.p.x < w.right {
                    let floor = w.top + (b.kind == 4 ? 0 : max(0, depth(w.id, at: b.p.x - w.left) - 1))
                    if b.p.y < floor, before >= floor - 6 {
                        if b.kind == 0 { deposit(w.id, b.p.x, b.r * b.r * 1.6); if b.r > 2.4 { puff(b.p, V2(0, 24), 2.5, s) } }
                        if b.kind == 3 { deposit(w.id, b.p.x, 0.5) }
                        gone = true
                    } else if b.p.y < w.top - 8, b.p.y > w.bottom + 8 { gone = true }          // behind it: nobody sees it any more
                    if gone { break }
                }
            }
            if gone { bits.swapAt(i, bits.count - 1); bits.removeLast() } else { bits[i] = b; i += 1 }
        }
    }
    /// A few flakes on their way down to where they will lie, so one can see where the snow comes from.
    private func flakes(_ dt: Float, _ s: Settle) {
        let long = open.reduce(0) { $0 + $1.width }
        flake -= dt * min(9, long / 330)
        guard flake < 0, !open.isEmpty else { return }
        flake += s.roll(0.4, 1.6)
        var at = s.roll() * long
        for o in open {
            if at > o.width { at -= o.width; continue }
            let r = s.roll()
            add(Bit(p: V2(o.from + at, min(s.size.y + 10, o.y + s.roll(110, 330))), v: V2(0, -34), r: 1.0 + 1.3 * r * r, kind: 3, seed: s.roll() * 90, life: 16))
            break
        }
    }

    // ------------------------------------------------------------------ as it is drawn
    func fill(heights: UnsafeMutablePointer<Float>, drifts: UnsafeMutablePointer<SettleDriftU>, bits out: UnsafeMutablePointer<SettleBitU>, ice: UnsafeMutablePointer<SettleIceU>,
              on s: Settle) -> (drifts: Int, bits: Int, ice: Int) {
        var nh = 0, nd = 0, nb = 0, ni = 0
        let m = SettleSnow.most
        func lay(_ h: [Float]) -> Int? {
            guard nh + h.count <= m.heights, nd < m.drifts else { return nil }
            h.withUnsafeBufferPointer { (heights + nh).update(from: $0.baseAddress!, count: h.count) }
            nh += h.count
            return nh - h.count
        }
        for c in caps {
            guard let at = lay(c.h) else { break }
            let w = c.right - c.left
            // (its middle, and the two ends that reach down round the corners: all else is hidden by the window)
            for (a, b, low) in [(-7, 18, -28), (18, w - 18, -1), (w - 18, w + 7, -28)] as [(Float, Float, Float)] where nd < m.drifts {
                drifts[nd] = SettleDriftU(at: V4(c.left, c.top, 1, 0), box: V4(a, b, low, 20), data: V4(Float(at), Float(c.h.count), step, w), look: V4(c.own, 0, 0, 0), more: V4(1, 1, 0, 0))
                nd += 1
            }
            guard icy, c.bottom > 30 else { continue }
            for i in c.ice where ni < m.ice {
                let l = length(i, c)
                if l > 0.6 { ice[ni] = SettleIceU(at: V4(c.left + i.x, c.bottom, l, i.wide * (0.6 + 0.4 * l / i.long)), look: V4(i.seed, 1, 0, 1)); ni += 1 }
            }
        }
        for q in chunks {
            guard let at = lay(q.h) else { break }
            let mid = middle(q), high = (q.h.max() ?? 20) + 3
            drifts[nd] = SettleDriftU(at: V4(mid.x, mid.y, cosf(q.turn), sinf(q.turn)), box: V4(q.endL ? -7 : -2, q.width + (q.endR ? 7 : 2), q.endL || q.endR ? -28 : -5, high),
                                      data: V4(Float(at), Float(q.h.count), step, q.width), look: V4(q.own, 1, q.worn, 0), more: V4(q.endL ? 1 : 0, q.endR ? 1 : 0, q.width * 0.5, 4.5))
            nd += 1
        }
        for b in bits {
            if b.kind == 4 {
                if ni < m.ice { ice[ni] = SettleIceU(at: V4(b.p.x, b.p.y, b.long, b.r), look: V4(b.seed, cosf(b.turn), sinf(b.turn), 2)); ni += 1 }
                continue
            }
            var a: Float = 1, r = b.r
            if b.kind == 2 { let k = b.age / b.life; r *= 1.25 + 1.35 * sqrtf(k); a = 0.27 * (1 - k) * (1 - k) * smooth(0, 0.08, b.age)
                // (what nobody can see is not drawn: these are the largest)
                let e = r * 1.2
                if a < 0.008 && b.age > 0.1 || s.windows.contains(where: { b.p.x - e > $0.left && b.p.x + e < $0.right && b.p.y + e < $0.top && b.p.y - e > $0.bottom }) { continue }
            }
            if b.kind == 3 { a = smooth(0, 1.6, b.age) * 0.85 }
            out[nb] = SettleBitU(at: V4(b.p.x, b.p.y, r, Float(b.kind)), look: V4(cosf(b.turn), sinf(b.turn), b.seed, a)); nb += 1
        }
        return (nd, nb, ni)
    }
}
