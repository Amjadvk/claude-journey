// Clawper — the rare moments, how rare each one is, and the little log of which ones you have seen.
import Foundation

enum Rarity: Int, Comparable {
    case common, uncommon, rare, legendary
    static func < (a: Rarity, b: Rarity) -> Bool { a.rawValue < b.rawValue }
    /// how much longer the wait between chances is than the place asks for
    var stretch: Float { switch self { case .common: 1; case .uncommon: 2.2; case .rare: 6; case .legendary: 1 } }
    var label: String { switch self { case .common: "Common"; case .uncommon: "Uncommon"; case .rare: "Rare"; case .legendary: "Legendary" } }
}

enum Moments {
    struct Info { let key: String; let name: String; let place: Int; let rarity: Rarity; let night: Bool?; var lasts: Double = 30 }
    /// place = index in the journey (see Place);
    /// night: true = only after dark, false = only by day, nil = any time
    /// Still being built: not picked, not listed.
    private static let notYet: Set<String> = []
    static let all: [Info] = every.filter { !notYet.contains($0.key) }
    private static let every: [Info] = [
        Info(key: "meadow.birds", name: "Birds over the meadow", place: Place.meadow, rarity: .common, night: false, lasts: 40),
        Info(key: "meadow.fox", name: "The fox in the tall grass", place: Place.meadow, rarity: .uncommon, night: nil, lasts: 24),
        Info(key: "meadow.fireflies", name: "Fireflies on Clawper's head", place: Place.meadow, rarity: .uncommon, night: true, lasts: 36),
        Info(key: "meadow.meteors", name: "A meteor shower", place: Place.meadow, rarity: .legendary, night: true, lasts: 70),
        Info(key: "space.comet", name: "A comet", place: Place.space, rarity: .rare, night: nil, lasts: 28),
        Info(key: "space.transit", name: "A moon crossing the planet", place: Place.space, rarity: .uncommon, night: nil, lasts: 40),
        Info(key: "deep.tap", name: "A fish tapping the glass", place: Place.deep, rarity: .common, night: nil, lasts: 16),
        Info(key: "deep.angler", name: "The anglerfish", place: Place.deep, rarity: .uncommon, night: nil, lasts: 26),
        Info(key: "rain.lightning", name: "Lightning over the city", place: Place.rain, rarity: .common, night: nil, lasts: 10),
        Info(key: "rain.cat", name: "The cat on the roof", place: Place.rain, rarity: .uncommon, night: nil, lasts: 24),
        Info(key: "rain.powercut", name: "The lights going out", place: Place.rain, rarity: .rare, night: true, lasts: 22),
        Info(key: "aurora.meteor", name: "A shooting star over the lake", place: Place.aurora, rarity: .common, night: nil, lasts: 7),
        Info(key: "aurora.surge", name: "The aurora flaring up", place: Place.aurora, rarity: .uncommon, night: nil, lasts: 26),
        Info(key: "aurora.corona", name: "A red aurora corona", place: Place.aurora, rarity: .legendary, night: nil, lasts: 70),
        Info(key: "newyear.midnight", name: "The New Year over the lake", place: Place.aurora, rarity: .legendary, night: true, lasts: 88),
        Info(key: "clouds.birds", name: "Geese below the peaks", place: Place.clouds, rarity: .common, night: false, lasts: 34),
        Info(key: "clouds.balloon", name: "Balloons over the valley", place: Place.clouds, rarity: .uncommon, night: nil, lasts: 110),
        Info(key: "clouds.whale", name: "The sky whale", place: Place.clouds, rarity: .rare, night: nil, lasts: 60),
        Info(key: "pond.frog", name: "A frog off its leaf", place: Place.pond, rarity: .common, night: nil, lasts: 12),
        Info(key: "pond.leap", name: "A koi leaping", place: Place.pond, rarity: .uncommon, night: nil, lasts: 8),
        Info(key: "pond.kingfisher", name: "The kingfisher", place: Place.pond, rarity: .rare, night: false, lasts: 22),
        Info(key: "shore.crab", name: "A crab trailing light", place: Place.shore, rarity: .common, night: nil, lasts: 24),
        Info(key: "shore.turtle", name: "A turtle coming ashore", place: Place.shore, rarity: .uncommon, night: true, lasts: 60),
        Info(key: "shore.dolphins", name: "Dolphins drawn in light", place: Place.shore, rarity: .rare, night: true, lasts: 24),
        Info(key: "paper.plane", name: "A paper plane", place: Place.paper, rarity: .common, night: nil, lasts: 14),
        Info(key: "paper.whale", name: "The paper whale", place: Place.paper, rarity: .uncommon, night: nil, lasts: 40),
        Info(key: "clock.ladybird", name: "A ladybird on the gears", place: Place.clock, rarity: .uncommon, night: nil, lasts: 40),
        Info(key: "clock.chime", name: "The chime", place: Place.clock, rarity: .common, night: nil, lasts: 12),
        Info(key: "field.egret", name: "An egret comes by", place: Place.field, rarity: .common, night: false, lasts: 40),
        Info(key: "field.frog", name: "A frog on the bonnet", place: Place.field, rarity: .common, night: nil, lasts: 12),
        Info(key: "field.buffalo", name: "The water buffalo", place: Place.field, rarity: .uncommon, night: false, lasts: 70),
        Info(key: "field.lamp", name: "The old lamp coming on", place: Place.field, rarity: .legendary, night: true, lasts: 26),
    ]
    /// the ones with a day of their own: never the special moment of any other
    static let dated: Set<String> = ["newyear.midnight"]
    /// What happens between the mascot and your windows (Perch.swift): anywhere, whenever you give it the chance.
    static let desk: [Info] = [
        Info(key: "desk.peek", name: "Clawper looking over a window", place: -1, rarity: .common, night: nil),
        Info(key: "desk.stroke", name: "Clawper being stroked", place: -1, rarity: .common, night: nil),
        Info(key: "desk.ride", name: "Clawper riding a window", place: -1, rarity: .uncommon, night: nil),
        Info(key: "desk.fall", name: "Clawper falling off a window", place: -1, rarity: .uncommon, night: nil),
        Info(key: "desk.nap", name: "Clawper asleep on a window", place: -1, rarity: .rare, night: nil),
    ]
    static func info(_ key: String) -> Info? { all.first { $0.key == key } }
    static func rarity(_ key: String) -> Rarity { info(key)?.rarity ?? .common }
}

/// The sightings log (main app only: it lives in the app's own defaults).
final class Sightings {
    private let defaults: UserDefaults
    private let key = "sightings"
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    struct Entry { var count: Int; var last: Date }
    var entries: [String: Entry] {
        var out: [String: Entry] = [:]
        let raw = defaults.dictionary(forKey: key) as? [String: [Double]] ?? [:]
        for (k, v) in raw where v.count == 2 { out[k] = Entry(count: Int(v[0]), last: Date(timeIntervalSince1970: v[1])) }
        return out
    }
    func record(_ moment: String) {
        var raw = defaults.dictionary(forKey: key) as? [String: [Double]] ?? [:]
        let n = (raw[moment]?.first ?? 0) + 1
        raw[moment] = [n, Date().timeIntervalSince1970]
        defaults.set(raw, forKey: key)
    }
}
