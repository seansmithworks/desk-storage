import Foundation

/// Measures projects: every immediate, visible subfolder of a tracked folder.
/// Synchronous and read-only; call it off the main thread.
enum FolderScanner {
    /// Immediate subfolders of `parent`, skipping hidden ones, symlinks and packages, sorted by name.
    /// Nil when the folder can't be read at all, which is different from a folder with no projects in it.
    static func projects(in parent: URL) -> [URL]? {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: parent, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return nil }
        return children.filter { url in
            guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return false }
            return v.isDirectory == true && v.isSymbolicLink != true && v.isPackage != true
        }
        .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Total allocated bytes of every file below `url`, hidden files and package contents included.
    /// Symlinks are not followed. Unreadable items are skipped. Checks `isCancelled` every 4,096 items.
    static func allocatedSize(of url: URL, isCancelled: () -> Bool = { false }) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        var count = 0
        for case let file as URL in walker {
            count += 1
            if count & 4095 == 0, isCancelled() { break }
            autoreleasepool {
                guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { return }
                total += Int64(v.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }

    /// What a scan measured, and which parents it could not read.
    struct Outcome {
        var scan: ProjectScan
        var unreadable: [URL]
    }

    /// Measures every project under every parent. `progress(done, total)` is called after each project.
    static func scan(parents: [URL], now: Date = Date(), isCancelled: () -> Bool = { false },
                     progress: (Int, Int) -> Void = { _, _ in }) -> ProjectScan {
        measure(parents: parents, now: now, isCancelled: isCancelled, progress: progress).scan
    }

    /// Like `scan`, but also reports the parents it couldn't read, which contribute no projects.
    static func measure(parents: [URL], now: Date = Date(), isCancelled: () -> Bool = { false },
                        progress: (Int, Int) -> Void = { _, _ in }) -> Outcome {
        var unreadable: [URL] = []
        var projects: [URL] = []
        for parent in parents {
            if let found = Self.projects(in: parent) { projects += found } else { unreadable.append(parent) }
        }
        var sizes: [ProjectSize] = []
        for (i, project) in projects.enumerated() {
            if isCancelled() { break }
            sizes.append(ProjectSize(path: project.path, name: project.lastPathComponent,
                                     bytes: allocatedSize(of: project, isCancelled: isCancelled)))
            progress(i + 1, projects.count)
        }
        return Outcome(scan: ProjectScan(date: now, projects: sizes), unreadable: unreadable)
    }

    /// Adds `previous` sizes for projects under `unreadable` parents, so a parent that couldn't be read this time
    /// keeps its last known sizes instead of vanishing or reading as zero and then new.
    static func carryingForward(_ scan: ProjectScan, from previous: ProjectScan?, unreadable: [URL]) -> ProjectScan {
        guard let previous, !unreadable.isEmpty else { return scan }
        let parents = Set(unreadable.map { $0.standardizedFileURL.path })
        var merged = scan
        merged.projects += previous.projects.filter { project in
            parents.contains(URL(fileURLWithPath: project.path).deletingLastPathComponent().standardizedFileURL.path)
        }
        return merged
    }

    /// One plain line for the popover when tracked folders couldn't be read; nil when none failed.
    static func errorLine(unreadable: [URL]) -> String? {
        switch unreadable.count {
        case 0: return nil
        case 1: return "Can't read \((unreadable[0].path as NSString).abbreviatingWithTildeInPath). Track it again from the menu."
        default: return "Can't read \(unreadable.count) tracked folders. Track them again from the menu."
        }
    }
}
