import Foundation
import XCTest
@testable import MacLauncher

@MainActor
final class AppQuitManagerTests: XCTestCase {
    private final class MockRunningApplication: RunningApplicationRepresenting {
        let bundleIdentifier: String?
        let bundleURL: URL?
        let processIdentifier: pid_t
        var isTerminated: Bool
        var terminateResult: Bool
        private(set) var terminateCallCount = 0

        init(
            bundleIdentifier: String?,
            bundleURL: URL?,
            processIdentifier: pid_t = 1000,
            isTerminated: Bool = false,
            terminateResult: Bool = true
        ) {
            self.bundleIdentifier = bundleIdentifier
            self.bundleURL = bundleURL
            self.processIdentifier = processIdentifier
            self.isTerminated = isTerminated
            self.terminateResult = terminateResult
        }

        @discardableResult
        func terminate() -> Bool {
            terminateCallCount += 1
            return terminateResult
        }
    }

    private func makeApp(
        name: String,
        path: String,
        id: String? = nil,
        bundleIdentifier: String? = nil
    ) -> AppEntry {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        return AppEntry(
            id: id ?? url.path,
            url: url,
            bundleIdentifier: bundleIdentifier,
            displayName: name
        )
    }

    func testQuitsRunningAppMatchingBundleURLAndIgnoresTerminatedInstances() {
        let safari = makeApp(
            name: "Safari",
            path: "/Applications/Safari.app",
            bundleIdentifier: "com.apple.Safari"
        )
        let terminated = MockRunningApplication(
            bundleIdentifier: "com.apple.Safari",
            bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"),
            processIdentifier: 101,
            isTerminated: true
        )
        let running = MockRunningApplication(
            bundleIdentifier: "com.apple.Safari",
            bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"),
            processIdentifier: 102
        )

        XCTAssertTrue(AppQuitManager.canQuitApp(safari, runningApplications: [terminated, running]))
        XCTAssertTrue(AppQuitManager.quitApp(safari, runningApplications: [terminated, running]))
        XCTAssertEqual(terminated.terminateCallCount, 0)
        XCTAssertEqual(running.terminateCallCount, 1)
    }

    func testMatchesCryptexAppPathsAcrossSystemLocations() {
        let safari = makeApp(
            name: "Safari",
            path: "/System/Cryptexes/App/System/Applications/Safari.app",
            bundleIdentifier: "com.apple.Safari"
        )
        let running = MockRunningApplication(
            bundleIdentifier: "com.apple.Safari",
            bundleURL: URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"),
            processIdentifier: 200
        )

        XCTAssertTrue(AppQuitManager.canQuitApp(safari, runningApplications: [running]))
        XCTAssertTrue(AppQuitManager.quitApp(safari, runningApplications: [running]))
        XCTAssertEqual(running.terminateCallCount, 1)
    }

    func testDistinguishesSeparateOnDiskCopiesSharingBundleIdentifier() {
        let xcode = makeApp(
            name: "Xcode",
            path: "/Applications/Xcode.app",
            bundleIdentifier: "com.apple.dt.Xcode"
        )
        let xcodeBeta = makeApp(
            name: "Xcode-beta",
            path: "/Applications/Xcode-beta.app",
            bundleIdentifier: "com.apple.dt.Xcode"
        )
        let runningBeta = MockRunningApplication(
            bundleIdentifier: "com.apple.dt.Xcode",
            bundleURL: URL(fileURLWithPath: "/Applications/Xcode-beta.app"),
            processIdentifier: 301
        )

        XCTAssertFalse(
            AppQuitManager.canQuitApp(
                xcode,
                runningApplications: [runningBeta],
                fileExists: { $0 == "/Applications/Xcode-beta.app" }
            )
        )
        XCTAssertFalse(
            AppQuitManager.quitApp(
                xcode,
                runningApplications: [runningBeta],
                fileExists: { $0 == "/Applications/Xcode-beta.app" }
            )
        )
        XCTAssertEqual(runningBeta.terminateCallCount, 0)

        XCTAssertTrue(
            AppQuitManager.canQuitApp(
                xcodeBeta,
                runningApplications: [runningBeta],
                fileExists: { $0 == "/Applications/Xcode-beta.app" }
            )
        )
        XCTAssertTrue(
            AppQuitManager.quitApp(
                xcodeBeta,
                runningApplications: [runningBeta],
                fileExists: { $0 == "/Applications/Xcode-beta.app" }
            )
        )
        XCTAssertEqual(runningBeta.terminateCallCount, 1)
    }

