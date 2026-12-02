// Claude Journey wallpaper extension (milestone 1: register + log).
// An ExtensionFoundation extension at the "com.apple.wallpaper" point. macOS's wallpaper agent talks to it
// over XPC; the protocol below mirrors the selectors Apple's own wallpaper extensions answer
// (taken from WallpaperExtensionKit's runtime metadata on this Mac).
import Foundation
import ExtensionFoundation
import os

private let log = Logger(subsystem: "local.claude.journey.wallpaper", category: "ext")


// ---- building REAL Apple *XPC objects: archive a fake class under the real class name, let Apple's decoder make it ----
@objc(ClaudeJourneyFakeXPC) final class FakeXPC: NSObject, NSSecureCoding {
    static var supportsSecureCoding: Bool { true }
    var encodeBody: ((NSKeyedArchiver) -> Void)?
    override init() { super.init() }
    required init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) { if let a = coder as? NSKeyedArchiver { encodeBody?(a) } }
}
private let loadPrivateFramework: Void = {
    _ = dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_NOW)
}()
private func makeXPC<T: Encodable>(_ className: String, key: String, value: T) -> AnyObject? {
    _ = loadPrivateFramework
    guard let real = NSClassFromString(className) else { log.error("makeXPC: no class \(className, privacy: .public)"); return nil }
    let fake = FakeXPC()
    fake.encodeBody = { a in try? a.encodeEncodable(value, forKey: key) }
    let ar = NSKeyedArchiver(requiringSecureCoding: true)
    ar.setClassName(className, for: FakeXPC.self)
    ar.encode(fake, forKey: NSKeyedArchiveRootObjectKey); ar.finishEncoding()
    do { return try NSKeyedUnarchiver.unarchivedObject(ofClasses: [real], from: ar.encodedData) as AnyObject? }
    catch { log.error("makeXPC \(className, privacy: .public) failed: \(error.localizedDescription, privacy: .public)"); return nil }
}

// ---- a remote render context (private CoreAnimation API) that shows our still; the wallpaper agent displays it by id ----
import QuartzCore
import ImageIO
private final class StillContext {
    let context: NSObject
    let contextID: UInt32
    init?() {
        guard let cls = NSClassFromString("CAContext") as? NSObject.Type,
              let made = cls.perform(NSSelectorFromString("remoteContextWithOptions:"), with: [String: Any]())?.takeUnretainedValue() as? NSObject
        else { log.error("CAContext unavailable"); return nil }
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 3840, height: 2160)
        layer.position = CGPoint(x: 1920, y: 1080)
        layer.contentsGravity = .resizeAspectFill
        layer.backgroundColor = CGColor(red: 0.02, green: 0.03, blue: 0.05, alpha: 1)
        if let url = Bundle.main.url(forResource: "still", withExtension: "png"),
           let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            layer.contents = img
        } else { log.error("still.png missing from the extension bundle") }
        made.setValue(layer, forKey: "layer")
        context = made
        contextID = (made.value(forKey: "contextId") as? NSNumber)?.uint32Value ?? 0
        log.notice("CAContext ready id=\(self.contextID)")
    }
}
private var stillContexts: [String: StillContext] = [:]

