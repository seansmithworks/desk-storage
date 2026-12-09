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

    func testDecodesWhyEstimateAndItems() throws {
        let json = """
        {"version":1,"generatedAt":"2026-12-08T10:00:00Z","totalBytes":3000000000,
         "categories":[{"name":"pnpm store","bytes":1600000000,"why":"Unused packages. pnpm refetches them.","estimate":true,
                        "items":[{"path":"/u/Library/pnpm/store","bytes":1600000000,"action":"WOULD-FREE"}]},
                       {"name":"Playwright cache","bytes":1400000000,"estimate":false,
                        "items":[{"path":"/u/a","bytes":1000000000,"action":"x"},{"path":"/u/b","bytes":400000000,"action":"y"}]}]}
        """
        let r = try XCTUnwrap(Reclaimable.decode(Data(json.utf8)))
        XCTAssertEqual(r.categories[0].why, "Unused packages. pnpm refetches them.")
        XCTAssertEqual(r.categories[0].estimate, true)
        XCTAssertEqual(r.categories[0].items, [.init(path: "/u/Library/pnpm/store", bytes: 1_600_000_000)])
        XCTAssertNil(r.categories[1].why)
        XCTAssertEqual(r.categories[1].estimate, false)
        XCTAssertEqual(r.categories[1].items.map(\.path), ["/u/a", "/u/b"])
    }

    func testTodaysShapeWithoutWhyOrEstimateDecodes() throws {
        let r = try XCTUnwrap(Reclaimable.decode(Data(sample.utf8)))
        let npm = try XCTUnwrap(r.categories.first { $0.name == "npm cache" })
        XCTAssertNil(npm.why)
        XCTAssertNil(npm.estimate)
        XCTAssertEqual(npm.items, [.init(path: "/x", bytes: 1_000_000_000)])
    }

    func testNegativeItemBytesAreRejected() {
        XCTAssertNil(Reclaimable.decode(Data(sample.replacingOccurrences(of: "\"path\":\"/x\",\"bytes\":1000000000", with: "\"path\":\"/x\",\"bytes\":-1").utf8)))
    }

    func testDisplayPathShowsHomeAsTilde() {
        XCTAssertEqual(Reclaimable.displayPath("/Users/a/.npm", home: "/Users/a"), "~/.npm")
        XCTAssertEqual(Reclaimable.displayPath("/Users/a", home: "/Users/a"), "~")
        XCTAssertEqual(Reclaimable.displayPath("/Users/ab/.npm", home: "/Users/a"), "/Users/ab/.npm")
        XCTAssertEqual(Reclaimable.displayPath("(brew cleanup -s)", home: "/Users/a"), "(brew cleanup -s)")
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
