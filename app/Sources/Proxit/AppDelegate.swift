import AppKit
import Combine
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private var window: NSWindow!
    private var statusItem: NSStatusItem!
    private var model: AppModel!
    private var cancellables: Set<AnyCancellable> = []
    var initialSection: Section?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model = AppModel()
        if let initialSection {
            model.section = initialSection
        }
        buildMenu()
        buildWindow()
        buildStatusItem()

        model.$snapshot
            .combineLatest(model.$connected)
            .receive(on: RunLoop.main)
            .sink { [weak self] snapshot, connected in
                self?.updateStatusItem(snapshot, connected: connected)
            }
            .store(in: &cancellables)

        showWindow()
    }

    private func buildWindow() {
        let hosting = NSHostingView(rootView: RootView(model: model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1100, height: 736),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Proxit"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.hidesOnDeactivate = false
        window.backgroundColor = .clear
        window.isOpaque = false
        window.minSize = NSSize(width: 940, height: 640)
        window.contentView = hosting
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("ProxitMainWindow")
        window.isReleasedWhenClosed = false
        self.window = window
    }

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu(title: "Proxit")
        appMenu.addItem(withTitle: "About Proxit", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        let hide = appMenu.addItem(withTitle: "Hide Proxit", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        hide.target = NSApp
        let hideOthers = appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        hideOthers.target = NSApp
        let showAll = appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        showAll.target = NSApp
        appMenu.addItem(.separator())
        let quit = appMenu.addItem(withTitle: "Quit Proxit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        quit.target = NSApp
        appItem.submenu = appMenu

        let editItem = NSMenuItem()
        main.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: Selector(("cut:")), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: Selector(("copy:")), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: Selector(("paste:")), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: Selector(("selectAll:")), keyEquivalent: "a")
        editItem.submenu = editMenu

        let windowItem = NSMenuItem()
        main.addItem(windowItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windowMenu.addItem(.separator())
        windowMenu.addItem(withTitle: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        windowItem.submenu = windowMenu

        NSApp.mainMenu = main
        NSApp.windowsMenu = windowMenu
    }

    private func buildStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            let image = NSImage(systemSymbolName: "shield.lefthalf.filled", accessibilityDescription: "Proxit")
            image?.isTemplate = true
            button.image = image
            button.imagePosition = .imageLeading
            button.font = .systemFont(ofSize: 12, weight: .medium)
        }
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(NSMenuItem(title: "Proxit", action: nil, keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Turn routing on", action: #selector(toggleRouting), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Open Proxit…", action: #selector(openWindow), keyEquivalent: "o"))
        menu.addItem(NSMenuItem(title: "Rules…", action: #selector(showRules), keyEquivalent: ""))
        menu.addItem(NSMenuItem(title: "Activity…", action: #selector(showActivity), keyEquivalent: ""))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Proxit", action: #selector(quit), keyEquivalent: "q"))
        for item in menu.items where item.action != nil {
            item.target = self
        }
        item.menu = menu
        statusItem = item
    }

    private func updateStatusItem(_ snapshot: Snapshot, connected: Bool) {
        guard let button = statusItem?.button else { return }
        let symbol = snapshot.enabled ? "shield.lefthalf.filled" : "shield.slash"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: snapshot.enabled ? "Proxit is on" : "Proxit is off")
        image?.isTemplate = true
        button.image = image
        button.appearsDisabled = !connected
        button.contentTintColor = snapshot.enabled ? NSColor.systemGreen : NSColor.secondaryLabelColor
        button.toolTip = snapshot.enabled ? "Proxit is on" : "Proxit is off"
        statusItem.menu?.item(at: 0)?.title = snapshot.enabled ? "Proxit · Routing on" : "Proxit · Routing off"
        statusItem.menu?.item(at: 2)?.title = snapshot.enabled ? "Turn routing off" : "Turn routing on"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        updateStatusItem(model.snapshot, connected: model.connected)
    }

    @objc private func toggleRouting() {
        model.setEnabled(!model.snapshot.enabled)
    }

    @objc private func openWindow() {
        showWindow()
    }

    @objc private func showRules() {
        model.section = .rules
        showWindow()
    }

    @objc private func showActivity() {
        model.section = .activity
        showWindow()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func showWindow() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        model?.reload()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showWindow()
        return true
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        sender.orderOut(nil)
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        window?.close()
    }
}
