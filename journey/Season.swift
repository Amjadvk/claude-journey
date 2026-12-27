// Clawper — the calendar: which day it is, the local climate, and what that season looks like.
// The climate comes from the Mac's time zone (offline, no location permission): Asia/Kolkata gives a
// tropical monsoon year (Kerala: green and misty in December, no snow, no autumn), Europe/London four
// temperate seasons, and so on. The southern hemisphere has its seasons flipped. The menu can override it.
import Foundation

enum Climate: String, CaseIterable {
    case tropical      // monsoon year: hot dry spring, long rains, green cool winter (Kerala)
    case subtropical   // mild: no snow, blossoms in spring, dry hot summer
    case temperate     // four seasons, snow some winter days
    case cold          // long snowy winters
    case none          // seasons switched off: the original look all year

    var label: String {
        switch self {
        case .tropical: "Tropical Monsoon (like Kerala)"
        case .subtropical: "Mild, No Snow"
        case .temperate: "Four Seasons"
        case .cold: "Cold, Snowy Winters"
        case .none: "Off"
        }
    }

    /// Latitude of the time zone's main city, from the system's zone table.
    static func latitude(of zone: String) -> Double? {
        guard let text = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) else { return nil }
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: "\t")
            guard f.count >= 3, f[2] == zone else { continue }
            // coordinates look like +2232+08822 or +513030-0000731: latitude is the first signed group
            let c = Array(f[1])
            var end = 1
            while end < c.count && c[end] != "+" && c[end] != "-" { end += 1 }
            let digits = String(c[1..<end])
            guard digits.count >= 4, let deg = Double(digits.prefix(2)), let min = Double(digits.dropFirst(2).prefix(2)) else { return nil }
            return (c[0] == "-" ? -1 : 1) * (deg + min / 60)
        }
        return nil
    }

    /// Where on Earth (degrees north and east), as far as the time zone tells: the stars are drawn for this place.
    static func position(of zone: String) -> (lat: Double, lon: Double) {
        if zone == "Asia/Kolkata" || zone == "Asia/Calcutta" { return (15, 77) }      // the zone's city is at the far edge of the country
        let away = Double(TimeZone(identifier: zone)?.secondsFromGMT() ?? 0) / 240
        guard let text = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) else { return (30, away) }
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let f = line.split(separator: "\t")
            guard f.count >= 3, f[2] == zone, let cut = f[1].dropFirst().lastIndex(where: { $0 == "+" || $0 == "-" }) else { continue }
            func degrees(_ s: Substring, _ n: Int) -> Double {
                let d = s.dropFirst(), v = (Double(d.prefix(n)) ?? 0) + (Double(d.dropFirst(n).prefix(2)) ?? 0) / 60
                return s.first == "-" ? -v : v
            }
            return (degrees(f[1][..<cut], 2), degrees(f[1][cut...], 3))
        }
        return (30, away)
    }

    /// The climate guessed from a time zone, and whether its seasons are flipped (southern hemisphere).
    static func guess(zone: String) -> (Climate, south: Bool) {
        guard let lat = latitude(of: zone) else { return (.temperate, false) }
        let a = abs(lat)
        let c: Climate = a < 23.5 ? .tropical : (a < 35 ? .subtropical : (a < 58 ? .temperate : .cold))
        return (c, lat < 0)
    }
}

/// What the season looks like on one day. Every value is 0…1; places read only what suits them.
struct Season {
    var name = "—"
    var lush: Float = 0.5        // fresh green grass
    var dry: Float = 0.2         // golden, sun-dried grass
    var snow: Float = 0          // snow lying on the ground (only when it is cold enough)
    var bare: Float = 0          // leafless, wintry
    var rain: Float = 0.2        // how likely a visit is wet (drizzle in the meadow, heavier on the window)
    var mist: Float = 0          // extra low mist
    var haze: Float = 0          // hot, hazy air
    var blossom: Float = 0       // flowers in the grass
    var blossomCol = V3(1, 1, 1) // their colour (linear)
    var leaves: Float = 0        // autumn leaves drifting down
    var petals: Float = 0        // blossom petals drifting down
    var snowfall: Float = 0      // chance a visit has snow falling
    var lanterns: Float = 0      // paper star lanterns (Christmas in Kerala)

