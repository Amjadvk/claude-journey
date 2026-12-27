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
    /// Seconds since launch, wound back from time to time (Engine.step).
    var time: Float { Float(seconds) }
    private var seconds = 0.0
    func windBack(_ by: Double) { if seconds > by { seconds -= by } }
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

    // ---- in front of the wallpaper --------------------------------------------------------------
    /// the pointer and the windows on the desktop
    let desk = Desk()
    /// how the mascot falls in the place on screen, and whether it leaves its seat there (see Stop)
    var gravity: Float = 1, perches = true
    /// the mascot's visits to your windows
    private(set) lazy var perch = Perch(world: self)

    // ---- test overrides (see Knobs) ---------------------------------------------------------------
    private var forcedHour: Float?, forcedDoze: Float?, forcedGreet: Float?
    /// JOURNEY_MOMENT=<key> forces that moment on, at progress JOURNEY_MOMENT_P (default 0.5).
    private var forcedMoment: String?, forcedMomentP: Float = 0.5
    /// JOURNEY_MOMENT_SPEED moves a forced moment on by that much progress per second of the place's clock (to see it move)
    private var momentSpeed: Float = 0
    /// Shuffles which slots get a moment on each launch (0 when JOURNEY_SEED=0, for repeatable tests).
    private var seedMix: Int32 = 0
    /// JOURNEY_DATE=YYYY-MM-DD pins the calendar day (for testing seasons and itineraries)
    private var forcedDate: DateComponents?
    /// Takes up the test switches (at launch, and between the pictures of a contact sheet).
    func readKnobs() {
        forcedHour = knobs.float("HOUR"); forcedDoze = knobs.float("DOZE"); forcedGreet = knobs.float("GREET")
        forcedMoment = knobs["MOMENT"]; forcedMomentP = knobs.float("MOMENT_P") ?? 0.5
        momentSpeed = knobs.float("MOMENT_SPEED") ?? 0
        seedMix = knobs.int("SEED").map { Int32(truncatingIfNeeded: $0) } ?? 0
        testGreetKind = knobs.int("GREET_KIND")
        partySeen = knobs.int("NEWYEAR_SEEN"); encore = nil; hatDay = 0
        let f = (knobs["DATE"] ?? "").split(separator: "-").compactMap { Int($0) }
        forcedDate = f.count == 3 ? DateComponents(year: f[0], month: f[1], day: f[2]) : nil
        if let c = knobs["CLIMATE"].flatMap(Climate.init(rawValue:)) { climate = c }
        updateLight()
        updateCalendar(force: true)
    }

    // ---- calendar --------------------------------------------------------------------------------
    /// Today's date (local), and seconds since local midnight. Everything shared between Macs (the day's
    /// itinerary, each visit's look, rare moments) is a function of these, so colleagues see the same thing.
    private(set) var year = 2026, month = 1, dayOfMonth = 1, dayOfYear = 1, weekday = 1
    private(set) var wallClock: Double = 0
    /// tonight's real moon: 0 new … 0.25 first quarter … 0.5 full … 1 new again
    var moon: Float { Float((moonAtMidnight + wallClock / (29.530588853 * 86400)).truncatingRemainder(dividingBy: 1)) }
    private var moonAtMidnight = 0.0
    /// Seconds from the midnight between the years, below 0 before it: only on 31 December and 1 January (and not with the seasons off).
    /// It runs as evenly as the pictures do, not as the clock is read.
    private(set) var newYear: Double?
    /// 0…1 while the great fireworks are up: nobody sleeps through them
    private(set) var celebrating: Float = 0
    private func updateNewYear(dt: Double) {
        let clock: Double? = climate == .none ? nil : month == 12 && dayOfMonth == 31 ? wallClock - 86400 : month == 1 && dayOfMonth == 1 ? wallClock : nil
        if let c = clock {
            let on = newYear.map { $0 + dt } ?? c, off = c - on
            newYear = abs(off) > 0.3 ? c : on + off * min(1, dt * 0.5)
        } else { newYear = nil }
        if let f = knobs.double("NEWYEAR") { newYear = f }        // testing: this second of it (JOURNEY_NEWYEAR=0 is midnight)
        if !dressed || dark || ((knobs.has("NEWYEAR") || forcedDate != nil) && !knobs.has("UNDRESSED")) { dress() }      // (UNDRESSED: as on the real day)
        if let e = encore, !dark {
            encore = e + dt
            if e > 40 { sawParty() }
            if e > 118 { encore = nil }                           // (the smoke has gone, and a while after)
        }
        if let f = knobs.double("ENCORE") { encore = f }          // testing: this second of the late show
        celebrating = max(newYear.map { smooth(-14, -11, Float($0)) * (1 - smooth(80, 88, Float($0))) } ?? 0,
                          encore.map { smooth(-5, -2.2, Float($0)) * (1 - smooth(80, 88, Float($0))) } ?? 0)
    }

    // ---- the New Year once more, for whoever was away at midnight (Engine.lateShow brings them to the lake) ----
    /// The last New Year whose great fireworks were seen on this Mac. The app keeps it; nil: nobody counts (lock screen, test pictures).
    var partySeen: Int?
    var onParty: ((Int) -> Void)?
    /// how much of the desktop is free of windows, on the screen where that is most
    var inView = 1.0
    /// Seconds from the first rocket's burst in the late show, which has no countdown. It stands still while nobody can see it.
    private(set) var encore: Double?
    /// what the great fireworks go by: midnight itself, or the late show
    var showTime: Double? { encore ?? newYear }
    private var hatDay = 0
    /// Until the end of 7 January the great fireworks are still to come if they were not seen (from ten past twelve, when the real ones are over).
    var owesParty: Bool {
        guard let s = partySeen, climate != .none, month == 1, dayOfMonth <= 7, dayOfMonth > 1 || wallClock > 600 else { return false }
        return s < year
    }
    func startEncore() { if encore == nil { encore = -5 } }
    /// somebody sent the journey on: that will do
    func endEncore() { encore = nil; sawParty() }
    private func sawParty() {
        guard let s = partySeen, s < year else { return }
        partySeen = year; hatDay = dayOfYear; onParty?(year)
        if JourneyView.logging || knobs.has("UNDRESSED") { FileHandle.standardError.write("New Year \(year): seen\n".data(using: .utf8)!) }
    }

    /// It wears its paper hat from six in the evening of 31 December until the end of New Year's Day, and for the late show and the rest of
    /// that day. Put on and taken off where nobody sees it.
    private(set) var partyHat = false
    private var dressed = false
    func dress() { dressed = true
        let on = newYear.map { $0 >= -6 * 3600 } ?? false || owesParty || encore != nil || (hatDay == dayOfYear && climate != .none)
        if on != partyHat, knobs.has("UNDRESSED") { print("hat \(on ? "on" : "off") at \(Int(wallClock) / 3600):\(Int(wallClock) / 60 % 60):\(Int(wallClock) % 60)") }
        partyHat = on
    }
    /// The great fireworks were on screen: into the log, once.
    func sawMidnight() {
        guard !dark, let t = showTime, t > 3, t < 60 else { return }
        if encore == nil, t > 20, idleSeconds < 600, inView > 0.1 { sawParty() }          // (a Mac left on by itself has not seen it)
        guard !seenSlots.contains("newyear"), let cb = onSighting else { return }
        seenSlots.insert("newyear"); cb("newyear.midnight")
    }
    /// where on Earth the sky is drawn for (degrees north and east, from the time zone)
    private(set) var latitude = 30.0, longitude = 0.0
    /// this moment (or the day and hour a test asks for)
    var now: Date { midnight.addingTimeInterval(wallClock) }
    private var midnight = Date()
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
        if knobs["CLIMATE"].flatMap(Climate.init(rawValue:)) == nil {
            let g = Climate.guess(zone: TimeZone.current.identifier)
            climate = g.0; south = g.south
        }
        readKnobs()
    }

    func step(dt: Float) {
        seconds += Double(dt)
        updateLight()
        updateCalendar(force: false)
        updateNewYear(dt: Double(dt))
        updatePresence(dt: dt)
        travelK += ((travelling ? 1 : 0) - travelK) * min(1, dt * 0.7)
        desk.step(dt: dt)
        perch.step(dt: dt)
    }

    private func updateCalendar(force: Bool) {
        var c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second, .nanosecond, .weekday], from: Date())
        if let f = forcedDate { c.year = f.year; c.month = f.month; c.day = f.day }
        var secs = Double(c.hour ?? 0) * 3600 + Double(c.minute ?? 0) * 60 + Double(c.second ?? 0) + Double(c.nanosecond ?? 0) / 1e9
        if let h = forcedHour { secs = Double(h) * 3600 + Double(time) }
        // (a test that starts shortly before midnight goes on into the next day, as it really does)
        if forcedDate != nil, secs >= 86400, let d = Calendar.current.date(from: DateComponents(year: c.year, month: c.month, day: c.day, hour: 12)) {
            let n = Calendar.current.dateComponents([.year, .month, .day], from: d.addingTimeInterval(86400))
            c.year = n.year; c.month = n.month; c.day = n.day; secs -= 86400
        }
        wallClock = secs
        let y = c.year ?? 2026, m = c.month ?? 1, d = c.day ?? 1
        if !force && y == year && m == month && d == dayOfMonth { return }
        year = y; month = m; dayOfMonth = d
        let date = Calendar.current.date(from: DateComponents(year: y, month: m, day: d)) ?? Date()
        midnight = date
        (latitude, longitude) = Climate.position(of: knobs["ZONE"] ?? TimeZone.current.identifier)
        dayOfYear = Calendar.current.ordinality(of: .day, in: .year, for: date) ?? 1
        weekday = Calendar.current.component(.weekday, from: date)   // 1 = Sunday … 7 = Saturday
        moonAtMidnight = (date.timeIntervalSince1970 - 947_182_440) / (29.530588853 * 86400)      // counted from the new moon of 6 January 2000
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

    /// The screens sleep or are locked, or woke a moment ago: what goes by the clock may jump to where it should be.
    var dark = false
    /// Call when the screen wakes or the session is unlocked: Claude looks up and says hi.
    func cameBack() {
        greetClock = 0
        doze = 0
        greetKind = (weekday == 2 && hour < 12 && greetedDay != dayOfYear) ? 2 : 0
        greetedDay = dayOfYear
    }
    /// JOURNEY_GREET_KIND pins the kind of welcome (testing)
    private(set) var testGreetKind: Int?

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
    /// the main screen is being drawn: the one whose windows and pointer count (Desk, Perch)
    static var primary = true
    /// The view leans a little after the pointer, turning about a point `pivot` metres ahead (where the mascot is): what
    /// is nearer slides one way, what is further the other, so the screen looks into the place rather than at a picture.
    static var lean = V2(0, 0)
    static var pivot: Float = 0
    /// the first camera a place set up for the picture being made: its own (later ones are for mirrors and shadows)
    static var main: Cam?
    static func leaned(_ eye: V3, _ target: V3, up: V3 = V3(0, 1, 0)) -> (eye: V3, target: V3) {
        guard pivot > 0, lean != V2(0, 0) else { return (eye, target) }
        let f = simd_normalize(target - eye)
        let r = simd_normalize(simd_cross(f, up)), u = simd_cross(r, f)
        return (eye + (r * (lean.x * 0.015) + u * (lean.y * 0.009)) * pivot, eye + f * pivot)
    }
}
