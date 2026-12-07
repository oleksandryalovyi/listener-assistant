import AppKit
import Combine
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var panel: FloatingPanel?
    private var statusItem: NSStatusItem?
    private var toggleItem: NSMenuItem?
    private var settings: AppSettings!
    private var model: AppModel!
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        settings = AppSettings()
        model = AppModel(settings: settings)
        installMenu()

        let panel = FloatingPanel(rootView: ContentView(model: model, settings: settings))
        self.panel = panel
        installStatusItem()
        settings.$hideFromScreenShare
            .sink { [weak self] hidden in
                self?.panel?.setHiddenFromScreenCapture(hidden)
                self?.statusItem?.button?.window?.sharingType = hidden ? .none : .readOnly
            }
            .store(in: &cancellables)
        panel.bringToFront()
    }

    // Закриття вікна не завершує програму — вона лишається в рядку меню.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        panel?.bringToFront()
        return true
    }

    // MARK: - Іконка в рядку меню

    private func installStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "ear", accessibilityDescription: "Listener Helper")
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(withTitle: "Показати вікно", action: #selector(showPanel), keyEquivalent: "").target = self
        let toggle = NSMenuItem(title: "Старт", action: #selector(toggleListening), keyEquivalent: "")
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Вийти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        toggleItem = toggle
        statusItem = item
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        toggleItem?.title = model.isRunning ? "Стоп" : "Старт"
    }

    @objc private func showPanel() { panel?.bringToFront() }
    @objc private func toggleListening() { model.toggle() }

    func applicationWillTerminate(_ notification: Notification) {
        if model.isRunning { model.stop() }
    }

    /// Програма без іконки в Dock, але меню потрібне, щоб працювали ⌘C/⌘V/⌘Q.
    private func installMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Вийти", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowItem.submenu = windowMenu
        main.addItem(windowItem)

        NSApp.mainMenu = main
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
