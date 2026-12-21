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
    /// travelling, eased over a couple of seconds (activities fade out instead of popping)
    private(set) var travelK: Float = 0

    // ---- reactions to the day ---------------------------------------------------------------------
    /// What kind of welcome the latest greeting is: 0 hello, 1 back from lunch, 2 the first hello on a
    /// Monday morning, 3 back after a long time away
    private(set) var greetKind = 0
    private var awayPeak: Double = 0
    private var greetedDay = 0

    // ---- test overrides -------------------------------------------------------------------------
    private let env = ProcessInfo.processInfo.environment
    private lazy var forcedHour: Float? = env["JOURNEY_HOUR"].flatMap(Float.init)
    private lazy var forcedDoze: Float? = env["JOURNEY_DOZE"].flatMap(Float.init)
    private lazy var forcedGreet: Float? = env["JOURNEY_GREET"].flatMap(Float.init)
    /// JOURNEY_MOMENT=<key> forces that moment on, at progress JOURNEY_MOMENT_P (default 0.5).
    private lazy var forcedMoment: String? = env["JOURNEY_MOMENT"]
    private lazy var forcedMomentP: Float = env["JOURNEY_MOMENT_P"].flatMap(Float.init) ?? 0.5
    /// JOURNEY_MOMENT_SPEED moves a forced moment on by that much progress per second of the place's clock (to see it move)
    private lazy var momentSpeed: Float = env["JOURNEY_MOMENT_SPEED"].flatMap(Float.init) ?? 0
    /// Shuffles which slots get a moment on each launch (0 when JOURNEY_SEED=0, for repeatable tests).
    private lazy var seedMix: Int32 = env["JOURNEY_SEED"].flatMap(Int32.init) ?? 0
    /// JOURNEY_DATE=YYYY-MM-DD pins the calendar day (for testing seasons and itineraries)
    private lazy var forcedDate: DateComponents? = {
        guard let s = env["JOURNEY_DATE"] else { return nil }
        let f = s.split(separator: "-").compactMap { Int($0) }
        guard f.count == 3 else { return nil }
        return DateComponents(year: f[0], month: f[1], day: f[2])
    }()

    // ---- calendar --------------------------------------------------------------------------------
    /// Today's date (local), and seconds since local midnight. Everything shared between Macs (the day's
    /// itinerary, each visit's look, rare moments) is a function of these, so colleagues see the same thing.
    private(set) var year = 2026, month = 1, dayOfMonth = 1, dayOfYear = 1, weekday = 1
    private(set) var wallClock: Double = 0
    /// a seed for the whole day: the same on every Mac on the same date
    private(set) var daySeed: UInt64 = 1
    /// the local climate (set by the app from the time zone or the menu) and today's season
    var climate: Climate = .tropical { didSet { if climate != oldValue { updateSeason() } } }
    var south = false { didSet { if south != oldValue { updateSeason() } } }
    private(set) var season = Season()
    /// called when the calendar day changes (the journey rebuilds its itinerary)
    var dayChanged: [() -> Void] = []
    /// snapshots: rare moments only when forced, so test frames stay repeatable
    var quietMoments = false
    /// the main app records which rare moments were actually seen (the Sightings menu)
    var onSighting: ((String) -> Void)?
    private var seenSlots = Set<String>()
    /// the event of the day: one special moment at a set time, the same for everyone (picked by the journey)
    /// today's special moment: it comes `times` times, `gap` seconds apart, from `start`
    var featured: (key: String, start: Double, lasts: Double, gap: Double, times: Int)?

    init() {
        if let c = env["JOURNEY_CLIMATE"].flatMap(Climate.init(rawValue:)) { climate = c } else {
            let g = Climate.guess(zone: TimeZone.current.identifier)
            climate = g.0; south = g.south
        }
        updateLight()
        updateCalendar(force: true)
    }

    func step(dt: Float) {
        time += dt
        updateLight()
        updateCalendar(force: false)
        updatePresence(dt: dt)
        travelK += ((travelling ? 1 : 0) - travelK) * min(1, dt * 0.7)
    }

    private func updateCalendar(force: Bool) {
        var c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond, .weekday], from: Date())
        if let f = forcedDate { c.year = f.year; c.month = f.month; c.day = f.day }
        var secs = Double(c.hour ?? 0) * 3600 + Double(c.minute ?? 0) * 60 + Double(c.second ?? 0) + Double(c.nanosecond ?? 0) / 1e9
        if let h = forcedHour { secs = Double(h) * 3600 + Double(time) }
        wallClock = secs
        let y = c.year ?? 2026, m = c.month ?? 1, d = c.day ?? 1
        if !force && y == year && m == month && d == dayOfMonth { return }
        year = y; month = m; dayOfMonth = d
        let date = Calendar.current.date(from: DateComponents(year: y, month: m, day: d)) ?? Date()
        dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 1
        weekday = Calendar.current.component(.weekday, from: date)   // 1 = Sunday … 7 = Saturday
        var h = UInt64(y * 10000 + m * 100 + d) &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(UInt32(bitPattern: seedMix))
        h ^= h >> 31; h = h &* 0xBF58_476D_1CE4_E5B9; h ^= h >> 29
        daySeed = h
        seenSlots.removeAll()
        updateSeason()
        if !force { dayChanged.forEach { $0() } }
    }

    private func updateSeason() {
        season = Season.of(day: dayOfYear, month: month, dayOfMonth: dayOfMonth, climate: climate, south: south)
    }

    /// deterministic 0…1 for the day and a key
    func dayRandom(_ key: Int) -> Float {
        hash3i(Int32(truncatingIfNeeded: Int64(bitPattern: daySeed)), Int32(truncatingIfNeeded: Int64(bitPattern: daySeed >> 32)), Int32(key))
    }

    /// Call when the screen wakes or the session is unlocked: Claude looks up and says hi.
    func cameBack() {
        greetClock = 0
        doze = 0
        greetKind = (weekday == 2 && hour < 12 && greetedDay != dayOfYear) ? 2 : 0
        greetedDay = dayOfYear
    }
    /// JOURNEY_GREET_KIND pins the kind of welcome (testing)
    var testGreetKind: Int? { env["JOURNEY_GREET_KIND"].flatMap(Int.init) }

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
        if away { awayPeak = max(awayPeak, idleSeconds) }
        if wasAway && !away {
            greetClock = 0
            let h = hour
            if awayPeak > 3 * 3600 { greetKind = 3 }
            else if weekday == 2 && h < 12 && greetedDay != dayOfYear { greetKind = 2 }
            else if h > 12.3 && h < 15.5 && awayPeak > 20 * 60 { greetKind = 1 }
            else { greetKind = 0 }
            greetedDay = dayOfYear
            awayPeak = 0
        }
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
    ///
    /// Moments run on the wall clock and the day's seed (not the place's own clock), so every Mac shows the
    /// same fox at the same minute. Each moment has a rarity (see `Moments`) that stretches how often it comes.
    func moment(_ key: String, t: Float, every: Float, lasts: Float, chance: Float = 0.6, salt: Int32 = 0) -> Float? {
        if let f = forcedMoment { return f == key ? (forcedMomentP + momentSpeed * t).truncatingRemainder(dividingBy: 1) : nil }
        if quietMoments { return nil }
        let T = wallClock
        if let fe = featured, fe.key == key {
            for k in 0..<fe.times {
                let p = (T - fe.start - Double(k) * fe.gap) / fe.lasts
                if p >= 0 && p <= 1 { return seen(key, slot: -1 - k, p: Float(p)) }
            }
        }
        let rarity = Moments.rarity(key)
        if rarity == .legendary { return nil }        // only ever the event of the day
        let ev = Double(every * rarity.stretch)
        let slot = (T / ev).rounded(.down)
        let s = Int32(truncatingIfNeeded: Int(slot)) &+ Int32(truncatingIfNeeded: Int64(bitPattern: daySeed)) &* 7919
        if hash2i(s, 7000 + salt) > chance { return nil }
        let start = slot * ev + Double(hash2i(s, 7100 + salt)) * max(0, ev - Double(lasts))
        let p = Float((T - start) / Double(lasts))
        return p >= 0 && p <= 1 ? seen(key, slot: Int(slot), p: p) : nil
    }

    /// Notes a sighting once per occurrence, when it is halfway through and the journey is resting here.
    private func seen(_ key: String, slot: Int, p: Float) -> Float {
        if let cb = onSighting, !travelling, p > 0.35 {
            let id = "\(key)#\(slot)"
            if !seenSlots.contains(id) { seenSlots.insert(id); cb(key) }
        }
        return p
    }
}

/// Which screen is being drawn. Secondary screens look further around the same world: `screens`
/// is the offset of this screen from the main one in screen widths/heights (right/up positive).
/// Cam.setup reads it, so every place gets the extended view for free, limited by `yawLimit`.
enum CamView {
    static var screensX: Float = 0
    static var screensY: Float = 0
    static var yawLimit: Float = 1.2
    /// This frame's sub-pixel camera offset in clip space (temporal anti-aliasing; zero when off). Cam.setup
    /// shifts the whole picture by it, so each frame samples a slightly different spot inside every pixel.
    static var jitter = V2(0, 0)
}
