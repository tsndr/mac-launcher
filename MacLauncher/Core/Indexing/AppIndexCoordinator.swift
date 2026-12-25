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
    @ObservationIgnored private var activeScanTask: Task<Void, Never>?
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
        activeScanTask?.cancel()
        activeScanTask = nil
        watcher?.stop()
        watcher = nil
    }

    func refreshIfNeeded() {
        watcher?.restartIfDirectoriesChanged()
        let currentSignature = scanner.directoryModificationSignature(
            for: directories,
            additionalApps: additionalApps
        )
        if currentSignature != lastSignature || apps.isEmpty {
            forceReindex()
        }
    }

    func forceReindex() {
        activeScanTask?.cancel()
        isIndexing = true
        let scanner = self.scanner
        let directories = self.directories
        let additionalApps = self.additionalApps

        activeScanTask = Task.detached(priority: .userInitiated) {
            let signature = scanner.directoryModificationSignature(
                for: directories,
                additionalApps: additionalApps
            )
            let scanned = scanner.scan(directories: directories, additionalApps: additionalApps)
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.lastSignature = signature
                self.apps = scanned
                self.isIndexing = false
                self.onCatalogUpdated?(scanned)
            }
        }
    }
}
