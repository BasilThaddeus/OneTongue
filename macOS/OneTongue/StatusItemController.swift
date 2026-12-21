import Cocoa

/// OneTongue's icon in the menu bar, with quick settings. The icon dims while translation is off.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    static let shared = StatusItemController()

    private var statusItem: NSStatusItem?
    private var observer: NSObjectProtocol?

    func start() {
        observer = NotificationCenter.default.addObserver(
            forName: AppState.didChange, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { StatusItemController.shared.update() }
        }
        update()
    }

    private func update() {
        let state = AppState.shared
        guard state.showsMenuBarItem else {
            if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
            statusItem = nil
            return
        }
        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            let image = NSImage(named: "MenuBarIcon")
            image?.isTemplate = true
            image?.size = NSSize(width: 16, height: 16)
            item.button?.image = image
            let menu = NSMenu(title: "OneTongue")
            menu.delegate = self
            item.menu = menu
            statusItem = item
        }
        let translating = state.isTranslating(in: state.activeApp?.bundleID)
        let shortcut = Shortcut.current(.toggleTranslation).displayString
        statusItem?.button?.appearsDisabled = !translating
        statusItem?.button?.toolTip = translating
            ? "OneTongue: translating \(state.pairLabel) (\(shortcut) to turn off)"
            : "OneTongue: translation off (\(shortcut) to turn on)"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        MenuBuilder.populate(menu, style: .statusItem)
    }
}
