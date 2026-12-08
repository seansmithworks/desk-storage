import Foundation

/// Measures projects: every immediate, visible subfolder of a tracked folder.
/// Synchronous and read-only; call it off the main thread.
enum FolderScanner {
    /// Immediate subfolders of `parent`, skipping hidden ones, symlinks and packages, sorted by name.
    static func projects(in parent: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        let children = (try? FileManager.default.contentsOfDirectory(
            at: parent, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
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

    /// Measures every project under every parent. `progress(done, total)` is called after each project.
    static func scan(parents: [URL], now: Date = Date(), isCancelled: () -> Bool = { false },
                     progress: (Int, Int) -> Void = { _, _ in }) -> ProjectScan {
        let projects = parents.flatMap { projects(in: $0) }
        var sizes: [ProjectSize] = []
        for (i, project) in projects.enumerated() {
            if isCancelled() { break }
            sizes.append(ProjectSize(path: project.path, name: project.lastPathComponent,
                                     bytes: allocatedSize(of: project, isCancelled: isCancelled)))
            progress(i + 1, projects.count)
        }
        return ProjectScan(date: now, projects: sizes)
    }
}
