import Foundation
import XCTest
@testable import MacLauncher

final class SearchEngineTests: XCTestCase {
    private let engine = SearchEngine()

    private func makeApp(_ name: String, bundleId: String? = nil, alternates: [String] = []) -> AppEntry {
        let path = "/Applications/\(name).app"
        return AppEntry(
            id: path,
            url: URL(fileURLWithPath: path),
            bundleIdentifier: bundleId ?? "com.example.\(name.lowercased().replacingOccurrences(of: " ", with: ""))",
            displayName: name,
            alternateNames: alternates
        )
    }

    func testEmptyAndWhitespaceQueryReturnsNoResults() {
        let apps = [makeApp("Safari"), makeApp("Slack")]
        XCTAssertTrue(engine.search(query: "", in: apps).isEmpty)
        XCTAssertTrue(engine.search(query: "   \t\n ", in: apps).isEmpty)
    }

    func testRankingPrefersExactThenPrefixThenWordOrAcronymThenSubstringThenFuzzy() {
        let apps = [
            makeApp("Code"),
            makeApp("CodeRunner"),
            makeApp("Visual Studio Code"),
            makeApp("MyDecoder"),
            makeApp("Cloud Drive")
        ]

        let results = engine.search(query: "code", in: apps)
        let names = results.map(\.app.displayName)

        XCTAssertEqual(names.prefix(4), ["Code", "CodeRunner", "Visual Studio Code", "MyDecoder"])
        XCTAssertEqual(names.last, "Cloud Drive")
    }

    func testAcronymMatchingFindsMultiWordApps() {
        let apps = [
            makeApp("Visual Studio Code"),
            makeApp("Voice Memos"),
            makeApp("Safari")
        ]

        let results = engine.search(query: "vsc", in: apps)
        XCTAssertEqual(results.first?.app.displayName, "Visual Studio Code")
    }

    func testDiacriticAndCaseInsensitiveSearch() {
        let apps = [
            makeApp("Café Manager"),
            makeApp("Safari")
        ]

        let cafeResults = engine.search(query: "cafe", in: apps)
        XCTAssertEqual(cafeResults.first?.app.displayName, "Café Manager")

        let safariResults = engine.search(query: "SAFARI", in: apps)
        XCTAssertEqual(safariResults.first?.app.displayName, "Safari")
    }

    func testAlternateNamesAreSearchable() {
        let apps = [
            makeApp("Systemeinstellungen", alternates: ["System Settings"]),
            makeApp("Safari")
        ]

        let results = engine.search(query: "settings", in: apps)
        XCTAssertEqual(results.first?.app.displayName, "Systemeinstellungen")
    }

    func testFrecencyAndQueryAffinityPromoteFrequentlyChosenApp() {
        let safari = makeApp("Safari", bundleId: "com.apple.Safari")
        let slack = makeApp("Slack", bundleId: "com.tinyspeck.slackmacgap")
        let spotify = makeApp("Spotify", bundleId: "com.spotify.client")
        let apps = [safari, slack, spotify]

        let store = FrecencyStore(fileURL: nil)
        let now = Date()

        // Without usage history, shorter/alphabetical tie-breaker favors Slack or Safari consistently.
        for _ in 0..<3 {
            store.recordLaunch(appKey: spotify.appKey, query: "s", at: now)
        }

        let results = engine.search(query: "s", in: apps, frecency: store, now: now)
        XCTAssertEqual(results.first?.app.displayName, "Spotify")
    }

    func testHighlightRangesAreValidInsideDisplayName() {
        let apps = [makeApp("Visual Studio Code"), makeApp("Safari")]
        let results = engine.search(query: "vsc", in: apps)
        guard let first = results.first else {
            return XCTFail("Expected Visual Studio Code match")
        }

        let highlighted = first.matchedRanges.map { String(first.app.displayName[$0]) }.joined().lowercased()
        XCTAssertEqual(highlighted, "vsc")
    }

    func testSearchLatencyOverOneThousandAppsIsFast() {
        var apps: [AppEntry] = (0..<1000).map { i in
            makeApp("Application Sample \(i)", bundleId: "com.example.app\(i)")
        }
        apps.append(makeApp("Visual Studio Code", bundleId: "com.microsoft.VSCode"))
        apps.append(makeApp("Safari", bundleId: "com.apple.Safari"))

        let store = FrecencyStore(fileURL: nil)
        let start = CFAbsoluteTimeGetCurrent()
        let iterations = 20
        for _ in 0..<iterations {
            let results = engine.search(query: "vsc", in: apps, frecency: store)
            XCTAssertEqual(results.first?.app.displayName, "Visual Studio Code")
        }
        let elapsedMs = ((CFAbsoluteTimeGetCurrent() - start) / Double(iterations)) * 1000.0
        XCTAssertLessThan(elapsedMs, 15.0, "Search averaged \(elapsedMs) ms, expected instant response")
    }
}
