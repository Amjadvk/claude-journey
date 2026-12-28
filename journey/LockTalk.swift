// What the lock screen has to know from the app: its settings, and the place somebody chose. The lock screen is a program of its
// own, shut in a sandbox, and can't read them. It asks with a message that goes through the whole Mac, and the app answers with one.
import Foundation

struct LockTalk: Codable, Equatable {
    var pace = 15 * 60.0
    /// "auto" (from the time zone) or a Climate raw value
    var climate = "auto"
    var followClock = true
    /// the place chosen from the menu, and until when (seconds since midnight); nil: the day's route
    var place: Int?, until: Double?

    static let ask = Notification.Name("local.claude.journey.lock.ask"), tell = Notification.Name("local.claude.journey.lock.tell")

    var text: String { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "" }
    init() {}
    /// nil: not something the app can have said
    init?(text: String) {
        guard let t = try? JSONDecoder().decode(LockTalk.self, from: Data(text.utf8)), (20...86400).contains(t.pace),
              t.place.map({ (0..<Place.count).contains($0) }) ?? true, t.until.map({ $0.isFinite }) ?? true else { return nil }
        self = t
    }

    /// Makes an engine show what the desktop shows. It goes straight there: nobody has seen it yet.
    func apply(to e: Engine) {
        let g = Climate.guess(zone: TimeZone.current.identifier)
        e.world.climate = Climate(rawValue: climate) ?? g.0
        e.world.south = g.south
        e.world.followClock = followClock
        e.journey.stay = pace; e.journey.travel = LockTalk.travel(pace: pace)
        e.followItinerary()
        if let place, let until, e.world.wallClock < until { e.journey.stay(at: place, until: until) }
    }
    static func travel(pace: Double) -> Double { pace < 120 ? 40 : 75 }
}
