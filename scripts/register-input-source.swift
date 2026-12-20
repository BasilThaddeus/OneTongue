// Registers and enables the OneTongue input method so it shows up without logging out.
// Usage: swift scripts/register-input-source.swift "/path/to/OneTongue.app"
import Carbon
import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write("usage: register-input-source.swift <path to OneTongue.app>\n".data(using: .utf8)!)
    exit(2)
}

let url = URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL
let status = TISRegisterInputSource(url)
guard status == noErr else {
    print("Could not register the input source (error \(status)). Try logging out and back in.")
    exit(0)
}

let filter = [kTISPropertyInputSourceID as String: "com.onetongue.inputmethod.OneTongue"] as CFDictionary
let sources = (TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource]) ?? []
for source in sources {
    TISEnableInputSource(source)
}
print(sources.isEmpty ? "Registered. Add it in System Settings if it isn't listed yet." : "Registered and enabled.")