// ---- snapshot: the agent exports this still for the lock screen / login window ----
// WallpaperSnapshotXPC only codes itself over NSXPC (it carries an IOSurface), so it can't be built from an archive.
// Its one stored field (offset 8) is Swift's `WallpaperSnapshot` struct, whose only field is `surface: IOSurfaceRef`.
// We allocate the object without calling init (init() is a fatal error) and store a retained IOSurface there.
// Proven offline by re/snaptest.swift: Apple's own decoder recovers the full 3840x2160 surface on the other side.
import IOSurface
private func stillSurface() -> IOSurface? {
    guard let url = Bundle.main.url(forResource: "still", withExtension: "png"),
          let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { log.error("snapshot: still.png unreadable"); return nil }
    let w = img.width, h = img.height
    guard let s = IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4, .pixelFormat: 0x42475241 /* 'BGRA' */])
    else { log.error("snapshot: IOSurface create failed"); return nil }
    s.lock(options: [], seed: nil)
    defer { s.unlock(options: [], seed: nil) }
    guard let ctx = CGContext(data: s.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: s.bytesPerRow,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { log.error("snapshot: CGContext failed"); return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return s
}
private func makeSnapshotXPC(_ s: IOSurface) -> AnyObject? {
    _ = loadPrivateFramework
    guard let cls = NSClassFromString("WallpaperSnapshotXPC") else { log.error("snapshot: no WallpaperSnapshotXPC"); return nil }
    guard class_getInstanceSize(cls) == 16 else {   // layout changed in a newer macOS: refuse rather than corrupt memory
        log.error("snapshot: unexpected WallpaperSnapshotXPC size \(class_getInstanceSize(cls))"); return nil
    }
    let obj = class_createInstance(cls, 0) as AnyObject
    UnsafeMutableRawPointer(Unmanaged.passUnretained(obj).toOpaque())
        .storeBytes(of: Unmanaged.passRetained(s).toOpaque(), toByteOffset: 8, as: UnsafeMutableRawPointer.self)
    return obj
}
private var cachedSurface: IOSurface?
private func snapshotObject() -> AnyObject? {
    if cachedSurface == nil { cachedSurface = stillSurface() }
    return cachedSurface.flatMap(makeSnapshotXPC)
}

@objc protocol ClaudeWallpaperXPC {
    @objc(acquireWithId:request:reply:) func acquire(id: NSObject, request: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(snapshotWithId:reply:) func snapshot(id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(updateWithId:request:reply:) func update(id: NSObject, request: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(invalidateWithId:reply:) func invalidate(id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(selectedChoicesDidChangeFor:reply:) func selectedChoicesDidChange(for ids: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(provideSettingsViewModelsWithContentTypes:reply:) func provideSettingsViewModels(types: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(addChoiceRequestWithChoiceRequest:onBehalfOfProcess:reply:) func addChoiceRequest(_ r: NSObject, onBehalfOf: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(removeChoiceRequestWithChoiceRequest:reply:) func removeChoiceRequest(_ r: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(canSkipShuffledContentWithId:reply:) func canSkipShuffled(id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(skipShuffledContentWithId:reply:) func skipShuffled(id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(isChoiceDownloadedWith:reply:) func isChoiceDownloaded(_ id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(handleNotificationWithNamed:reply:) func handleNotification(named: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(handleDebugRequestFor:reply:) func handleDebugRequest(for r: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(migrateSelectedChoiceFor:reply:) func migrateSelectedChoice(for v: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(migrateFrom:to:reply:) func migrate(from: NSObject, to: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
}

final class ClaudeWallpaperHandler: NSObject, ClaudeWallpaperXPC {
    private func note(_ what: String, _ args: NSObject...) {
        log.notice("call \(what, privacy: .public) args=\(args.map { String(describing: type(of: $0)) }.joined(separator: ","), privacy: .public)")
        // research aid: show how the system encodes each argument it sends us
        for a in args {
            guard let data = try? NSKeyedArchiver.archivedData(withRootObject: a, requiringSecureCoding: true),
                  let pl = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
                  let objs = pl["$objects"] else { log.notice("  (could not archive \(String(describing: type(of: a)), privacy: .public))"); continue }
            let text = String(describing: objs).replacingOccurrences(of: "\n", with: " ")
            log.notice("  archived \(String(describing: type(of: a)), privacy: .public) [\(data.count) bytes]: \(String(text.prefix(1500)), privacy: .public)")
        }
    }
    func acquire(id: NSObject, request: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) {
        note("acquire", id, request)
        let key = String(describing: id)
        if stillContexts[key] == nil { stillContexts[key] = StillContext() }
        guard let ctx = stillContexts[key], ctx.contextID != 0,
              let obj = makeXPC("WallpaperRemoteContextXPC", key: "UInt32", value: ctx.contextID) else {
            reply(nil, NSError(domain: "ClaudeJourney", code: 2, userInfo: [NSLocalizedDescriptionKey: "no render context"])); return
        }
        log.notice("acquire -> replying with context \(ctx.contextID)")
        reply(obj, nil)
    }
    func snapshot(id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) {
        note("snapshot", id)
        guard let snap = snapshotObject() else {
            reply(nil, NSError(domain: "ClaudeJourney", code: 3, userInfo: [NSLocalizedDescriptionKey: "snapshot unavailable"])); return
        }
        log.notice("snapshot -> replying with \(cachedSurface?.width ?? 0)x\(cachedSurface?.height ?? 0) surface")
        reply(snap, nil)
    }
    func update(id: NSObject, request: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("update", id, request); reply(nil, nil) }
    func invalidate(id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("invalidate", id); reply(nil, nil) }
    func selectedChoicesDidChange(for ids: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("selectedChoicesDidChange", ids); reply(nil, nil) }
    func provideSettingsViewModels(types: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("provideSettingsViewModels", types); reply(nil, NSError(domain: "ClaudeJourney", code: 1, userInfo: [NSLocalizedDescriptionKey: "no settings yet"])) }
    func addChoiceRequest(_ r: NSObject, onBehalfOf: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("addChoiceRequest", r, onBehalfOf); reply(nil, nil) }
    func removeChoiceRequest(_ r: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("removeChoiceRequest", r); reply(nil, nil) }
    func canSkipShuffled(id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("canSkipShuffled", id); reply(nil, nil) }
    func skipShuffled(id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("skipShuffled", id); reply(nil, nil) }
    func isChoiceDownloaded(_ id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("isChoiceDownloaded", id); reply(nil, nil) }
    func handleNotification(named: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("handleNotification", named); reply(nil, nil) }
    func handleDebugRequest(for r: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("handleDebugRequest", r); reply(nil, nil) }
    func migrateSelectedChoice(for v: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("migrateSelectedChoice", v); reply(nil, nil) }
    func migrate(from: NSObject, to: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("migrate", from, to); reply(nil, nil) }
}

struct ClaudeWallpaperConfiguration: AppExtensionConfiguration {
    func accept(connection: NSXPCConnection) -> Bool {
        log.notice("accept(connection:) from pid \(connection.processIdentifier)")
        // Apple's data classes (WallpaperIDXPC, ...) live in a private framework; load it so they can be decoded.
        _ = dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_NOW)
        let iface = NSXPCInterface(with: ClaudeWallpaperXPC.self)
        let names = ["WallpaperIDXPC", "WallpaperUpdateRequestXPC", "WallpaperChoiceIDsXPC", "WallpaperChoiceIDXPC",
                     "WallpaperContentTypeSetXPC", "WallpaperExtensionChoiceRequestXPC", "WallpaperRemoteContextXPC",
                     "WallpaperSnapshotXPC", "WallpaperSettingsViewModelsXPC", "WallpaperChoiceRequestAdditionResultXPC",
                     "WallpaperMigrationVersionXPC", "AuditTokenXPC", "WallpaperCreationRequestXPC"]
        let classes = NSSet(array: names.compactMap { NSClassFromString($0) }) as! Set<AnyHashable>
        log.notice("resolved \(classes.count) of \(names.count) private classes")
        // (selector, number of object arguments before the reply block)
        let sels: [(Selector, Int)] = [
            (#selector(ClaudeWallpaperXPC.acquire(id:request:reply:)), 2),
            (#selector(ClaudeWallpaperXPC.snapshot(id:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.update(id:request:reply:)), 2),
            (#selector(ClaudeWallpaperXPC.invalidate(id:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.selectedChoicesDidChange(for:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.provideSettingsViewModels(types:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.addChoiceRequest(_:onBehalfOf:reply:)), 2),
            (#selector(ClaudeWallpaperXPC.removeChoiceRequest(_:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.canSkipShuffled(id:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.skipShuffled(id:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.isChoiceDownloaded(_:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.handleNotification(named:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.handleDebugRequest(for:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.migrateSelectedChoice(for:reply:)), 1),
            (#selector(ClaudeWallpaperXPC.migrate(from:to:reply:)), 2),
        ]
        for (sel, n) in sels {
            for arg in 0..<n { iface.setClasses(classes, for: sel, argumentIndex: arg, ofReply: false) }
            iface.setClasses(classes, for: sel, argumentIndex: 0, ofReply: true)
        }
        connection.exportedInterface = iface
        connection.exportedObject = ClaudeWallpaperHandler()
        connection.invalidationHandler = { log.notice("connection invalidated") }
        connection.interruptionHandler = { log.notice("connection interrupted") }
        connection.resume()
        return true
    }
}

@main
struct ClaudeWallpaperExtension: AppExtension {
    init() {
        log.notice("Claude wallpaper extension launched")
        let probe = StillContext()   // research aid: shows whether a render context can be made in this sandbox
        log.notice("launch probe: context id \(probe?.contextID ?? 0)")
        if let id = probe?.contextID, let o = makeXPC("WallpaperRemoteContextXPC", key: "UInt32", value: id) {
            log.notice("launch probe: built real \(String(describing: type(of: o)), privacy: .public)")
        }
        if let p = probe { stillContexts["probe"] = p }
        if let snap = snapshotObject() {   // research aid: proves the snapshot can be built inside the sandbox
            log.notice("launch probe: built real \(String(describing: type(of: snap)), privacy: .public) \(cachedSurface?.width ?? 0)x\(cachedSurface?.height ?? 0)")
        }
    }
    var configuration: ClaudeWallpaperConfiguration { ClaudeWallpaperConfiguration() }
}
