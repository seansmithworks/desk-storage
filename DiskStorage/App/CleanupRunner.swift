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
        NSWorkspace.shared.open([script], withApplicationAt: CleanupLauncher.terminalURL(),
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NSLog("Clean up: terminal launch failed: \(error)") }
        }
    }
}
