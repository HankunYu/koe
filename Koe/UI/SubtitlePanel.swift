import AppKit
import SwiftUI

final class SubtitlePanel: NSPanel {
    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 100),
            styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )

        level = .floating
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]

        // Position at bottom center of main screen
        if let screen = NSScreen.main {
            let screenFrame = screen.visibleFrame
            let x = screenFrame.midX - frame.width / 2
            let y = screenFrame.origin.y + 80
            setFrameOrigin(NSPoint(x: x, y: y))
        }
    }

    func setSubtitleContent(_ view: some View) {
        contentView = NSHostingView(rootView: view)
    }

    /// Temporarily enable mouse events for dragging
    func enableInteraction() {
        ignoresMouseEvents = false
        isMovableByWindowBackground = true
    }

    func disableInteraction() {
        ignoresMouseEvents = true
        isMovableByWindowBackground = false
    }
}
