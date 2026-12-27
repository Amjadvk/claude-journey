// Clawper — what comes to rest on your windows. The wallpaper is behind them and knows where they are, so to the small
// things that live in it a window is a ledge: a butterfly settles on its top edge, snow lies on it.
//
// This file does what they all share. It finds the free stretches of the windows' edges, decides who may come and when,
// keeps everybody's life going in real seconds, and hands out the light of the place. Each kind of guest is a class in a
// file of its own (see SettleButterfly.swift) and one line in `Settle.kinds`.
//
// Everything here is in points on the main screen, x from its left, y UP from its bottom, z toward you. A point is 1/1692
// of the screen's height (one point of a 1692 pt high desktop), so sizes keep their share of the picture everywhere.
import Foundation
import Metal
import simd

// ------------------------------------------------------------------ what a kind of guest is
/// One kind of thing that comes to rest on windows. There are two sorts:
///  - visitors (a butterfly, a row of fireflies, a bird): each takes one of the few seats, with long pauses between them;
///  - coverings (snow, rain, bubbles; `needs.covers`): one guest that looks after every window by itself, and takes no seat.
protocol SettleKind: AnyObject {
    /// for JOURNEY_GUEST
    static var name: String { get }
    static var needs: SettleNeeds { get }
    /// How gladly it comes here and now: 0 not at all, 1 as often as anybody. Asked before anything of it is built.
    static func wants(_ now: SettleNow) -> Float
    /// Builds its pipelines, meshes and textures (paint through gpu.once). Called once, on a thread of its own, when it may
    /// come for the first time.
    init(gpu: GPU) throws
    /// One of them sets out for `spot` (nil for a covering). `settled`: it has been there for a while already (tests).
    func come(to spot: SettleSpot?, on s: Settle, settled: Bool) -> SettleGuest?
    /// Draws all of its guests. Buffers 1 (SettleFrame) and 2 (SettleLight) are bound for both shaders, no depth, no culling.
    func draw(_ e: MTLRenderCommandEncoder, _ guests: [SettleGuest], on s: Settle)
}

/// One guest: its whole life, from the moment it sets out until it is gone.
protocol SettleGuest: AnyObject {
    /// the stretch of an edge it uses, so nobody else settles there (nil while it is in the air, and for coverings)
    var seat: SettleSeat? { get }
    /// Moves it on by `dt` seconds (at most 1/90; the pieces are uneven). False once it is gone.
    func step(_ dt: Float, on s: Settle) -> Bool
    /// It has to go: in its own way, but soon. `why`: the place is being left, its edge was covered or taken, it was startled.
    /// May be called again while it is still on its way out.
    func leave(_ why: SettleWhy, on s: Settle)
    /// A covering that visitors stand on (snow): how high it lies there, `x` points from the window's left end.
    func depth(_ window: UInt32, at x: Float) -> Float
    /// It moves fast just now (flies, falls, hops): worth the full frame rate even where little of the desktop shows.
    var quick: Bool { get }
}
extension SettleGuest {
    func depth(_ window: UInt32, at x: Float) -> Float { 0 }
    var quick: Bool { false }
}
enum SettleWhy { case travel, covered, startled }

struct SettleNeeds {
    /// the room it takes on an edge, and the height it needs above it
    var width: Float = 60, height: Float = 60
    /// how long a window has stood still before it comes (s)
    var still: Float = 20
    /// how many of them at once
    var atMost = 1
    /// takes no seat: looks after all windows itself
    var covers = false
    /// how near the end of a window's edge it may be (the corners are round)
    var corner: Float = 30
}
/// What it is like at the place on screen.
struct SettleNow {
    var place = 0
    var hour: Float = 12, day: Float = 1, dusk: Float = 0, night: Float = 0, morning = false
    var season = Season()
    /// this visit's weather
    var wet: Float = 0, snowing = false
    /// seconds since the place came on screen
    var here: Float = 0
}
/// A place to sit: where along a window's top edge (from its left end), and how much of the edge is free there.
struct SettleSpot { var window: UInt32; var x: Float; var free: Float }
struct SettleSeat { var window: UInt32; var x: Float; var width: Float }

