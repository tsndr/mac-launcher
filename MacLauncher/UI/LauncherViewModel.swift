import Foundation
import Observation

enum LauncherItem: Identifiable, Equatable, Sendable {
    case calculator(CalculatorResult)
    case app(SearchResult)

    var id: String {
        switch self {
        case .calculator:
            return "calculator-result"
        case .app(let result):
            return result.id
        }
    }
}

@MainActor
@Observable
final class LauncherViewModel {
    enum Layout {
        static let panelWidth: CGFloat = 640
        static let searchBarHeight: CGFloat = 60
        static let rowHeight: CGFloat = 48
        static let calculatorRowHeight: CGFloat = 64
        static let rowSpacing: CGFloat = 2
        static let listVerticalPadding: CGFloat = 16
        static let maxVisibleRows: Int = 8
        static let footerHeight: CGFloat = 30
        static let emptyStateHeight: CGFloat = 52
    }

    var query: String = "" {
        didSet {
            guard !isResettingState, query != oldValue else { return }
            updateResults()
        }
    }

    private(set) var calculatorResult: CalculatorResult?
    private(set) var results: [SearchResult] = []
    private(set) var items: [LauncherItem] = []
    private(set) var selectedIndex: Int = 0
    private(set) var focusGeneration: Int = 0
    private(set) var runningStateGeneration: Int = 0
    private(set) var duplicateDisplayNames: Set<String> = []
    private(set) var canTrashSelectedApp: Bool = false
    private(set) var canQuitSelectedApp: Bool = false

    @ObservationIgnored private var apps: [AppEntry] = []
    @ObservationIgnored private var cachedTrashableAppID: String?
    @ObservationIgnored private var isResettingState = false
    @ObservationIgnored private let searchEngine: SearchEngine
    @ObservationIgnored private let calculatorEngine: CalculatorEngine
    @ObservationIgnored private let frecencyStore: FrecencyStore
    @ObservationIgnored private let onRefreshCatalog: () -> Void
    @ObservationIgnored private let onLaunchApp: (URL) -> Void
    @ObservationIgnored private let onRevealInFinder: (URL) -> Void
    @ObservationIgnored private let onCopyResult: (String) -> Void
    @ObservationIgnored private let canTrashApp: (AppEntry) -> Bool
    @ObservationIgnored private let onTrashApp: (AppEntry) -> Bool
    @ObservationIgnored private let canQuitApp: (AppEntry) -> Bool
    @ObservationIgnored private let onQuitApp: (AppEntry) -> Bool
    @ObservationIgnored var onDismiss: () -> Void
    @ObservationIgnored var onPreferredHeightChanged: ((CGFloat) -> Void)?

    var hasQuery: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var listHeight: CGFloat {
        guard !items.isEmpty else { return 0 }
        let visibleItems = items.prefix(Layout.maxVisibleRows)
        let rowsHeight = visibleItems.reduce(CGFloat(0)) { partial, item in
            switch item {
            case .calculator:
                return partial + Layout.calculatorRowHeight
            case .app:
                return partial + Layout.rowHeight
            }
        }
        let spacingHeight = CGFloat(max(0, visibleItems.count - 1)) * Layout.rowSpacing
        return rowsHeight + spacingHeight + Layout.listVerticalPadding
    }

    var preferredPanelHeight: CGFloat {
        if !hasQuery {
            return Layout.searchBarHeight
        }
        if items.isEmpty {
            return Layout.searchBarHeight + 1 + Layout.emptyStateHeight
        }
        return Layout.searchBarHeight + 1 + listHeight + 1 + Layout.footerHeight
    }

    var selectedItem: LauncherItem? {
        guard items.indices.contains(selectedIndex) else { return nil }
        return items[selectedIndex]
    }

    var selectedResult: SearchResult? {
        guard case .app(let result) = selectedItem else { return nil }
        return result
    }

    var isCalculatorSelected: Bool {
        if case .calculator = selectedItem {
            return true
        }
        return false
    }

    init(
        searchEngine: SearchEngine = SearchEngine(),
        calculatorEngine: CalculatorEngine = CalculatorEngine(),
        frecencyStore: FrecencyStore,
        onRefreshCatalog: @escaping () -> Void = {},
        onLaunchApp: @escaping (URL) -> Void,
        onRevealInFinder: @escaping (URL) -> Void,
        onCopyResult: @escaping (String) -> Void = { _ in },
        canTrashApp: @escaping (AppEntry) -> Bool = {
            AppTrashManager.canTrashApp(at: $0.url, bundleIdentifier: $0.bundleIdentifier)
        },
        onTrashApp: @escaping (AppEntry) -> Bool = { _ in false },
        canQuitApp: @escaping (AppEntry) -> Bool = {
            AppQuitManager.canQuitApp($0)
        },
        onQuitApp: @escaping (AppEntry) -> Bool = { _ in false },
        onDismiss: @escaping () -> Void = {}
    ) {
        self.searchEngine = searchEngine
        self.calculatorEngine = calculatorEngine
        self.frecencyStore = frecencyStore
        self.onRefreshCatalog = onRefreshCatalog
        self.onLaunchApp = onLaunchApp
        self.onRevealInFinder = onRevealInFinder
        self.onCopyResult = onCopyResult
        self.canTrashApp = canTrashApp
        self.onTrashApp = onTrashApp
        self.canQuitApp = canQuitApp
        self.onQuitApp = onQuitApp
        self.onDismiss = onDismiss
    }

