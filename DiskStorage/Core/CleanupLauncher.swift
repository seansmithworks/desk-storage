import Foundation

/// How "Clean up…" opens Claude in a terminal. The app only opens a terminal on a script bundled
/// inside it (`Resources/cleanup.command`); the cleanup script and skill do all the deleting.
///
/// A sandboxed app can't pass arguments to another app (macOS drops them), and a script it writes at
/// run time is quarantined and refused as "damaged", so the launcher script ships inside the app.
enum CleanupLauncher {
    static let ghosttiesPath = "/Applications/Ghostties.app"
    static let terminalPath = "/System/Applications/Utilities/Terminal.app"
    static let scriptName = "cleanup"
    static let scriptExtension = "command"

    /// Ghostties if installed, else Terminal.
    static func terminalURL(fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        URL(fileURLWithPath: fileExists(ghosttiesPath) ? ghosttiesPath : terminalPath)
    }
}
