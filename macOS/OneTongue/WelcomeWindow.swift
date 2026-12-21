import Cocoa
import Combine
import SwiftUI

/// The first window people see: an installer when OneTongue is opened from a download,
/// then a short setup guide (turn it on, pick languages and an engine, try it).
@MainActor
final class WelcomeWindowController {
    static let shared = WelcomeWindowController()
    private var window: NSWindow?

    func show() {
        if window == nil {
            let root: AnyView = Installer.isRunningInstalledCopy
                ? AnyView(WelcomeView(model: SettingsModel()) { [weak self] in self?.finish() })
                : AnyView(InstallView())
            let hosting = NSHostingController(rootView: root)
            let window = NSWindow(contentViewController: hosting)
            window.title = Installer.isRunningInstalledCopy ? "Welcome to OneTongue" : "Install OneTongue"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        AppState.shared.isSetupComplete = true
        window?.close()
    }
}

// MARK: - Installer

struct InstallView: View {
    @State private var error: String?
    @State private var isInstalling = false

    var body: some View {
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 64, height: 64)
            Text("Install OneTongue")
                .font(.title2.bold())
            Text("OneTongue is a keyboard that translates as you type, in any app. Installing adds it to your input sources, next to your other keyboards.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Quit") { NSApp.terminate(nil) }
                Spacer()
                Button(isInstalling ? "Installing…" : "Install") { install() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isInstalling)
            }
        }
        .padding(24)
        .frame(width: 420)
    }

    private func install() {
        isInstalling = true
        error = nil
        do {
            try Installer.install()
            Installer.launchInstalledCopy()
        } catch {
            self.error = error.localizedDescription
            isInstalling = false
        }
    }
}

// MARK: - Setup guide

struct WelcomeView: View {
    @ObservedObject var model: SettingsModel
    let done: () -> Void

    @State private var isEnabled = Installer.isEnabled
    @State private var isSelected = Installer.isSelected
    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    Text("OneTongue translates as you type, in any app. Four quick steps:")
                        .foregroundStyle(.secondary)
                }

                Section("1. Turn on the OneTongue keyboard") {
                    StepRow(isDone: isEnabled, text: "Add OneTongue to your input sources") {
                        Button("Add") { Installer.enableInputSource(); refresh() }
                    }
                    StepRow(isDone: isSelected, text: "Switch to OneTongue (or use the input menu in the menu bar)") {
                        Button("Switch") { Installer.select(); refresh() }
                            .disabled(!isEnabled)
                    }
                }

                Section("2. Choose your languages") {
                    LanguagePickers(model: model)
                }

                Section("3. Choose how to translate") {
                    EngineFields(model: model)
                }

                Section("4. Try it") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Open any app and type. The translation appears underlined as you type.")
                        Text("**Return** inserts the translation, **Esc** keeps what you typed")
                        Text("**\(Shortcut.current(.toggleTranslation).displayString)** turns translation on or off, **\(Shortcut.current(.swapLanguages).displayString)** swaps languages")
                    }
                    .font(.callout)
                    Button("Open TextEdit to Try It") {
                        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/TextEdit.app"))
                    }
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Text("You can change all of this later from OneTongue's menu bar icon.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: done)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 540, height: 680)
        .onReceive(ticker) { _ in refresh() }
    }

    private func refresh() {
        isEnabled = Installer.isEnabled
        isSelected = Installer.isSelected
    }
}

private struct StepRow<Action: View>: View {
    let isDone: Bool
    let text: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        HStack {
            Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isDone ? Color.green : Color.secondary)
            Text(text)
            Spacer()
            if !isDone { action() }
        }
    }
}
