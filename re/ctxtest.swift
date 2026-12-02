// Offline render test for the extension's remote CAContext.
//   ctxtest serve <png> <commit:0|1>   creates the context on a background queue (like an XPC reply thread), prints its id, stays alive
//   ctxtest host <id> <out.png>        shows that context in a window via CALayerHost (as WallpaperAgent does) and captures it
import AppKit
import QuartzCore
import ImageIO

let args = CommandLine.arguments
func makeContext(png: String, commit: Bool) -> (NSObject, UInt32)? {
    if commit { CATransaction.begin() }
    guard let cls = NSClassFromString("CAContext") as? NSObject.Type,
          let ctx = cls.perform(NSSelectorFromString("remoteContextWithOptions:"), with: [String: Any]())?.takeUnretainedValue() as? NSObject
    else { return nil }
    let layer = CALayer()
    layer.bounds = CGRect(x: 0, y: 0, width: 3840, height: 2160)
    layer.position = CGPoint(x: 1920, y: 1080)
    layer.contentsGravity = .resizeAspectFill
    layer.backgroundColor = CGColor(red: 0.02, green: 0.03, blue: 0.05, alpha: 1)
    if let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: png) as CFURL, nil), let img = CGImageSourceCreateImageAtIndex(src, 0, nil) { layer.contents = img }
    ctx.setValue(layer, forKey: "layer")
    if commit { CATransaction.commit(); CATransaction.flush() }
    return (ctx, (ctx.value(forKey: "contextId") as? NSNumber)?.uint32Value ?? 0)
}

if args[1] == "serve" {
    var keep: NSObject?
    DispatchQueue.global().async {
        if let (c, id) = makeContext(png: args[2], commit: args[3] == "1") { keep = c; print(id); fflush(stdout) }
    }
    RunLoop.main.run(until: Date(timeIntervalSinceNow: 30)); _ = keep
} else {
    let app = NSApplication.shared; app.setActivationPolicy(.accessory)
    let w = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 960, height: 540), styleMask: [.titled], backing: .buffered, defer: false)
    let v = NSView(frame: w.contentLayoutRect); v.wantsLayer = true; w.contentView = v
    v.layer!.backgroundColor = CGColor(red: 1, green: 0, blue: 1, alpha: 1)   // magenta = nothing hosted
    let host = (NSClassFromString("CALayerHost") as! CALayer.Type).init()
    host.setValue(NSNumber(value: UInt32(args[2])!), forKey: "contextId")
    host.frame = v.bounds
    host.sublayerTransform = CATransform3DMakeScale(0.25, 0.25, 1)   // 3840x2160 -> 960x540
    host.anchorPoint = .zero; host.position = .zero
    v.layer!.addSublayer(host)
    w.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
        let t = Process(); t.launchPath = "/usr/sbin/screencapture"; t.arguments = ["-x", "-o", "-l", "\(w.windowNumber)", args[3]]; t.launch(); t.waitUntilExit()
        exit(0)
    }
    app.run()
}
