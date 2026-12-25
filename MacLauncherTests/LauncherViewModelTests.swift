import Foundation
import XCTest
@testable import MacLauncher

@MainActor
final class LauncherViewModelTests: XCTestCase {
    private func makeApp(_ name: String, folder: String = "Applications") -> AppEntry {
        let url = URL(fileURLWithPath: "/\(folder)/\(name).app")
        return AppEntry(
            id: url.path,
            url: url,
            bundleIdentifier: "com.example.\(name.lowercased())",
            displayName: name
        )
    }

    func testCompactHeightWhenEmptyAndExpandedHeightWithResults() {
        let store = FrecencyStore(fileURL: nil)
        let vm = LauncherViewModel(
            frecencyStore: store,
            onLaunchApp: { _ in },
            onRevealInFinder: { _ in }
        )
        vm.updateCatalog([makeApp("Safari"), makeApp("Slack"), makeApp("Spotify")])

        XCTAssertEqual(vm.preferredPanelHeight, LauncherViewModel.Layout.searchBarHeight)

        vm.query = "s"
        XCTAssertEqual(vm.results.count, 3)
        XCTAssertGreaterThan(vm.preferredPanelHeight, LauncherViewModel.Layout.searchBarHeight)

        vm.query = "zzzznotfound"
        XCTAssertTrue(vm.results.isEmpty)
        XCTAssertEqual(
            vm.preferredPanelHeight,
            LauncherViewModel.Layout.searchBarHeight + 1 + LauncherViewModel.Layout.emptyStateHeight
        )
    }

    func testSelectionNavigationWrapsAround() {
        let store = FrecencyStore(fileURL: nil)
        let vm = LauncherViewModel(
            frecencyStore: store,
            onLaunchApp: { _ in },
            onRevealInFinder: { _ in }
        )
        vm.updateCatalog([makeApp("Safari"), makeApp("Slack"), makeApp("Spotify")])
        vm.query = "s"

        XCTAssertEqual(vm.selectedIndex, 0)
        vm.moveSelectionUp()
        XCTAssertEqual(vm.selectedIndex, 2)
        vm.moveSelectionDown()
        XCTAssertEqual(vm.selectedIndex, 0)
        vm.moveSelectionDown()
        XCTAssertEqual(vm.selectedIndex, 1)
    }

    func testLaunchAndRevealInFinderActions() {
        let store = FrecencyStore(fileURL: nil)
        var launchedURLs: [URL] = []
        var revealedURLs: [URL] = []
        var dismissCount = 0

        let vm = LauncherViewModel(
            frecencyStore: store,
            onLaunchApp: { launchedURLs.append($0) },
            onRevealInFinder: { revealedURLs.append($0) },
            onDismiss: { dismissCount += 1 }
        )
        let safari = makeApp("Safari")
        vm.updateCatalog([safari])
        vm.query = "saf"

        vm.revealSelectedInFinder()
        XCTAssertEqual(revealedURLs, [safari.url])
        XCTAssertTrue(launchedURLs.isEmpty)
        XCTAssertEqual(store.launchCount(for: safari.appKey), 0)
        XCTAssertEqual(dismissCount, 1)

        vm.launchSelected()
        XCTAssertEqual(launchedURLs, [safari.url])
        XCTAssertEqual(store.launchCount(for: safari.appKey), 1)
        XCTAssertEqual(dismissCount, 2)
    }

    func testReopenRestoresHiddenMenuBarIcon() {
        let suiteName = "MacLauncherTests.Reopen.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = SettingsStore(defaults: defaults)
        settings.isMenuBarIconHidden = true

        let delegate = AppDelegate(
            settingsStore: settings,
            frecencyStore: FrecencyStore(fileURL: nil),
            indexCoordinator: AppIndexCoordinator(directories: [], additionalApps: [])
        )

        delegate.handleApplicationReopen()
        XCTAssertFalse(settings.isMenuBarIconHidden)
    }
}
