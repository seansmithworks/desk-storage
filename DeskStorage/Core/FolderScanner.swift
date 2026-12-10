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

    /// Build output a project makes and can make again, measured every hour. Only these paths directly
    /// inside a project count; the full scan measures everything else every 6 hours.
    static let buildFolders = [".build", "DerivedData", "node_modules", ".next", ".claude/worktrees"]

    /// Total allocated bytes of every file below `url`, hidden files and package contents included, except
    /// below the `skipping` folders (paths relative to `url`). Symlinks are not followed. Unreadable items are skipped.
    static func allocatedSize(of url: URL, skipping: [String] = []) -> Int64 {
        // Matched by depth and path ending, so /var and /private/var spellings of `url` don't matter.
        let skip = skipping.map { (depth: $0.split(separator: "/").count, suffix: "/" + $0) }
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: keys, options: [], errorHandler: { _, _ in true }) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in walker {
            autoreleasepool {
                if skip.contains(where: { $0.depth == walker.level && file.path.hasSuffix($0.suffix) }) {
                    walker.skipDescendants()
                    return
                }
                guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { return }
                total += Int64(v.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }

    /// Bytes in a project's build folders.
    static func buildBytes(of project: URL) -> Int64 {
        buildFolders.reduce(0) { $0 + allocatedSize(of: project.appendingPathComponent($1)) }
    }

    /// A project's size and the build-folder part of it, each file walked once.
    static func measure(project: URL) -> ProjectSize {
        let build = buildBytes(of: project)
        let rest = allocatedSize(of: project, skipping: buildFolders)
        return ProjectSize(path: project.path, name: project.lastPathComponent, bytes: rest + build, buildBytes: build)
    }

    /// The hourly pulse: re-measures only build folders. A project's size is the rest as of its last full scan plus
    /// its build folders now. Projects without a build-folder figure from that scan, or gone since, are left out.
    static func pulse(_ projects: [ProjectSize], now: Date = Date()) -> PulseSample {
        var sizes: [String: Int64] = [:]
        for p in projects {
            guard let lastBuild = p.buildBytes, FileManager.default.fileExists(atPath: p.path) else { continue }
            sizes[p.path] = p.bytes - lastBuild + buildBytes(of: URL(fileURLWithPath: p.path))
        }
        return PulseSample(date: now, sizes: sizes)
    }

    /// What a scan measured, and which parents it could not read.
    struct Outcome {
        var scan: ProjectScan
        var unreadable: [URL]
    }

    /// Measures every project under every parent; parents it can't read contribute no projects and are reported.
    /// `progress(done, total)` is called after each project.
    static func measure(parents: [URL], now: Date = Date(),
                        progress: (Int, Int) -> Void = { _, _ in }) -> Outcome {
        var unreadable: [URL] = []
        var projects: [URL] = []
        for parent in parents {
            if let found = Self.projects(in: parent) { projects += found } else { unreadable.append(parent) }
        }
        var sizes: [ProjectSize] = []
        for (i, project) in projects.enumerated() {
            sizes.append(measure(project: project))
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
