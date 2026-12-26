import Foundation
import os

enum AppTrashManager {
    private struct CaskSnapshot: Sendable {
        let signature: [String: Date]
        let managedAppPaths: Set<String>
        let managedBundleIdentifiers: Set<String>
    }

    private final class Cache: Sendable {
        private let state = OSAllocatedUnfairLock<CaskSnapshot?>(initialState: nil)

        func get(matching signature: [String: Date]) -> CaskSnapshot? {
            state.withLock { snapshot in
                guard let snapshot, snapshot.signature == signature else { return nil }
                return snapshot
            }
        }

        func set(_ snapshot: CaskSnapshot) {
            state.withLock { $0 = snapshot }
        }
    }

    private static let defaultCache = Cache()

    static func prewarmCache(caskroomDirectories: [URL]? = nil) {
        let directories = caskroomDirectories ?? defaultCaskroomDirectories()
        Task.detached(priority: .utility) {
            _ = loadCaskSnapshot(
                directories: directories,
                fileManager: .default,
                useCache: true
            )
        }
    }

    static func defaultCaskroomDirectories(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [URL] {
        var candidates: [String] = []
        if let customCaskroom = environment["HOMEBREW_CASKROOM"], !customCaskroom.isEmpty {
            candidates.append(customCaskroom)
        }
        if let customPrefix = environment["HOMEBREW_PREFIX"], !customPrefix.isEmpty {
            candidates.append((customPrefix as NSString).appendingPathComponent("Caskroom"))
        }
        candidates.append("/opt/homebrew/Caskroom")
        candidates.append("/usr/local/Caskroom")

        var seen: Set<String> = []
        var urls: [URL] = []
        for path in candidates {
            let url = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
            if seen.insert(url.path).inserted {
                urls.append(url)
            }
        }
        return urls
    }

    static func canTrashApp(
        at url: URL,
        bundleIdentifier: String? = nil,
        fileManager: FileManager = .default,
        caskroomDirectories: [URL]? = nil
    ) -> Bool {
        guard isEligibleAppURL(url) else { return false }
        guard fileManager.isDeletableFile(atPath: url.path) else { return false }
        return !isInstalledByHomebrew(
            at: url,
            bundleIdentifier: bundleIdentifier,
            fileManager: fileManager,
            caskroomDirectories: caskroomDirectories,
            useCache: caskroomDirectories == nil
        )
    }

    @discardableResult
    static func trashApp(
        at url: URL,
        bundleIdentifier: String? = nil,
        fileManager: FileManager = .default,
        caskroomDirectories: [URL]? = nil
    ) throws -> URL? {
        guard isEligibleAppURL(url) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        guard !isInstalledByHomebrew(
            at: url,
            bundleIdentifier: bundleIdentifier,
            fileManager: fileManager,
            caskroomDirectories: caskroomDirectories,
            useCache: false
        ) else {
            throw CocoaError(.fileWriteNoPermission)
        }

        var resultingURL: NSURL?
        try fileManager.trashItem(at: url, resultingItemURL: &resultingURL)
        return resultingURL as URL?
    }

    static func isInstalledByHomebrew(
        at url: URL,
        bundleIdentifier: String? = nil,
        fileManager: FileManager = .default,
        caskroomDirectories: [URL]? = nil,
        useCache: Bool = false
    ) -> Bool {
        let standardizedPath = url.standardizedFileURL.path
        let resolvedURL = url.resolvingSymlinksInPath().standardizedFileURL
        let resolvedPath = resolvedURL.path

        if hasHomebrewPathComponent(url.standardizedFileURL) || hasHomebrewPathComponent(resolvedURL) {
            return true
        }

        let directories = caskroomDirectories ?? defaultCaskroomDirectories()
        let snapshot = loadCaskSnapshot(
            directories: directories,
            fileManager: fileManager,
            useCache: useCache
        )

        if snapshot.managedAppPaths.contains(standardizedPath)
            || snapshot.managedAppPaths.contains(resolvedPath)
        {
            return true
        }

        if let bundleIdentifier, !bundleIdentifier.isEmpty,
           snapshot.managedBundleIdentifiers.contains(bundleIdentifier.lowercased())
        {
            return true
        }

        return false
    }

    private static func isEligibleAppURL(_ url: URL) -> Bool {
        guard url.isFileURL, url.pathExtension.lowercased() == "app" else {
            return false
        }

        let standardized = url.standardizedFileURL
        if standardized.path.hasPrefix("/System/") {
            return false
        }

        // Prevent trashing embedded utilities inside another .app bundle (e.g. Xcode.app/Contents/...).
        let parentComponents = standardized.deletingLastPathComponent().pathComponents
        if parentComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) {
            return false
        }

        return true
    }

