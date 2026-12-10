import AppKit

/// Opens a terminal on the bundled `cleanup.command`, which runs Claude with `/disk-cleanup`.
/// The app never deletes anything itself.
@MainActor
enum CleanupRunner {
    /// `scope` lists the checked groups and paths; the script passes it to the agent as the only things to clear.
    static func run(scope: String, directory: URL) {
        guard let script = Bundle.main.url(forResource: CleanupLauncher.scriptName, withExtension: CleanupLauncher.scriptExtension) else {
            NSLog("Clean up: cleanup.command missing from the app bundle")
            return
        }
        guard let terminal = CleanupLauncher.terminalURL() else {
            NSLog("Clean up: no terminal app found")
            return
        }
        // Without a fresh scope file the agent would see an old selection, so a failed write stops here.
        do {
            try Data(scope.utf8).write(to: directory.appendingPathComponent(CleanupLauncher.scopeFileName), options: .atomic)
        } catch {
            NSLog("Clean up: couldn't write the cleanup scope: \(error)")
            return
        }
        NSWorkspace.shared.open([script], withApplicationAt: terminal,
                                configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NSLog("Clean up: terminal launch failed: \(error)") }
        }
    }
}
