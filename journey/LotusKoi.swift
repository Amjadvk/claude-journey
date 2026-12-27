// Clawper — Koi Pond: the koi. Their bodies are one mesh, bent along a backbone worked out here: a wave runs down it, stronger toward the tail; it curves into a turn.
// They beat, glide, and beat again, keep out of each other's way, come to a resting pointer one by one, and flee from a quick one.
import Metal
import simd

final class LotusKoi {
    static let kinds = 8
    private struct Coat { var base: V4, red: V4, ink: V4, k: V4 }
    private struct Look { var fin: V3, root: V3; var metal: Float }
    // ---- kohaku, sanke, showa, tancho, asagi, gold, platinum, another kohaku
    private static let coats: [Coat] = {
        let white = V4(0.70, 0.665, 0.61, 0), red = V4(0.74, 0.095, 0.022, 0), ink = V4(0.012, 0.012, 0.014, 0)
        return [Coat(base: white, red: red, ink: ink, k: V4(0, 3.1, 0, 0.62)), Coat(base: white, red: red, ink: ink, k: V4(1, 8.4, 0, 0.55)),
                Coat(base: white, red: V4(0.70, 0.10, 0.025, 0), ink: ink, k: V4(2, 5.9, 0, 0.75)), Coat(base: white, red: red, ink: ink, k: V4(3, 1.3, 0, 0)),
                Coat(base: V4(0.135, 0.200, 0.270, 0), red: V4(0.62, 0.15, 0.04, 0), ink: V4(0.50, 0.56, 0.60, 0), k: V4(4, 2.2, 0, 0)),
                Coat(base: V4(0.88, 0.52, 0.10, 0), red: red, ink: ink, k: V4(5, 6.6, 1, 0)), Coat(base: V4(0.80, 0.82, 0.80, 0), red: red, ink: ink, k: V4(6, 4.4, 1, 0)),
                Coat(base: white, red: V4(0.80, 0.16, 0.03, 0), ink: ink, k: V4(0, 12.7, 0, 0.95))]
    }()
    private static let looks: [Look] = [
        Look(fin: V3(0.80, 0.76, 0.70), root: V3(0.82, 0.60, 0.48), metal: 0), Look(fin: V3(0.78, 0.75, 0.70), root: V3(0.60, 0.55, 0.50), metal: 0),
        Look(fin: V3(0.70, 0.66, 0.60), root: V3(0.05, 0.045, 0.045), metal: 0), Look(fin: V3(0.84, 0.80, 0.74), root: V3(0.80, 0.74, 0.66), metal: 0),
        Look(fin: V3(0.50, 0.46, 0.42), root: V3(0.55, 0.15, 0.05), metal: 0), Look(fin: V3(0.90, 0.60, 0.18), root: V3(0.80, 0.44, 0.08), metal: 1),
        Look(fin: V3(0.84, 0.86, 0.84), root: V3(0.76, 0.78, 0.76), metal: 1), Look(fin: V3(0.82, 0.76, 0.68), root: V3(0.80, 0.40, 0.25), metal: 0)]

    struct Fish {
        var pos = V3(), heading: Float = 0, speed: Float = 0.15, pitch: Float = 0
        var length: Float = 0.5, coat = 0, fat: Float = 1
        var phase: Float = 0, beat: Float = 0.5, curve: Float = 0, turn: Float = 0
        var goal = V3(), wait: Float = 0, push: Float = 0, pushFor: Float = 0
        var spread: Float = 0.4, mouth: Float = 0, roll: Float = 0, fear: Float = 0, bold: Float = 0.5, visit = false, stay: Float = 0
        var fwd: V3 { V3(sinf(heading) * cosf(pitch), sinf(pitch), -cosf(heading) * cosf(pitch)) }
        /// leaping clear of the water: how it flies (nil: it swims)
        var air: V3?
    }
    private(set) var fish: [Fish] = []
    private var rng = Rng(1)
    private let gpu: GPU
    let coatTex: MTLTexture
    private let vb, ib: MTLBuffer
    private let bodyCount: Int, finCount: Int
    let ring: LotusRing
    /// where a fingertip rests on the water, and Clawper's toes
    var lure: V2?, toes = V3()
    /// ripples they make: where, how wide, how strong
    var splash: ((V2, Float, Float) -> Void)?, landed: ((V2) -> Void)?

