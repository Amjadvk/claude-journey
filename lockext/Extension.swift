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
    let liveKey: String?
    /// `liveKey` set: a CAMetalLayer over the still runs the live Claude Journey engine (LiveRenderer).
    init?(liveKey: String? = nil) {
        self.liveKey = liveKey
        guard let cls = NSClassFromString("CAContext") as? NSObject.Type,
              let made = cls.perform(NSSelectorFromString("remoteContextWithOptions:"), with: [String: Any]())?.takeUnretainedValue() as? NSObject
        else { log.error("CAContext unavailable"); return nil }
        // XPC replies run on background threads with no run loop, so Core Animation never commits the layer by itself.
        // Without this explicit commit + flush the host shows an empty context (black lock screen, live test 2).
        CATransaction.begin()
        defer { CATransaction.commit(); CATransaction.flush() }
        let layer = CALayer()
        layer.bounds = CGRect(x: 0, y: 0, width: 3840, height: 2160)
        layer.position = CGPoint(x: 1920, y: 1080)
        layer.contentsGravity = .resizeAspectFill
        layer.backgroundColor = CGColor(red: 0.02, green: 0.03, blue: 0.05, alpha: 1)
        if let url = Bundle.main.url(forResource: "still", withExtension: "png"),
           let src = CGImageSourceCreateWithURL(url as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            layer.contents = img
        } else { log.error("still.png missing from the extension bundle") }
        if let liveKey, let dev = LiveRenderer.shared.device {
            let metal = CAMetalLayer()
            metal.device = dev
            metal.pixelFormat = .bgra8Unorm_srgb
            metal.framebufferOnly = true
            metal.isOpaque = true
            metal.frame = layer.bounds
            metal.drawableSize = CGSize(width: 3840, height: 2160)
            metal.opacity = 0            // revealed by the first live frame; the still shows until then
            layer.addSublayer(metal)
            LiveRenderer.shared.attach(metal, key: liveKey)
        }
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

// Signatures copied exactly from Apple's WallpaperExtensionKit.WallpaperExtensionXPCProtocol (re/protoenc.m prints them).
// NSXPC drops the whole connection when a reply block's shape doesn't match, so every reply type below matters.
typealias ErrReply = (NSError?) -> Void
@objc protocol ClaudeWallpaperXPC {
    @objc(acquireWithId:request:reply:) func acquire(id: NSObject, request: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(snapshotWithId:reply:) func snapshot(id: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(updateWithId:request:reply:) func update(id: NSObject, request: NSObject, reply: @escaping ErrReply)
    @objc(invalidateWithId:reply:) func invalidate(id: NSObject, reply: @escaping ErrReply)
    @objc(selectedChoicesDidChangeFor:reply:) func selectedChoicesDidChange(for ids: NSObject, reply: @escaping ErrReply)
    @objc(provideSettingsViewModelsWithContentTypes:reply:) func provideSettingsViewModels(types: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(addChoiceRequestWithChoiceRequest:onBehalfOfProcess:reply:) func addChoiceRequest(_ r: NSObject, onBehalfOf: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(removeChoiceRequestWithChoiceRequest:reply:) func removeChoiceRequest(_ r: NSObject, reply: @escaping ErrReply)
    @objc(canSkipShuffledContentWithId:reply:) func canSkipShuffled(id: NSObject, reply: @escaping (Bool, NSError?) -> Void)
    @objc(skipShuffledContentWithId:reply:) func skipShuffled(id: NSObject, reply: @escaping ErrReply)
    @objc(isChoiceDownloadedWith:reply:) func isChoiceDownloaded(_ id: NSObject, reply: @escaping (NSNumber?, NSError?) -> Void)
    @objc(handleNotificationWithNamed:reply:) func handleNotification(named: NSString, reply: @escaping ErrReply)
    @objc(handleDebugRequestFor:reply:) func handleDebugRequest(for r: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(migrateSelectedChoiceFor:reply:) func migrateSelectedChoice(for v: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void)
    @objc(migrateFrom:to:reply:) func migrate(from: NSObject, to: NSObject, reply: @escaping ErrReply)
    @objc(cancelDownloadFor:reply:) func cancelDownload(for c: NSObject, reply: @escaping ErrReply)
    @objc(pauseDownloadFor:reply:) func pauseDownload(for c: NSObject, reply: @escaping ErrReply)
    @objc(resumeDownloadFor:reply:) func resumeDownload(for c: NSObject, reply: @escaping ErrReply)
    @objc(removeDownloadFor:reply:) func removeDownload(for c: NSObject, reply: @escaping ErrReply)
    @objc(downloadWithChoiceID:reply:) func download(choiceID: NSObject, reply: @escaping ErrReply) -> Progress
    @objc(invokeContextMenuActionWithMenuItemID:groupItemID:reply:) func invokeContextMenuAction(menuItemID: NSString, groupItemID: NSString, reply: @escaping ErrReply)
}

/// The wallpaper instance's UUID inside a WallpaperIDXPC (the object itself is new on every call).
private func wallpaperKey(_ id: NSObject) -> String {
    if let data = try? NSKeyedArchiver.archivedData(withRootObject: id, requiringSecureCoding: true),
       let pl = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
       let objs = pl["$objects"] as? [Any],
       let uuid = objs.compactMap({ $0 as? String }).first(where: { UUID(uuidString: $0) != nil }) { return uuid }
    return String(describing: id)
}
private let contextLock = NSLock()
/// Research aid: the plain values inside one of Apple's XPC objects (e.g. presentationMode / activityState of an update).
private func dumpValues(_ o: NSObject) -> String {
    guard let data = try? NSKeyedArchiver.archivedData(withRootObject: o, requiringSecureCoding: true),
          let pl = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
          let objs = pl["$objects"] as? [Any] else { return "?" }
    return objs.compactMap { x -> String? in
        if let d = x as? [String: Any] { return d.filter { !$0.key.hasPrefix("$") }.map { "\($0.key)=\(type(of: $0.value) == NSNumber.self || $0.value is String ? "\($0.value)" : "#")" }.sorted().joined(separator: ",") }
        if x is NSNumber || x is String { return "\(x)" }
        return nil
    }.filter { !$0.isEmpty && $0 != "$null" }.joined(separator: " | ")
}

final class ClaudeWallpaperHandler: NSObject, ClaudeWallpaperXPC {
    private func note(_ what: String, _ args: NSObject...) {
        log.notice("call \(what, privacy: .public) args=\(args.map { String(describing: type(of: $0)) }.joined(separator: ","), privacy: .public)")
    }
    func acquire(id: NSObject, request: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) {
        let key = wallpaperKey(id)
        note("acquire \(key)", id, request)
        log.notice("  creation values: \(String(dumpValues(request).prefix(1500)), privacy: .public)")
        contextLock.lock()
        if stillContexts[key] == nil { stillContexts[key] = StillContext(liveKey: key) }
        let ctx = stillContexts[key]
        contextLock.unlock()
        guard let ctx, ctx.contextID != 0,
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
    func update(id: NSObject, request: NSObject, reply: @escaping ErrReply) {
        note("update \(wallpaperKey(id))", id, request)
        log.notice("  update values: \(dumpValues(request), privacy: .public)")
        reply(nil)
    }
    func invalidate(id: NSObject, reply: @escaping ErrReply) {
        let key = wallpaperKey(id)
        note("invalidate \(key)", id)
        contextLock.lock(); let gone = stillContexts.removeValue(forKey: key); contextLock.unlock()
        if gone?.liveKey != nil { LiveRenderer.shared.detach(key: key) }
        reply(nil)
    }
    func selectedChoicesDidChange(for ids: NSObject, reply: @escaping ErrReply) { note("selectedChoicesDidChange", ids); reply(nil) }
    func provideSettingsViewModels(types: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("provideSettingsViewModels", types); reply(nil, NSError(domain: "ClaudeJourney", code: 1, userInfo: [NSLocalizedDescriptionKey: "no settings yet"])) }
    func addChoiceRequest(_ r: NSObject, onBehalfOf: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("addChoiceRequest", r, onBehalfOf); reply(nil, NSError(domain: "ClaudeJourney", code: 4, userInfo: [NSLocalizedDescriptionKey: "not supported"])) }
    func removeChoiceRequest(_ r: NSObject, reply: @escaping ErrReply) { note("removeChoiceRequest", r); reply(nil) }
    func canSkipShuffled(id: NSObject, reply: @escaping (Bool, NSError?) -> Void) { note("canSkipShuffled", id); reply(false, nil) }
    func skipShuffled(id: NSObject, reply: @escaping ErrReply) { note("skipShuffled", id); reply(nil) }
    func isChoiceDownloaded(_ id: NSObject, reply: @escaping (NSNumber?, NSError?) -> Void) { note("isChoiceDownloaded", id); reply(NSNumber(value: true), nil) }
    func handleNotification(named: NSString, reply: @escaping ErrReply) { note("handleNotification \(named)"); reply(nil) }
    func handleDebugRequest(for r: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("handleDebugRequest", r); reply(nil, NSError(domain: "ClaudeJourney", code: 4, userInfo: [NSLocalizedDescriptionKey: "not supported"])) }
    func migrateSelectedChoice(for v: NSObject, reply: @escaping (AnyObject?, NSError?) -> Void) { note("migrateSelectedChoice", v); reply(v, nil) }
    func migrate(from: NSObject, to: NSObject, reply: @escaping ErrReply) { note("migrate", from, to); reply(nil) }
    func cancelDownload(for c: NSObject, reply: @escaping ErrReply) { note("cancelDownload", c); reply(nil) }
    func pauseDownload(for c: NSObject, reply: @escaping ErrReply) { note("pauseDownload", c); reply(nil) }
    func resumeDownload(for c: NSObject, reply: @escaping ErrReply) { note("resumeDownload", c); reply(nil) }
    func removeDownload(for c: NSObject, reply: @escaping ErrReply) { note("removeDownload", c); reply(nil) }
    func download(choiceID: NSObject, reply: @escaping ErrReply) -> Progress {
        note("download", choiceID); let p = Progress(totalUnitCount: 1); p.completedUnitCount = 1; reply(nil); return p
    }
    func invokeContextMenuAction(menuItemID: NSString, groupItemID: NSString, reply: @escaping ErrReply) { note("invokeContextMenuAction"); reply(nil) }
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
                     "WallpaperMigrationVersionXPC", "AuditTokenXPC", "WallpaperCreationRequestXPC",
                     "WallpaperDebugRequestXPC", "WallpaperDebugResponseXPC"]
        let classes = NSSet(array: names.compactMap { NSClassFromString($0) }) as! Set<AnyHashable>
        log.notice("resolved \(classes.count) of \(names.count) private classes")
        // (selector, argument indices that carry Apple's private classes, whether reply arg 0 does too).
        // Never set classes on NSString / Bool / NSNumber slots: that would reject (or crash on) normal values.
        typealias P = ClaudeWallpaperXPC
        let sels: [(Selector, [Int], Bool)] = [
            (#selector(P.acquire(id:request:reply:)), [0, 1], true),
            (#selector(P.snapshot(id:reply:)), [0], true),
            (#selector(P.update(id:request:reply:)), [0, 1], false),
            (#selector(P.invalidate(id:reply:)), [0], false),
            (#selector(P.selectedChoicesDidChange(for:reply:)), [0], false),
            (#selector(P.provideSettingsViewModels(types:reply:)), [0], true),
            (#selector(P.addChoiceRequest(_:onBehalfOf:reply:)), [0, 1], true),
            (#selector(P.removeChoiceRequest(_:reply:)), [0], false),
            (#selector(P.canSkipShuffled(id:reply:)), [0], false),
            (#selector(P.skipShuffled(id:reply:)), [0], false),
            (#selector(P.isChoiceDownloaded(_:reply:)), [0], false),
            (#selector(P.handleNotification(named:reply:)), [], false),
            (#selector(P.handleDebugRequest(for:reply:)), [0], true),
            (#selector(P.migrateSelectedChoice(for:reply:)), [0], true),
            (#selector(P.migrate(from:to:reply:)), [0, 1], false),
            (#selector(P.cancelDownload(for:reply:)), [0], false),
            (#selector(P.pauseDownload(for:reply:)), [0], false),
            (#selector(P.resumeDownload(for:reply:)), [0], false),
            (#selector(P.removeDownload(for:reply:)), [0], false),
            (#selector(P.download(choiceID:reply:)), [0], false),
            (#selector(P.invokeContextMenuAction(menuItemID:groupItemID:reply:)), [], false),
        ]
        for (sel, argIdx, replyPrivate) in sels {
            for arg in argIdx { iface.setClasses(classes, for: sel, argumentIndex: arg, ofReply: false) }
            if replyPrivate { iface.setClasses(classes, for: sel, argumentIndex: 0, ofReply: true) }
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