/// A window as its guests see it.
struct SettleWindow {
    var id: UInt32 = 0
    var left: Float = 0, right: Float = 0, top: Float = 0, bottom: Float = 0
    /// its speed (points a second), and 1 while it is being moved, easing back to 0
    var vel = V2(), moving: Float = 0
    /// how long it has stood still (s)
    var still: Float = 0
    var width: Float { right - left }
}
enum SettleEdge { case top, bottom, left, right }
/// A free piece of a window's top edge: from … to in points on the screen. `endL`, `endR`: it reaches the window's own corner there.
struct SettleStretch { var window: UInt32; var y: Float; var from: Float; var to: Float; var endL: Bool; var endR: Bool; var width: Float { to - from } }

/// For the shaders (16_settle.metal).
struct SettleFrame { var size = V4(); var more = V4() }
struct SettleLight { var keyDir = V4(), keyCol = V4(), rimDir = V4(), rimCol = V4(), ambTop = V4(), ambBot = V4(), below = V4() }
struct SettleContact { var at = V4() }

// ------------------------------------------------------------------ the host
final class Settle {
    /// Every kind there is, in the order they are drawn (what lies on an edge before what sits on it). Add yours here.
    static let kinds: [SettleKind.Type] = [
        SettleBubbles.self,
        SettleSnow.self,
        SettleRain.self,
        SettleButterflies.self,
        SettleFireflies.self,
        SettleBirds.self,
        SettleAnemones.self,
        SettleStars.self,
        SettleCrabs.self,
        SettleHermits.self,
        SettleFrogs.self,
        SettleBeetles.self,
        SettleCranes.self,
    ]
    /// a point: this share of the screen's height
    static let point: Float = 1 / 1692
    /// visitors at once, all kinds together
    static let seats = 3

    let gpu: GPU
    let world: World
    private unowned let shared: SharedObjects
    private(set) var now = SettleNow()
    /// the main screen in points
    private(set) var size = V2(3008, 1692)
    /// the windows, front to back, and the free pieces of their top edges
    private(set) var windows: [SettleWindow] = []
    private(set) var stretches: [SettleStretch] = []
    /// counts up whenever a window or an edge has changed
    private(set) var changes = 0
    /// seconds, for slow drifting things (from 0 again at every new place, so it stays exact)
    var time: Float { Float(clock) }
    private var clock = 0.0

    private var guests: [[SettleGuest]]
    private var made: [SettleKind?]
    private var visits: [Int: Visit] = [:]
    private var place = -1
    private var pause: Float = 0, look: Float = 0
    private var rng: UInt64 = 1

    init(gpu: GPU, world: World, shared: SharedObjects) {
        self.gpu = gpu; self.world = world; self.shared = shared
        guests = Settle.kinds.map { _ in [] }; made = Settle.kinds.map { _ in nil }; coming = made.map { _ in false }
        rng = UInt64(world.wallClock * 1000) &* 0x9E37_79B9_7F4A_7C15 | 1
    }

