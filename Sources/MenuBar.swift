// The menu bar icon: turns smoothing on and off, and quits.
import AppKit

final class MenuBar: NSObject {
    private let engine: Engine
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let toggle = NSMenuItem(title: "Smoothing", action: #selector(toggleSmoothing), keyEquivalent: "")
    private static let enabledKey = "enabled"

    init(engine: Engine) {
        self.engine = engine
        super.init()
        UserDefaults.standard.register(defaults: [Self.enabledKey: true])
        engine.enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)

        item.button?.image = NSImage(systemSymbolName: "rectangle.and.hand.point.up.left", accessibilityDescription: "TrackpadSmooth")
        let menu = NSMenu()
        toggle.target = self
        menu.addItem(toggle)
        menu.addItem(.separator())
        let quitItem = NSMenuItem(title: "Quit TrackpadSmooth", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        item.menu = menu
        update()
    }

    private func update() {
        toggle.state = engine.enabled ? .on : .off
        item.button?.appearsDisabled = !engine.enabled
    }

    @objc private func toggleSmoothing() {
        engine.enabled.toggle()
        UserDefaults.standard.set(engine.enabled, forKey: Self.enabledKey)
        update()
    }

    @objc private func quitApp() { quit() }
}
