import XCTest

final class FolderBookmarksTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "DeskStorageBookmarksTests"
    private let key = "trackedFolderBookmarks"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testUnresolvableBookmarkIsSkippedButStaysSaved() {
        let junk = Data("not a bookmark".utf8)   // stands in for a drive that isn't mounted
        defaults.set([junk], forKey: key)

        XCTAssertEqual(FolderBookmarks.load(defaults: defaults), [])
        XCTAssertEqual(defaults.array(forKey: key) as? [Data], [junk])

        FolderBookmarks.save([], defaults: defaults)   // e.g. after Stop Tracking another folder
        XCTAssertEqual(defaults.array(forKey: key) as? [Data], [junk])
    }

    func testStopTrackingRemovesOnlyTheResolvedFolder() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DeskStorageBM-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let junk = Data("not a bookmark".utf8)
        defaults.set([junk], forKey: key)

        FolderBookmarks.save([dir], defaults: defaults)
        XCTAssertEqual(FolderBookmarks.load(defaults: defaults).map(\.lastPathComponent), [dir.lastPathComponent])

        FolderBookmarks.save([], defaults: defaults)   // Stop Tracking the folder
        XCTAssertEqual(defaults.array(forKey: key) as? [Data], [junk])
    }

    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DeskStorageBM-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func testReAddingAFolderWithAnUnresolvedBookmarkReplacesTheStaleEntry() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        FolderBookmarks.save([dir], defaults: defaults)
        let old = try XCTUnwrap(defaults.array(forKey: key) as? [Data])
        XCTAssertEqual(old.count, 1)

        // Treat that bookmark as unresolved (drive not mounted), then add the same folder again.
        FolderBookmarks.save([dir], defaults: defaults, resolves: { _ in false })
        let saved = try XCTUnwrap(defaults.array(forKey: key) as? [Data])
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(FolderBookmarks.load(defaults: defaults).count, 1)
    }

    func testLoadReturnsAFolderOnceEvenWithTwoBookmarks() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = try dir.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                     includingResourceValuesForKeys: nil, relativeTo: nil)
        let b = try dir.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                     includingResourceValuesForKeys: [.nameKey], relativeTo: nil)
        defaults.set([a, b], forKey: key)

        XCTAssertEqual(FolderBookmarks.load(defaults: defaults).count, 1)
        XCTAssertEqual((defaults.array(forKey: key) as? [Data])?.count, 1)
    }

    func testSaveKeepsOldBookmarkWhenAFolderCannotBeBookmarked() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DeskStorageBM-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        FolderBookmarks.save([dir], defaults: defaults, resolves: { _ in true })
        let saved = defaults.array(forKey: key) as? [Data]
        XCTAssertEqual(saved?.count, 1)
        FolderBookmarks.save([dir], defaults: defaults, resolves: { _ in true }, bookmark: { _ in nil })
        XCTAssertEqual(defaults.array(forKey: key) as? [Data], saved)
    }
}
