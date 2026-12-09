import XCTest

final class ReclaimableTests: XCTestCase {
    private let sample = """
    {"version":1,"generatedAt":"2026-12-08T10:00:00Z","totalBytes":9000000000,
     "categories":[{"name":"npm cache","bytes":1000000000,"items":[{"path":"/x","bytes":1000000000,"action":"WOULD-FREE 1 GB"}]},
                   {"name":"Simulators","bytes":6000000000,"items":[]},
                   {"name":"DerivedData","bytes":2000000000,"items":[]}]}
    """

    private var generated: Date { ISO8601DateFormatter().date(from: "2026-12-08T10:00:00Z")! }

    func testDecodesSampleAndSortsTopCategoriesBySize() throws {
        let r = try XCTUnwrap(Reclaimable.decode(Data(sample.utf8)))
        XCTAssertEqual(r.totalBytes, 9_000_000_000)
        XCTAssertEqual(r.top(2).map(\.name), ["Simulators", "DerivedData"])
        XCTAssertEqual(r.top(10).count, 3)
    }

    func testStaleAfterTwentyFourHours() throws {
        let r = try XCTUnwrap(Reclaimable.decode(Data(sample.utf8)))
        XCTAssertFalse(r.isStale(now: generated.addingTimeInterval(23 * 3600)))
        XCTAssertTrue(r.isStale(now: generated.addingTimeInterval(25 * 3600)))
    }

    func testBadJsonOrUnknownVersionDecodesToNil() {
        XCTAssertNil(Reclaimable.decode(Data("not json".utf8)))
        XCTAssertNil(Reclaimable.decode(Data(sample.replacingOccurrences(of: "\"version\":1", with: "\"version\":2").utf8)))
    }

    func testMissingFileLoadsAsNil() {
        XCTAssertNil(Reclaimable.load(from: URL(fileURLWithPath: "/nonexistent/reclaimable.json")))
    }

    func testDefaultURLIsInRealHomeNotContainer() {
        XCTAssertTrue(Reclaimable.defaultURL.path.hasSuffix("/.local/state/desk-storage/reclaimable.json"))
        XCTAssertFalse(Reclaimable.defaultURL.path.contains("/Library/Containers/"))
    }

    func testBundledCleanupScriptOnlyOpensClaudeWithDiskCleanupSkill() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: repo.appendingPathComponent("DeskStorage/Resources/cleanup.command"), encoding: .utf8)
        XCTAssertTrue(script.contains("claude \"/disk-cleanup\""))
        XCTAssertFalse(script.contains("--apply"))
        XCTAssertFalse(script.contains("rm "))
    }

    func testTerminalPrefersGhosttiesThenTerminal() {
        let apps = [CleanupLauncher.ghosttiesBundleID: URL(fileURLWithPath: "/g"),
                    CleanupLauncher.terminalBundleID: URL(fileURLWithPath: "/t")]
        XCTAssertEqual(CleanupLauncher.terminalURL(lookup: { apps[$0] })?.path, "/g")
        XCTAssertEqual(CleanupLauncher.terminalURL(lookup: { $0 == CleanupLauncher.terminalBundleID ? apps[$0] : nil })?.path, "/t")
        XCTAssertNil(CleanupLauncher.terminalURL(lookup: { _ in nil }))
    }

    func testNegativeBytesAreRejected() {
        XCTAssertNil(Reclaimable.decode(Data(sample.replacingOccurrences(of: "\"totalBytes\":9000000000", with: "\"totalBytes\":-1").utf8)))
        XCTAssertNil(Reclaimable.decode(Data(sample.replacingOccurrences(of: "\"name\":\"Simulators\",\"bytes\":6000000000", with: "\"name\":\"Simulators\",\"bytes\":-5").utf8)))
    }

    func testOversizedFileLoadsAsNil() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("reclaimable-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(sample.utf8).write(to: url)
        XCTAssertNotNil(Reclaimable.load(from: url))
        try Data(sample.utf8 + Array(repeating: UInt8(ascii: " "), count: Reclaimable.maxFileBytes)).write(to: url)
        XCTAssertNil(Reclaimable.load(from: url))
    }
}
