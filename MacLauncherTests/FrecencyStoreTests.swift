import Foundation
import XCTest
@testable import MacLauncher

final class FrecencyStoreTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacLauncher-FrecencyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    func testExponentialDecayHalvesAfterHalfLife() {
        let store = FrecencyStore(fileURL: nil, halfLifeDays: 14.0)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        store.recordLaunch(appKey: "com.apple.Safari", query: "saf", at: baseDate)
        XCTAssertEqual(store.frecencyScore(for: "com.apple.Safari", at: baseDate), 1.0, accuracy: 0.0001)

        let after14Days = baseDate.addingTimeInterval(14 * 86_400)
        XCTAssertEqual(store.frecencyScore(for: "com.apple.Safari", at: after14Days), 0.5, accuracy: 0.001)

        let after28Days = baseDate.addingTimeInterval(28 * 86_400)
        XCTAssertEqual(store.frecencyScore(for: "com.apple.Safari", at: after28Days), 0.25, accuracy: 0.001)
    }

    func testQueryAffinityRecordsExactAndShortPrefixes() {
        let store = FrecencyStore(fileURL: nil)
        let now = Date()

        store.recordLaunch(appKey: "com.tinyspeck.slackmacgap", query: "Slack", at: now)

        XCTAssertEqual(store.queryAffinityScore(for: "slack", appKey: "com.tinyspeck.slackmacgap", at: now), 1.0, accuracy: 0.0001)
        XCTAssertEqual(store.queryAffinityScore(for: "s", appKey: "com.tinyspeck.slackmacgap", at: now), 0.6, accuracy: 0.0001)
        XCTAssertEqual(store.queryAffinityScore(for: "sl", appKey: "com.tinyspeck.slackmacgap", at: now), 0.6, accuracy: 0.0001)
        XCTAssertEqual(store.queryAffinityScore(for: "slac", appKey: "com.tinyspeck.slackmacgap", at: now), 0.6, accuracy: 0.0001)
    }

    func testPersistenceRoundTripAndReset() {
        let fileURL = tempDir.appendingPathComponent("usage.json")
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        let writer = FrecencyStore(fileURL: fileURL)
        writer.recordLaunch(appKey: "com.example.Alpha", query: "alp", at: now)
        writer.recordLaunch(appKey: "com.example.Alpha", query: "alp", at: now)
        writer.flush()

        let reader = FrecencyStore(fileURL: fileURL)
        XCTAssertEqual(reader.launchCount(for: "com.example.Alpha"), 2)
        XCTAssertEqual(reader.frecencyScore(for: "com.example.Alpha", at: now), 2.0, accuracy: 0.001)
        XCTAssertGreaterThan(reader.queryAffinityScore(for: "alp", appKey: "com.example.Alpha", at: now), 1.5)

        reader.reset()
        reader.flush()

        let afterReset = FrecencyStore(fileURL: fileURL)
        XCTAssertEqual(afterReset.launchCount(for: "com.example.Alpha"), 0)
        XCTAssertEqual(afterReset.frecencyScore(for: "com.example.Alpha", at: now), 0)
    }

    func testCorruptPersistenceFileFallsBackGracefully() throws {
        let fileURL = tempDir.appendingPathComponent("usage.json")
        try Data("not valid json {{{".utf8).write(to: fileURL)

        let store = FrecencyStore(fileURL: fileURL)
        XCTAssertEqual(store.launchCount(for: "com.example.Anything"), 0)

        store.recordLaunch(appKey: "com.example.Recovered", query: "rec")
        store.flush()

        let reloaded = FrecencyStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.launchCount(for: "com.example.Recovered"), 1)
    }

    func testScoreLookupAndTopAppKeys() {
        let store = FrecencyStore(fileURL: nil)
        let now = Date(timeIntervalSince1970: 1_700_000_000)

        store.recordLaunch(appKey: "com.example.One", query: "o", at: now)
        store.recordLaunch(appKey: "com.example.Two", query: "t", at: now)
        store.recordLaunch(appKey: "com.example.Two", query: "t", at: now)
        store.recordLaunch(appKey: "com.example.Three", query: "th", at: now)
        store.recordLaunch(appKey: "com.example.Three", query: "th", at: now)
        store.recordLaunch(appKey: "com.example.Three", query: "th", at: now)

        let lookup = store.scoreLookup(forNormalizedQuery: "t", at: now)
        XCTAssertEqual(
            lookup.frecencyScore(for: "com.example.Two"),
            store.frecencyScore(for: "com.example.Two", at: now),
            accuracy: 0.0001
        )
        XCTAssertEqual(
            lookup.queryAffinityScore(for: "com.example.Two"),
            store.queryAffinityScore(for: "t", appKey: "com.example.Two", at: now),
            accuracy: 0.0001
        )
        XCTAssertEqual(lookup.frecencyScore(for: "com.example.Missing"), 0)

        XCTAssertEqual(
            store.topAppKeys(limit: 2, at: now),
            ["com.example.Three", "com.example.Two"]
        )
    }
}
