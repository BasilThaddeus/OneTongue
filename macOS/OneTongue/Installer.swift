import AppKit
import Carbon

/// Installs OneTongue as an input method and turns it on, so people never need Terminal.
///
/// Input methods must live in ~/Library/Input Methods. When OneTongue.app is opened from
/// anywhere else (a downloaded disk image, Applications, a build folder), it shows an
/// installer that copies itself there, registers and enables the input source, then
/// opens the installed copy, which shows the welcome window.
enum Installer {
    static let inputSourceID = "com.onetongue.inputmethod.OneTongue"

    static var inputMethodsFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Input Methods", isDirectory: true)
    }

    static var installedAppURL: URL {
        inputMethodsFolder.appendingPathComponent("OneTongue.app", isDirectory: true)
    }

    /// True when this copy is the installed input method.
    static var isRunningInstalledCopy: Bool {
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        return folder.path == inputMethodsFolder.resolvingSymlinksInPath().standardizedFileURL.path
    }

    enum InstallError: LocalizedError {
        case copyFailed(String)

        var errorDescription: String? {
            switch self {
            case .copyFailed(let reason): return "OneTongue couldn't be copied into Input Methods: \(reason)"
            }
        }
    }

    /// Copies this app into ~/Library/Input Methods (replacing an older copy) and turns it on.
    static func install() throws {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: inputMethodsFolder, withIntermediateDirectories: true)

        // Quit an older copy that's running, so the new one is used.
        let me = ProcessInfo.processInfo.processIdentifier
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        where app.processIdentifier != me {
            app.forceTerminate()
        }

        do {
            if fileManager.fileExists(atPath: installedAppURL.path) {
                try fileManager.removeItem(at: installedAppURL)
            }
            try fileManager.copyItem(at: Bundle.main.bundleURL, to: installedAppURL)
        } catch {
            throw InstallError.copyFailed(error.localizedDescription)
        }
        enableInputSource()
        refreshServices()
    }

    /// Registers OneTongue with macOS and adds it to the input sources.
    @discardableResult
    static func enableInputSource() -> Bool {
        TISRegisterInputSource(installedAppURL as CFURL)
        guard let source = inputSource() else { return false }
        return TISEnableInputSource(source) == noErr
    }

    /// Whether OneTongue is in the person's list of input sources.
    static var isEnabled: Bool {
        guard let source = inputSource(),
              let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsEnabled)
        else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue())
    }

    /// Whether OneTongue is the input source being used right now.
    static var isSelected: Bool {
        guard let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let pointer = TISGetInputSourceProperty(current, kTISPropertyInputSourceID)
        else { return false }
        return (Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String) == inputSourceID
    }

    /// Switches to OneTongue.
    static func select() {
        if !isEnabled { enableInputSource() }
        if let source = inputSource() { TISSelectInputSource(source) }
    }

    /// Tells macOS to pick up "Services → Translate with OneTongue".
    static func refreshServices() {
        let pbs = Process()
        pbs.executableURL = URL(fileURLWithPath: "/System/Library/CoreServices/pbs")
        pbs.arguments = ["-update"]
        try? pbs.run()
    }

    /// Opens the installed copy (which shows the welcome window) and quits this one.
    static func launchInstalledCopy() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: installedAppURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    private static func inputSource() -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: inputSourceID] as CFDictionary
        let sources = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]) ?? []
        return sources.first
    }
}
