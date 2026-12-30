// Clawper — every screen has its own frame rate: a ProMotion MacBook can run at 120 while the 60 Hz monitor beside it stays at 60.
import AppKit

enum ScreenPace {
    /// The rates a screen that refreshes `top` times a second shows evenly (every refresh, every second, fourth or eighth one), slowest first.
    static func rates(top: Int) -> [Int] {
        let r = [8.0, 4, 2, 1].map { Int((Double(top) / $0).rounded()) }.filter { $0 >= 24 && $0 <= 120 }
        return r.isEmpty ? [max(top, 1)] : r
    }
    /// The one of them that comes closest to a wish made for another screen (120 fps on a 60 Hz monitor: 60).
    static func rate(wish: Int, top: Int) -> Int {
        let w = Double(max(wish, 1))
        return rates(top: top).min { abs(log(Double($0) / w)) < abs(log(Double($1) / w)) } ?? 60
    }
    /// The fastest rate up to `want` that fits evenly into the screen's refreshes.
    static func even(_ want: Int, top: Int) -> Int {
        let t = Double(max(top, 1))
        return max(1, Int((t / max(1, (t / Double(max(want, 1)) - 0.03).rounded(.up))).rounded()))
    }
    /// How long one frame stays up at that rate: a whole number of the screen's refreshes.
    static func interval(_ fps: Int, top: Int) -> Double {
        let t = Double(max(top, 1))
        return max(1, (t / Double(max(fps, 1))).rounded()) / t
    }
    /// A name for the screen that stays the same when it is unplugged and comes back.
    static func id(of screen: NSScreen) -> String {
        guard let n = number(of: screen), let u = CGDisplayCreateUUIDFromDisplayID(n)?.takeRetainedValue() else { return screen.localizedName }
        return CFUUIDCreateString(nil, u) as String
    }
    static func builtIn(_ screen: NSScreen) -> Bool { number(of: screen).map { CGDisplayIsBuiltin($0) != 0 } ?? false }
    private static func number(of screen: NSScreen) -> CGDirectDisplayID? {
        screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}

/// One screen's clock: the moment its picture shows. Each frame drawn moves it by exactly one frame of that screen's rate, because
/// each one is shown for exactly one frame (the views present with a minimum duration). The moment a frame starts drawing is no
/// guide: when the GPU queue is full, draws arrive bunched (one 33 ms late, the next right after it) while the screen still changes
/// every 16.7 ms, and timing by them makes the picture stand still for a frame, then jump two. Slow drift against the real clock is
/// trimmed by under 1% a frame (invisible); only a real stall, more than two frames behind, catches up in bigger steps.
struct ScreenClock {
    private var moment = 0.0, lastDraw = 0.0, cadence = 1.0
    /// The moment the next picture shows. `interval`: how long a frame stays up on this screen.
    mutating func next(now: Double, interval: Double) -> Double {
        let raw = now - moment
        if raw > 0.25 { moment = now; lastDraw = now; return now }      // the first frame, a long stall or a wake
        // how many screen frames each drawn frame stays up, on average (1 while the GPU keeps up)
        cadence += (min(4, max(0.5, (now - lastDraw) / interval)) - cadence) * 0.1
        lastDraw = now
        var n = max(1, cadence.rounded())
        let lag = raw / interval - n               // how far the picture's time trails the clock, in frames
        if lag > 1.5 { n += (lag - 0.5).rounded(.down) }                // a frame really was missed: catch up
        else if lag < -0.7 { if n <= 1 { return moment }; n -= 1 }      // ahead of the clock: hold back
        moment += interval * n * (1 + min(0.008, max(-0.008, lag * 0.01)))
        return moment
    }
}

/// Dynamic resolution, for one screen: when the GPU can't finish a frame in time (a heavy place on a slower Mac, two big screens, another
/// app), the scene is drawn a little smaller rather than miss refreshes, which shows as a stall and a jump; when there's room again it
/// grows back. Consoles do the same.
///
/// It goes by frames that really came late, not by how long the GPU took: the GPU slows its clock to fit the work, so a frame it could
/// finish in 8 ms often takes 13 and still arrives in time. What each place (and trip) settled at is remembered, and so is a size that
/// was tried and didn't hold, for longer each time, until the same picture costs much less than it did then (the other app is done).
///
/// Screens share one GPU, and it is mostly the same one that comes late. So they share fairly: a screen in trouble first asks the one
/// that is drawn sharper to give way, and none grows while another is worse off.
struct PictureSize {
    /// What the other screens are doing.
    struct Others {
        /// the smallest of their sizes, and the largest of those that could still give way
        var least = 1.0, sharpest = 0.0
        /// one of them runs at half its rate; one of them has asked for room
        var resting = false, asking = false
    }
    /// when this screen last asked the others for room
    private(set) var asked = 0.0
    static func floor(_ fps: Int) -> Double { fps > 60 ? 0.8 : 0.7 }
    /// No larger than this for now. On battery, or when the Mac runs hot, a picture of `thrifty` of the screen's real pixels is
    /// enough: next to full size the difference is hard to see, and it has half as many pixels to fill.
    static var most = 1.0
    static let thrifty = 0.7
    private(set) var scale: Double
    /// how long to wait before a size that didn't hold is tried again (seconds, longer each time), and how much of its time the
    /// GPU can give us before late frames are our doing; never grow beyond `room` of it (macOS needs the rest to put the screens
    /// together); the smallest size up to 60 fps
    private let start: Double, patience: Double, full: Double, room: Double, low: Double
    init(start: Double = 1, patience: Double = 20, full: Double = 0.7, room: Double = 0.95, low: Double = 0.7) {
        scale = start; self.start = start; self.patience = patience; self.full = full; self.room = room; self.low = low
    }
    private func least(_ fps: Int) -> Double { fps > 60 ? 0.8 : low }
    /// above 60 fps, and even the smallest size there doesn't hold the rate
    private(set) var stuck = false
    /// since when frames have been coming late, and until when we take it that another app keeps the GPU busy
    private var lateSince = 0.0, crowded = 0.0
    /// late frames one by one over the last seconds
    private var slips = (n: 0, since: 0.0, seen: 0)
    /// until when this screen runs at half its rate, because something else on the Mac needs the GPU
    private(set) var restUntil = 0.0
    private struct Fit { var scale = 1.0, tooBig = 2.0, until = 0.0, at = 0.0, cost = 0.0, fails = 0 }
    private var fits: [Int: Fit] = [:], key = -1, frames = 0, strikes = 0, rests = 0, restCost = 0.0, restFrom = 0.0

