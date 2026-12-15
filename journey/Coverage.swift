import Cocoa

/// How much of each wallpaper window is actually visible, judged from the other apps' windows on
/// screen. Samples a coarse grid (cheap: one window-list call for all screens).
enum DesktopCoverage {
    static func visibleFractions(of windows: [NSWindow]) -> [Double] {
        guard !windows.isEmpty,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return windows.map { _ in 1 } }
        let me = Int(getpid())
        // windows of other apps that sit over the desktop: normal and floating levels (not the menu bar,
        // the Dock or overlays such as notifications), not see-through, and bigger than a small widget
        var rects: [CGRect] = []
        for w in list {
            let layer = w[kCGWindowLayer as String] as? Int ?? 0
            guard layer >= 0, layer < 20,
                  (w[kCGWindowOwnerPID as String] as? Int) != me,
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.3,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b), r.width * r.height > 40_000
            else { continue }
            rects.append(r)
        }
        // window bounds use top-left origin on the main screen; NSWindow frames use bottom-left
        let mainH = NSScreen.screens.first?.frame.height ?? 0
        return windows.map { win in
            let f = win.frame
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
