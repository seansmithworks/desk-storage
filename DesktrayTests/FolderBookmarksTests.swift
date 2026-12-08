import XCTest

final class FolderBookmarksTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "DesktrayBookmarksTests"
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
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("DesktrayBM-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let junk = Data("not a bookmark".utf8)
        defaults.set([junk], forKey: key)

        FolderBookmarks.save([dir], defaults: defaults)
        XCTAssertEqual(FolderBookmarks.load(defaults: defaults).map(\.lastPathComponent), [dir.lastPathComponent])

        FolderBookmarks.save([], defaults: defaults)   // Stop Tracking the folder
        XCTAssertEqual(defaults.array(forKey: key) as? [Data], [junk])
    }
}