    // ---- what guests ask --------------------------------------------------------------------------
    func roll() -> Float {
        rng ^= rng << 13; rng ^= rng >> 7; rng ^= rng << 17
        return Float(rng >> 40) / Float(1 << 24)
    }
    func roll(_ a: Float, _ b: Float) -> Float { a + (b - a) * roll() }
    func window(_ id: UInt32) -> SettleWindow? { windows.first { $0.id == id } }
    /// How high whatever covers the edge lies there: a visitor stands on it.
    func depth(_ window: UInt32, at x: Float) -> Float { guests.joined().reduce(0) { max($0, $1.depth(window, at: x)) } }
    /// a window somebody sits on, so the app can keep an eye on it (main.swift asks, for `DeskWatch.ledge`)
    var watched: UInt32? { for g in guests.joined() { if let s = g.seat { return s.window } }; return nil }
    /// somebody flies or falls just now (main.swift asks, for the frame rate where windows cover most of the desktop)
    var busy: Bool { guests.joined().contains { $0.quick } }
    /// Which of the guests are drawn. When one picture serves several screens (SamePicture), those on the main screen's windows go over
    /// that screen's copy only; what lies on the place's own glass belongs to the picture.
    enum Part { case all, onPane, onWindows }
    var part = Part.all
    private func isOnPane(_ list: [SettleGuest]) -> Bool { (list.first as? Rainfall)?.inside == true }
    var someOnWindows: Bool { guests.contains { !$0.isEmpty && !isOnPane($0) } }
    /// How the finished picture is bent where water is stirred (nil when it is not); see settle_deep_still in 16_settle_deep.metal.
    var lens: MTLTexture? { shared.stir.lens }
    /// the place's own camera, as the picture being drawn sees it (for what lies on something of the place: Rainy Window's pane)
    private(set) var view = matrix_identity_float4x4
    /// the pointer, and its speed (points a second)
    var pointer: V2 { let p = world.desk.pointer; return V2(p.x * size.x, (1 - p.y) * size.y) }
    var pointerVel: V2 { let v = world.desk.pointerVel; return V2(v.x, -v.y) / Settle.point }
    /// the mascot, while it flies past on its way to a window or back: enough to startle a small thing
    var rushing: V2? { let w = world.desk.swish; return w.force > 0.3 ? V2(w.at.x * size.x, (1 - w.at.y) * size.y) : nil }
    /// Where the middle of a guest that sits `x` points from the window's left end may wander now: its free piece of the edge, up to
    /// half way to whoever sits next to it, and not under the icons on the right.
    func room(_ window: UInt32, at x: Float, width: Float, corner: Float = 42) -> (from: Float, to: Float) {
        guard let w = self.window(window) else { return (x, x) }
        var a = corner, b = min(w.width - corner, size.x * 0.85 - w.left)
        if let p = stretches.first(where: { $0.window == window && $0.from <= w.left + x && $0.to >= w.left + x }) {
            if !p.endL { a = max(a, p.from - w.left + width * 0.5) }
            if !p.endR { b = min(b, p.to - w.left - width * 0.5) }
        }
        for g in guests.joined() {
            guard let o = g.seat, o.window == window, abs(o.x - x) > 0.5 else { continue }       // (0.5: itself)
            let half = (x + o.x) * 0.5, gap = (o.width - width) * 0.25 + width * 0.5 + 10
            if o.x < x { a = max(a, half + gap) } else { b = min(b, half - gap) }
        }
        return (min(a, x), max(b, x))
    }
    /// The free pieces of one side of a window, `depth` points of open desktop beyond it: from … to along x (top, bottom) or y.
    func free(_ side: SettleEdge, of w: SettleWindow, depth: Float) -> [(from: Float, to: Float)] {
        let flat = side == .top || side == .bottom
        let near = side == .top ? w.top : side == .bottom ? w.bottom - depth : side == .left ? w.left - depth : w.right
        guard near >= 0, near + depth <= (flat ? size.y : size.x) else { return [] }
        var blocked: [(from: Float, to: Float)] = []
        for o in windows where o.id != w.id {
            let (a, b, c, d) = flat ? (o.bottom, o.top, o.left, o.right) : (o.left, o.right, o.bottom, o.top)
            if a < near + depth - 0.5, b > near + 0.5 { blocked.append((c, d)) }
        }
        let lo = max(flat ? w.left : w.bottom, 0), hi = min(flat ? w.right : w.top, flat ? size.x : size.y)
        var out: [(from: Float, to: Float)] = [], from = lo
        for b in blocked.sorted(by: { $0.from < $1.from }) {
            if min(b.from, hi) > from { out.append((from, min(b.from, hi))) }
            from = max(from, b.to)
        }
        if hi > from { out.append((from, hi)) }
        return out
    }
    /// Somewhere to sit for a visitor of this kind: on a window that has stood still, away from the mascot, the other
    /// guests, the pointer, the menu bar and the icons on the right. `notNear`: and well away from there.
    func spot(for n: SettleNeeds, notNear: V2? = nil) -> SettleSpot? {
        var found: [(SettleSpot, Float)] = []
        for w in windows where w.moving < 0.03 && w.still >= n.still * (forced == nil ? 1 : 0.01) && w.top > size.y * 0.07 && w.top + n.height < size.y * 0.955 {
            for f in free(.top, of: w, depth: n.height) {
                // what is taken of it (guests keep their distance: two side by side look like ornaments)
                var taken: [(Float, Float)] = guests.joined().compactMap { g in g.seat.flatMap { $0.window == w.id ? (w.left + $0.x - $0.width * 0.5 - 90, w.left + $0.x + $0.width * 0.5 + 90) : nil } }
                if let m = mascot, m.window == w.id { taken.append((m.x0, m.x1)) }
                if world.perch.window == w.id, mascot == nil { continue }          // it is on its way there
                let lo = max(f.from, w.left + n.corner, size.x * 0.015) , hi = min(f.to, w.right - n.corner, size.x * 0.85)
                var from = lo
                for t in taken.sorted(by: { $0.0 < $1.0 }) + [(hi, hi)] {
                    let to = min(t.0 - (t.0 < hi ? 24 : 0), hi), m = n.width * 0.5
                    if to - from >= n.width {
                        for _ in 0..<3 {
                            let x = mixf(from + m, to - m, forcedAt.isEmpty ? roll(0.04, 0.96) : forcedAt[visitors % forcedAt.count]), at = V2(x, w.top)
                            if simd_distance(pointer, at) < 170, forced == nil { continue }
                            if let q = notNear, simd_distance(q, at) < 420 { continue }
                            found.append((SettleSpot(window: w.id, x: x - w.left, free: to - from), min(to - from, 900)))
                            break
                        }
                    }
                    from = max(from, t.1 + 24)
                }
            }
        }
        var pick = roll() * found.reduce(0) { $0 + $1.1 }
        for (s, k) in found { if pick < k { return s }; pick -= k }
        return found.last?.0
    }
    /// The air there (points a second): a light breeze, and what the pointer pushes along.
    func air(at p: V2) -> V2 {
        let b = 26 * (vnoise(time * 0.23, p.x * 0.0011) - 0.35) + 12 * (vnoise(time * 0.9, p.x * 0.003 + 9) - 0.5)
        let d = simd_distance(p, pointer)
        return V2(b, 0) + pointerVel * (world.desk.over * 0.25 * expf(-d * d / 12000))
    }

