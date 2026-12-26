import Foundation
import XCTest
@testable import MacLauncher

final class AppScannerTests: XCTestCase {
    private var tempDir: URL!
    private let scanner = AppScanner()

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacLauncher-ScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
    }

    @discardableResult
    private func createFakeApp(
        named filename: String,
        in directory: URL,
        bundleId: String,
        displayName: String? = nil,
        backgroundOnly: Bool = false
    ) throws -> URL {
        let appURL = directory.appendingPathComponent("\(filename).app", isDirectory: true)
        let contentsURL = appURL.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contentsURL, withIntermediateDirectories: true)

        var plist: [String: Any] = [
            "CFBundleIdentifier": bundleId,
            "CFBundleName": displayName ?? filename
        ]
        if let displayName {
            plist["CFBundleDisplayName"] = displayName
        }
        if backgroundOnly {
            plist["LSBackgroundOnly"] = true
        }

        let plistURL = contentsURL.appendingPathComponent("Info.plist")
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: plistURL)
        return appURL
    }

    func testDiscoversAppsNestedUtilitiesExcludesBackgroundAgentsAndHandlesSymlinkLoops() throws {
        let utilitiesDir = tempDir.appendingPathComponent("Utilities", isDirectory: true)
        try FileManager.default.createDirectory(at: utilitiesDir, withIntermediateDirectories: true)

        try createFakeApp(named: "Alpha", in: tempDir, bundleId: "com.example.alpha", displayName: "Alpha Browser")
        try createFakeApp(named: "Tool", in: utilitiesDir, bundleId: "com.example.tool")
        try createFakeApp(named: "Daemon", in: tempDir, bundleId: "com.example.daemon", backgroundOnly: true)

        // Create a symlink pointing back to the root to verify cycle safety.
        let loopLink = utilitiesDir.appendingPathComponent("LoopBack")
        try FileManager.default.createSymbolicLink(at: loopLink, withDestinationURL: tempDir)

        let apps = scanner.scan(directories: [tempDir])
        let bundleIDs = Set(apps.compactMap(\.bundleIdentifier))

        XCTAssertEqual(bundleIDs, ["com.example.alpha", "com.example.tool"])
        let alpha = try XCTUnwrap(apps.first { $0.bundleIdentifier == "com.example.alpha" })
        XCTAssertTrue(alpha.alternateNames.contains("Alpha Browser") || alpha.displayName == "Alpha Browser")
    }

    func testDetectsNewlyInstalledAndRemovedAppImmediately() throws {
        try createFakeApp(named: "Initial", in: tempDir, bundleId: "com.example.initial")
        let firstScan = scanner.scan(directories: [tempDir])
        XCTAssertEqual(firstScan.count, 1)

        let sigBefore = scanner.directoryModificationSignature(for: [tempDir])
        let addedURL = try createFakeApp(named: "FreshInstall", in: tempDir, bundleId: "com.example.fresh")

        let secondScan = scanner.scan(directories: [tempDir])
        XCTAssertEqual(secondScan.count, 2)
        XCTAssertTrue(secondScan.contains { $0.bundleIdentifier == "com.example.fresh" })

        try FileManager.default.removeItem(at: addedURL)
        let thirdScan = scanner.scan(directories: [tempDir])
        XCTAssertEqual(thirdScan.count, 1)
        XCTAssertFalse(thirdScan.contains { $0.bundleIdentifier == "com.example.fresh" })
        XCTAssertFalse(sigBefore.isEmpty)
    }

    func testDeduplicatesSameBundleAcrossDirectories() throws {
        let dirA = tempDir.appendingPathComponent("DirA", isDirectory: true)
        let dirB = tempDir.appendingPathComponent("DirB", isDirectory: true)
        try FileManager.default.createDirectory(at: dirA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: dirB, withIntermediateDirectories: true)

        try createFakeApp(named: "Safari", in: dirA, bundleId: "com.apple.Safari")
        try createFakeApp(named: "Safari", in: dirB, bundleId: "com.apple.Safari")

        let apps = scanner.scan(directories: [dirA, dirB])
        XCTAssertEqual(apps.count, 1)
        XCTAssertEqual(apps.first?.url.deletingLastPathComponent().lastPathComponent, "DirA")
    }

    func testDiscoversXcodeUtilitiesAndIgnoresOtherEmbeddedApps() throws {
        let xcodeURL = try createFakeApp(named: "Xcode", in: tempDir, bundleId: "com.apple.dt.Xcode")
        let xcodeAppsDir = xcodeURL.appendingPathComponent("Contents/Applications", isDirectory: true)
        let xcodeDevAppsDir = xcodeURL.appendingPathComponent("Contents/Developer/Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: xcodeAppsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: xcodeDevAppsDir, withIntermediateDirectories: true)

        try createFakeApp(named: "Instruments", in: xcodeAppsDir, bundleId: "com.apple.dt.Instruments")
        try createFakeApp(named: "FileMerge", in: xcodeAppsDir, bundleId: "com.apple.FileMerge")
        try createFakeApp(named: "Simulator", in: xcodeDevAppsDir, bundleId: "com.apple.iphonesimulator")
        try createFakeApp(
            named: "BackgroundHelper",
            in: xcodeAppsDir,
            bundleId: "com.apple.dt.bghelper",
            backgroundOnly: true
        )

        let otherAppURL = try createFakeApp(named: "OtherApp", in: tempDir, bundleId: "com.example.other")
        let otherEmbeddedDir = otherAppURL.appendingPathComponent("Contents/Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: otherEmbeddedDir, withIntermediateDirectories: true)
        try createFakeApp(named: "EmbeddedHelper", in: otherEmbeddedDir, bundleId: "com.example.other.helper")

        let apps = scanner.scan(directories: [tempDir])
        let bundleIDs = Set(apps.compactMap(\.bundleIdentifier))

        XCTAssertEqual(
            bundleIDs,
            [
                "com.apple.dt.Xcode",
                "com.apple.dt.Instruments",
                "com.apple.FileMerge",
                "com.apple.iphonesimulator",
                "com.example.other"
            ]
        )

        let signature = scanner.directoryModificationSignature(for: [tempDir])
        XCTAssertNotNil(signature[xcodeAppsDir.path])
        XCTAssertNotNil(signature[xcodeDevAppsDir.path])
        XCTAssertNil(signature[otherEmbeddedDir.path])
    }

    func testScansStandaloneAdditionalAppsWithoutIndexingSiblingAgents() throws {
        let appsDir = tempDir.appendingPathComponent("Apps", isDirectory: true)
        let coreServicesDir = tempDir.appendingPathComponent("CoreServices", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: coreServicesDir, withIntermediateDirectories: true)

        try createFakeApp(named: "Safari", in: appsDir, bundleId: "com.apple.Safari")
        let finderURL = try createFakeApp(named: "Finder", in: coreServicesDir, bundleId: "com.apple.finder")
        try createFakeApp(named: "ControlCenter", in: coreServicesDir, bundleId: "com.apple.controlcenter")

        let missingURL = coreServicesDir.appendingPathComponent("Missing.app", isDirectory: true)
        let scanned = scanner.scan(
            directories: [appsDir],
            additionalApps: [finderURL, finderURL, missingURL, coreServicesDir]
        )
        let bundleIDs = Set(scanned.compactMap(\.bundleIdentifier))

        XCTAssertEqual(bundleIDs, ["com.apple.Safari", "com.apple.finder"])
        XCTAssertEqual(scanned.count, 2)

        let signature = scanner.directoryModificationSignature(
            for: [appsDir],
            additionalApps: [finderURL, missingURL]
        )
        XCTAssertNotNil(signature[finderURL.path])
        XCTAssertNil(signature[missingURL.path])
        XCTAssertTrue(
            AppScanner.defaultAdditionalApps.contains { $0.path == "/System/Library/CoreServices/Finder.app" }
        )
    }

    func testScanRespectsCancellation() throws {
        try createFakeApp(named: "Alpha", in: tempDir, bundleId: "com.example.alpha")
        try createFakeApp(named: "Beta", in: tempDir, bundleId: "com.example.beta")

        let cancelled = scanner.scan(directories: [tempDir], isCancelled: { true })
        XCTAssertTrue(cancelled.isEmpty)
    }

    func testDirectoryWatcherFiltersInternalBundleEvents() {
        XCTAssertTrue(DirectoryWatcher.isRelevantEventPath("/Applications"))
        XCTAssertTrue(DirectoryWatcher.isRelevantEventPath("/Applications/Utilities"))
        XCTAssertTrue(DirectoryWatcher.isRelevantEventPath("/Applications/Safari.app"))
        XCTAssertTrue(DirectoryWatcher.isRelevantEventPath("/Applications/Safari.app/Contents"))
        XCTAssertTrue(DirectoryWatcher.isRelevantEventPath("/Applications/Safari.app/Contents/Info.plist"))
        XCTAssertTrue(DirectoryWatcher.isRelevantEventPath("/Applications/Xcode.app/Contents/Applications"))
        XCTAssertTrue(DirectoryWatcher.isRelevantEventPath("/Applications/Xcode.app/Contents/Developer/Applications"))

        XCTAssertFalse(DirectoryWatcher.isRelevantEventPath("/Applications/Slack.app/Contents/Frameworks/Electron.framework"))
        XCTAssertFalse(DirectoryWatcher.isRelevantEventPath("/Applications/Slack.app/Contents/Resources/app.asar"))
        XCTAssertFalse(DirectoryWatcher.isRelevantEventPath("/Applications/Slack.app/Contents/MacOS/Slack"))
    }

    @MainActor
    func testAppIndexCoordinatorAsyncRefreshDetectsNewApp() async throws {
        try createFakeApp(named: "Initial", in: tempDir, bundleId: "com.example.initial")
        let coordinator = AppIndexCoordinator(directories: [tempDir], additionalApps: [], scanner: scanner)

        let initialExpectation = expectation(description: "Initial index completes")
        coordinator.onCatalogUpdated = { apps in
            if apps.count == 1 {
                initialExpectation.fulfill()
            }
        }
        coordinator.forceReindex()
        await fulfillment(of: [initialExpectation], timeout: 3.0)
        XCTAssertEqual(coordinator.apps.count, 1)

        try createFakeApp(named: "Added", in: tempDir, bundleId: "com.example.added")
        let refreshExpectation = expectation(description: "Async refresh picks up new app")
        coordinator.onCatalogUpdated = { apps in
            if apps.count == 2 {
                refreshExpectation.fulfill()
            }
        }
        coordinator.refreshIfNeeded()
        await fulfillment(of: [refreshExpectation], timeout: 3.0)
        XCTAssertEqual(coordinator.apps.count, 2)
    }
}