    init(gpu: GPU) {
        self.gpu = gpu
        coatTex = gpu.lotusTex(1024, 512, .rgba8Unorm, [.shaderRead, .shaderWrite], mips: true, slices: LotusKoi.kinds)
        var v: [LotusVert] = [], i: [UInt32] = []
        LotusKoi.body(&v, &i)
        bodyCount = i.count
        LotusKoi.fins(&v, &i)
        finCount = i.count - bodyCount
        vb = gpu.buf(v); ib = gpu.buf(i)
        ring = LotusRing(gpu, bytes: 16 * 20 * 12)
    }
    /// the coat of one of them
    func paint(_ c: MTLComputeCommandEncoder, _ pso: MTLComputePipelineState, _ which: Int) {
        c.setComputePipelineState(pso); c.setTexture(coatTex, index: 0)
        var k = LotusKoi.coats
        c.setBytes(&k, length: MemoryLayout<Coat>.stride * k.count, index: 0)
        GPU.slice(c, from: SIMD3(0, 0, UInt32(which)), MTLSize(width: 1024, height: 512, depth: 1), group: MTLSize(width: 16, height: 16, depth: 1))
    }

    // ------------------------------------------------------------------ the mesh (lengths in body lengths, x from the nose back)
    private static func line(_ x: Float, _ k: [(Float, Float)]) -> Float {
        if x <= k[0].0 { return k[0].1 }
        for i in 1..<k.count where x <= k[i].0 {
            let a = k[max(i - 2, 0)], b = k[i - 1], c = k[i], d = k[min(i + 1, k.count - 1)], t = (x - b.0) / (c.0 - b.0), w = c.0 - b.0
            let m = (c.1 - a.1) / max(c.0 - a.0, 1e-4) * w, n = (d.1 - b.1) / max(d.0 - b.0, 1e-4) * w, t2 = t * t, t3 = t2 * t
            return (2 * t3 - 3 * t2 + 1) * b.1 + (t3 - 2 * t2 + t) * m + (3 * t2 - 2 * t3) * c.1 + (t3 - t2) * n
        }
        return k[k.count - 1].1
    }
    static func wide(_ s: Float) -> Float { line(s, [(0, 0.012), (0.012, 0.030), (0.05, 0.052), (0.12, 0.077), (0.20, 0.090), (0.32, 0.098), (0.48, 0.090), (0.66, 0.062), (0.82, 0.030), (0.93, 0.011), (1.0, 0.0012)]) }
    static func above(_ s: Float) -> Float { line(s, [(0, 0.008), (0.012, 0.020), (0.05, 0.040), (0.12, 0.068), (0.20, 0.090), (0.34, 0.108), (0.50, 0.096), (0.68, 0.066), (0.84, 0.042), (0.94, 0.038), (1.0, 0.042)]) }
    static func below(_ s: Float) -> Float { line(s, [(0, 0.012), (0.012, 0.026), (0.05, 0.044), (0.12, 0.064), (0.22, 0.084), (0.40, 0.098), (0.55, 0.086), (0.70, 0.058), (0.84, 0.040), (0.94, 0.038), (1.0, 0.042)]) }
    private static func body(_ v: inout [LotusVert], _ idx: inout [UInt32]) {
        let ns = 52, na = 28
        func at(_ s: Float, _ a: Float) -> V3 {
            let y = cosf(a), z = sinf(a), w = wide(s)
            // a broad flat head, a fuller back
            let round: Float = mixf(0.80, 0.94, smooth(0.05, 0.35, s))
            let yy = (y < 0 ? -1 : 1) * powf(abs(y), round) * (y > 0 ? above(s) : below(s)), zz = (z < 0 ? -1 : 1) * powf(abs(z), round) * w
            // the eyes stand out a little
            var p = V3(s, yy, zz)
            let e = hypotf((s - 0.092) / 0.020, (abs(a) - 1.36) / 0.26)
            if e < 1.4 { p += V3(0, 0.45, z < 0 ? -1 : 1) * 0.0075 * smooth(1.4, 0.4, e) }
            return p
        }
        for j in 0...ns {
            let f = Float(j) / Float(ns), s = f < 0.4 ? f * 0.55 : 0.22 + (f - 0.4) * 1.3
            for i in 0...na {
                let u = Float(i) / Float(na), a = (u - 0.5) * 2 * .pi
                let p = at(s, a), e: Float = 0.004
                var n = simd_cross(at(s, a + 0.02) - at(s, a - 0.02), at(min(1, s + e), a) - at(max(0, s - e), a))
                n = simd_length(n) < 1e-9 ? V3(-1, 0, 0) : simd_normalize(n)
                if n.y * p.y + n.z * p.z < 0 { n = -n }
                v.append(LotusVert(pos: V4(p, 1), nrm: V4(n, 0), uv: V4(0, 0, s, u)))
            }
        }
        let row = UInt32(na + 1)
        for j in 0..<UInt32(ns) { for i in 0..<UInt32(na) { let a = j * row + i; idx += [a, a + 1, a + row + 1, a, a + row + 1, a + row] } }
    }
    private static func fins(_ v: inout [LotusVert], _ idx: inout [UInt32]) {
        func sheet(_ part: Float, _ nr: Int, _ nk: Int, _ k0: Float, _ k1: Float, y: (Float) -> Float = { _ in 0 }) {
            let base = UInt32(v.count), row = UInt32(nk + 1)
            for j in 0...nr { for i in 0...nk {
                let r = Float(j) / Float(nr), k = k0 + (k1 - k0) * Float(i) / Float(nk)
                v.append(LotusVert(pos: V4(0.2, y(k), 0, part), nrm: V4(0, 1, 0, 0), uv: V4(r, k, 0, 0)))
            } }
            for j in 0..<UInt32(nr) { for i in 0..<UInt32(nk) { let a = base + j * row + i; idx += [a, a + 1, a + row + 1, a, a + row + 1, a + row] } }
        }
        sheet(6, 5, 16, 0, 1, y: { above(0.36 + 0.36 * $0) * 0.96 })
        sheet(7, 5, 6, 0, 1, y: { -below(0.76 + 0.07 * $0) * 0.9 })
        sheet(8, 16, 24, -1, 1)
        for p: Float in [2, 3, 4, 5] { sheet(p, 14, 16, -1, 1) }
    }

