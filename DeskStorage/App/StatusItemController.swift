import AppKit
import ServiceManagement
import SwiftUI

/// Owns the menu bar item. Left-click opens the popover; right-click or Control-click opens the menu.
@MainActor
final class StatusItemController: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let tracker = Tracker()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let popover = NSPopover()
    private var monitors: [Any] = []

    private static let appName =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "DeskStorage"

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.delegate = self
        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked)
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])

        let actions = PopoverActions(
            scanNow: { [weak self] in self?.tracker.scan() },
            reveal: { path in NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) },
            cleanUp: { [weak self] rows in
                guard let self else { return }
                closePopover()
                CleanupRunner.run(scope: FreeList.cleanupScope(rows), directory: tracker.storeDirectory)
            },
            refresh: { [weak self] in self?.tracker.refresh() },
            showMenu: { [weak self] in self?.showMenuAtPointer() })
        let hosting = NSHostingController(rootView: PopoverRoot(tracker: tracker, actions: actions))
        hosting.sizingOptions = .preferredContentSize
        popover.contentViewController = hosting
        // `.transient` swallows the first click on the status item and misses outside clicks for an
        // accessory app, so the popover is application-defined and closed from click monitors instead.
        popover.behavior = .applicationDefined
        popover.animates = false

        tracker.start()
        updateIcon()
    }

    // MARK: Icon

    /// Template tray, so the system tints it for light/dark menu bars.
    private func updateIcon() {
        let stage = tracker.stage
        statusItem.button?.image = TrayIcon.image(for: stage)
        let free = tracker.volume.map { "\(Bytes.string($0.available)) free" } ?? "free space unknown"
        statusItem.button?.setAccessibilityLabel("\(Self.appName): \(free), \(stage.word)")
        // Re-arm: observation tracking fires once per change.
        withObservationTracking {
            _ = tracker.stage
            _ = tracker.volume
        } onChange: { [weak self] in
            Task { @MainActor in self?.updateIcon() }
        }
    }

    // MARK: Clicks

    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            closePopover()
            statusItem.menu = menu
            statusItem.button?.performClick(nil)
            statusItem.menu = nil
        } else if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    private func showPopover() {
        guard let button = statusItem.button else { return }
        tracker.refreshVolume()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // Clicks in other apps close it; clicks in our own windows close it unless they land in the popover.
        // The status button's own click is handled by statusItemClicked.
        monitors.append(NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            Task { @MainActor in self?.closePopover() }
        } as Any)
        monitors.append(NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            guard let self else { return event }
            if event.window !== self.popover.contentViewController?.view.window,
               event.window !== self.statusItem.button?.window {
                self.closePopover()
            }
            return event
        } as Any)
    }

    private func closePopover() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if popover.isShown { popover.performClose(nil) }
    }

    private func showMenuAtPointer() {
        menuNeedsUpdate(menu)
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        menu.addItem(item("Track Folder…", #selector(trackFolderClicked)))
        if !tracker.folders.isEmpty {
            let scan = item("Scan Now", #selector(scanNowClicked))
            scan.isEnabled = tracker.scanProgress == nil
            menu.addItem(scan)
            let submenu = NSMenu()
            for url in tracker.folders {
                let entry = item(url.lastPathComponent, #selector(stopTracking(_:)))
                entry.representedObject = url
                entry.toolTip = url.path
                submenu.addItem(entry)
            }
            let stop = NSMenuItem(title: "Stop Tracking", action: nil, keyEquivalent: "")
            stop.submenu = submenu
            menu.addItem(stop)
        }

        menu.addItem(.separator())

        let login = item("Launch at Login", #selector(toggleLaunchAtLogin))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)

        menu.addItem(.separator())

        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let commit = info?["DSGitCommit"] as? String ?? "unknown"
        let about = NSMenuItem(title: "Version \(version) (\(build) · \(commit))", action: nil, keyEquivalent: "")
        about.isEnabled = false
        about.setAccessibilityLabel("Version \(version), build \(build), commit \(commit)")
        menu.addItem(about)

        menu.addItem(item("Quit \(Self.appName)", #selector(NSApplication.terminate(_:)), key: "q", target: NSApp))
    }

    private func item(_ title: String, _ action: Selector, key: String = "", target: AnyObject? = nil) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = target ?? self
        return entry
    }

    @objc private func trackFolderClicked() { trackFolder() }

    @objc private func scanNowClicked() { tracker.scan() }

    private func trackFolder() {
        closePopover()
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Track"
        panel.message = "Choose a folder. Each folder inside it is tracked as a project."
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        tracker.add(panel.urls)
    }

    @objc private func stopTracking(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        tracker.remove(url)
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            NSLog("Launch at login change failed: \(error)")
        }
    }
}

/// Feeds the popover live tracker state; observation re-renders it on every change.
struct PopoverRoot: View {
    let tracker: Tracker
    let actions: PopoverActions
    @AppStorage(Period.defaultsKey) private var period: Period = .day

    var body: some View {
        // Ticks once a minute so "1 hour ago" stays honest while the popover is open.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            PopoverView(state: PopoverState(now: context.date, volume: tracker.volume, history: tracker.history,
                                            trackedFolders: tracker.folders.map(\.path),
                                            scanProgress: tracker.scanProgress,
                                            scanError: tracker.scanError,
                                            reclaimable: tracker.reclaimable,
                                            checkedAt: tracker.checkedAt),
                        actions: actions, period: $period)
        }
    }
}
