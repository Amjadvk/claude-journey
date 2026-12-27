// Clawper — one picture for all screens that show the same view.
//
// Showing a moving wallpaper costs the same for every screen and frame, however simple the picture is: macOS puts the whole screen
// together again each time. On two big screens that alone takes about a third of a small Mac's GPU, and drawing a place twice, once
// for each, takes the rest. So when both show the same place it is drawn once, in the main screen's shape, and the other screen shows
// it too, cut a little at the edges if its shape differs.
import Metal
import QuartzCore

final class SamePicture {
    let targets: RenderTargets
    /// who sits on the main screen's windows, drawn for that screen only
    let layer = RenderTargets()
    /// how far the picture has faded in or out on a jump to another place
    var fade: Float = 1
    init() { targets = RenderTargets() }

    // ---- who draws ----
    /// The number of the newest picture, and the world's time in it.
    private(set) var no = 0, sim = 0.0
    private struct Viewer { var at = 0.0, wide = 0.0, fps = 60, every = 1.0 / 60, shown = -1, meter: ShownMeter? }
    private var viewers: [ObjectIdentifier: Viewer] = [:]
    private var used = 0.0

    /// A screen is about to draw. `wide`: how many pixels across the whole picture is on it.
    func here(_ who: ObjectIdentifier, now: Double, wide: Double, fps: Int, every: Double, meter: ShownMeter) {
        let shown = viewers[who]?.shown ?? -1
        viewers = viewers.filter { now - $0.value.at < 0.2 }          // (paused, asleep or gone: the others go on without it)
        viewers[who] = Viewer(at: now, wide: wide, fps: fps, every: every, shown: shown, meter: meter)
    }
    /// Whoever has already shown the newest picture draws the next one; whoever hasn't shows it. So no screen waits for another, each
    /// moves on by one picture at a time, and when the two drift past each other they just change places.
    /// (After a pause the newest one is an old one.)
    func isNew(to who: ObjectIdentifier, now: Double) -> Bool { no > 0 && now - used < 0.1 && targets.ldr != nil && viewers[who]?.shown != no }
    func took(_ who: ObjectIdentifier) { viewers[who]?.shown = no }
    func drew(sim t: Double, now: Double) { no += 1; sim = t; used = now }
    /// Called once a second: pictures that nobody shares any more take no memory.
    func rest(now: Double) { if used > 0, now - used > 20 { used = 0; targets.forget(); layer.forget() } }

    /// only one screen shows it just now (windows cover the others)
    private var alone: Bool { viewers.count < 2 }
    var wide: Double { viewers.values.map(\.wide).max() ?? 0 }
    var fps: Int { viewers.values.map(\.fps).max() ?? 60 }
    var every: Double { viewers.values.map(\.every).min() ?? 1.0 / 60 }

    // ---- how large ----
    // It starts at seven tenths and grows while there is room: nobody sees a picture grow, but everybody sees it stumble.
    private(set) var size = PictureSize(start: 0.7, patience: 90, full: 0.5, low: 0.6)
    let drawing = GPUMeter(skip: 180), showing = GPUMeter()          // (a place paints its textures in its first seconds)
    /// the share of its time the GPU spends on us, and its time for one picture at full size
    private(set) var load = 0.0, cost = 0.0
    /// `key`: the place or trip on screen.
    private var told = 0.0
    func govern(now: Double, key: Int, trip: Double?) {
        let f = fps
        if JourneyView.logging, now - told > 1 {
            told = now
            FileHandle.standardError.write(String(format: "now %.0f  place %d  trip %.2f  size %.0f%%  %.1f ms, done after %.2f, %d late\n", now, key % 1000, trip ?? 0, size.scale * 100, drawing.average * 1000, drawing.span, late).data(using: .utf8)!)
        }
        // (on a trip it doesn't grow: what is on screen changes all the time, and the next place comes on top)
        // One screen alone has more room, and its picture may be smaller: that is remembered separately.
        if size.show(key + (f > 60 ? 100_000 : f < 45 ? 200_000 : 0) + (alone ? 1_000_000 * (1 + Int(wide) / 100) : 0), from: alone ? 0.85 : nil) { forget(20, atLeast: true) }
        let g = drawing.average, was = size.scale
        guard g > 0 else { return }
        load = g * Double(f) + showing.average * Double(viewers.values.reduce(0) { $0 + $1.fps } - f)
        cost = load / (Double(f) * was * was)
        if let s = knobs.double("HOLD_SIZE") { size.hold(s); return }
        let late = self.late
        guard size.frame(now: now, fps: f, late: late, load: load, cost: cost, span: trip == nil ? drawing.span : 1) else { return }
        if JourneyView.logging {
            FileHandle.standardError.write(String(format: "res %.0f%% -> %.0f%% (GPU %.0f%% busy, %.1f ms a full picture, %d of 30 late, %d fps, done after %.2f, one picture for all) at %.1f\n",
                                                  was * 100, size.scale * 100, load * 100, cost * 1000, late, f, drawing.span, now).data(using: .utf8)!)
        }
        forget(8)
    }
    /// frames that came late on the screen that is worst off
    private var late: Int { viewers.values.compactMap { $0.meter?.late }.max() ?? drawing.late }
    private func forget(_ n: Int, atLeast: Bool = false) { drawing.forget(skip: n, atLeast: atLeast); for v in viewers.values { v.meter?.forget(skip: n, atLeast: atLeast) } }
}