    // ------------------------------------------------------------------ who swims here today
    func gather(_ visit: Visit, count: Int) {
        rng = Rng(visit.seed &+ 77)
        var order = Array(0..<LotusKoi.kinds)
        for i in stride(from: 7, to: 0, by: -1) { order.swapAt(i, Int(rng.next() * Float(i + 1)) % (i + 1)) }
        // one of the red and white ones always comes
        if let k = order.firstIndex(of: 0), k > 2 { order.swapAt(k, 1) }
        fish = (0..<count).map { i in
            var f = Fish()
            f.coat = order[i % 8]
            f.length = rng.range(0.44, 0.60); f.fat = rng.range(1.06, 1.24)
            f.pos = V3(rng.range(-1.2, 2.0), -rng.range(0.10, 0.24), -1.45 - 2.4 * Float(i) / Float(max(count - 1, 1)) - rng.range(0, 0.3))
            f.heading = rng.range(-.pi, .pi); f.bold = rng.next(); f.phase = rng.range(0, 6)
            f.goal = f.pos + f.fwd * 0.8
            return f
        }
        // they have been here for a while, and found their places
        splash = nil; lure = nil
        for i in 0..<200 { for k in fish.indices { swim(k, 0.05, Float(i) * 0.05) } }
    }
    /// Something startled them at p.
    func scare(_ p: V2, force: Float) {
        for i in fish.indices where fish[i].air == nil {
            let d = V2(fish[i].pos.x, fish[i].pos.z) - p, r = simd_length(d)
            guard r < 0.95 else { continue }
            let k = force * (1 - r / 0.95)
            if k > 0.12 && fish[i].fear < 0.4 {
                fish[i].fear = 1; fish[i].visit = false; fish[i].stay = 0
                let away = simd_normalize(d + V2(0.001, 0.002)) * rng.range(1.2, 2.0)
                fish[i].goal = keep(V3(fish[i].pos.x + away.x, -rng.range(0.22, 0.32), fish[i].pos.z + away.y))
                fish[i].speed = max(fish[i].speed, 0.55); fish[i].push = 1; fish[i].pushFor = 0.7
                if fish[i].pos.y > -0.16 { splash?(V2(fish[i].pos.x, fish[i].pos.z), 0.11, 0.05) }
            }
        }
    }
    private func keep(_ p: V3) -> V3 {
        let z = min(-1.50, max(-4.8, p.z)), w = 0.55 - z * 0.62
        return V3(max(-w, min(w + 0.3, p.x)), max(-lotusDepth(V2(p.x, z)) + 0.13, min(-0.085, p.y)), z)
    }
    private func choose(_ i: Int) {
        // near a friend, in the shade of the leaf, or anywhere
        let r = rng.next()
        var best = V3(), most: Float = -1
        for _ in 0..<5 {
            var p = V3(rng.range(-1.7, 2.4), -rng.range(0.09, 0.26), rng.range(-3.9, -1.5))
            if r < 0.30, let o = fish.indices.filter({ $0 != i }).randomElement(using: &pick) { let a = rng.range(0, 6.283); p = fish[o].pos + V3(cosf(a), 0, sinf(a)) * 0.85 }
            p = keep(p)
            // where nobody else is, or is going
            let free = fish.indices.filter { $0 != i }.map { min(simd_distance(fish[$0].goal, p), simd_distance(fish[$0].pos, p)) }.min() ?? 9
            if free > most { most = free; best = p }
        }
        fish[i].goal = best; fish[i].wait = rng.range(5, 13)
    }
    private struct Pick: RandomNumberGenerator { var r = Rng(9); mutating func next() -> UInt64 { UInt64(r.next() * 16_777_216) << 40 | UInt64(r.next() * 16_777_216) << 16 } }
    private var pick = Pick()

