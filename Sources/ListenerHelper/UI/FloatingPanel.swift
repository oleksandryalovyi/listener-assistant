import AppKit
import SwiftUI

/// Плаваюче вікно поверх усіх програм.
/// `sharingType = .none` просить macOS не віддавати вміст вікна програмам запису/демонстрації екрана.
final class FloatingPanel: NSPanel {
    init<Content: View>(rootView: Content) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        title = "Listener Helper"
        titlebarAppearsTransparent = true
        isFloatingPanel = true
        level = .floating
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        isReleasedWhenClosed = false
        minSize = NSSize(width: 340, height: 360)
        contentView = NSHostingView(rootView: rootView)
        setFrameUsingName("ListenerHelperPanel")
        setFrameAutosaveName("ListenerHelperPanel")
        ensureOnScreen()
    }

    /// Якщо вікно опинилось поза екранами (наприклад, після відключення монітора) — ставимо по центру головного.
    func ensureOnScreen() {
        let titleBar = NSPoint(x: frame.midX, y: frame.maxY - 14)
        let visible = NSScreen.screens.contains { $0.visibleFrame.contains(titleBar) }
        guard !visible, let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let size = NSSize(width: min(frame.width, area.width), height: min(frame.height, area.height))
        setFrame(NSRect(x: area.maxX - size.width - 20, y: area.maxY - size.height - 20,
                        width: size.width, height: size.height), display: true)
    }

    func bringToFront() {
        ensureOnScreen()
        NSApp.activate(ignoringOtherApps: true)
        makeKeyAndOrderFront(nil)
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    func setHiddenFromScreenCapture(_ hidden: Bool) {
        sharingType = hidden ? .none : .readOnly
    }
}
