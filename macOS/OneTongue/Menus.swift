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

    @objc func selectSourceLanguage(_ sender: Any?) {
        guard let code = (sender as? NSMenuItem)?.representedObject as? String else { return }
        AppState.shared.source = Language(code)
    }

    @objc func swapLanguages(_ sender: Any?) {
        AppState.shared.swapLanguages()
    }

    @objc func selectStyle(_ sender: Any?) {
        guard let id = (sender as? NSMenuItem)?.representedObject as? String else { return }
        AppState.shared.styleID = id
        if id == "custom", AppState.shared.customStyle.isEmpty {
            SettingsWindowController.shared.show()
        }
    }

    @objc func selectEngine(_ sender: Any?) {
        guard let raw = (sender as? NSMenuItem)?.representedObject as? String,
              let engine = Engine(rawValue: raw)
        else { return }
        AppState.shared.engine = engine
        let state = AppState.shared
        if engine.usesAPIKey, !engine.apiKeyIsOptional, state.isKeyLoaded(for: engine), !state.hasAPIKey(for: engine) {
            SettingsWindowController.shared.show()
        }
    }

    @objc func openSettings(_ sender: Any?) {
        SettingsWindowController.shared.show()
    }

    @objc func translateSelection(_ sender: Any?) {
        ReadingController.shared.translateSelection()
    }

    @objc func openSetupGuide(_ sender: Any?) {
        WelcomeWindowController.shared.show()
    }

    /// Gives the app you're typing in its own settings, or returns it to the global ones.
    @objc func toggleAppRule(_ sender: Any?) {
        let state = AppState.shared
        guard let app = state.activeApp else { return }
        if state.activeRule != nil {
            state.removeRule(bundleID: app.bundleID)
        } else {
            state.addRule(bundleID: app.bundleID, name: app.name)
        }
    }

    @objc func toggleNeverTranslate(_ sender: Any?) {
        let state = AppState.shared
        guard let app = state.activeApp else { return }
        if state.activeRule == nil { state.addRule(bundleID: app.bundleID, name: app.name) }
        guard var rule = state.activeRule else { return }
        rule.neverTranslate.toggle()
        state.replaceRule(rule)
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

        func withShortcut(_ menuItem: NSMenuItem, _ action: Shortcut.Action) -> NSMenuItem {
            let shortcut = Shortcut.current(action)
            menuItem.keyEquivalent = shortcut.menuKeyEquivalent
            menuItem.keyEquivalentModifierMask = shortcut.modifierFlags
            return menuItem
        }

        let header = NSMenuItem(title: "OneTongue (\(state.pairLabel), \(state.engine.title))", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        let toggle = item(
            state.isTranslationEnabled ? "Turn Translation Off" : "Turn Translation On",
            #selector(MenuActions.toggleTranslation(_:))
        )
        menu.addItem(withShortcut(toggle, .toggleTranslation))
        menu.addItem(.separator())

        let swap = withShortcut(item("Swap Languages", #selector(MenuActions.swapLanguages(_:))), .swapLanguages)
        if style == .statusItem {
            menu.addItem(withShortcut(item("Translate Selected Text", #selector(MenuActions.translateSelection(_:))), .translateSelection))
            menu.addItem(.separator())
        }

        let languageItems = state.targetLanguages.map { language -> NSMenuItem in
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
            if let app = state.activeApp {
                let hasRule = state.activeRule != nil
                let appHeader = NSMenuItem(
                    title: hasRule ? "Settings for \(app.name)" : "Settings for All Apps",
                    action: nil, keyEquivalent: ""
                )
                appHeader.isEnabled = false
                menu.addItem(appHeader)
            }

            let sources = NSMenuItem(title: "Type In: \(state.displayName(for: state.source))", action: nil, keyEquivalent: "")
            sources.submenu = NSMenu(title: "Type In")
            for language in state.supportedLanguages {
                let sourceItem = item(state.displayName(for: language), #selector(MenuActions.selectSourceLanguage(_:)), represented: language.code)
                sourceItem.state = language == state.source ? .on : .off
                sources.submenu?.addItem(sourceItem)
            }
            menu.addItem(sources)

            let languages = NSMenuItem(title: "Translate Into: \(state.displayName(for: state.target))", action: nil, keyEquivalent: "")
            languages.submenu = NSMenu(title: "Translate Into")
            languageItems.forEach { languages.submenu?.addItem($0) }
            menu.addItem(languages)
            menu.addItem(swap)

            let styles = NSMenuItem(title: "Style: \(state.style.name)", action: nil, keyEquivalent: "")
            styles.submenu = NSMenu(title: "Style")
            let chosenStyle = state.styleID
            var styleChoices = state.availableStyles
            if state.engine.supportsStyles {
                styleChoices.append(TranslationStyle(id: "custom", name: "Custom…", instruction: ""))
            }
            for preset in styleChoices {
                let styleItem = item(preset.name, #selector(MenuActions.selectStyle(_:)), represented: preset.id)
                styleItem.state = preset.id == chosenStyle ? .on : .off
                styles.submenu?.addItem(styleItem)
            }
            menu.addItem(.separator())
            menu.addItem(styles)

            let engines = NSMenuItem(title: "Engine: \(state.engine.title)", action: nil, keyEquivalent: "")
            engines.submenu = NSMenu(title: "Engine")
            for engine in Engine.allCases {
                let engineItem = item(engine.title, #selector(MenuActions.selectEngine(_:)), represented: engine.rawValue)
                engineItem.state = engine == state.engine ? .on : .off
                engines.submenu?.addItem(engineItem)
            }
            menu.addItem(engines)

            if let app = state.activeApp {
                menu.addItem(.separator())
                let separate = item("Separate Settings for \(app.name)", #selector(MenuActions.toggleAppRule(_:)))
                separate.state = state.activeRule != nil ? .on : .off
                separate.toolTip = "Give \(app.name) its own languages and style. Changes above then apply only to \(app.name)."
                menu.addItem(separate)
                let never = item("Never Translate in \(app.name)", #selector(MenuActions.toggleNeverTranslate(_:)))
                never.state = state.activeRule?.neverTranslate == true ? .on : .off
                menu.addItem(never)
            }

        case .inputMenu:
            menu.addItem(swap)
            let languagesHeader = NSMenuItem(title: "Translate \(state.displayName(for: state.source)) Into", action: nil, keyEquivalent: "")
            languagesHeader.isEnabled = false
            menu.addItem(languagesHeader)
            languageItems.forEach {
                $0.indentationLevel = 1
                menu.addItem($0)
            }
        }

        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(MenuActions.openSettings(_:)), key: ","))
        if style == .statusItem {
            menu.addItem(item("Setup Guide…", #selector(MenuActions.openSetupGuide(_:))))
        }
        menu.addItem(item("OneTongue on GitHub…", #selector(MenuActions.openProjectPage(_:))))
    }
}
