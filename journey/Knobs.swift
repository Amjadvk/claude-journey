// Clawper — switches for testing, read once from the environment (JOURNEY_HOUR=18.5, JOURNEY_VISIT=5 …). The contact
// sheets (Shots.swift) set the same ones between pictures. Nothing here is used in normal running.
import Foundation

struct Knobs {
    private var v: [String: String]
    init(_ env: [String: String]) { v = env }
    subscript(_ k: String) -> String? {
        get { v["JOURNEY_" + k] }
        set { v["JOURNEY_" + k] = newValue }
    }
    func float(_ k: String) -> Float? { self[k].flatMap(Float.init) }
    func double(_ k: String) -> Double? { self[k].flatMap(Double.init) }
    func int(_ k: String) -> Int? { self[k].flatMap(Int.init) }
    func has(_ k: String) -> Bool { self[k] != nil }

    // looked at every frame, so kept ready
    private(set) var activity: Activity?
    private(set) var skip = ""
    mutating func settle() {
        activity = int("ACTIVITY").flatMap(Activity.init(rawValue:))
        skip = self["SKIP"] ?? ""
    }
}

var knobs: Knobs = { var k = Knobs(ProcessInfo.processInfo.environment); k.settle(); return k }()