    private static func hasHomebrewPathComponent(_ url: URL) -> Bool {
        url.pathComponents.contains { $0 == "Caskroom" || $0 == "Cellar" }
    }

    private static func loadCaskSnapshot(
        directories: [URL],
        fileManager: FileManager,
        useCache: Bool
    ) -> CaskSnapshot {
        let signature = caskroomSignature(directories: directories, fileManager: fileManager)
        if useCache, let cached = defaultCache.get(matching: signature) {
            return cached
        }

        var managedPaths: Set<String> = []
        var managedBundleIDs: Set<String> = []
        let homeDir = fileManager.homeDirectoryForCurrentUser

        for caskroom in directories {
            guard let tokens = try? fileManager.contentsOfDirectory(
                at: caskroom,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for tokenDir in tokens {
                guard let entries = try? fileManager.contentsOfDirectory(
                    at: tokenDir,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: []
                ) else {
                    continue
                }

                for entry in entries {
                    if entry.lastPathComponent == ".metadata" {
                        scanMetadataDirectory(
                            entry,
                            homeDirectory: homeDir,
                            fileManager: fileManager,
                            managedPaths: &managedPaths,
                            managedBundleIDs: &managedBundleIDs
                        )
                        continue
                    }

                    guard !entry.lastPathComponent.hasPrefix(".") else { continue }
                    scanVersionDirectory(
                        entry,
                        fileManager: fileManager,
                        managedPaths: &managedPaths
                    )
                }
            }
        }

        let snapshot = CaskSnapshot(
            signature: signature,
            managedAppPaths: managedPaths,
            managedBundleIdentifiers: managedBundleIDs
        )
        if useCache {
            defaultCache.set(snapshot)
        }
        return snapshot
    }

    private static func caskroomSignature(
        directories: [URL],
        fileManager: FileManager
    ) -> [String: Date] {
        var signature: [String: Date] = [:]
        for dir in directories {
            var uncachedDir = dir
            uncachedDir.removeCachedResourceValue(forKey: .contentModificationDateKey)
            if let values = try? uncachedDir.resourceValues(forKeys: [.contentModificationDateKey]),
               let date = values.contentModificationDate
            {
                signature[dir.path] = date
            }
        }
        return signature
    }

    private static func scanVersionDirectory(
        _ versionDir: URL,
        fileManager: FileManager,
        managedPaths: inout Set<String>
    ) {
        guard let children = try? fileManager.contentsOfDirectory(
            at: versionDir,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for child in children {
            let values = try? child.resourceValues(forKeys: [.isSymbolicLinkKey])
            guard values?.isSymbolicLink == true else { continue }
            let target = child.resolvingSymlinksInPath().standardizedFileURL
            if target.pathExtension.lowercased() == "app" {
                managedPaths.insert(target.path)
            }
        }
    }

    private static func scanMetadataDirectory(
        _ metadataDir: URL,
        homeDirectory: URL,
        fileManager: FileManager,
        managedPaths: inout Set<String>,
        managedBundleIDs: inout Set<String>
    ) {
        guard let enumerator = fileManager.enumerator(
            at: metadataDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for case let fileURL as URL in enumerator {
            guard fileURL.deletingLastPathComponent().lastPathComponent == "Casks" else { continue }
            let ext = fileURL.pathExtension.lowercased()
            if ext == "json" {
                parseCaskJSON(
                    at: fileURL,
                    homeDirectory: homeDirectory,
                    managedPaths: &managedPaths,
                    managedBundleIDs: &managedBundleIDs
                )
            } else if ext == "rb" {
                parseCaskRuby(
                    at: fileURL,
                    homeDirectory: homeDirectory,
                    managedPaths: &managedPaths,
                    managedBundleIDs: &managedBundleIDs
                )
            }
        }
    }

    private static func parseCaskJSON(
        at fileURL: URL,
        homeDirectory: URL,
        managedPaths: inout Set<String>,
        managedBundleIDs: inout Set<String>
    ) {
        guard let data = try? Data(contentsOf: fileURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let artifacts = root["artifacts"] as? [[String: Any]]
        else {
            return
        }

        for artifact in artifacts {
            if let appValues = artifact["app"] as? [Any] {
                var targetName: String?
                for element in appValues {
                    if let dict = element as? [String: Any], let target = dict["target"] as? String {
                        targetName = target
                    } else if targetName == nil, let source = element as? String {
                        targetName = source
                    }
                }
                if let targetName {
                    insertAppPathCandidates(targetName, homeDirectory: homeDirectory, into: &managedPaths)
                }
            }

            if let uninstallEntries = artifact["uninstall"] as? [[String: Any]] {
                for entry in uninstallEntries {
                    for path in stringList(from: entry["delete"]) + stringList(from: entry["trash"]) {
                        insertAppPathCandidates(path, homeDirectory: homeDirectory, into: &managedPaths)
                    }
                    for bundleID in stringList(from: entry["quit"]) {
                        if !bundleID.isEmpty, !bundleID.contains("*") {
                            managedBundleIDs.insert(bundleID.lowercased())
                        }
                    }
                    for pkgID in stringList(from: entry["pkgutil"]) {
                        if !pkgID.isEmpty, !pkgID.contains("*") {
                            managedBundleIDs.insert(pkgID.lowercased())
                        }
                    }
                }
            }
        }
    }

    private static func parseCaskRuby(
        at fileURL: URL,
        homeDirectory: URL,
        managedPaths: inout Set<String>,
        managedBundleIDs: inout Set<String>
    ) {
        guard let content = try? String(contentsOf: fileURL, encoding: .utf8) else { return }

        for rawLine in content.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("app ") {
                let literals = extractQuotedStrings(from: line)
                if let targetRange = line.range(of: "target:") {
                    let afterTarget = String(line[targetRange.upperBound...])
                    if let target = extractQuotedStrings(from: afterTarget).first {
                        insertAppPathCandidates(target, homeDirectory: homeDirectory, into: &managedPaths)
                        continue
                    }
                }
                if let first = literals.first {
                    insertAppPathCandidates(first, homeDirectory: homeDirectory, into: &managedPaths)
                }
            } else if line.contains("delete:") || line.contains("trash:") {
                for literal in extractQuotedStrings(from: line) where literal.lowercased().hasSuffix(".app") {
                    insertAppPathCandidates(literal, homeDirectory: homeDirectory, into: &managedPaths)
                }
            } else if line.contains("quit:") {
                for literal in extractQuotedStrings(from: line) where !literal.contains("*") && literal.contains(".") {
                    managedBundleIDs.insert(literal.lowercased())
                }
            }
        }
    }

    private static func insertAppPathCandidates(
        _ rawPath: String,
        homeDirectory: URL,
        into managedPaths: inout Set<String>
    ) {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasSuffix(".app") else { return }

        if trimmed.hasPrefix("/") {
            let url = URL(fileURLWithPath: trimmed).standardizedFileURL
            managedPaths.insert(url.path)
            managedPaths.insert(url.resolvingSymlinksInPath().standardizedFileURL.path)
        } else if trimmed.hasPrefix("~/") {
            let relative = String(trimmed.dropFirst(2))
            let url = homeDirectory.appendingPathComponent(relative).standardizedFileURL
            managedPaths.insert(url.path)
            managedPaths.insert(url.resolvingSymlinksInPath().standardizedFileURL.path)
        } else {
            let appFilename = URL(fileURLWithPath: trimmed).lastPathComponent
            let systemApps = URL(fileURLWithPath: "/Applications", isDirectory: true)
                .appendingPathComponent(appFilename).standardizedFileURL
            let userApps = homeDirectory
                .appendingPathComponent("Applications", isDirectory: true)
                .appendingPathComponent(appFilename).standardizedFileURL
            managedPaths.insert(systemApps.path)
            managedPaths.insert(userApps.path)
        }
    }

    private static func stringList(from value: Any?) -> [String] {
        if let single = value as? String {
            return [single]
        }
        if let list = value as? [String] {
            return list
        }
        return []
    }

    private static func extractQuotedStrings(from text: String) -> [String] {
        var results: [String] = []
        var activeQuote: Character?
        var current = ""

        for ch in text {
            if let quote = activeQuote {
                if ch == quote {
                    results.append(current)
                    current.removeAll(keepingCapacity: true)
                    activeQuote = nil
                } else {
                    current.append(ch)
                }
            } else if ch == "\"" || ch == "'" {
                activeQuote = ch
            }
        }
        return results
    }
}