    func step(_ dt0: Float, t: Float) {
        guard dt0 > 0 else { return }
        let n = min(4, max(1, Int((dt0 / 0.02).rounded(.up)))), dt = min(dt0, 0.1) / Float(n)
        for _ in 0..<n { for i in fish.indices { swim(i, dt, t) } }
    }
    private func swim(_ i: Int, _ dt: Float, _ t: Float) {
        var f = fish[i]
        if var v = f.air {                                    // a leap: nothing but gravity
            v.y -= 9.81 * dt * 0.62; f.pos += v * dt; f.air = v
            f.pitch += (atan2f(v.y, max(0.3, hypotf(v.x, v.z))) - f.pitch) * min(1, dt * 16); f.roll += dt * 2.2; f.curve = 0.9 * sinf(t * 9); f.phase += dt * 16
            if f.pos.y < -0.06 && v.y < 0 {
                f.air = nil; landed?(V2(f.pos.x, f.pos.z)); f.speed = 0.7; f.pitch = -0.4; f.goal = keep(f.pos + V3(v.x, -0.2, v.z)); f.wait = 4
                for k in 0..<7 { let a = Float(k) * 0.9; splash?(V2(f.pos.x + cosf(a) * 0.12, f.pos.z + sinf(a) * 0.12), 0.09, k == 0 ? -0.42 : 0.12) }
            }
            fish[i] = f
            return
        }
        f.fear = max(0, f.fear - dt * 0.55); f.wait -= dt; f.stay = max(0, f.stay - dt)
        // what it wants
        if let l = lure, f.fear <= 0, !f.visit, rng.next() < dt * (0.25 + 0.6 * f.bold) { f.visit = true }
        if lure == nil { f.visit = false }
        var goal = f.goal, stop: Float = 0.14, kiss: Float = 0
        if f.visit, let l = lure {
            // round the fingertip, each from its own side, mouths up
            let a = Float(i) * 2.4 + 0.6, r = 0.12 + f.length * 0.30
            goal = V3(l.x + cosf(a) * r, -0.075, l.y + sinf(a) * r); stop = 0.10
            if simd_distance(V2(goal.x, goal.z), V2(f.pos.x, f.pos.z)) < 0.2 { kiss = 1 }
        } else if i == nibbler, f.fear <= 0, lure == nil, nibble > 0 {
            goal = V3(toes.x + 0.10, -0.105, toes.z + f.length * 0.30); stop = 0.08
            if simd_distance(V2(goal.x, goal.z), V2(f.pos.x, f.pos.z)) < 0.16 { kiss = 0.7 }
        } else if f.wait < 0 { choose(i); goal = fish[i].goal; f.goal = goal; f.wait = fish[i].wait }
        var to = V2(goal.x - f.pos.x, goal.z - f.pos.z)
        let far = simd_length(to)
        if far < stop + 0.12, kiss == 0, f.wait > 1.5, rng.next() < dt * 0.5 { f.wait = min(f.wait, 1.5) }
        // out of each other's way
        // (measured from this one's head to the head, the middle and the tail of the others), and where they cross all the same, one goes deeper
        var apart: Float = 0, aside = V2()
        let me = V2(f.pos.x, f.pos.z), head = me + V2(sinf(f.heading), -cosf(f.heading)) * f.length * 0.30
        for j in fish.indices where j != i && fish[j].air == nil {
            let o = fish[j], at = V2(o.pos.x, o.pos.z), way = V2(sinf(o.heading), -cosf(o.heading)) * o.length, room = 0.36 * (f.length + o.length) * (kiss > 0 ? 0.5 : 1)
            for k: Float in [0.25, -0.15, -0.6] {
                let d = head - (at + way * k), r = simd_length(d)
                if r < room { to += d / max(r, 0.02) * (room - r) * 2.4 }
            }
            // two bodies never lie in one another: where they are nearest, the water between them pushes them apart
            let mine = V2(sinf(f.heading), -cosf(f.heading)) * f.length, bodies: Float = (f.visit && o.visit ? 0.075 : 0.25) * (f.length + o.length)      // (round a fingertip they crowd)
            var least: Float = 9, from = V2()
            if simd_distance_squared(me, at) < 1.2 {
                for a: Float in [0.22, 0, -0.25, -0.5, -0.8] { for b: Float in [0.22, 0, -0.25, -0.5, -0.8] {
                    let d = (me + mine * a - (at + way * b)) * V2(1, 0.62), l = simd_length(d)        // (we look along the water: one behind the other they cover each other from further away)
                    if l < least { least = l; from = d }
                } }
                // (where they cross, away from the other's middle, and never straight along both: that would hold them in each other)
                let over = max(0, 1 - least / max(bodies, 0.01)), side = V2(cosf(o.heading), sinf(o.heading))
                from += ((me - mine * 0.3) - (at - way * 0.3)) * 0.35 * over + side * ((simd_dot(from, side) < 0 || (least < 0.005 && i < j)) ? -0.03 : 0.03) * over
                from /= max(simd_length(from), 0.001)
            }
            let level = max(0, 1 - abs(f.pos.y - o.pos.y) / 0.19)
            if least < bodies {        // also when one is deeper: from up here it would lie in the other all the same
                aside += from * (bodies - least) * 1.7
                apart += (f.pos.y < o.pos.y || (f.pos.y == o.pos.y && i < j) ? -1 : 1) * level * 0.7
            }
            let close = simd_distance(me, at), reach = 0.62 * (f.length + o.length) * 0.5 + 0.12
            if close < reach { apart += (f.pos.y < o.pos.y || (f.pos.y == o.pos.y && i < j) ? -1 : 1) * (1 - close / reach) * max(0, 1 - abs(f.pos.y - o.pos.y) / 0.16) }
        }
        var want = atan2f(to.x, -to.y)
        if kiss > 0 {                                         // looking at what it came for
            let at = f.visit ? (lure ?? V2()) : V2(toes.x, toes.z)
            want = atan2f(at.x - f.pos.x, -(at.y - f.pos.z))
        }
        var dh = want - f.heading; dh = atan2f(sinf(dh), cosf(dh))
        // beats of the tail with rests between them
        f.pushFor -= dt
        if f.pushFor < 0 {
            let rest = f.push > 0.3 && f.fear < 0.3
            f.push = rest ? 0.04 : rng.range(0.55, 1.0); f.pushFor = rest ? rng.range(0.7, 2.6) : rng.range(0.9, 2.2)
        }
        let arrive = smooth(stop * 0.4, stop + 0.45, far)
        let cruise = (0.055 + 0.24 * f.push) * arrive + f.fear * f.fear * 1.15
        f.speed += (cruise - f.speed) * min(1, dt * (cruise > f.speed ? 1.6 + 5 * f.fear : 0.75))
        let agile: Float = 0.55 + f.speed * 2.2 + 3.0 * f.fear
        let turn = max(-agile, min(agile, dh * (1.1 + 2 * f.fear))) * (kiss > 0 ? 0.8 : 1)
        f.turn += (turn - f.turn) * min(1, dt * (2.2 + 5 * f.fear))
        f.heading += f.turn * dt
        let bend = max(-1.25, min(1.25, f.turn * (0.85 + 0.25 / (f.speed + 0.25))))
        f.curve += (bend - f.curve) * min(1, dt * 4)
        f.beat += ((0.10 + 0.55 * f.push * arrive + 0.8 * f.fear + 0.25 * min(1, abs(f.turn))) - f.beat) * min(1, dt * 2.5)
        f.phase += dt * 2 * .pi * (0.42 + 1.25 * f.beat + 1.9 * f.fear)
        f.spread += ((f.speed < 0.12 ? 0.95 : 0.35) + (kiss > 0 ? 0.1 : 0) - f.spread) * min(1, dt * 1.6)
        f.mouth += (kiss * (0.5 + 0.5 * sinf(t * 4.6 + Float(i) * 2)) + 0.12 * (0.5 + 0.5 * sinf(t * 1.6 + Float(i))) - f.mouth) * min(1, dt * 9)
        if kiss > 0, f.pos.y > -0.12, sinf((t - dt) * 4.6 + Float(i) * 2) < 0.9, sinf(t * 4.6 + Float(i) * 2) >= 0.9 {
            let m = f.pos + f.fwd * f.length * 0.27; splash?(V2(m.x, m.z), 0.045, 0.10)
        }
        // up and down
        let gy = keep(V3(f.pos.x, goal.y - (kiss > 0 ? 0 : 0.02 * sinf(t * 0.23 + Float(i) * 2)), f.pos.z)).y
        let vy = max(-0.10, min(0.10, (kiss > 0 ? goal.y - f.pos.y : gy - f.pos.y) * 0.9)) * (0.6 + f.fear)
        f.pos.y = max(-lotusDepth(me) + 0.10, min(-0.075, f.pos.y + (vy + max(-0.22, min(0.22, apart * 0.5))) * dt))
        let pit = kiss > 0 ? 0.42 : max(-0.35, min(0.35, vy / max(f.speed, 0.14) * 0.8))
        f.pitch += (pit - f.pitch) * min(1, dt * 1.8)
        f.roll += (max(-0.35, min(0.35, -f.turn * 0.16)) - f.roll) * min(1, dt * 3)
        let g = V3(sinf(f.heading), 0, -cosf(f.heading)) * f.speed * dt
        let shove = simd_length(aside)
        if shove > 0.001 { let k = min(1, 0.18 / shove) * dt; f.pos.x += aside.x * k; f.pos.z += aside.y * k }
        f.pos += g
        f.pos.z = max(-6.5, min(-1.25, f.pos.z))
        // a back close under the surface pushes a little hill of water along
        if f.pos.y > -0.095, f.speed > 0.16, rng.next() < dt * 9 { splash?(V2(f.pos.x, f.pos.z), 0.10, 0.014 * f.speed / 0.3) }
        fish[i] = f
    }
    /// which one is fond of Clawper's toes, and whether it is there now
    var nibbler = 0, nibble: Float = 0
    /// One of them leaps clear of the water, from where it is, if there is room for it: clear of `leaf` (x, radius, z). Where it came out.
    func leap(clear leaf: V3) -> V2? {
        for (i, f) in fish.enumerated().sorted(by: { abs($0.element.pos.x - 0.9) + abs($0.element.pos.z + 3) < abs($1.element.pos.x - 0.9) + abs($1.element.pos.z + 3) }) where f.air == nil {
            let p = V2(f.pos.x, f.pos.z)
            guard p.x > -0.4, p.x < 2.1, p.y < -1.8, p.y > -4.6 else { continue }
            for side: Float in [0, 0.5, -0.5, 1, -1, 1.25, -1.25] {
                let h = f.heading + side, d = V2(sinf(h), -cosf(h)), q = p + d * 1.0, ok = [Float(0.3), 0.6, 1].allSatisfy { simd_distance(p + d * $0, V2(leaf.x, leaf.z)) > leaf.y + 0.34 }
                guard ok, abs(d.x) > 0.42, q.x > -1.2, q.x < 2.3, q.y < -1.6, q.y > -5.0 else { continue }
                fish[i].heading = h; fish[i].roll = 0; fish[i].fear = 0; fish[i].visit = false
                fish[i].air = V3(d.x * 0.92, (2 * 9.81 * 0.62 * (0.52 - f.pos.y)).squareRoot(), d.y * 0.92)
                for k in 0..<5 { let a = Float(k) * 1.26; splash?(p + d * 0.1 + V2(cosf(a), sinf(a)) * 0.08, 0.08, 0.20) }
                return p + d * 0.1
            }
        }
        return nil
    }