    /// What is on screen: the place or trip, and the class of rates. True when it changed and the timings start afresh.
    /// `from`: how large to begin where it hasn't been yet
    mutating func show(_ k: Int, from: Double? = nil) -> Bool {
        guard k != key else { return false }
        key = k; frames = 0; strikes = 0; stuck = false; lateSince = 0; slips = (0, 0, 0)
        scale = min(PictureSize.most, fits[k]?.scale ?? (from ?? (start < 1 ? min(scale, start) : min(1, scale + 0.15))))
        return true
    }
    /// for tests: always this size
    mutating func hold(_ s: Double) { scale = s }
    /// Once a frame; true when the size changed. `late`: how many of the last 30 frames came late; `load`: the share of its time the GPU
    /// spends on all screens together; `span`: how much of its time a frame takes until it is done, if known (GPUMeter); `cost`: its time for one frame at full size, whatever the size and rate are now.
    mutating func frame(now: Double, fps: Int, late: Int, load: Double, cost: Double, span: Double? = nil, others: Others = Others()) -> Bool {
        frames += 1
        guard frames >= 30 else { return false }
        if scale > PictureSize.most { scale = PictureSize.most; frames = 0; return true }
        let slow = fps < 45, was = scale
        var f = fits[key] ?? Fit()
        f.scale = scale
        // late although we ask for little: after two seconds of it, somebody else has the GPU, and it is up to us to make do
        if late < 4 { lateSince = 0 } else if lateSince == 0 { lateSince = now }
        if lateSince > 0, now - lateSince > 2, load > 0.12 { crowded = now + 10 }
        let trouble = late >= 4 && (load > full || now < crowded), gives = others.asking && load > full && scale > max(least(fps), others.least + 0.04)
        // a frame slips here and there: grown a little too large
        if late > slips.seen { slips.n += late - slips.seen }
        slips.seen = late
        if now - slips.since > 6 { slips.n = 0; slips.since = now }
        // (not when the GPU has little to do: then it has only clocked itself down, and less work would not help)
        if start < 1, !trouble, slips.n >= 4, load > 0.65, scale > max(start, least(fps)) + 0.01 {
            f.fails = min(f.fails + 1, 4); f.tooBig = scale; f.at = now; f.until = now + patience * pow(2, Double(f.fails)); f.cost = cost
            scale = max(start, least(fps), ((scale - 0.05) * 20).rounded() / 20); f.scale = scale; fits[key] = f; frames = 0; slips = (0, now, 0)
            return true
        }
        if trouble, !gives, others.sharpest > scale + 0.04 { frames = 0; asked = now; return false }
        if trouble || gives {
            frames = 0
            if trouble { strikes += 1 }
            // above 60, keep the picture near full size: if that can't hold the rate, the app falls back to 60. Otherwise seven tenths
            // is the least; if frames keep coming late even then, the screen takes a rest at half its rate, which looks calmer than a
            // stumbling full one.
            let floor = slow && strikes >= 3 ? 0.5 : least(fps)
            guard scale > floor else {
                if strikes >= 3, fps > 60 { stuck = true }
                if strikes >= 3, !slow, fps <= 60 { rests = min(rests + 1, 5); restUntil = now + 20 * pow(2, Double(rests)); restCost = cost; restFrom = now; strikes = 0 }
                return false
            }
            f.fails = min(f.fails + 1, 4); f.tooBig = scale; f.at = now; f.until = now + patience * pow(2, Double(f.fails)); f.cost = cost
            // the cost follows the pixel count: aim for about four fifths of the GPU's time, at most 15% smaller at a time
            // (having started small, only a tenth)
            scale = max(floor, start < 1 ? ((scale - 0.1) * 20).rounded() / 20 : 0, ((scale * max(0.85, min(((full + 0.1) / load).squareRoot(), 0.95))) * 20).rounded(.down) / 20)
        } else if late == 0 {
            if frames >= fps { strikes = 0 }
            if !slow && frames >= fps * 60 { rests = 0 }
            guard frames >= fps * 2 else { return false }
            // whatever kept the GPU busy is gone; but if it keeps coming back, so do we, only later each time
            if cost < restCost * 0.7, now > restFrom + 6 * pow(2, Double(rests)) { restUntil = now; restCost = 0 }
            guard scale < PictureSize.most else { return false }
            frames = 0
            // much cheaper than when it was too large: that was something else, then. Believed later each time it happens.
            if cost < f.cost * 0.7, now > f.at + 5 * pow(2, Double(f.fails)) { f.tooBig = 2; f.until = 0; f.cost = 0 }
            let up = min(PictureSize.most, scale + (load < 0.4 ? 0.1 : 0.05))
            guard up <= max(others.least + 0.051, others.resting ? 0.7 : 0) else { fits[key] = f; return false }
            guard span.map({ $0 < 0.80 }) ?? (load * up * up / (scale * scale) < room) else { fits[key] = f; return false }
            // (sooner if frames are finished so early now that it must have been something else)
            guard up < f.tooBig - 0.01 || now > f.until || (now > f.at + 15 && span.map({ $0 < 0.65 }) ?? false) else { fits[key] = f; return false }
            scale = up
        }
        guard scale != was else { return false }
        f.scale = scale
        fits[key] = f
        frames = 0
        return true
    }
}
