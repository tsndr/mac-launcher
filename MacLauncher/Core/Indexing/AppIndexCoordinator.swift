import Foundation
import Observation

@MainActor
@Observable
final class AppIndexCoordinator {
    private(set) var apps: [AppEntry] = []
    private(set) var isIndexing: Bool = false

    @ObservationIgnored private let directories: [URL]
    @ObservationIgnored private let additionalApps: [URL]
    @ObservationIgnored private let scanner: AppScanner
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var lastSignature: [String: Date] = [:]
    @ObservationIgnored private var activeRefreshTask: Task<Void, Never>?
    @ObservationIgnored private var activeScanTask: Task<Void, Never>?
    @ObservationIgnored private var scanGeneration: UInt64 = 0
    @ObservationIgnored var onCatalogUpdated: (([AppEntry]) -> Void)?

    init(
        directories: [URL] = AppScanner.defaultDirectories(),
        additionalApps: [URL] = AppScanner.defaultAdditionalApps,
        scanner: AppScanner = AppScanner()
    ) {
        self.directories = directories
        self.additionalApps = additionalApps
        self.scanner = scanner
    }

    func start() {
        forceReindex()
        guard watcher == nil else { return }
        let directoryWatcher = DirectoryWatcher(directories: directories) { [weak self] in
            Task { @MainActor [weak self] in
                self?.forceReindex()
            }
        }
        directoryWatcher.start()
        watcher = directoryWatcher
    }

    func stop() {
        activeRefreshTask?.cancel()
        activeRefreshTask = nil
        activeScanTask?.cancel()
        activeScanTask = nil
        watcher?.stop()
        watcher = nil
    }

    func refreshIfNeeded() {
        guard !isIndexing else { return }
        activeRefreshTask?.cancel()

        let watcher = self.watcher
        let scanner = self.scanner
        let directories = self.directories
        let additionalApps = self.additionalApps

        activeRefreshTask = Task.detached(priority: .userInitiated) { [weak self] in
            watcher?.restartIfDirectoriesChanged()
            guard !Task.isCancelled else { return }
            let currentSignature = scanner.directoryModificationSignature(
                for: directories,
                additionalApps: additionalApps
            )
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self, !Task.isCancelled else { return }
                self.activeRefreshTask = nil
                if currentSignature != self.lastSignature || self.apps.isEmpty {
                    self.forceReindex(precomputedSignature: currentSignature)
                }
            }
        }
    }

    func forceReindex(precomputedSignature: [String: Date]? = nil) {
        activeRefreshTask?.cancel()
        activeRefreshTask = nil
        activeScanTask?.cancel()
        scanGeneration &+= 1
        let generation = scanGeneration
        isIndexing = true

        let scanner = self.scanner
        let directories = self.directories
        let additionalApps = self.additionalApps

        activeScanTask = Task.detached(priority: .userInitiated) { [weak self] in
            let signature = precomputedSignature ?? scanner.directoryModificationSignature(
                for: directories,
                additionalApps: additionalApps
            )
            guard !Task.isCancelled else { return }
            let scanned = scanner.scan(
                directories: directories,
                additionalApps: additionalApps,
                isCancelled: { Task.isCancelled }
            )
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self, self.scanGeneration == generation, !Task.isCancelled else { return }
                self.lastSignature = signature
                self.apps = scanned
                self.isIndexing = false
                self.onCatalogUpdated?(scanned)
            }
        }
    }
}
