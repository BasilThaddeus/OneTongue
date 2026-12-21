import Cocoa
import InputMethodKit

// OneTongue runs in one of two ways:
//
// • As the installed input method, from ~/Library/Input Methods. macOS launches it when
//   someone switches to OneTongue, and talks to it over the connection named in Info.plist.
//   The first time, it also shows the welcome window.
// • Opened from anywhere else (a disk image, Applications, a build folder). Then it only
//   shows the installer, which copies it into Input Methods and opens that copy.

let isInstalledCopy = Installer.isRunningInstalledCopy
var server: IMKServer?

if isInstalledCopy {
    let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
        ?? "OneTongue_1_Connection"
    server = IMKServer(name: connectionName, bundleIdentifier: Bundle.main.bundleIdentifier)
    if server == nil {
        NSLog("OneTongue: could not start the input method server (%@)", connectionName)
        exit(1)
    }
}

let serviceProvider = ServiceProvider()

MainActor.assumeIsolated {
    if isInstalledCopy {
        AppState.shared.start()
        StatusItemController.shared.start()
        ReadingHotKey.shared.start()
        NSApplication.shared.servicesProvider = serviceProvider
        NSUpdateDynamicServices()
        if !AppState.shared.isSetupComplete {
            WelcomeWindowController.shared.show()
        }
    } else {
        WelcomeWindowController.shared.show()
    }
}

withExtendedLifetime(server) {
    NSApplication.shared.run()
}
