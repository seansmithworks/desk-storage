import AppKit

/// Opens a terminal on the bundled `cleanup.command`, which runs Claude with `/disk-cleanup`.
/// The app never deletes anything itself.
@MainActor
enum CleanupRunner {
    static func run() {
        guard let script = Bundle.main.url(forResource: CleanupLauncher.scriptName, withExtension: CleanupLauncher.scriptExtension) else {
            NSLog("Clean up: cleanup.command missing from the app bundle")
            return
        }
        guard let terminal = CleanupLauncher.terminalURL() else {
            NSLog("Clean up: no terminal app found")
            return
        }
        NSWorkspace.shared.open([script], withApplicationAt: terminal,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NSLog("Clean up: terminal launch failed: \(error)") }
        }
    }
}