    /// Their backbones for this picture.
    func pose(t: Float) {
        ring.next()
        let o = ring.now.contents().bindMemory(to: V4.self, capacity: 20 * fish.count)
        for (i, f) in fish.enumerated() {
            let h = f.length * 1.25 / 15
            func angle(_ s: Float) -> Float {
                let a = 0.035 + 0.62 * s * s * s + 0.06 * s
                return f.heading - f.curve * (s - 0.25) * 1.15 + a * (0.26 + 1.25 * f.beat) * sinf(f.phase - 4.9 * s) + 0.03 * sinf(f.phase) * f.beat
            }
            var p = f.pos
            let cp = cosf(f.pitch), sp = sinf(f.pitch), b = i * 20
            // from the shoulder forward to the nose, then back to the tail; the climb eases out along the body
            o[b + 3] = V4(p, angle(0.25))
            for k in stride(from: 2, through: 0, by: -1) {
                let a = angle((Float(k) + 0.5) / 12)
                p += V3(sinf(a) * cp, sp, -cosf(a) * cp) * h; o[b + k] = V4(p, a)
            }
            p = f.pos
            for k in 4..<16 {
                let s = (Float(k) - 0.5) / 12, a = angle(s), q = f.pitch * (1 - 0.5 * min(1, s))
                p -= V3(sinf(a) * cosf(q), sinf(q), -cosf(a) * cosf(q)) * h; o[b + k] = V4(p, a)
            }
            let l = LotusKoi.looks[f.coat]
            o[b + 16] = V4(f.length, Float(f.coat), f.mouth, f.roll)
            o[b + 17] = V4(min(1, f.spread), sinf(t * (1.5 + 0.6 * f.spread) + Float(i) * 1.7) * (0.25 + 0.75 * f.spread), f.air != nil ? 1 : 0.45 + 0.4 * min(1, abs(f.turn) + 1 - f.spread), f.fat)
            o[b + 18] = V4(l.fin, l.metal); o[b + 19] = V4(l.root, 0)
        }
    }
    func draw(_ e: MTLRenderCommandEncoder, body: MTLRenderPipelineState?, fins: MTLRenderPipelineState?, only: Int? = nil) {
        e.setVertexBuffer(vb, offset: 0, index: 0)
        e.setVertexBuffer(ring.now, offset: 0, index: 3); e.setFragmentBuffer(ring.now, offset: 0, index: 3)
        e.setFragmentTexture(coatTex, index: 4)
        if let p = body { e.setRenderPipelineState(p); e.setDepthStencilState(gpu.depthWrite)
            e.drawIndexedPrimitives(type: .triangle, indexCount: bodyCount, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0, instanceCount: only == nil ? fish.count : 1, baseVertex: 0, baseInstance: only ?? 0) }
        if let p = fins { e.setRenderPipelineState(p); e.setDepthStencilState(gpu.depthRead)
            e.drawIndexedPrimitives(type: .triangle, indexCount: finCount, indexType: .uint32, indexBuffer: ib, indexBufferOffset: bodyCount * 4, instanceCount: only == nil ? fish.count : 1, baseVertex: 0, baseInstance: only ?? 0) }
    }
    /// Both at once, for the shadow (no depth there).
    func shade(_ e: MTLRenderCommandEncoder, _ p: MTLRenderPipelineState) {
        e.setRenderPipelineState(p); e.setVertexBuffer(vb, offset: 0, index: 0); e.setVertexBuffer(ring.now, offset: 0, index: 3)
        e.drawIndexedPrimitives(type: .triangle, indexCount: bodyCount + finCount, indexType: .uint32, indexBuffer: ib, indexBufferOffset: 0, instanceCount: fish.count)
    }
}

/// How deep the bed lies (as lotus_depth in the shaders).
func lotusDepth(_ p: V2) -> Float {
    let out = max(-p.y, abs(p.x) * 0.9), a = max(out - 1, 0), b = max(out - 3, 0)
    let shore = min(p.x - LotusBank.left, LotusBank.right - p.x, p.y - LotusBank.far) - 0.70
    return min(0.40 + 0.055 * a + 0.012 * b * b, 0.40 + 0.55 * max(shore, 0))
}