    // ---- the engine -------------------------------------------------------------------------------
    /// The look of a coming visit is known. For the place on screen it starts at once; otherwise as the trip there ends.
    func expect(_ v: Visit, at i: Int) {
        visits[i] = v
        if i == place { begin(i) }
    }
    private func begin(_ i: Int) {
        place = i
        for k in guests.indices { guests[k] = [] }
        records = [:]; windows = []; stretches = []; mascot = nil; clock = 0
        now = SettleNow(); now.place = i
        if let v = visits[i] { now.wet = v.wet; now.snowing = v.snowing }
        readKnobs()
        pause = quiet(20, 70); look = 0
    }

    func step(dt: Float, place i: Int) {
        guard dt > 0 else { return }
        clock += Double(dt)
        if i != place { begin(i) }
        now.here += dt
        let w = world
        now.hour = w.hour; now.day = w.day; now.dusk = w.dusk; now.night = w.night; now.morning = w.morning; now.season = w.season
        // (the lock screen has no windows, and tests stay as they were unless they ask for somebody)
        if !w.desk.on || (w.quietMoments && !trial) { if !guests.allSatisfy(\.isEmpty) { for k in guests.indices { guests[k] = [] } }; return }
        watch(dt)
        look -= dt; pause -= dt
        if look <= 0 { look = 0.25; host() }
        var left = min(dt, 0.1)
        while left > 0.0001 {
            let h = min(left, 1.0 / 90); left -= h
            for k in guests.indices {
                for g in guests[k] where !g.step(h, on: self) { guests[k].removeAll { $0 === g } }      // (over a copy: a guest may look for another place meanwhile)
            }
        }
    }

