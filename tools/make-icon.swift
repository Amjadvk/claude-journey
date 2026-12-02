// Makes assets/AppIcon.icns from a rendered frame: crops a square around the mascot and fits it into the
// standard macOS icon shape (rounded square on a 1024 canvas with a soft shadow).
// usage: swift tools/make-icon.swift <frame.png> <cropX> <cropY> <cropSize> <out.iconset>
// The Clawper icon (3.1.0): the mascot alone on teal, from the studio scene (journey/Studio.swift):
//   JOURNEY_SEED=0 JOURNEY_STUDIO="0.10 0.78 0.70" ClaudeJourney --snapshot 7 -1 3 teal.png 2048 2048 high
//   swift tools/make-icon.swift teal.png 0 0 2048 AppIcon.iconset && iconutil -c icns AppIcon.iconset -o assets/AppIcon.icns
// Other colours tried: yellow "1.0 0.80 0.15", blue "0.13 0.45 0.95", violet "0.62 0.42 0.98".
import AppKit
let a = CommandLine.arguments
let src = NSImage(contentsOfFile: a[1])!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let crop = src.cropping(to: CGRect(x: Double(a[2])!, y: Double(a[3])!, width: Double(a[4])!, height: Double(a[4])!))!
let outDir = a[5]
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)
func render(_ px: Int) -> Data {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / 1024
    let r = CGRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let path = CGPath(roundedRect: r, cornerWidth: 185 * s, cornerHeight: 185 * s, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10 * s), blur: 24 * s, color: CGColor(gray: 0, alpha: 0.35))
    ctx.addPath(path); ctx.setFillColor(CGColor(gray: 0.1, alpha: 1)); ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(path); ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(crop, in: r)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! render(px).write(to: URL(fileURLWithPath: "\(outDir)/icon_\(name).png"))
}
