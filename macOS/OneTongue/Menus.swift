import Cocoa
import TranslationCore

/// The actions behind OneTongue's menus (the menu bar item and the input menu).
@MainActor
final class MenuActions: NSObject {
    static let shared = MenuActions()

    @objc func toggleTranslation(_ sender: Any?) {
        AppState.shared.isTranslationEnabled.toggle()
    }

    @objc func selectTargetLanguage(_ sender: Any?) {
        guard let code = (sender as? NSMenuItem)?.representedObject as? String else { return }
        AppState.shared.target = Language(code)
        AppState.shared.isTranslationEnabled = true
    }

    @objc func selectEngine(_ sender: Any?) {
        guard let raw = (sender as? NSMenuItem)?.representedObject as? String,
              let engine = Engine(rawValue: raw)
        else { return }
        AppState.shared.engine = engine
        if engine.usesAPIKey, !engine.apiKeyIsOptional, !AppState.shared.hasAPIKey(for: engine) {
            SettingsWindowController.shared.show()
        }
    }

    @objc func openSettings(_ sender: Any?) {
        SettingsWindowController.shared.show()
    }

    @objc func openProjectPage(_ sender: Any?) {
        if let url = URL(string: "https://github.com/BasilThaddeus/OneTongue") {
            NSWorkspace.shared.open(url)
        }
    }
}

@MainActor
enum MenuBuilder {
    enum Style {
        /// The menu bar item: submenus for languages and engines.
        case statusItem
        /// The input menu that macOS builds from InputMethodKit. Its actions are delivered
        /// to the input controller, so it stays flat and simple.
        case inputMenu
    }

    static func populate(_ menu: NSMenu, style: Style) {
        let state = AppState.shared
        let target: AnyObject? = style == .statusItem ? MenuActions.shared : nil

        func item(_ title: String, _ action: Selector?, key: String = "", represented: Any? = nil) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.target = target
            item.representedObject = represented
            return item
        }

        let header = NSMenuItem(title: "OneTongue (\(state.pairLabel), \(state.engine.title))", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let toggle = item(
            state.isTranslationEnabled ? "Turn Translation Off" : "Turn Translation On",
            #selector(MenuActions.toggleTranslation(_:)), key: "t"
        )
        toggle.keyEquivalentModifierMask = [.control, .option]
        menu.addItem(toggle)
        menu.addItem(.separator())

        let languageItems = state.supportedLanguages.map { language -> NSMenuItem in
            let languageItem = item(
                state.displayName(for: language),
                #selector(MenuActions.selectTargetLanguage(_:)),
                represented: language.code
            )
            languageItem.state = language == state.target ? .on : .off
            return languageItem
        }

        switch style {
        case .statusItem:
            let languages = NSMenuItem(title: "Translate Into: \(state.displayName(for: state.target))", action: nil, keyEquivalent: "")
            languages.submenu = NSMenu(title: "Translate Into")
            languageItems.forEach { languages.submenu?.addItem($0) }
            menu.addItem(languages)

            let engines = NSMenuItem(title: "Engine: \(state.engine.title)", action: nil, keyEquivalent: "")
            engines.submenu = NSMenu(title: "Engine")
            for engine in Engine.allCases {
                let engineItem = item(engine.title, #selector(MenuActions.selectEngine(_:)), represented: engine.rawValue)
                engineItem.state = engine == state.engine ? .on : .off
                engines.submenu?.addItem(engineItem)
            }
            menu.addItem(engines)

        case .inputMenu:
            let languagesHeader = NSMenuItem(title: "Translate English Into", action: nil, keyEquivalent: "")
            languagesHeader.isEnabled = false
            menu.addItem(languagesHeader)
            languageItems.forEach {
                $0.indentationLevel = 1
                menu.addItem($0)
            }
        }

        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(MenuActions.openSettings(_:)), key: ","))
        menu.addItem(item("OneTongue on GitHub…", #selector(MenuActions.openProjectPage(_:))))
    }
}