    private var visitors: Int { guests.enumerated().reduce(0) { $0 + (Settle.kinds[$1.offset].needs.covers ? 0 : $1.element.count) } }
    /// Who may come, four times a second.
    private func host() {
        // (a test of leaving, travel=0>0.6: somebody has to be there first)
        if world.travelling, !trial || now.here > 4 { for g in guests.joined() { g.leave(.travel, on: self) }; return }
        // an edge that has been covered since, or that the mascot wants
        for (k, list) in guests.enumerated() where !Settle.kinds[k].needs.covers {
            let n = Settle.kinds[k].needs
            for g in list {
                guard let s = g.seat, let w = window(s.window), w.moving < 0.03 else { continue }
                let x = w.left + s.x, half = s.width * 0.35
                let open = w.top + n.height < size.y && free(.top, of: w, depth: n.height).contains { $0.from <= x - half && $0.to >= x + half }
                if !open || (mascot.map { $0.window == w.id && $0.x0 < x + half && $0.x1 > x - half } ?? false) { g.leave(.covered, on: self) }
            }
        }
        for (k, K) in Settle.kinds.enumerated() where K.needs.covers && guests[k].isEmpty && wants(k) > 0 {
            if let kind = kind(k), let g = kind.come(to: nil, on: self, settled: aged) { guests[k].append(g) }
        }
        guard pause <= 0, visitors < Settle.seats, !windows.isEmpty else { return }
        var able: [(Int, Float)] = []
        for (k, K) in Settle.kinds.enumerated() where !K.needs.covers && guests[k].count < (forced == nil ? K.needs.atMost : forcedCount) {
            let g = wants(k)
            if g > 0 { able.append((k, g)) }
        }
        // the less anybody wants to come here, the longer it stays quiet
        let all = able.reduce(0) { $0 + $1.1 }
        guard all > 0 else { return }
        var pick = roll() * max(all, 1), chosen: Int?
        for (k, g) in able { if pick < g { chosen = k; break }; pick -= g }
        guard let c = chosen ?? (forced != nil ? able.last?.0 : nil) else { pause = quiet(40, 90); return }
        guard let kind = kind(c) else { return }                 // (being built: it comes when it is ready)
        guard let s = spot(for: Settle.kinds[c].needs), let g = kind.come(to: s, on: self, settled: aged) else { pause = quiet(8, 16); return }
        guests[c].append(g)
        pause = quiet(70, 240)
    }
    /// how long nobody new comes
    private func quiet(_ a: Float, _ b: Float) -> Float { roll(a, b) * (forced != nil ? 0.01 : trial ? 0.05 : 1) }
    private func wants(_ k: Int) -> Float { forced == nil ? Settle.kinds[k].wants(now) : forced!.contains(Settle.kinds[k].name) ? 1 : 0 }

    // ---- the windows ------------------------------------------------------------------------------
    /// where each one was last seen, and how long it had stood there (kept a while: it may only be on another space)
    private struct Record { var rect: V4; var still: Float; var seen: Float }
    private var records: [UInt32: Record] = [:]
    /// what the mascot is using
    private var mascot: (window: UInt32, x0: Float, x1: Float)?

    private func watch(_ dt: Float) {
        let d = world.desk
        let full = V2(d.aspect / Settle.point, 1 / Settle.point)
        var changed = full != size || windows.count != d.windows.count
        size = full
        for (i, w) in d.windows.enumerated() {
            var r = records[w.id] ?? Record(rect: w.rect, still: pretend, seen: time)
            let stays = r.rect == w.rect && w.moving < 0.03
            r.still = stays ? min(r.still + dt, 7200) : 0
            if !changed { changed = !stays || windows[i].id != w.id }
            r.rect = w.rect; r.seen = time
            records[w.id] = r
        }
        if records.count > d.windows.count { records = records.filter { time - $0.value.seen < 300 } }
        let m = world.perch.ledge.map { (window: $0.window, x0: $0.x0 * size.x, x1: $0.x1 * size.x) }
        if m?.window != mascot?.window || abs((m?.x0 ?? 0) - (mascot?.x0 ?? 0)) > 0.5 { changed = true }
        mascot = m
        if changed {
            windows.removeAll(keepingCapacity: true)
            for w in d.windows { windows.append(SettleWindow(id: w.id, left: w.rect.x * size.x, right: w.rect.z * size.x, top: (1 - w.rect.y) * size.y, bottom: (1 - w.rect.w) * size.y)) }
        }
        for (i, w) in d.windows.enumerated() {
            windows[i].vel = V2(w.vel.x, -w.vel.y) / Settle.point; windows[i].moving = w.moving
            windows[i].still = records[w.id]?.still ?? 0
        }
        guard changed else { return }
        changes += 1
        stretches.removeAll(keepingCapacity: true)
        for w in windows where w.top < size.y * 0.97 {
            for f in free(.top, of: w, depth: 16) {
                var parts = [(f.from, f.to)]
                if let m, m.window == w.id { parts = [(f.from, min(f.to, m.x0)), (max(f.from, m.x1), f.to)] }
                for (a, b) in parts where b - a > 8 { stretches.append(SettleStretch(window: w.id, y: w.top, from: a, to: b, endL: a <= w.left + 0.5, endR: b >= w.right - 0.5)) }
            }
        }
    }

