import AppKit

/// How "Clean up…" opens Claude in a terminal. The app only opens a terminal on a script bundled
/// inside it (`Resources/cleanup.command`); the cleanup script and skill do all the deleting.
///
/// A sandboxed app can't pass arguments to another app (macOS drops them), and a script it writes at
/// run time is quarantined and refused as "damaged", so the launcher script ships inside the app.
enum CleanupLauncher {
    static let ghosttiesBundleID = "com.seansmithdesign.ghostties"
    static let terminalBundleID = "com.apple.Terminal"
    static let scriptName = "cleanup"
    static let scriptExtension = "command"
    /// Written to the app's Application Support folder (inside its container) before the terminal opens;
    /// `cleanup.command` reads it from there. Holds only the rows the person checked.
    static let scopeFileName = "cleanup-scope.txt"

    /// Ghostties if installed, else Terminal; nil only if neither can be found.
    static func terminalURL(
        lookup: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    ) -> URL? {
        lookup(ghosttiesBundleID) ?? lookup(terminalBundleID)
    }
}
