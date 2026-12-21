import Cocoa
import InputMethodKit

// Entry point of the input method process. macOS launches it the first time
// someone switches to the OneTongue input source, and talks to it over the
// connection named in Info.plist.

let connectionName = Bundle.main.object(forInfoDictionaryKey: "InputMethodConnectionName") as? String
    ?? "OneTongue_1_Connection"

guard let server = IMKServer(name: connectionName, bundleIdentifier: Bundle.main.bundleIdentifier) else {
    NSLog("OneTongue: could not start the input method server (%@)", connectionName)
    exit(1)
}

MainActor.assumeIsolated {
    AppState.shared.start()
    StatusItemController.shared.start()
}

withExtendedLifetime(server) {
    NSApplication.shared.run()
}
