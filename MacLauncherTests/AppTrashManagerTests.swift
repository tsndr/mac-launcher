import Foundation
import XCTest
@testable import MacLauncher

final class AppTrashManagerTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacLauncherTrashTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try super.tearDownWithError()
    }

    private func makeDummyApp(named name: String, in directory: URL) throws -> URL {
        let appURL = directory.appendingPathComponent("\(name).app", isDirectory: true)
        try FileManager.default.createDirectory(
            at: appURL.appendingPathComponent("Contents", isDirectory: true),
            withIntermediateDirectories: true
        )
        return appURL
    }

    func testTrashesStandaloneWritableNonHomebrewApp() throws {
        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let caskroom = tempRoot.appendingPathComponent("Caskroom", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: caskroom, withIntermediateDirectories: true)

        let appURL = try makeDummyApp(named: "Standalone", in: appsDir)

        XCTAssertTrue(AppTrashManager.canTrashApp(at: appURL, caskroomDirectories: [caskroom]))
        let trashedURL = try AppTrashManager.trashApp(at: appURL, caskroomDirectories: [caskroom])
        defer {
            if let trashedURL {
                try? FileManager.default.removeItem(at: trashedURL)
            }
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: appURL.path))
    }

    func testRejectsSystemAndEmbeddedApps() throws {
        let systemSafari = URL(fileURLWithPath: "/System/Applications/Safari.app", isDirectory: true)
        XCTAssertFalse(AppTrashManager.canTrashApp(at: systemSafari, caskroomDirectories: []))
        XCTAssertThrowsError(try AppTrashManager.trashApp(at: systemSafari, caskroomDirectories: []))

        let xcodeURL = try makeDummyApp(named: "Xcode", in: tempRoot)
        let embeddedDir = xcodeURL.appendingPathComponent("Contents/Applications", isDirectory: true)
        try FileManager.default.createDirectory(at: embeddedDir, withIntermediateDirectories: true)
        let instrumentsURL = try makeDummyApp(named: "Instruments", in: embeddedDir)

        XCTAssertFalse(AppTrashManager.canTrashApp(at: instrumentsURL, caskroomDirectories: []))
        XCTAssertThrowsError(try AppTrashManager.trashApp(at: instrumentsURL, caskroomDirectories: []))
    }

    func testRejectsAppSymlinkedIntoCaskroom() throws {
        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let caskVersionDir = tempRoot
            .appendingPathComponent("Caskroom/demo/1.0", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: caskVersionDir, withIntermediateDirectories: true)

        let targetApp = try makeDummyApp(named: "BrewLinked", in: caskVersionDir)
        let symlinkApp = appsDir.appendingPathComponent("BrewLinked.app")
        try FileManager.default.createSymbolicLink(at: symlinkApp, withDestinationURL: targetApp)

        XCTAssertTrue(AppTrashManager.isInstalledByHomebrew(at: symlinkApp, caskroomDirectories: []))
        XCTAssertFalse(AppTrashManager.canTrashApp(at: symlinkApp, caskroomDirectories: []))
        XCTAssertThrowsError(try AppTrashManager.trashApp(at: symlinkApp, caskroomDirectories: []))
    }

    func testRejectsAppMovedFromCaskroomWithWrapperSymlink() throws {
        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let caskroom = tempRoot.appendingPathComponent("Caskroom", isDirectory: true)
        let caskVersionDir = caskroom.appendingPathComponent("demo/1.0", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: caskVersionDir, withIntermediateDirectories: true)

        let appURL = try makeDummyApp(named: "BrewMoved", in: appsDir)
        let wrapperSymlink = caskVersionDir.appendingPathComponent("BrewMoved.app")
        try FileManager.default.createSymbolicLink(at: wrapperSymlink, withDestinationURL: appURL)

        XCTAssertTrue(AppTrashManager.isInstalledByHomebrew(at: appURL, caskroomDirectories: [caskroom]))
        XCTAssertFalse(AppTrashManager.canTrashApp(at: appURL, caskroomDirectories: [caskroom]))
        XCTAssertThrowsError(try AppTrashManager.trashApp(at: appURL, caskroomDirectories: [caskroom]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: appURL.path))
    }

    func testRejectsPkgCaskAppDetectedViaJsonMetadata() throws {
        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let caskroom = tempRoot.appendingPathComponent("Caskroom", isDirectory: true)
        let casksMetadataDir = caskroom
            .appendingPathComponent("my-pkg-app/.metadata/2.0/20260101/Casks", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: casksMetadataDir, withIntermediateDirectories: true)

        let appURL = try makeDummyApp(named: "PkgApp", in: appsDir)
        let metadataJSON = """
        {
          "artifacts": [
            {
              "uninstall": [
                {
                  "quit": "com.example.pkgapp",
                  "delete": "\(appURL.path)"
                }
              ]
            }
          ]
        }
        """
        try metadataJSON.write(
            to: casksMetadataDir.appendingPathComponent("my-pkg-app.json"),
            atomically: true,
            encoding: .utf8
        )

        XCTAssertTrue(
            AppTrashManager.isInstalledByHomebrew(
                at: appURL,
                bundleIdentifier: "com.example.pkgapp",
                caskroomDirectories: [caskroom]
            )
        )
        XCTAssertFalse(
            AppTrashManager.canTrashApp(
                at: appURL,
                bundleIdentifier: "com.example.pkgapp",
                caskroomDirectories: [caskroom]
            )
        )
        XCTAssertThrowsError(
            try AppTrashManager.trashApp(
                at: appURL,
                bundleIdentifier: "com.example.pkgapp",
                caskroomDirectories: [caskroom]
            )
        )
    }

    func testRejectsAppDetectedViaBundleIdentifierInJsonMetadata() throws {
        let appsDir = tempRoot.appendingPathComponent("Applications", isDirectory: true)
        let caskroom = tempRoot.appendingPathComponent("Caskroom", isDirectory: true)
        let casksMetadataDir = caskroom
            .appendingPathComponent("bundle-app/.metadata/1.0/20260101/Casks", isDirectory: true)
        try FileManager.default.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: casksMetadataDir, withIntermediateDirectories: true)

        let appURL = try makeDummyApp(named: "CustomName", in: appsDir)
        let metadataJSON = """
        {
          "artifacts": [
            {
              "uninstall": [
                {
                  "quit": ["com.example.bundleapp"]
                }
              ]
            }
          ]
        }
        """
        try metadataJSON.write(
            to: casksMetadataDir.appendingPathComponent("bundle-app.json"),
            atomically: true,
            encoding: .utf8
        )

        XCTAssertFalse(
            AppTrashManager.canTrashApp(
                at: appURL,
                bundleIdentifier: "com.example.bundleapp",
                caskroomDirectories: [caskroom]
            )
        )
    }
}
