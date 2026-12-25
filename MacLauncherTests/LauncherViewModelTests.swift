import AppKit
import Carbon.HIToolbox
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

    func testCalculatorResultCopiesOnEnterAndDismissesWithoutRecordingFrecency() {
        let store = FrecencyStore(fileURL: nil)
        var launchedURLs: [URL] = []
        var revealedURLs: [URL] = []
        var copiedValues: [String] = []
        var dismissCount = 0

        let vm = LauncherViewModel(
            calculatorEngine: CalculatorEngine(locale: Locale(identifier: "en_US")),
            frecencyStore: store,
            onLaunchApp: { launchedURLs.append($0) },
            onRevealInFinder: { revealedURLs.append($0) },
            onCopyResult: { copiedValues.append($0) },
            onDismiss: { dismissCount += 1 }
        )
        vm.updateCatalog([makeApp("Safari"), makeApp("Calculator")])
        vm.query = "1000 * 25"

        XCTAssertEqual(vm.calculatorResult?.formattedValue, "25,000")
        XCTAssertEqual(vm.calculatorResult?.copyValue, "25000")
        XCTAssertTrue(vm.isCalculatorSelected)
        XCTAssertNil(vm.selectedResult)
        XCTAssertEqual(vm.items.count, 1)
        XCTAssertEqual(
            vm.preferredPanelHeight,
            LauncherViewModel.Layout.searchBarHeight
                + 1
                + LauncherViewModel.Layout.listVerticalPadding
                + LauncherViewModel.Layout.calculatorRowHeight
                + 1
                + LauncherViewModel.Layout.footerHeight
        )

        // Cmd+Enter is a no-op when calculator result is selected
        vm.revealSelectedInFinder()
        XCTAssertTrue(revealedURLs.isEmpty)
        XCTAssertTrue(copiedValues.isEmpty)
        XCTAssertEqual(dismissCount, 0)

        // Enter copies raw value and dismisses
        vm.launchSelected()
        XCTAssertEqual(copiedValues, ["25000"])
        XCTAssertTrue(launchedURLs.isEmpty)
        XCTAssertEqual(dismissCount, 1)

        // prepareForShow resets calculator state
        vm.prepareForShow()
        XCTAssertNil(vm.calculatorResult)
        XCTAssertTrue(vm.items.isEmpty)
        XCTAssertEqual(vm.preferredPanelHeight, LauncherViewModel.Layout.searchBarHeight)
    }

    func testNavigationBetweenCalculatorResultAndMatchingApps() {
        let store = FrecencyStore(fileURL: nil)
        var launchedURLs: [URL] = []
        var copiedValues: [String] = []

        let app = makeApp("2+2 Studio")
        let vm = LauncherViewModel(
            calculatorEngine: CalculatorEngine(locale: Locale(identifier: "en_US")),
            frecencyStore: store,
            onLaunchApp: { launchedURLs.append($0) },
            onRevealInFinder: { _ in },
            onCopyResult: { copiedValues.append($0) }
        )
        vm.updateCatalog([app])
        vm.query = "2+2"

        XCTAssertEqual(vm.items.count, 2)
        XCTAssertTrue(vm.isCalculatorSelected)

        vm.moveSelectionDown()
        XCTAssertFalse(vm.isCalculatorSelected)
        XCTAssertEqual(vm.selectedResult?.app, app)

        vm.launchSelected()
        XCTAssertEqual(launchedURLs, [app.url])
        XCTAssertTrue(copiedValues.isEmpty)

        vm.moveSelectionUp()
        XCTAssertTrue(vm.isCalculatorSelected)

        vm.activateResult(at: 0, revealInFinder: true)
        XCTAssertEqual(copiedValues, ["4"])
    }

    func testPanelCommandQTriggersQuitAndCommandVPastesIntoFocusedField() throws {
        let vm = LauncherViewModel(
            frecencyStore: FrecencyStore(fileURL: nil),
            onLaunchApp: { _ in },
            onRevealInFinder: { _ in }
        )
        let panel = LauncherPanel(viewModel: vm, iconCache: IconCache())
        var quitCount = 0
        panel.onQuit = { quitCount += 1 }

        let quitEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            characters: "q",
            charactersIgnoringModifiers: "q",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_Q)
        ))
        XCTAssertTrue(panel.performKeyEquivalent(with: quitEvent))
        XCTAssertEqual(quitCount, 1)

        // Verify Command+V pastes into the focused text field inside the panel
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 30))
        panel.contentView?.addSubview(field)
        XCTAssertTrue(panel.makeFirstResponder(field))

        let pasteboard = NSPasteboard.general
        let savedClipboard = pasteboard.string(forType: .string)
        defer {
            pasteboard.clearContents()
            if let savedClipboard {
                pasteboard.setString(savedClipboard, forType: .string)
            }
        }
        pasteboard.clearContents()
        pasteboard.setString("12 + 34", forType: .string)

        let pasteEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            characters: "v",
            charactersIgnoringModifiers: "v",
            isARepeat: false,
            keyCode: UInt16(kVK_ANSI_V)
        ))
        XCTAssertTrue(panel.performKeyEquivalent(with: pasteEvent))
        XCTAssertEqual(field.stringValue, "12 + 34")
    }

    func testCommandBackspaceTrashesSelectedAppAndPreservesSelection() throws {
        let store = FrecencyStore(fileURL: nil)
        let app1 = makeApp("SampleOne")
        let app2 = makeApp("SampleTwo")
        let app3 = makeApp("SampleThree")
        var trashedApps: [AppEntry] = []

        let vm = LauncherViewModel(
            frecencyStore: store,
            onLaunchApp: { _ in },
            onRevealInFinder: { _ in },
            canTrashApp: { $0.displayName != "SampleThree" },
            onTrashApp: { app in
                guard app.displayName != "SampleThree" else { return false }
                trashedApps.append(app)
                return true
            }
        )
        vm.updateCatalog([app1, app2, app3])
        vm.query = "sample"

        XCTAssertEqual(vm.results.count, 3)
        XCTAssertTrue(vm.canTrashSelectedApp)

        let panel = LauncherPanel(viewModel: vm, iconCache: IconCache())
        panel.onTrashApp = { [weak vm] in
            vm?.trashSelectedApp() ?? false
        }

        let trashEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: 0,
            windowNumber: panel.windowNumber,
            context: nil,
            characters: "\u{7f}",
            charactersIgnoringModifiers: "\u{7f}",
            isARepeat: false,
            keyCode: UInt16(kVK_Delete)
        ))

        // Select second item and trash it with Cmd+Backspace
        vm.select(index: 1)
        let secondApp = try XCTUnwrap(vm.selectedResult?.app)
        XCTAssertTrue(panel.performKeyEquivalent(with: trashEvent))
        XCTAssertEqual(trashedApps, [secondApp])
        XCTAssertEqual(vm.results.count, 2)
        XCTAssertEqual(vm.selectedIndex, 1)

        // When calculator result is selected, Cmd+Backspace is not consumed by app trashing
        vm.query = "2 + 2"
        XCTAssertTrue(vm.isCalculatorSelected)
        XCTAssertFalse(vm.canTrashSelectedApp)
        XCTAssertFalse(vm.trashSelectedApp())
    }
}