    // ---- building a kind when it is first wanted ---------------------------------------------------
    private let builder: DispatchQueue = {
        let q = DispatchQueue(label: "clawper.settle", qos: .utility)
        q.setSpecific(key: GPU.gentle, value: true)
        return q
    }()
    private let lock = NSLock()
    private var ready: [Int: SettleKind] = [:], coming: [Bool], spots: MTLRenderPipelineState?
    private func kind(_ k: Int) -> SettleKind? {
        if let m = made[k] { return m }
        if trial, !knobs.has("GUEST_ASIDE") {                    // a test: it has to be there in the first picture
            do { made[k] = try Settle.kinds[k].init(gpu: gpu); contactPSO = try contactPSO ?? Settle.contactPipeline(gpu); gpu.settle() } catch { print("settle: \(Settle.kinds[k].name): \(error)") }
            return made[k]
        }
        lock.lock(); defer { lock.unlock() }
        if let r = ready.removeValue(forKey: k) { made[k] = r; contactPSO = contactPSO ?? spots; return r }
        if !coming[k] {
            coming[k] = true
            builder.async { [weak self, gpu] in
                do {
                    let m = try Settle.kinds[k].init(gpu: gpu), c = try Settle.contactPipeline(gpu)
                    gpu.settle()
                    guard let self else { return }
                    self.lock.lock(); self.ready[k] = m; self.spots = c; self.lock.unlock()
                } catch { NSLog("Clawper: %@", "\(error)") }
            }
        }
        return nil
    }

    // ---- tests ------------------------------------------------------------------------------------
    /// JOURNEY_GUEST=<name> brings that kind at once, whatever the place and hour (GUEST_N of them, at GUEST_AT 0…1 along the edge);
    /// =snow+bird: both; GUEST_AT=0.3+0.7: the first there, the second there.
    /// =any: whoever would come here by the usual rules, only with short pauses.
    /// GUEST_AGE=<s>: as if the windows had stood still that long when they were first seen (a move starts them from 0 again), with
    /// whoever comes already there from 60 s on; GUEST_SEED: another life.
    /// GUEST_SIZE=<times>: drawn larger, to look closely. GUEST_ASIDE=1: built in the background, as in the app.
    private var forced: [String]?, forcedAt: [Float] = [], forcedCount = 1, pretend: Float = 0
    private var trial = false
    private var aged: Bool { pretend >= 60 }
    private(set) var zoom: Float = 1
    private func readKnobs() {
        trial = knobs.has("GUEST"); forced = knobs["GUEST"].flatMap { $0 == "any" ? nil : $0.split(separator: "+").map(String.init) }
        forcedAt = (knobs["GUEST_AT"] ?? "").split(separator: "+").compactMap { Float($0) }; forcedCount = knobs.int("GUEST_N") ?? 1
        pretend = knobs.float("GUEST_AGE") ?? 0; zoom = knobs.float("GUEST_SIZE") ?? 1
        if trial { rng = UInt64(knobs.int("GUEST_SEED") ?? 1) &* 0x9E37_79B9_7F4A_7C15 | 1; for _ in 0..<4 { _ = roll() } }
    }

    // ------------------------------------------------------------------ drawing
    private var contacts: [SettleContact] = []
    private var contactPSO: MTLRenderPipelineState?
    private static func contactPipeline(_ gpu: GPU) throws -> MTLRenderPipelineState { try pso(gpu, "settle_contact_vs", "settle_contact_fs") }

