import AppKit
import SwiftUI

@main
enum SilicaApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = ApplicationDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate {
    private let monitor = Monitor()
    private var window: NSWindow?
    private var pauseItem: NSMenuItem?
    private var observation: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenus()
        let content = NSHostingView(rootView: Dashboard(monitor: monitor))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1180, height: 745),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = "Silica"
        window.isReleasedWhenClosed = false
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = NSColor(red: 0.04, green: 0.06, blue: 0.09, alpha: 1)
        window.contentView = content
        window.minSize = NSSize(width: 940, height: 610)
        window.center()
        window.setFrameAutosaveName("SilicaMainWindow")
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        monitor.start()
        observation = monitor.$paused.sink { [weak self] paused in
            self?.pauseItem?.title = paused ? "Resume Monitoring" : "Pause Monitoring"
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        window?.deminiaturize(nil)
        window?.makeKeyAndOrderFront(nil)
        return true
    }

    @objc private func selectPage(_ sender: NSMenuItem) {
        guard Page.allCases.indices.contains(sender.tag) else { return }
        monitor.page = Page.allCases[sender.tag]
    }
    @objc private func pauseSampling(_ sender: Any?) { monitor.togglePause() }

    private func installMenus() {
        let menu = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            let child = NSMenu(title: title)
            item.submenu = child
            menu.addItem(item)
            return child
        }
        let appMenu = submenu("Silica")
        appMenu.addItem(withTitle: "About Silica", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Silica", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Silica", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editMenu = submenu("Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let view = submenu("View")
        for (index, page) in Page.allCases.enumerated() {
            let item = view.addItem(withTitle: page.rawValue, action: #selector(selectPage(_:)), keyEquivalent: String(index + 1))
            item.target = self
            item.tag = index
        }
        view.addItem(.separator())
        let pause = view.addItem(withTitle: "Pause Monitoring", action: #selector(pauseSampling(_:)), keyEquivalent: ".")
        pause.target = self
        pauseItem = pause
        let windows = submenu("Window")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windows.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        NSApp.windowsMenu = windows
        NSApp.mainMenu = menu
    }
}
