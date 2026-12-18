import AppKit
import CoreGraphics
import HearthlightCore

/// Reads on-screen window frames via CGWindowList. Frames only: no titles, no contents,
/// so no Screen Recording permission is involved. Nothing leaves the process.
final class WindowTracker {
    /// Our own overlay windows must never count as surfaces. (Our Settings window does, like any other.)
    var excludedWindowNumbers: Set<Int> = []
    private(set) var lastSnapshot: [WindowSnapshot] = []
    private(set) var lastRefresh: CFTimeInterval = 0

    /// Snapshot of normal app windows, front to back, in global Cocoa coordinates.
    func refresh(now: CFTimeInterval) -> [WindowSnapshot] {
        lastRefresh = now
        guard let primary = NSScreen.screens.first,
              let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return lastSnapshot }
        let primaryHeight = primary.frame.height
        // A full-screen app fills its display, except on displays with a camera housing (notch),
        // where it stops just below the housing.
        let fullScreenFrames = NSScreen.screens.flatMap { s -> [CGRect] in
            var below = s.frame
            below.size.height -= s.safeAreaInsets.top
            return s.safeAreaInsets.top > 0 ? [s.frame, below] : [s.frame]
        }
        var out: [WindowSnapshot] = []
        out.reserveCapacity(16)
        for w in info {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = w[kCGWindowNumber as String] as? UInt32, !excludedWindowNumbers.contains(Int(id)),
                  let boundsDict = w[kCGWindowBounds as String] as? NSDictionary,
                  let b = CGRect(dictionaryRepresentation: boundsDict)
            else { continue }
            if let alpha = w[kCGWindowAlpha as String] as? Double, alpha < 0.05 { continue }
            guard b.width >= 120, b.height >= 60 else { continue }
            // CG uses a top-left origin on the primary display; convert to Cocoa (bottom-left).
            let cocoa = CGRect(x: b.minX, y: primaryHeight - b.maxY, width: b.width, height: b.height)
            // Full-screen windows have no top edge worth snowing on.
            if fullScreenFrames.contains(where: { f in
                abs(f.minX - cocoa.minX) < 2 && abs(f.minY - cocoa.minY) < 2 && abs(f.width - cocoa.width) < 2 && abs(f.height - cocoa.height) < 2
            }) { continue }
            out.append(WindowSnapshot(id: id, frame: Box(x: Float(cocoa.minX), y: Float(cocoa.minY),
                                                         width: Float(cocoa.width), height: Float(cocoa.height))))
        }
        lastSnapshot = out
        return out
    }
}

/// Finds the Dock shelf using the Accessibility API. Only used if the user has granted
/// Accessibility access (optional; explained in Settings → Privacy).
final class DockLocator {
    private(set) var dockFrame: CGRect?   // Cocoa global coordinates
    private var lastCheck: CFTimeInterval = 0

    var isTrusted: Bool { AXIsProcessTrusted() }

    func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Re-reads the Dock frame at most every `interval` seconds.
    func update(now: CFTimeInterval, interval: CFTimeInterval = 2) {
        guard now - lastCheck >= interval else { return }
        lastCheck = now
        guard isTrusted,
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first,
              let primary = NSScreen.screens.first
        else { dockFrame = nil; return }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        var children: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXChildrenAttribute as CFString, &children) == .success,
              let list = (children as? [AXUIElement])?.first(where: { role(of: $0) == kAXListRole as String })
        else { dockFrame = nil; return }
        var posRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(list, kAXPositionAttribute as CFString, &posRef) == .success,
              AXUIElementCopyAttributeValue(list, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let posVal = posRef, let sizeVal = sizeRef
        else { dockFrame = nil; return }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posVal as! AXValue, .cgPoint, &pos)
        AXValueGetValue(sizeVal as! AXValue, .cgSize, &size)
        let r = CGRect(x: pos.x, y: primary.frame.height - pos.y - size.height, width: size.width, height: size.height)
        // Only a bottom Dock that is actually showing has a top shelf for snow.
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(r) }),
              size.width > size.height,
              screen.visibleFrame.minY > screen.frame.minY + 4,
              r.minY <= screen.frame.minY + 4
        else { dockFrame = nil; return }
        dockFrame = r
    }

    private func role(of el: AXUIElement) -> String? {
        var v: CFTypeRef?
        AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &v)
        return v as? String
    }
}
