import XCTest

/// Integration: scans a real temp folder tree with known file sizes.
final class FolderScannerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DeskStorageScan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func file(_ path: String, bytes: Int) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 0xA5, count: bytes).write(to: url)
    }

    /// What the file system actually allocates for `bytes` (rounded up to its block size).
    private func allocated(_ bytes: Int) throws -> Int64 {
        let probe = root.appendingPathComponent(".probe-\(bytes)")
        try Data(repeating: 1, count: bytes).write(to: probe)
        defer { try? FileManager.default.removeItem(at: probe) }
        return Int64(try probe.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize ?? 0)
    }

    func testScansImmediateSubfoldersWithKnownSizes() throws {
        try file("alpha/a.bin", bytes: 1_000_000)
        try file("alpha/node_modules/pkg/index.js", bytes: 300_000)
        try file("alpha/.git/objects/blob", bytes: 200_000)       // hidden content inside a project counts
        try file("beta/b.bin", bytes: 2_500_000)
        try file("beta/deep/er/still/c.bin", bytes: 40_000)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
        try file(".hidden-project/x.bin", bytes: 5_000_000)       // hidden top-level folders are not projects
        try file("loose-file.bin", bytes: 7_000_000)              // neither are loose files
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link-to-beta"),
                                                   withDestinationURL: root.appendingPathComponent("beta"))

        var progress: [Int] = []
        let scan = FolderScanner.scan(parents: [root], progress: { done, total in
            XCTAssertEqual(total, 3)
            progress.append(done)
        })

        XCTAssertEqual(scan.projects.map(\.name), ["alpha", "beta", "empty"])
        XCTAssertEqual(progress, [1, 2, 3])
        let sizes = Dictionary(uniqueKeysWithValues: scan.projects.map { ($0.name, $0.bytes) })
        XCTAssertEqual(sizes["alpha"], try allocated(1_000_000) + allocated(300_000) + allocated(200_000))
        XCTAssertEqual(sizes["beta"], try allocated(2_500_000) + allocated(40_000))
        XCTAssertEqual(sizes["empty"], 0)
    }

    func testCancelStopsTheScan() throws {
        try file("alpha/a.bin", bytes: 10)
        try file("beta/b.bin", bytes: 10)
        let scan = FolderScanner.scan(parents: [root], isCancelled: { true })
        XCTAssertTrue(scan.projects.isEmpty)
    }

    func testUnreadableParentContributesNothingAndKeepsItsLastSizes() throws {
        try file("good/alpha/a.bin", bytes: 100)
        let good = root.appendingPathComponent("good")
        let gone = root.appendingPathComponent("gone")   // never created: can't be read
        let outcome = FolderScanner.measure(parents: [good, gone])
        XCTAssertEqual(outcome.unreadable, [gone])
        XCTAssertEqual(outcome.scan.projects.map(\.name), ["alpha"])

        let before = ProjectScan(date: Date(timeIntervalSince1970: 0), projects: [
            ProjectSize(path: gone.path + "/beta", name: "beta", bytes: 5_000),
            ProjectSize(path: good.path + "/alpha", name: "alpha", bytes: 1)])
        let merged = FolderScanner.carryingForward(outcome.scan, from: before, unreadable: outcome.unreadable)
        let sizes = Dictionary(uniqueKeysWithValues: merged.projects.map { ($0.name, $0.bytes) })
        XCTAssertEqual(sizes["beta"], 5_000)          // carried forward, not zero
        XCTAssertEqual(merged.projects.count, 2)      // alpha is the fresh measurement only
        let growth = Growth.growth(from: before, to: merged)
        XCTAssertEqual(growth.first { $0.name == "beta" }?.bytes, 0)   // not new growth
    }

    func testCarryForwardIgnoresProjectsOfNestedTrackedFolders() {
        let outer = root.appendingPathComponent("outer")
        let inner = outer.appendingPathComponent("inner")   // tracked too, and readable this time
        let before = ProjectScan(date: Date(timeIntervalSince1970: 0), projects: [
            ProjectSize(path: outer.path + "/x", name: "x", bytes: 10),
            ProjectSize(path: inner.path + "/p", name: "p", bytes: 20)])
        let fresh = ProjectScan(date: Date(), projects: [ProjectSize(path: inner.path + "/p", name: "p", bytes: 25)])
        let merged = FolderScanner.carryingForward(fresh, from: before, unreadable: [outer])
        XCTAssertEqual(merged.projects.map(\.path).sorted(), [inner.path + "/p", outer.path + "/x"])
    }

    func testErrorLineNamesTheFolder() {
        XCTAssertNil(FolderScanner.errorLine(unreadable: []))
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Code")
        XCTAssertEqual(FolderScanner.errorLine(unreadable: [home]), "Can't read ~/Code. Track it again from the menu.")
    }
}
