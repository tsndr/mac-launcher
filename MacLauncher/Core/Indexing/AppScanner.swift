import Foundation

struct AppScanner: Sendable {
    private static let xcodeBundleIdentifierPrefix = "com.apple.dt.Xcode"
    private static let xcodeUtilityRelativePaths = [
        "Contents/Applications",
        "Contents/Developer/Applications"
    ]

    static let defaultAdditionalApps: [URL] = [
        URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app", isDirectory: true)
    ]

    static func defaultDirectories(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices/Applications", isDirectory: true),
            homeDirectory.appendingPathComponent("Applications", isDirectory: true)
        ]
    }

    let maxDepth: Int

    init(maxDepth: Int = 2) {
        self.maxDepth = maxDepth
    }

    func scan(
        directories: [URL],
        additionalApps: [URL] = [],
        isCancelled: () -> Bool = { false }
    ) -> [AppEntry] {
        var visitedDirs: Set<String> = []
        var seenCanonicalApps: Set<String> = []
        var seenBundleDisplayPairs: Set<String> = []
        var entries: [AppEntry] = []

        for root in directories {
            if isCancelled() { return [] }
            scanDirectory(
                root,
                depth: 0,
                visitedDirs: &visitedDirs,
                seenCanonicalApps: &seenCanonicalApps,
                seenBundleDisplayPairs: &seenBundleDisplayPairs,
                into: &entries,
                isCancelled: isCancelled
            )
        }

        for appURL in additionalApps where appURL.pathExtension.lowercased() == "app" {
            if isCancelled() { return [] }
            if let entry = buildAppEntry(
                at: appURL,
                seenCanonicalApps: &seenCanonicalApps,
                seenBundleDisplayPairs: &seenBundleDisplayPairs
            ) {
                entries.append(entry)
                if isXcodeBundleIdentifier(entry.bundleIdentifier) {
                    for utilityDir in xcodeUtilityDirectories(for: appURL) {
                        if isCancelled() { return [] }
                        scanDirectory(
                            utilityDir,
                            depth: maxDepth,
                            visitedDirs: &visitedDirs,
                            seenCanonicalApps: &seenCanonicalApps,
                            seenBundleDisplayPairs: &seenBundleDisplayPairs,
                            into: &entries,
                            isCancelled: isCancelled
                        )
                    }
                }
            }
        }

        if isCancelled() { return [] }
        entries.sort {
            $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending
        }
        return entries
    }

    func directoryModificationSignature(for directories: [URL], additionalApps: [URL] = []) -> [String: Date] {
        let fm = FileManager.default
        var signature: [String: Date] = [:]

        for root in directories {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            if let rootDate = modificationDate(for: root) {
                signature[root.path] = rootDate
            }

            guard let children = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
                options: [.skipsHiddenFiles]
            ) else {
                continue
            }

            for child in children {
                if child.pathExtension.lowercased() == "app" {
                    // Check for Xcode utility dirs before parsing Info.plist to skip ~99% of apps.
                    let utilityDirs = xcodeUtilityDirectories(for: child)
                    if !utilityDirs.isEmpty, isXcodeBundle(at: child) {
                        for utilityDir in utilityDirs {
                            if let date = modificationDate(for: utilityDir) {
                                signature[utilityDir.path] = date
                            }
                        }
                    }
                    continue
                }
                let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey])
                if values?.isDirectory == true, let date = values?.contentModificationDate {
                    signature[child.path] = date
                }
            }
        }

        for appURL in additionalApps where appURL.pathExtension.lowercased() == "app" {
            let resolvedURL = appURL.resolvingSymlinksInPath()
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: resolvedURL.path, isDirectory: &isDir), isDir.boolValue else {
                continue
            }
            if let date = modificationDate(for: resolvedURL) {
                signature[appURL.path] = date
            }
            let utilityDirs = xcodeUtilityDirectories(for: resolvedURL, isResolved: true)
            if !utilityDirs.isEmpty, isXcodeBundle(at: resolvedURL, isResolved: true) {
                for utilityDir in utilityDirs {
                    if let date = modificationDate(for: utilityDir) {
                        signature[utilityDir.path] = date
                    }
                }
            }
        }

        return signature
    }

    private func scanDirectory(
        _ directory: URL,
        depth: Int,
        visitedDirs: inout Set<String>,
        seenCanonicalApps: inout Set<String>,
        seenBundleDisplayPairs: inout Set<String>,
        into entries: inout [AppEntry],
        isCancelled: () -> Bool
    ) {
        if isCancelled() { return }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: directory.path, isDirectory: &isDir), isDir.boolValue else {
            return
        }

        let canonicalDirURL = directory.resolvingSymlinksInPath()
        let canonicalDir = canonicalDirURL.path
        guard visitedDirs.insert(canonicalDir).inserted else { return }

        guard let children = try? fm.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let sortedChildren = children.sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }

        for child in sortedChildren {
            if isCancelled() { return }
            let values = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey])

            if child.pathExtension.lowercased() == "app" {
                if let entry = buildAppEntry(
                    at: child,
                    canonicalParentURL: canonicalDirURL,
                    prefetchedValues: values,
                    seenCanonicalApps: &seenCanonicalApps,
                    seenBundleDisplayPairs: &seenBundleDisplayPairs
                ) {
                    entries.append(entry)
                    if isXcodeBundleIdentifier(entry.bundleIdentifier) {
                        for utilityDir in xcodeUtilityDirectories(for: child) {
                            if isCancelled() { return }
                            scanDirectory(
                                utilityDir,
                                depth: maxDepth,
                                visitedDirs: &visitedDirs,
                                seenCanonicalApps: &seenCanonicalApps,
                                seenBundleDisplayPairs: &seenBundleDisplayPairs,
                                into: &entries,
                                isCancelled: isCancelled
                            )
                        }
                    }
                }
                continue
            }

            guard depth < maxDepth else { continue }
            if values?.isDirectory == true && values?.isSymbolicLink != true {
                scanDirectory(
                    child,
                    depth: depth + 1,
                    visitedDirs: &visitedDirs,
                    seenCanonicalApps: &seenCanonicalApps,
                    seenBundleDisplayPairs: &seenBundleDisplayPairs,
                    into: &entries,
                    isCancelled: isCancelled
                )
            }
        }
    }

    private func buildAppEntry(
        at url: URL,
        canonicalParentURL: URL? = nil,
        prefetchedValues: URLResourceValues? = nil,
        seenCanonicalApps: inout Set<String>,
        seenBundleDisplayPairs: inout Set<String>
    ) -> AppEntry? {
        let fm = FileManager.default
        let isSymlink = prefetchedValues?.isSymbolicLink
        let resolvedURL: URL
        if isSymlink == false, let canonicalParentURL {
            resolvedURL = canonicalParentURL.appendingPathComponent(url.lastPathComponent, isDirectory: true)
        } else {
            resolvedURL = url.resolvingSymlinksInPath()
        }

        if isSymlink != false || prefetchedValues?.isDirectory != true {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: resolvedURL.path, isDirectory: &isDir), isDir.boolValue else {
                return nil
            }
        }

        let canonicalPath = resolvedURL.path
        guard seenCanonicalApps.insert(canonicalPath).inserted else { return nil }

        let plistURL = resolvedURL.appendingPathComponent("Contents/Info.plist")
        let plist = NSDictionary(contentsOf: plistURL) as? [String: Any]

        // Skip pure background daemons that cannot be interactively launched.
        if let backgroundOnly = plist?["LSBackgroundOnly"] as? Bool, backgroundOnly {
            return nil
        }
        if let backgroundOnlyStr = plist?["LSBackgroundOnly"] as? String, backgroundOnlyStr == "1" {
            return nil
        }

        let bundleIdentifier = plist?["CFBundleIdentifier"] as? String
        let rawFilename = stripAppExtension(url.lastPathComponent)
        let localizedName = stripAppExtension(fm.displayName(atPath: url.path))
        let displayName = localizedName.isEmpty ? rawFilename : localizedName

        // Avoid duplicate entries when macOS exposes the same bundle in both Cryptex and /System/Applications.
        if let bundleIdentifier {
            let dedupKey = "\(bundleIdentifier)|\(displayName.lowercased())"
            guard seenBundleDisplayPairs.insert(dedupKey).inserted else { return nil }
        }

        var alternates: [String] = []
        if let cfDisplay = plist?["CFBundleDisplayName"] as? String, !cfDisplay.isEmpty {
            alternates.append(stripAppExtension(cfDisplay))
        }
        if let cfName = plist?["CFBundleName"] as? String, !cfName.isEmpty {
            alternates.append(stripAppExtension(cfName))
        }
        if !rawFilename.isEmpty {
            alternates.append(rawFilename)
        }

        let bundleModDate = (isSymlink == false ? prefetchedValues?.contentModificationDate : nil)
            ?? modificationDate(for: resolvedURL)
            ?? .distantPast
        let modDate = max(
            bundleModDate,
            modificationDate(for: plistURL) ?? .distantPast
        )

        return AppEntry(
            id: canonicalPath,
            url: url,
            bundleIdentifier: bundleIdentifier,
            displayName: displayName,
            alternateNames: alternates,
            modificationDate: modDate
        )
    }

    private func stripAppExtension(_ name: String) -> String {
        if name.lowercased().hasSuffix(".app") {
            return String(name.dropLast(4))
        }
        return name
    }

    private func modificationDate(for url: URL) -> Date? {
        var uncachedURL = url
        uncachedURL.removeCachedResourceValue(forKey: .contentModificationDateKey)
        return try? uncachedURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private func isXcodeBundleIdentifier(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        return bundleIdentifier.hasPrefix(Self.xcodeBundleIdentifierPrefix)
    }

    private func isXcodeBundle(at appURL: URL, isResolved: Bool = false) -> Bool {
        let resolvedURL = isResolved ? appURL : appURL.resolvingSymlinksInPath()
        let plistURL = resolvedURL.appendingPathComponent("Contents/Info.plist")
        let plist = NSDictionary(contentsOf: plistURL) as? [String: Any]
        return isXcodeBundleIdentifier(plist?["CFBundleIdentifier"] as? String)
    }

    private func xcodeUtilityDirectories(for appURL: URL, isResolved: Bool = false) -> [URL] {
        let fm = FileManager.default
        var hasCandidate = false
        for relativePath in Self.xcodeUtilityRelativePaths {
            let candidate = appURL.appendingPathComponent(relativePath, isDirectory: true)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: candidate.path, isDirectory: &isDir), isDir.boolValue {
                hasCandidate = true
                break
            }
        }
        guard hasCandidate else { return [] }

        let resolvedURL = isResolved ? appURL : appURL.resolvingSymlinksInPath()
        return Self.xcodeUtilityRelativePaths.compactMap { relativePath in
            let dir = resolvedURL.appendingPathComponent(relativePath, isDirectory: true)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue else {
                return nil
            }
            return dir
        }
    }
}
