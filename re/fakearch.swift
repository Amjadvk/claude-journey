// Offline research: make a REAL Apple *XPC object by archiving a fake class that writes the same key/fields.
import Foundation
// usage: fakearch <RealClassName> <key> <payload>   payload: ints:1,0 | rc:<UInt32> | str:<text>
struct RC: Codable { var remoteContextID: UInt32 }
final class Fake: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    static var key = "", kind = "", arg = ""
    override init() { super.init() }
    required init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) {
        let c = coder as! NSKeyedArchiver
        switch Fake.kind {
        case "ints": try! c.encodeEncodable(Set(Fake.arg.split(separator: ",").compactMap { Int($0) }), forKey: Fake.key)
        case "rc":   try! c.encodeEncodable(RC(remoteContextID: UInt32(Fake.arg)!), forKey: Fake.key)
        case "u32":  try! c.encodeEncodable(UInt32(Fake.arg)!, forKey: Fake.key)
        case "str":  try! c.encodeEncodable(Fake.arg, forKey: Fake.key)
        default: fatalError("kind")
        }
    }
}
let a = CommandLine.arguments
guard a.count == 4 else { print("usage"); exit(2) }
dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_NOW)
guard let real = NSClassFromString(a[1]) else { print("no such class"); exit(2) }
Fake.key = a[2]
let parts = a[3].split(separator: ":", maxSplits: 1).map(String.init); Fake.kind = parts[0]; Fake.arg = parts[1]
let ar = NSKeyedArchiver(requiringSecureCoding: true)
ar.setClassName(a[1], for: Fake.self)
ar.encode(Fake(), forKey: NSKeyedArchiveRootObjectKey); ar.finishEncoding()
let data = ar.encodedData
do {
    let obj = try NSKeyedUnarchiver.unarchivedObject(ofClasses: [real], from: data)
    print("DECODED ->", obj.map { String(describing: type(of: $0)) } ?? "nil")
    // re-archive the real object to compare the format
    let back = try NSKeyedArchiver.archivedData(withRootObject: obj as Any, requiringSecureCoding: true)
    let pl = try PropertyListSerialization.propertyList(from: back, options: [], format: nil) as! [String: Any]
    print("re-archived $objects:", String(describing: pl["$objects"]!).replacingOccurrences(of: "\n", with: " ").prefix(500))
} catch { print("DECODE FAILED:", error.localizedDescription.prefix(300)) }
