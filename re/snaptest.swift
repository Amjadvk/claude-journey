// Offline proof: build a real WallpaperSnapshotXPC around an IOSurface holding still.png,
// send it over an in-process NSXPC connection, and check Apple's decoder recovers the surface.
import Foundation
import IOSurface
import CoreGraphics
import ImageIO

_ = dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_NOW)
let cls: AnyClass = NSClassFromString("WallpaperSnapshotXPC")!
print("instance size", class_getInstanceSize(cls))

func surface(from url: URL) -> IOSurface? {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let w = img.width, h = img.height
    guard let s = IOSurface(properties: [.width: w, .height: h, .bytesPerElement: 4,
                                         .pixelFormat: 0x42475241 /* 'BGRA' */]) else { return nil }
    s.lock(options: [], seed: nil)
    defer { s.unlock(options: [], seed: nil) }
    guard let ctx = CGContext(data: s.baseAddress, width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: s.bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    else { return nil }
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return s
}

func makeSnapshot(_ s: IOSurface) -> AnyObject {
    let obj: AnyObject = class_createInstance(cls, 0) as AnyObject
    let p = UnsafeMutableRawPointer(Unmanaged.passUnretained(obj).toOpaque())
    p.storeBytes(of: Unmanaged.passRetained(s).toOpaque(), toByteOffset: 8, as: UnsafeMutableRawPointer.self)
    return obj
}
func surfaceIn(_ obj: AnyObject) -> IOSurface? {
    let p = UnsafeRawPointer(Unmanaged.passUnretained(obj).toOpaque())
    guard let raw = p.load(fromByteOffset: 8, as: UnsafeRawPointer?.self) else { return nil }
    return Unmanaged<IOSurface>.fromOpaque(raw).takeUnretainedValue()
}

@objc protocol SnapSink { func take(_ o: AnyObject, reply: @escaping (AnyObject?, NSError?) -> Void) }
final class Sink: NSObject, SnapSink, NSXPCListenerDelegate {
    func take(_ o: AnyObject, reply: @escaping (AnyObject?, NSError?) -> Void) {
        let s = surfaceIn(o)
        print("receiver got", type(of: o), "surface", s.map { "\($0.width)x\($0.height) fmt=\(String(format:"%08x", $0.pixelFormat)) id=\($0.surfaceID)" } ?? "nil")
        reply(o, nil)   // echo back: exercises encode on this side + decode on the sender side too
    }
    func listener(_ l: NSXPCListener, shouldAcceptNewConnection c: NSXPCConnection) -> Bool {
        c.exportedInterface = iface(); c.exportedObject = self; c.resume(); return true
    }
}
func iface() -> NSXPCInterface {
    let i = NSXPCInterface(with: SnapSink.self)
    let set = NSSet(object: cls) as! Set<AnyHashable>
    i.setClasses(set, for: #selector(SnapSink.take(_:reply:)), argumentIndex: 0, ofReply: false)
    i.setClasses(set, for: #selector(SnapSink.take(_:reply:)), argumentIndex: 0, ofReply: true)
    return i
}

let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "../lockext/still.png"
guard let surf = surface(from: URL(fileURLWithPath: path)) else { print("no surface"); exit(1) }
print("sender surface", surf.width, "x", surf.height, "id", surf.surfaceID)
let snap = makeSnapshot(surf)
print("built", type(of: snap), "readback ok:", surfaceIn(snap) === surf)

let sink = Sink()
let listener = NSXPCListener.anonymous(); listener.delegate = sink; listener.resume()
let conn = NSXPCConnection(listenerEndpoint: listener.endpoint)
conn.remoteObjectInterface = iface(); conn.resume()
let proxy = conn.remoteObjectProxyWithErrorHandler { e in print("XPC error:", e); exit(2) } as! SnapSink
proxy.take(snap) { o, e in
    let s = o.flatMap(surfaceIn)
    print("sender got reply", o.map { "\(type(of: $0))" } ?? "nil", "surface", s.map { "\($0.width)x\($0.height)" } ?? "nil", "error", e as Any)
    if let s, let path = CommandLine.arguments.dropFirst(2).first {   // optional: dump decoded pixels to PNG
        s.lock(options: .readOnly, seed: nil)
        let ctx = CGContext(data: s.baseAddress, width: s.width, height: s.height, bitsPerComponent: 8, bytesPerRow: s.bytesPerRow,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let d = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(d, ctx.makeImage()!, nil); CGImageDestinationFinalize(d)
        s.unlock(options: .readOnly, seed: nil); print("wrote", path)
    }
    exit(s == nil ? 3 : 0)
}
RunLoop.main.run(until: Date(timeIntervalSinceNow: 10)); print("timeout"); exit(4)