    func updateCatalog(_ newApps: [AppEntry]) {
        apps = newApps
        cachedTrashableAppID = nil
        if hasQuery {
            updateResults()
        }
    }

    func prepareForShow() {
        resetSearchState()
        focusGeneration &+= 1
        runningStateGeneration &+= 1
        onPreferredHeightChanged?(preferredPanelHeight)
        onRefreshCatalog()
    }

    func clearAfterDismiss() {
        resetSearchState()
    }

    func refreshRunningState() {
        runningStateGeneration &+= 1
        updateQuitCapability()
    }

    func moveSelectionUp() {
        guard !items.isEmpty else { return }
        if selectedIndex > 0 {
            selectedIndex -= 1
        } else {
            selectedIndex = items.count - 1
        }
        updateSelectionCapabilities()
    }

    func moveSelectionDown() {
        guard !items.isEmpty else { return }
        if selectedIndex + 1 < items.count {
            selectedIndex += 1
        } else {
            selectedIndex = 0
        }
        updateSelectionCapabilities()
    }

    func select(index: Int) {
        guard items.indices.contains(index) else { return }
        selectedIndex = index
        updateSelectionCapabilities()
    }

    func launchSelected() {
        guard let item = selectedItem else { return }
        activate(item, revealInFinder: false)
    }

    func revealSelectedInFinder() {
        guard let item = selectedItem, case .app = item else { return }
        activate(item, revealInFinder: true)
    }

    @discardableResult
    func trashSelectedApp() -> Bool {
        guard let result = selectedResult else { return false }
        let previousIndex = selectedIndex
        if onTrashApp(result.app) {
            apps.removeAll { $0.id == result.app.id }
            cachedTrashableAppID = nil
            updateResults(preservingSelectionAt: previousIndex)
        }
        return true
    }

    @discardableResult
    func quitSelectedApp() -> Bool {
        guard let result = selectedResult else { return false }
        guard canQuitApp(result.app) else { return false }
        guard onQuitApp(result.app) else { return false }
        refreshRunningState()
        onDismiss()
        return true
    }

    func activateResult(at index: Int, revealInFinder: Bool = false) {
        guard items.indices.contains(index) else { return }
        selectedIndex = index
        updateSelectionCapabilities()
        activate(items[index], revealInFinder: revealInFinder)
    }

    func dismiss() {
        onDismiss()
    }

    private func resetSearchState() {
        isResettingState = true
        defer { isResettingState = false }
        query = ""
        calculatorResult = nil
        results = []
        items = []
        selectedIndex = 0
        duplicateDisplayNames = []
        cachedTrashableAppID = nil
        canTrashSelectedApp = false
        canQuitSelectedApp = false
    }

    private func updateSelectionCapabilities() {
        updateQuitCapability()
        guard let result = selectedResult else {
            cachedTrashableAppID = nil
            canTrashSelectedApp = false
            return
        }
        if cachedTrashableAppID != result.app.id {
            cachedTrashableAppID = result.app.id
            canTrashSelectedApp = canTrashApp(result.app)
        }
    }

    private func updateQuitCapability() {
        guard let result = selectedResult else {
            canQuitSelectedApp = false
            return
        }
        canQuitSelectedApp = canQuitApp(result.app)
    }

    private func activate(_ item: LauncherItem, revealInFinder: Bool) {
        switch item {
        case .calculator(let calcResult):
            onDismiss()
            onCopyResult(calcResult.copyValue)
        case .app(let result):
            let currentQuery = query
            onDismiss()
            if revealInFinder {
                onRevealInFinder(result.app.url)
            } else {
                frecencyStore.recordLaunch(appKey: result.app.appKey, query: currentQuery)
                onLaunchApp(result.app.url)
            }
        }
    }

    private func updateResults(preservingSelectionAt preferredIndex: Int? = nil) {
        let calcResult = calculatorEngine.evaluate(query)
        let newResults = searchEngine.search(
            query: query,
            in: apps,
            frecency: frecencyStore,
            limit: 50
        )

        calculatorResult = calcResult
        results = newResults

        var combined: [LauncherItem] = []
        combined.reserveCapacity(newResults.count + (calcResult == nil ? 0 : 1))
        if let calcResult {
            combined.append(.calculator(calcResult))
        }
        combined.append(contentsOf: newResults.map(LauncherItem.app))
        items = combined
        if let preferredIndex, !combined.isEmpty {
            selectedIndex = min(max(0, preferredIndex), combined.count - 1)
        } else {
            selectedIndex = 0
        }

        var counts: [String: Int] = [:]
        var duplicates: Set<String> = []
        for item in newResults {
            let name = item.app.displayName
            let next = (counts[name] ?? 0) + 1
            counts[name] = next
            if next > 1 {
                duplicates.insert(name)
            }
        }
        duplicateDisplayNames = duplicates
        updateSelectionCapabilities()
        onPreferredHeightChanged?(preferredPanelHeight)
    }
}