    /// The season for a day of the year (1…366) in a climate.
    static func of(day d: Int, month: Int, dayOfMonth: Int, climate: Climate, south: Bool) -> Season {
        var s = Season()
        if climate == .none { s.name = "Off"; return s }
        // the southern hemisphere: temperate seasons six months apart
        let dd = south && climate != .tropical ? ((d + 182 - 1) % 365) + 1 : d
        func bump(_ centre: Float, _ width: Float) -> Float {
            var x = abs(Float(dd) - centre)
            x = min(x, 365 - x)
            return max(0, 1 - x / width)
        }
        func k(_ x: Float) -> Float { x * x * (3 - 2 * x) }
        switch climate {
        case .tropical:
            // Kerala: Dec–Feb pleasant and green with misty mornings; Mar–May hot, hazy and drying, the golden
            // kanikonna (laburnum) in bloom around Vishu in mid-April; Jun–Sep the south-west monsoon;
            // Oct–Nov the north-east monsoon's evening storms.
            let monsoon = k(bump(205, 75))           // peaks late July
            let retreat = k(bump(305, 40))           // Oct–Nov
            let summer = k(bump(105, 60))            // peaks mid-April
            let winter = k(bump(15, 55))             // Dec–Feb
            s.lush = min(1, 0.55 + 0.45 * monsoon + 0.35 * retreat + 0.2 * winter - 0.25 * summer)
            s.dry = 0.55 * summer + 0.1 * winter
            s.rain = min(0.95, 0.12 + 0.8 * monsoon + 0.45 * retreat + 0.18 * k(bump(140, 18)))
            s.mist = 0.55 * monsoon + 0.35 * winter + 0.2 * retreat
            s.haze = 0.6 * summer
            s.blossom = k(bump(104, 22))             // kanikonna around Vishu (14 April)
            s.blossomCol = V3(1.0, 0.86, 0.10)   // kanikonna: lemon gold
            s.petals = 0.7 * s.blossom
            // star lanterns from mid-December to New Year's Day
            if (month == 12 && dayOfMonth >= 12) || (month == 1 && dayOfMonth == 1) { s.lanterns = 1 }
            s.name = monsoon > 0.45 ? "Monsoon" : retreat > 0.45 ? "Northeast Monsoon" : summer > 0.45 ? "Summer" : "Cool Season"
        case .subtropical:
            let spring = k(bump(85, 50)), summer = k(bump(190, 70)), autumn = k(bump(300, 45)), winter = k(bump(15, 55))
            s.lush = 0.35 + 0.5 * spring + 0.2 * winter
            s.dry = 0.6 * summer + 0.3 * autumn
            s.rain = 0.1 + 0.3 * winter + 0.15 * spring
            s.mist = 0.3 * winter
            s.haze = 0.5 * summer
            s.blossom = k(bump(80, 25)); s.blossomCol = V3(1.0, 0.55, 0.62)
            s.petals = s.blossom * 0.8
            s.leaves = 0.35 * autumn
            s.name = spring > 0.45 ? "Spring" : summer > 0.45 ? "Summer" : autumn > 0.45 ? "Autumn" : "Winter"
        case .temperate, .cold:
            let cold: Float = climate == .cold ? 1 : 0
            let spring = k(bump(110, 50)), summer = k(bump(200, 55)), autumn = k(bump(295, 45))
            let winter = k(bump(20, climate == .cold ? 95 : 65))
            s.lush = 0.25 + 0.6 * spring + 0.45 * summer
            s.dry = 0.35 * summer * k(bump(225, 30)) + 0.6 * autumn + 0.3 * winter
            s.bare = winter
            s.snow = winter * (0.55 + 0.45 * cold)
            s.snowfall = winter * (0.35 + 0.3 * cold)
            s.rain = 0.25 + 0.2 * autumn + 0.1 * spring
            s.mist = 0.4 * autumn + 0.3 * winter
            s.blossom = k(bump(118, 24)); s.blossomCol = V3(1.0, 0.62, 0.72)
            s.petals = s.blossom
            s.leaves = autumn
            s.name = winter > 0.45 ? "Winter" : spring > 0.45 ? "Spring" : summer > 0.45 ? "Summer" : "Autumn"
        case .none: break
        }
        return s
    }
}

/// One visit to a place: a seed that every place turns into its own variations (camera, weather, what
/// the mascot is up to). The same visit looks the same on every Mac, so colleagues see the same thing.
struct Visit {
    var seed: UInt64 = 0
    /// which visit of the day this is (0 for tests)
    var leg = 0
    /// weather drawn for this visit from the season: 0 dry … 1 wet
    var wet: Float = 0
    /// snow falling this visit
    var snowing = false
    /// when we get there and when we leave again (seconds since midnight; nil in tests: the visit starts with its first frame)
    var starts: Double?, ends: Double?
    /// deterministic 0…1 for a given key
    func r(_ key: Int) -> Float {
        hash3i(Int32(truncatingIfNeeded: Int64(bitPattern: seed)), Int32(truncatingIfNeeded: Int64(bitPattern: seed >> 32)), Int32(key))
    }
    /// pick one of n options for a key
    func pick(_ key: Int, _ n: Int) -> Int { min(n - 1, Int(r(key) * Float(n))) }
}