    func testFallsBackToBundleIDForTranslocatedOrReplacedApps() {
        let app = makeApp(
            name: "Demo",
            path: "/Applications/Demo.app",
            bundleIdentifier: "com.example.demo"
        )
        let translocated = MockRunningApplication(
            bundleIdentifier: "com.example.demo",
            bundleURL: URL(fileURLWithPath: "/private/var/folders/ab/cd/T/AppTranslocation/1234/d/Demo.app"),
            processIdentifier: 401
        )
        let replaced = MockRunningApplication(
            bundleIdentifier: "com.example.demo",
            bundleURL: URL(fileURLWithPath: "/opt/homebrew/Caskroom/demo/1.0/Demo.app"),
            processIdentifier: 402
        )

        XCTAssertTrue(
            AppQuitManager.quitApp(
                app,
                runningApplications: [translocated],
                fileExists: { _ in true }
            )
        )
        XCTAssertEqual(translocated.terminateCallCount, 1)

        XCTAssertTrue(
            AppQuitManager.quitApp(
                app,
                runningApplications: [replaced],
                fileExists: { _ in false }
            )
        )
        XCTAssertEqual(replaced.terminateCallCount, 1)
    }

    func testQuittingCurrentProcessUsesTerminateCurrentAppHook() {
        let launcher = makeApp(
            name: "Mac Launcher",
            path: "/Applications/MacLauncher.app",
            bundleIdentifier: "com.tsndr.MacLauncher"
        )
        let current = MockRunningApplication(
            bundleIdentifier: "com.tsndr.MacLauncher",
            bundleURL: URL(fileURLWithPath: "/Applications/MacLauncher.app"),
            processIdentifier: 999
        )
        var terminatedCurrent = 0

        XCTAssertTrue(
            AppQuitManager.quitApp(
                launcher,
                runningApplications: [current],
                currentProcessIdentifier: 999,
                terminateCurrentApp: { terminatedCurrent += 1 }
            )
        )
        XCTAssertEqual(terminatedCurrent, 1)
        XCTAssertEqual(current.terminateCallCount, 0)
    }

    func testRunningAppIndexMatchesLiveSemantics() {
        let safari = makeApp(
            name: "Safari",
            path: "/System/Cryptexes/App/System/Applications/Safari.app",
            bundleIdentifier: "com.apple.Safari"
        )
        let xcode = makeApp(
            name: "Xcode",
            path: "/Applications/Xcode.app",
            bundleIdentifier: "com.apple.dt.Xcode"
        )
        let xcodeBeta = makeApp(
            name: "Xcode-beta",
            path: "/Applications/Xcode-beta.app",
            bundleIdentifier: "com.apple.dt.Xcode"
        )
        let translocated = makeApp(
            name: "Demo",
            path: "/Applications/Demo.app",
            bundleIdentifier: "com.example.demo"
        )
        let stopped = makeApp(
            name: "Notes",
            path: "/System/Applications/Notes.app",
            bundleIdentifier: "com.apple.Notes"
        )

        let runningApps: [any RunningApplicationRepresenting] = [
            MockRunningApplication(
                bundleIdentifier: "com.apple.Safari",
                bundleURL: URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"),
                processIdentifier: 501
            ),
            MockRunningApplication(
                bundleIdentifier: "com.apple.dt.Xcode",
                bundleURL: URL(fileURLWithPath: "/Applications/Xcode-beta.app"),
                processIdentifier: 502
            ),
            MockRunningApplication(
                bundleIdentifier: "com.example.demo",
                bundleURL: URL(fileURLWithPath: "/private/var/folders/ab/cd/T/AppTranslocation/1234/d/Demo.app"),
                processIdentifier: 503
            ),
            MockRunningApplication(
                bundleIdentifier: "com.apple.Notes",
                bundleURL: URL(fileURLWithPath: "/System/Applications/Notes.app"),
                processIdentifier: 504,
                isTerminated: true
            )
        ]

        let index = AppQuitManager.RunningAppIndex(
            runningApplications: runningApps,
            fileExists: { $0 == "/Applications/Xcode-beta.app" }
        )

        XCTAssertTrue(index.canQuitApp(safari))
        XCTAssertFalse(index.canQuitApp(xcode))
        XCTAssertTrue(index.canQuitApp(xcodeBeta))
        XCTAssertTrue(index.canQuitApp(translocated))
        XCTAssertFalse(index.canQuitApp(stopped))
    }
}
