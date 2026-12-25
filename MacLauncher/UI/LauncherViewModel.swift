import Foundation
import Observation

@MainActor
@Observable
final class LauncherViewModel {
    enum Layout {
        static let panelWidth: CGFloat = 640
        static let searchBarHeight: CGFloat = 60
        static let rowHeight: CGFloat = 48
        static let rowSpacing: CGFloat = 2
        static let listVerticalPadding: CGFloat = 16
        static let maxVisibleRows: Int = 8
        static let footerHeight: CGFloat = 30
        static let emptyStateHeight: CGFloat = 52
    }

    var query: String = "" {
        didSet {
            guard query != oldValue else { return }
            updateResults()
        }
    }

    private(set) var results: [SearchResult] = []
    private(set) var selectedIndex: Int = 0
    private(set) var focusGeneration: Int = 0
    private(set) var duplicateDisplayNames: Set<String> = []

    @ObservationIgnored private var apps: [AppEntry] = []
    @ObservationIgnored private let searchEngine: SearchEngine
    @ObservationIgnored private let frecencyStore: FrecencyStore
    @ObservationIgnored private let onRefreshCatalog: () -> Void
    @ObservationIgnored private let onLaunchApp: (URL) -> Void
    @ObservationIgnored private let onRevealInFinder: (URL) -> Void
    @ObservationIgnored var onDismiss: () -> Void
    @ObservationIgnored var onPreferredHeightChanged: ((CGFloat) -> Void)?

    var hasQuery: Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var preferredPanelHeight: CGFloat {
        if !hasQuery {
            return Layout.searchBarHeight
        }
        if results.isEmpty {
            return Layout.searchBarHeight + 1 + Layout.emptyStateHeight
        }
        let visibleCount = min(results.count, Layout.maxVisibleRows)
        let rowsHeight = CGFloat(visibleCount) * Layout.rowHeight
            + CGFloat(max(0, visibleCount - 1)) * Layout.rowSpacing
        return Layout.searchBarHeight + 1 + Layout.listVerticalPadding + rowsHeight + 1 + Layout.footerHeight
    }

    var selectedResult: SearchResult? {
        guard results.indices.contains(selectedIndex) else { return nil }
        return results[selectedIndex]
    }

    init(
        searchEngine: SearchEngine = SearchEngine(),
        frecencyStore: FrecencyStore,
        onRefreshCatalog: @escaping () -> Void = {},
        onLaunchApp: @escaping (URL) -> Void,
        onRevealInFinder: @escaping (URL) -> Void,
        onDismiss: @escaping () -> Void = {}
    ) {
        self.searchEngine = searchEngine
        self.frecencyStore = frecencyStore
        self.onRefreshCatalog = onRefreshCatalog
        self.onLaunchApp = onLaunchApp
        self.onRevealInFinder = onRevealInFinder
        self.onDismiss = onDismiss
    }

    func updateCatalog(_ newApps: [AppEntry]) {
        apps = newApps
        if hasQuery {
            updateResults()
        }
    }

    func prepareForShow() {
        query = ""
        results = []
        selectedIndex = 0
        duplicateDisplayNames = []
        focusGeneration &+= 1
        onPreferredHeightChanged?(preferredPanelHeight)
        onRefreshCatalog()
    }

    func moveSelectionUp() {
        guard !results.isEmpty else { return }
        if selectedIndex > 0 {
            selectedIndex -= 1
        } else {
            selectedIndex = results.count - 1
        }
    }

    func moveSelectionDown() {
        guard !results.isEmpty else { return }
        if selectedIndex + 1 < results.count {
            selectedIndex += 1
        } else {
            selectedIndex = 0
        }
    }

    func select(index: Int) {
        guard results.indices.contains(index) else { return }
        selectedIndex = index
    }

    func launchSelected() {
        guard let result = selectedResult else { return }
        activate(result, revealInFinder: false)
    }

    func revealSelectedInFinder() {
        guard let result = selectedResult else { return }
        activate(result, revealInFinder: true)
    }

    func activateResult(at index: Int, revealInFinder: Bool = false) {
        guard results.indices.contains(index) else { return }
        selectedIndex = index
        activate(results[index], revealInFinder: revealInFinder)
    }

    func dismiss() {
        onDismiss()
    }

    private func activate(_ result: SearchResult, revealInFinder: Bool) {
        let currentQuery = query
        onDismiss()
        if revealInFinder {
            onRevealInFinder(result.app.url)
        } else {
            frecencyStore.recordLaunch(appKey: result.app.appKey, query: currentQuery)
            onLaunchApp(result.app.url)
        }
    }

    private func updateResults() {
        let newResults = searchEngine.search(
            query: query,
            in: apps,
            frecency: frecencyStore,
            limit: 50
        )
        results = newResults
        selectedIndex = 0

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
        onPreferredHeightChanged?(preferredPanelHeight)
    }
}
