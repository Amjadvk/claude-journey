// Claude Journey — shared world state every place can read: the real time of day, whether the person
// at the Mac is here (so Claude can doze off or greet them), which screen is being drawn, and rare
// "moments" (a fox in the meadow, a comet in space…) with switches to force them for testing.
import Foundation
import CoreGraphics
import simd

/// How a place hands off to the next. A place's `leaves` must equal the next place's `arrives`
/// for the travel to be seamless; otherwise the journey fades through black.
enum Channel: String {
    case up      // rising into the sky / out of frame upwards
    case down    // sinking downwards
    case dark    // fading into darkness
    case glass   // pushing into rain-covered glass
    case sky     // ending on a dark starry sky
}

final class World {
    // ---- time of day ----------------------------------------------------------------------------
    /// When false, the light is pinned to a soft evening (the look of the first version).
    var followClock = true
    /// Local clock hour 0…24 (fractional). JOURNEY_HOUR overrides it.
    private(set) var hour: Float = 18.75
    /// Rough sun elevation in radians: 0 at 06:30 and 18:30, about +0.9 at 12:30, below 0 at night.
    private(set) var sunElev: Float = 0
    /// Weights for the three looks a place blends between; day + dusk + night == 1.
    private(set) var day: Float = 0
    private(set) var dusk: Float = 1
    private(set) var night: Float = 0
    /// True between sunrise and noon (lets a place tell dawn from evening dusk).
    private(set) var morning = false

    // ---- presence -------------------------------------------------------------------------------
    /// Seconds since the last keyboard / mouse input (set by the app).
    var idleSeconds: Double = 0
    /// 0 awake … 1 dozing (the person has been away for a few minutes).
    private(set) var doze: Float = 0
    /// 0…1 envelope of a short greeting when the person comes back.
    private(set) var greet: Float = 0
    private var greetClock: Float = 99
    /// seconds since the greeting started (JOURNEY_GREET pins it to 1.2 s, mid-wiggle)
    var greetAge: Float { forcedGreet != nil ? 1.2 : greetClock }
    private var wasAway = false

    // ---- drawing context ------------------------------------------------------------------------
    /// Global seconds since launch.
    private(set) var time: Float = 0
    /// True while the journey is travelling between places (personality stays quiet then).
    var travelling = false

    // ---- test overrides -------------------------------------------------------------------------
    private let env = ProcessInfo.processInfo.environment
    private lazy var forcedHour: Float? = env["JOURNEY_HOUR"].flatMap(Float.init)
    private lazy var forcedDoze: Float? = env["JOURNEY_DOZE"].flatMap(Float.init)
    private lazy var forcedGreet: Float? = env["JOURNEY_GREET"].flatMap(Float.init)
    /// JOURNEY_MOMENT=<key> forces that moment on, at progress JOURNEY_MOMENT_P (default 0.5).
    private lazy var forcedMoment: String? = env["JOURNEY_MOMENT"]
    private lazy var forcedMomentP: Float = env["JOURNEY_MOMENT_P"].flatMap(Float.init) ?? 0.5
    /// Shuffles which slots get a moment on each launch (0 when JOURNEY_SEED=0, for repeatable tests).
    private lazy var seed: Int32 = env["JOURNEY_SEED"].flatMap(Int32.init) ?? Int32.random(in: 1...9999)

    init() { updateLight() }

    func step(dt: Float) {
        time += dt
        updateLight()
        updatePresence(dt: dt)
    }

    /// Call when the screen wakes or the session is unlocked: Claude looks up and says hi.
    func cameBack() {
        greetClock = 0
        doze = 0
    }

    private func updateLight() {
        if let h = forcedHour {
            hour = h
        } else if followClock {
            let c = Calendar.current.dateComponents([.hour, .minute, .second], from: Date())
            hour = Float(c.hour ?? 18) + Float(c.minute ?? 0) / 60 + Float(c.second ?? 0) / 3600
        } else {
            hour = 18.75
        }
        sunElev = 0.95 * sinf(.pi * (hour - 6.5) / 12)
        morning = hour >= 3 && hour < 12.5
        // dusk is a band around the horizon crossing; day above, night below
        let e = sunElev
        let d0 = smooth(0.10, 0.45, e)                 // full day once the sun is well up
        let n0 = smooth(-0.04, -0.30, e)               // full night once it is well down
        day = d0
        night = n0
        dusk = max(0, 1 - d0 - n0)
    }

    private func updatePresence(dt: Float) {
        // dozing: starts after ~2.5 minutes away, fully asleep by ~5
        let target = smooth(150, 300, Float(idleSeconds))
        doze += (target - doze) * min(1, dt * (target > doze ? 0.25 : 3.0))
        let away = idleSeconds > 45
        if wasAway && !away { greetClock = 0 }
        wasAway = away
        greetClock += dt
        // greeting: turn in 0.8 s, hold ~4 s, settle back over 2 s
        let g = greetClock
        greet = g < 0.8 ? ease(g / 0.8) : (g < 4.8 ? 1 : max(0, 1 - ease((g - 4.8) / 2)))
        if let f = forcedDoze { doze = f }
        if let f = forcedGreet { greet = f }
    }

    /// A rare moment: once every `every` seconds on average-ish (deterministic per slot), lasting
    /// `lasts` seconds, happening in a given slot with probability `chance`. Returns progress 0…1
    /// while it is happening, nil otherwise. `t` is the place's own clock; `salt` separates moments.
    func moment(_ key: String, t: Float, every: Float, lasts: Float, chance: Float = 0.6, salt: Int32 = 0) -> Float? {
        if let f = forcedMoment { return f == key ? forcedMomentP : nil }
        let slot = (t / every).rounded(.down)
        let s = Int32(truncatingIfNeeded: Int(slot)) &+ seed &* 7919
        if hash2i(s, 7000 + salt) > chance { return nil }
        let start = slot * every + hash2i(s, 7100 + salt) * max(0, every - lasts)
        let p = (t - start) / lasts
        return p >= 0 && p <= 1 ? p : nil
    }
}

/// Which screen is being drawn. Secondary screens look further around the same world: `screens`
/// is the offset of this screen from the main one in screen widths/heights (right/up positive).
/// Cam.setup reads it, so every place gets the extended view for free, limited by `yawLimit`.
enum CamView {
    static var screensX: Float = 0
    static var screensY: Float = 0
    static var yawLimit: Float = 1.2
}
