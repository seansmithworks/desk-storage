import XCTest

/// Integration: scans a real temp folder tree with known file sizes.
final class FolderScannerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("DesktrayScan-\(UUID().uuidString)")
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
}