    /// Lays what is transparent over the picture (colours already multiplied by their share).
    static func pso(_ gpu: GPU, _ vs: String, _ fs: String) throws -> MTLRenderPipelineState {
        guard let v = gpu.lib.makeFunction(name: vs), let f = gpu.lib.makeFunction(name: fs) else { throw JourneyError(description: "missing shader \(vs)/\(fs)") }
        let d = MTLRenderPipelineDescriptor()
        d.vertexFunction = v; d.fragmentFunction = f
        d.depthAttachmentPixelFormat = GPU.depthFmt; d.rasterSampleCount = GPU.samples
        let c = d.colorAttachments[0]!
        c.pixelFormat = GPU.hdr; c.isBlendingEnabled = true
        c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .oneMinusSourceAlpha
        c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha      // (stays 1 in the scene; counts up in a layer of their own)
        return try gpu.device.makeRenderPipelineState(descriptor: d)
    }

    /// Called at the end of the scene's pass, for the place on screen.
    func draw(_ e: MTLRenderCommandEncoder, size px: V2, phase: Phase) {
        guard CamView.primary, CamView.screensX == 0, CamView.screensY == 0, !guests.allSatisfy(\.isEmpty) else { return }
        var fade: Float = 1
        switch phase { case .leaving(let l): fade = 1 - smooth(0.25, 0.45, l); case .arriving: fade = 0; case .idle: break }
        guard fade > 0.001 else { return }
        view = CamView.main?.viewProj ?? shared.lastView
        var f = SettleFrame(size: V4(size.x, size.y, px.y / size.y, time), more: V4(fade, 0, 0, 0)), l = light()
        e.setVertexBytes(&f, length: MemoryLayout<SettleFrame>.stride, index: 1)
        e.setFragmentBytes(&f, length: MemoryLayout<SettleFrame>.stride, index: 1)
        e.setVertexBytes(&l, length: MemoryLayout<SettleLight>.stride, index: 2)
        e.setFragmentBytes(&l, length: MemoryLayout<SettleLight>.stride, index: 2)
        e.setFrontFacing(.counterClockwise)
        for (k, list) in guests.enumerated() where !list.isEmpty {
            guard let kind = made[k], part == .all || (part == .onPane) == isOnPane(list) else { continue }
            e.setCullMode(.none); e.setDepthStencilState(gpu.depthOff)
            kind.draw(e, list, on: self)
        }
        e.setCullMode(.none)
    }

    /// Soft dark spots on an edge, where something small touches it: `at` the middle (points), `width` across, `dark` 0…1.
    /// Collect them, then draw them before what stands there.
    func contact(at p: V2, width: Float, dark: Float) { if contacts.count < 40 { contacts.append(SettleContact(at: V4(p.x, p.y, width, dark))) } }
    func drawContacts(_ e: MTLRenderCommandEncoder) {
        defer { contacts.removeAll(keepingCapacity: true) }
        guard !contacts.isEmpty, let p = contactPSO else { return }
        e.setRenderPipelineState(p)
        e.setVertexBytes(contacts, length: MemoryLayout<SettleContact>.stride * contacts.count, index: 0)
        e.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: contacts.count)
    }

    /// The light the mascot was last drawn in, seen from the front of the screen (x right, y up, z toward you).
    private func light() -> SettleLight {
        let r = shared.lastRig, m = shared.lastView
        let R = simd_normalize(V3(m[0][0], m[1][0], m[2][0])), U = simd_normalize(V3(m[0][1], m[1][1], m[2][1])), F = simd_normalize(V3(m[0][3], m[1][3], m[2][3]))
        func turn(_ d: V4) -> V4 { let v = V3(d.x, d.y, d.z); return V4(simd_dot(v, R), simd_dot(v, U), -simd_dot(v, F), 0) }
        func lum(_ c: V4) -> Float { 0.3 * c.x + 0.6 * c.y + 0.1 * c.z }
        // the window under it: by day its bright top gives a little of the light back, in the dark it shines as a screen does
        let glow = world.desk.glow
        let dark = max(0, 0.30 - lum(r.ambTop) - 0.5 * lum(r.keyCol) - 0.3 * lum(r.ambBot)) * (0.4 + 0.6 * glow)
        let back = (r.ambTop * 0.55 + r.keyCol * 0.16 + r.rimCol * 0.10) * (0.25 + 0.75 * glow)
        return SettleLight(keyDir: turn(r.keyDir), keyCol: r.keyCol, rimDir: turn(r.rimDir), rimCol: r.rimCol, ambTop: r.ambTop, ambBot: r.ambBot,
                           below: back + V4(0.98, 0.98, 1, 0) * dark * 0.8)
    }
}
