import Cocoa

/// How much of each wallpaper window is actually visible, judged from the other apps' windows on
/// screen. Samples a coarse grid.
enum DesktopCoverage {
    /// A window of another app over the desktop: its number and place, from the top left of the main screen, in points.
    struct Seen { let id: UInt32; let rect: CGRect; let pid: Int }

    /// Everything that stands in front of the wallpaper, front to back: normal and floating windows of other apps (not
    /// the menu bar, the Dock or overlays such as notifications), not see-through, and bigger than a small widget.
    /// Listing every window takes a few milliseconds, enough to make a frame late: call it off the main thread.
    static func windows() -> [Seen]? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let me = Int(getpid())
        return list.compactMap { w in
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer >= 0, layer < 20,
                  (w[kCGWindowOwnerPID as String] as? Int) != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.3,
                  let id = w[kCGWindowNumber as String] as? UInt32,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width * r.height > 40_000
            else { return nil }
            return Seen(id: id, rect: r, pid: w[kCGWindowOwnerPID as String] as? Int ?? 0)
        }
    }
    /// How much of each frame (in AppKit's coordinates) shows between those windows, 0…1.
    static func visibleFractions(frames: [CGRect], mainHeight mainH: CGFloat, behind list: [Seen]?) -> [Double] {
        guard let rects = list?.map(\.rect) else { return frames.map { _ in 1 } }
        // window bounds use top-left origin on the main screen; NSWindow frames use bottom-left
        return frames.map { f in
            let top = CGRect(x: f.minX, y: mainH - f.maxY, width: f.width, height: f.height)
            let cols = 24, rows = 14
            var seen = 0
            for j in 0..<rows {
                for i in 0..<cols {
                    let p = CGPoint(x: top.minX + (Double(i) + 0.5) / Double(cols) * top.width,
                                    y: top.minY + (Double(j) + 0.5) / Double(rows) * top.height)
                    if !rects.contains(where: { $0.contains(p) }) { seen += 1 }
                }
            }
            return Double(seen) / Double(cols * rows)
        }
    }
}
