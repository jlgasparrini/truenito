import AppKit
import os
import SMNCore

let log = Logger(subsystem: "io.github.jlgasparrini.truenito", category: "app")

/// Creates the model and the two pieces of UI, and wires them together.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private lazy var statusItem = StatusItemController(model: model)
    private let satellite = SatelliteWindowController()
    private lazy var settings = SettingsWindowController(model: model)

    func applicationDidFinishLaunching(_ notification: Notification) {
        Preferences.applyAppearance()
        #if DEV_TOOLS
        Snapshots.runIfRequested()
        #else
        if MoveToApplications.offerIfNeeded() { return }   // development builds run from build/
        #endif
        NSApp.mainMenu = Self.mainMenu()
        model.onAlarm = { [unowned self] level, reaction in statusItem.startAlarm(level, reaction) }
        model.onOpenPanel = { [unowned self] in statusItem.showPopover() }
        model.onSilence = { [unowned self] in statusItem.stopAlarm() }
        model.onOpenSettings = { [unowned self] in settings.show() }
        model.onCloseSettings = { [unowned self] in settings.close() }
        model.onOpenSatellite = { [unowned self] in satellite.show(model.cities) }
        _ = statusItem
        model.start()
    }

    @objc private func openSettings() { settings.show() }

    /// Menu-bar-only apps have no visible menu, but text fields still need ⌘C/⌘V and windows ⌘W.
    private static func mainMenu() -> NSMenu {
        let main = NSMenu()
        let app = NSMenu()
        // Main-menu key equivalents work from the panel and the Settings window alike.
        app.addItem(withTitle: "Ajustes…", action: #selector(openSettings), keyEquivalent: ",")
        app.addItem(.separator())
        app.addItem(withTitle: "Salir de Truenito", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let edit = NSMenu(title: "Edición")
        edit.addItem(withTitle: "Cortar", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copiar", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Pegar", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Seleccionar todo", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let window = NSMenu(title: "Ventana")
        window.addItem(withTitle: "Cerrar", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        for submenu in [app, edit, window] {
            let item = NSMenuItem()
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }
}
