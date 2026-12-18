import AppKit

/// A tiny transparent panel that sits exactly over one clickable object (a present).
/// Everything else on the desktop stays click-through; only this rectangle takes clicks.
final class ClickTargetPanel: NSPanel {
    var onClick: (() -> Void)?

    init(frame: CGRect) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.floating.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        let v = ClickView(frame: CGRect(origin: .zero, size: frame.size))
        v.autoresizingMask = [.width, .height]
        v.onClick = { [weak self] in self?.onClick?() }
        contentView = v
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private final class ClickView: NSView {
        var onClick: (() -> Void)?
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { onClick?() }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.cursorUpdate, .activeAlways, .inVisibleRect], owner: self))
        }
        override func cursorUpdate(with event: NSEvent) { NSCursor.pointingHand.set() }
        // Fully transparent windows don't receive clicks; draw an almost invisible fill.
        override func draw(_ dirtyRect: NSRect) {
            NSColor(white: 1, alpha: 0.002).setFill()
            dirtyRect.fill()
        }
    }
}
