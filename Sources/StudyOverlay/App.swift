import AppKit
import SwiftUI

@main
@MainActor
enum StudyOverlayApp {
    static func main() {
        let app = NSApplication.shared
        let delegate = ApplicationDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class ApplicationDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let model = StudyModel()
    private var settings: NSWindow?
    private var started = false
    private var readyForLog = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        model.onOpen = { [weak self] in self?.showSettings() }
        model.onClose = { [weak self] in self?.settings?.performClose(nil) }
        model.start()
        started = true
        let first = !UserDefaults.standard.bool(forKey: "didSetup")
        if first || !model.access || !model.hasKey || !model.shortcuts.isEmpty {
            showSettings()
        }
        UserDefaults.standard.set(true, forKey: "didSetup")
        if !model.requested && !model.access {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, !self.model.access, !self.model.requested else { return }
                self.model.requestPermission()
                self.prepareLogIfReady()
            }
        }
        prepareLogIfReady()
    }

    private func prepareLogIfReady() {
        guard model.access, !readyForLog else { return }
        readyForLog = true
        model.prepareLog()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if started { showSettings() }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard started else { return }
        model.checkPermission()
        model.refreshLogin()
        prepareLogIfReady()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) {
        _ = model.saveKey()
        model.finish()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.saveKey() else { return false }
        if !readyForLog {
            readyForLog = true
            model.prepareLog()
        }
        return true
    }

    @objc private func closeSettings() {
        settings?.performClose(nil)
    }

    @objc private func showSettings() {
        if settings == nil {
            let frame = NSRect(x: 0, y: 0, width: 746, height: 562)
            let window = NSWindow(contentRect: frame,
                                  styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.title = "StudyOverlay"
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.isMovableByWindowBackground = true
            window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            window.contentView = NSHostingView(rootView: SettingsView(model: model))
            window.setContentSize(frame.size)
            window.center()
            window.delegate = self
            settings = window
        }
        model.checkPermission()
        if settings?.isMiniaturized == true { settings?.deminiaturize(nil) }
        NSApp.activate()
        settings?.makeKeyAndOrderFront(nil)
        settings?.orderFrontRegardless()
    }

    private func installMenu() {
        let menu = NSMenu()
        let app = NSMenu(title: "StudyOverlay")
        let top = NSMenuItem()
        top.submenu = app
        menu.addItem(top)
        app.addItem(withTitle: "Настройки…", action: #selector(showSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Закрыть окно", action: #selector(closeSettings), keyEquivalent: "w").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Завершить StudyOverlay", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let editing = NSMenu(title: "Правка")
        let editItem = NSMenuItem(title: "Правка", action: nil, keyEquivalent: "")
        editItem.submenu = editing
        menu.addItem(editItem)
        // Allow pasting a key in Settings. The app itself never copies or pastes answers.
        editing.addItem(withTitle: "Вставить", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editing.addItem(withTitle: "Выбрать всё", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = menu
    }
}