/// The GPU's time for the last half second's frames, and how many of them came too late for their turn.
final class GPUMeter {
    private let lock = NSLock()
    private var times: [Double] = [], lates: [Bool] = [], spans: [Double] = [], skip: Int, lastDone = 0.0
    init(skip: Int = 60) { self.skip = skip }
    var average: Double { lock.lock(); defer { lock.unlock() }; return times.isEmpty ? 0 : times.reduce(0, +) / Double(times.count) }
    var late: Int { lock.lock(); defer { lock.unlock() }; return lates.reduce(0) { $0 + ($1 ? 1 : 0) } }

    /// How much of its time a frame takes from the start of drawing until the GPU is done, for all but the slowest few of them: near
    /// 1 there is nothing to spare. (The GPU's own time for a frame can't tell: other apps' work in between counts as well.)
    var span: Double { lock.lock(); defer { lock.unlock() }; return spans.count < 20 ? 1 : spans.sorted()[spans.count * 9 / 10] }

    /// Once a frame is done. `begun`: when its drawing began; `every`: how long one frame stays up.
    func note(_ c: MTLCommandBuffer, begun: Double, every: Double) {
        let g = c.gpuEndTime - c.gpuStartTime, done = c.gpuEndTime
        guard g > 0, g < 2 else { return }
        let own = GPUMeter.own(from: c.gpuStartTime, to: done)
        lock.lock(); defer { lock.unlock() }
        // late: the GPU was still at it well after the next frame was due (a frame may overlap the next one a little,
        // the drawables in hand take that up). A gap of many frames is a pause, unless this very frame took that long.
        let gap = done - lastDone
        lastDone = done
        // the first frames after a start or a change of place or size include one-time work
        if skip > 0 { skip -= 1; return }
        times.append(own); lates.append(gap > every * 1.4 && (gap < every * 6 || done - begun > every * 1.4))
        spans.append((done - begun) / every)
        if times.count > 30 { times.removeFirst(); lates.removeFirst(); spans.removeFirst() }
    }
    func forget(skip n: Int, atLeast: Bool = false) { lock.lock(); times.removeAll(keepingCapacity: true); lates.removeAll(keepingCapacity: true); spans.removeAll(keepingCapacity: true); skip = atLeast ? max(skip, n) : n; lock.unlock() }

    /// The GPU's time for one frame, without what overlaps with a frame of another screen (or it would count twice).
    private static let busyLock = NSLock()
    private static var busyUntil = 0.0
    private static func own(from a: Double, to b: Double) -> Double {
        busyLock.lock(); defer { busyLock.unlock() }
        let t = max(1e-5, b - max(a, busyUntil))
        busyUntil = max(busyUntil, b)
        return t
    }
}

/// When a screen's frames really appeared on it, and how many of the last 30 had been waited for too long. Whether the GPU was done
/// in time (GPUMeter) is only a guess at that: a frame that is done a little late may still be shown in its turn.
final class ShownMeter {
    private let lock = NSLock()
    private var last = 0.0, lates: [Bool] = [], skip = 30, known = false
    /// nil: macOS doesn't tell
    var late: Int? { lock.lock(); defer { lock.unlock() }; return known ? lates.reduce(0) { $0 + ($1 ? 1 : 0) } : nil }
    func note(_ at: Double, every: Double) {
        guard at > 0 else { return }
        lock.lock(); defer { lock.unlock() }
        known = true
        let gap = at - last
        last = at
        if skip > 0 { skip -= 1; return }
        guard gap > 0, gap < 1 else { return }          // (a pause)
        lates.append(gap > every * 1.5)
        if lates.count > 30 { lates.removeFirst() }
    }
    func forget(skip n: Int, atLeast: Bool = false) { lock.lock(); lates.removeAll(keepingCapacity: true); skip = atLeast ? max(skip, n) : n; lock.unlock() }
}
