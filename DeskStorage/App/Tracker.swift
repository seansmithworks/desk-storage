import AppKit
import Observation

/// Samples free space every 15 minutes (and on launch and wake), re-measures tracked projects' build folders every hour,
/// measures whole projects every 6 hours, and keeps 90 days of history on disk. Never writes outside its own container.
@MainActor
@Observable
final class Tracker {
    static let sampleInterval: TimeInterval = 15 * 60
    static let scanInterval: TimeInterval = 6 * 60 * 60
    /// Build folders are re-measured on the first 15-minute tick at least this long after the last measurement.
    static let pulseInterval: TimeInterval = 55 * 60

    private(set) var history: History
    private(set) var volume: VolumeSample?
    private(set) var folders: [URL] = []
    private(set) var scanProgress: ScanProgress?
    /// One plain line when the last scan couldn't read a tracked folder; nil after a clean scan.
    var scanError: String? { FolderScanner.errorLine(unreadable: unreadable) }
    /// The cleanup script's last dry-run summary, read from its JSON; nil when there isn't one.
    private(set) var reclaimable: Reclaimable?
    /// When the refresh button last ran, so the footer can say it checked even when there was nothing to measure.
    private(set) var checkedAt: Date?

    var stage: TrayStage { volume?.stage ?? .empty }

    private var unreadable: [URL] = []
    @ObservationIgnored private let store: HistoryStore
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var lastPrune = Date.distantPast
    @ObservationIgnored private var pulsing = false
    /// Scans run one at a time on this queue, at utility QoS so they yield to anything the user is doing.
    @ObservationIgnored private let scanQueue = DispatchQueue(label: "scan", qos: .utility)

    init(store: HistoryStore = Tracker.defaultStore()) {
        self.store = store
        history = store.load()
        folders = FolderBookmarks.load()
    }

    /// The app's own Application Support folder (inside its container).
    var storeDirectory: URL { store.directory }

    nonisolated static func defaultStore() -> HistoryStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return HistoryStore(directory: base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "DeskStorage"))
    }

    func start() {
        tick()
        let timer = Timer(timeInterval: Self.sampleInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 60
        // .common keeps it firing while a menu is open (event-tracking mode).
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        })
    }

    /// Sample, prune once a day, then scan if due, else pulse if due.
    private func tick() {
        sample()
        if Date().timeIntervalSince(lastPrune) > 24 * 60 * 60 { prune() }
        // A scan from before build folders were measured can't anchor a pulse, so it's replaced right away.
        if let last = history.scans.last, Date().timeIntervalSince(last.date) < Self.scanInterval,
           last.projects.allSatisfy({ $0.buildBytes != nil }) {
            let measured = max(last.date, history.pulses.last?.date ?? .distantPast)
            if Date().timeIntervalSince(measured) >= Self.pulseInterval { pulse() }
            return
        }
        scan()
    }

    /// Updates the headline and icon without recording a sample (used when the popover opens).
    func refreshVolume() {
        if let s = VolumeSample.read() { volume = s }
        reclaimable = Reclaimable.load()
    }

    /// The popover's refresh button: re-reads free space and the cleanup summary, re-measures build folders, and stamps the time.
    func refresh() {
        refreshVolume()
        checkedAt = Date()
        pulse()
    }

    /// Re-measures only the build folders of the last scan's projects, on the scan queue so it never overlaps a scan.
    private func pulse() {
        guard !pulsing, scanProgress == nil, let scan = history.scans.last else { return }
        let parents = folders
        let current = Set(parents.map { $0.standardizedFileURL.path })
        let projects = scan.projects.filter {
            current.contains(URL(fileURLWithPath: $0.path).deletingLastPathComponent().standardizedFileURL.path)
        }
        guard !projects.isEmpty else { return }
        pulsing = true
        scanQueue.async { [weak self] in
            let granted = parents.filter { $0.startAccessingSecurityScopedResource() }
            let sample = FolderScanner.pulse(projects)
            for url in granted { url.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async { self?.finishPulse(sample) }
        }
    }

    private func finishPulse(_ sample: PulseSample) {
        pulsing = false
        guard !sample.sizes.isEmpty else { return }
        history.pulses.append(sample)
        store.append(sample)
    }

    /// Cheap: one volume query, recorded to history and checked for a drop.
    private func sample() {
        guard let s = VolumeSample.read() else { return }
        volume = s
        history.samples.append(s)
        store.append(s)
        let cutoff = s.date.addingTimeInterval(-DropDetector.window)
        let drops = DropDetector.update(history.drops, samples: history.samples.filter { $0.date >= cutoff })
        if drops != history.drops {
            history.drops = drops
            store.save(drops: drops)
        }
    }

    private func prune() {
        lastPrune = Date()
        let pruned = history.pruned()
        guard pruned != history else { return }
        history = pruned
        store.replace(with: pruned)
    }

    // MARK: Scanning

    func scan() {
        guard !folders.isEmpty, scanProgress == nil else { return }
        let parents = folders
        scanProgress = ScanProgress(done: 0, total: 0)
        scanQueue.async { [weak self] in
            let accessing = parents.map { $0.startAccessingSecurityScopedResource() }
            let granted = zip(parents, accessing).filter { $0.1 }.map(\.0)
            let denied = zip(parents, accessing).filter { !$0.1 }.map(\.0)
            var result = FolderScanner.measure(parents: granted, progress: { done, total in
                DispatchQueue.main.async { self?.scanProgress = ScanProgress(done: done, total: total) }
            })
            result.unreadable += denied
            for url in granted { url.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async { self?.finish(result, parents: parents) }
        }
    }

    private func finish(_ outcome: FolderScanner.Outcome, parents: [URL]) {
        defer { scanProgress = nil }
        // A folder stopped being tracked while the scan ran must not be named.
        unreadable = outcome.unreadable.filter { folders.contains($0) }
        // Nothing readable: keep the last good scan rather than storing an empty one.
        guard outcome.unreadable.count < parents.count else { return }
        let previous = history.scans.last
        var scan = FolderScanner.carryingForward(outcome.scan, from: previous, unreadable: outcome.unreadable)
        // Projects of a folder removed mid-scan aren't stored, so no drop can name them.
        let current = folders.map { $0.standardizedFileURL.path }
        scan.projects.removeAll { project in
            let parent = URL(fileURLWithPath: project.path).deletingLastPathComponent().standardizedFileURL.path
            return !current.contains(parent)
        }
        history.scans.append(scan)
        store.append(scan)
        let drops = DropDetector.attribute(history.drops, previous: previous, latest: scan)
        if drops != history.drops {
            history.drops = drops
            store.save(drops: drops)
        }
    }

    // MARK: Folders

    func add(_ urls: [URL]) {
        let new = urls.filter { url in !folders.contains { $0.standardizedFileURL == url.standardizedFileURL } }
        guard !new.isEmpty else { return }
        folders += new
        FolderBookmarks.save(folders)
        scan()
    }

    func remove(_ url: URL) {
        folders.removeAll { $0 == url }
        unreadable.removeAll { $0 == url }
        FolderBookmarks.save(folders)
    }
}
