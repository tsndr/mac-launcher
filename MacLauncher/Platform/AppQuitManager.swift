import AppKit
import Foundation

protocol RunningApplicationRepresenting {
    var bundleIdentifier: String? { get }
    var bundleURL: URL? { get }
    var processIdentifier: pid_t { get }
    var isTerminated: Bool { get }
    @discardableResult
    func terminate() -> Bool
}

extension NSRunningApplication: RunningApplicationRepresenting {}

@MainActor
enum AppQuitManager {
    @MainActor
    struct RunningAppIndex {
        private let normalizedPaths: Set<String>
        private let fallbackBundleIdentifiers: Set<String>

        init(
            runningApplications: [any RunningApplicationRepresenting] = NSWorkspace.shared.runningApplications,
            fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
        ) {
            var paths: Set<String> = []
            var fallbackIDs: Set<String> = []
            paths.reserveCapacity(runningApplications.count * 2)

            for runningApp in runningApplications where !runningApp.isTerminated {
                if let bundleURL = runningApp.bundleURL {
                    paths.formUnion(AppQuitManager.normalizedPaths(for: bundleURL))
                    if let bundleID = runningApp.bundleIdentifier?.lowercased(), !bundleID.isEmpty {
                        let stdPath = bundleURL.standardizedFileURL.path
                        if stdPath.contains("/AppTranslocation/") || !fileExists(stdPath) {
                            fallbackIDs.insert(bundleID)
                        }
                    }
                } else if let bundleID = runningApp.bundleIdentifier?.lowercased(), !bundleID.isEmpty {
                    fallbackIDs.insert(bundleID)
                }
            }

            self.normalizedPaths = paths
            self.fallbackBundleIdentifiers = fallbackIDs
        }

        func canQuitApp(_ app: AppEntry) -> Bool {
            let targetPaths = AppQuitManager.targetNormalizedPaths(for: app)
            if !normalizedPaths.isDisjoint(with: targetPaths) {
                return true
            }
            if let bundleID = app.bundleIdentifier?.lowercased(), !bundleID.isEmpty {
                return fallbackBundleIdentifiers.contains(bundleID)
            }
            return false
        }
    }

    private static let cryptexPrefixes = [
        "/System/Volumes/Preboot/Cryptexes/App",
        "/System/Cryptexes/App"
    ]

    private static var cachedRunningIndex: RunningAppIndex?

    static func invalidateRunningAppIndex() {
        cachedRunningIndex = nil
    }

    static func canQuitAppCached(_ app: AppEntry) -> Bool {
        if let index = cachedRunningIndex {
            return index.canQuitApp(app)
        }
        let index = RunningAppIndex()
        cachedRunningIndex = index
        return index.canQuitApp(app)
    }

    static func canQuitApp(
        _ app: AppEntry,
        runningApplications: [any RunningApplicationRepresenting] = NSWorkspace.shared.runningApplications,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> Bool {
        !matchingRunningApplications(
            for: app,
            in: runningApplications,
            fileExists: fileExists
        ).isEmpty
    }

    @discardableResult
    static func quitApp(
        _ app: AppEntry,
        runningApplications: [any RunningApplicationRepresenting] = NSWorkspace.shared.runningApplications,
        currentProcessIdentifier: pid_t = ProcessInfo.processInfo.processIdentifier,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        terminateCurrentApp: () -> Void = { NSApp.terminate(nil) }
    ) -> Bool {
        let matches = matchingRunningApplications(
            for: app,
            in: runningApplications,
            fileExists: fileExists
        )
        guard !matches.isEmpty else { return false }

        var terminatedAny = false
        for runningApp in matches {
            if runningApp.processIdentifier == currentProcessIdentifier {
                terminateCurrentApp()
                terminatedAny = true
            } else if runningApp.terminate() {
                terminatedAny = true
            }
        }
        return terminatedAny
    }

    static func matchingRunningApplications(
        for app: AppEntry,
        in runningApplications: [any RunningApplicationRepresenting],
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [any RunningApplicationRepresenting] {
        let activeApps = runningApplications.filter { !$0.isTerminated }
        guard !activeApps.isEmpty else { return [] }

        let targetPaths = targetNormalizedPaths(for: app)

        let exactURLMatches = activeApps.filter { runningApp in
            guard let bundleURL = runningApp.bundleURL else { return false }
            return !normalizedPaths(for: bundleURL).isDisjoint(with: targetPaths)
        }
        if !exactURLMatches.isEmpty {
            return exactURLMatches
        }

        guard let targetBundleID = app.bundleIdentifier?.lowercased(), !targetBundleID.isEmpty else {
            return []
        }

        // Fall back to bundle ID only when the running instance cannot be distinguished as another on-disk copy.
        return activeApps.filter { runningApp in
            guard runningApp.bundleIdentifier?.lowercased() == targetBundleID else {
                return false
            }
            guard let bundleURL = runningApp.bundleURL else {
                return true
            }
            let path = bundleURL.standardizedFileURL.path
            return path.contains("/AppTranslocation/") || !fileExists(path)
        }
    }

    private static func targetNormalizedPaths(for app: AppEntry) -> Set<String> {
        var targetPaths = normalizedPaths(for: app.url)
        if !app.id.isEmpty, app.id != app.url.standardizedFileURL.path {
            targetPaths.formUnion(normalizedPaths(for: URL(fileURLWithPath: app.id)))
        }
        return targetPaths
    }

    private static func normalizedPaths(for url: URL) -> Set<String> {
        var paths: Set<String> = []
        let candidates = [
            url.standardizedFileURL.path,
            url.resolvingSymlinksInPath().standardizedFileURL.path
        ]

        for rawPath in candidates {
            let trimmed = stripTrailingSlash(rawPath)
            guard !trimmed.isEmpty else { continue }
            paths.insert(trimmed)

            if trimmed.hasPrefix("/private/") {
                paths.insert(String(trimmed.dropFirst("/private".count)))
            }

            for prefix in cryptexPrefixes where trimmed.hasPrefix(prefix) {
                let stripped = String(trimmed.dropFirst(prefix.count))
                if !stripped.isEmpty {
                    paths.insert(stripped)
                }
            }
        }

        return paths
    }

    private static func stripTrailingSlash(_ path: String) -> String {
        guard path.count > 1, path.hasSuffix("/") else { return path }
        return String(path.dropLast())
    }
}
