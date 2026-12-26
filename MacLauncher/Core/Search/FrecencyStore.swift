import Foundation
import os

struct AppUsageRecord: Codable, Sendable, Equatable {
    var launchCount: Int
    var decayedScore: Double
    var lastUsedAt: Date
}

struct UsageSnapshot: Codable, Sendable, Equatable {
    var version: Int
    var apps: [String: AppUsageRecord]
    var queryAffinity: [String: [String: AppUsageRecord]]

    static let empty = UsageSnapshot(version: 1, apps: [:], queryAffinity: [:])
}

final class FrecencyStore: Sendable {
    static let defaultHalfLifeDays: Double = 14.0
    private static let minimumRetainedScore: Double = 0.01
    private static let maxPrefixAffinityLength: Int = 4

    private let fileURL: URL?
    private let halfLifeDays: Double
    private let state: OSAllocatedUnfairLock<UsageSnapshot>
    private let ioQueue = DispatchQueue(label: "com.tsndr.MacLauncher.FrecencyStore", qos: .utility)

    init(fileURL: URL? = FrecencyStore.defaultStorageURL(), halfLifeDays: Double = FrecencyStore.defaultHalfLifeDays) {
        self.fileURL = fileURL
        self.halfLifeDays = max(0.1, halfLifeDays)
        let loaded = fileURL.flatMap { Self.loadSnapshot(from: $0) } ?? .empty
        self.state = OSAllocatedUnfairLock(initialState: loaded)
    }

    static func defaultStorageURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser
        return base
            .appendingPathComponent("MacLauncher", isDirectory: true)
            .appendingPathComponent("usage.json")
    }

    func recordLaunch(appKey: String, query: String, at now: Date = Date()) {
        let normalizedQuery = SearchTokenizer.normalize(query)

        let snapshotToSave: UsageSnapshot = state.withLock { snapshot in
            snapshot.apps[appKey] = updatedRecord(snapshot.apps[appKey], increment: 1.0, at: now)

            if !normalizedQuery.isEmpty {
                var exactMap = snapshot.queryAffinity[normalizedQuery] ?? [:]
                exactMap[appKey] = updatedRecord(exactMap[appKey], increment: 1.0, at: now)
                snapshot.queryAffinity[normalizedQuery] = exactMap

                let maxPrefix = min(Self.maxPrefixAffinityLength, normalizedQuery.count - 1)
                if maxPrefix >= 1 {
                    for length in 1...maxPrefix {
                        let prefix = String(normalizedQuery.prefix(length))
                        var prefixMap = snapshot.queryAffinity[prefix] ?? [:]
                        prefixMap[appKey] = updatedRecord(prefixMap[appKey], increment: 0.6, at: now)
                        snapshot.queryAffinity[prefix] = prefixMap
                    }
                }
            }

            pruneExpiredRecords(in: &snapshot, at: now)
            return snapshot
        }

        scheduleSave(snapshotToSave)
    }

    struct SearchScoreLookup: Sendable {
        private let apps: [String: AppUsageRecord]
        private let queryEntries: [String: AppUsageRecord]?
        private let halfLifeDays: Double
        private let now: Date

        fileprivate init(
            apps: [String: AppUsageRecord],
            queryEntries: [String: AppUsageRecord]?,
            halfLifeDays: Double,
            now: Date
        ) {
            self.apps = apps
            self.queryEntries = queryEntries
            self.halfLifeDays = halfLifeDays
            self.now = now
        }

        func frecencyScore(for appKey: String) -> Double {
            guard let record = apps[appKey] else { return 0 }
            let elapsedDays = max(0.0, now.timeIntervalSince(record.lastUsedAt) / 86_400.0)
            return record.decayedScore * pow(0.5, elapsedDays / halfLifeDays)
        }

        func queryAffinityScore(for appKey: String) -> Double {
            guard let record = queryEntries?[appKey] else { return 0 }
            let elapsedDays = max(0.0, now.timeIntervalSince(record.lastUsedAt) / 86_400.0)
            return record.decayedScore * pow(0.5, elapsedDays / halfLifeDays)
        }
    }

    func scoreLookup(forNormalizedQuery normalizedQuery: String, at now: Date = Date()) -> SearchScoreLookup {
        state.withLock { snapshot in
            SearchScoreLookup(
                apps: snapshot.apps,
                queryEntries: normalizedQuery.isEmpty ? nil : snapshot.queryAffinity[normalizedQuery],
                halfLifeDays: halfLifeDays,
                now: now
            )
        }
    }

    func topAppKeys(limit: Int, at now: Date = Date()) -> [String] {
        guard limit > 0 else { return [] }
        let appsSnapshot = state.withLock { $0.apps }
        guard !appsSnapshot.isEmpty else { return [] }
        return appsSnapshot
            .map { (key: $0.key, score: decayedScore(for: $0.value, at: now)) }
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map(\.key)
    }

    func frecencyScore(for appKey: String, at now: Date = Date()) -> Double {
        state.withLock { snapshot in
            guard let record = snapshot.apps[appKey] else { return 0 }
            return decayedScore(for: record, at: now)
        }
    }

    func queryAffinityScore(for normalizedQuery: String, appKey: String, at now: Date = Date()) -> Double {
        guard !normalizedQuery.isEmpty else { return 0 }
        return state.withLock { snapshot in
            guard let record = snapshot.queryAffinity[normalizedQuery]?[appKey] else { return 0 }
            return decayedScore(for: record, at: now)
        }
    }

    func launchCount(for appKey: String) -> Int {
        state.withLock { $0.apps[appKey]?.launchCount ?? 0 }
    }

    func reset() {
        let empty = UsageSnapshot.empty
        state.withLock { $0 = empty }
        scheduleSave(empty)
    }

    func flush() {
        ioQueue.sync {}
    }

    private func decayedScore(for record: AppUsageRecord, at now: Date) -> Double {
        let elapsedDays = max(0.0, now.timeIntervalSince(record.lastUsedAt) / 86_400.0)
        return record.decayedScore * pow(0.5, elapsedDays / halfLifeDays)
    }

    private func updatedRecord(_ existing: AppUsageRecord?, increment: Double, at now: Date) -> AppUsageRecord {
        if let existing {
            let current = decayedScore(for: existing, at: now)
            return AppUsageRecord(
                launchCount: existing.launchCount + 1,
                decayedScore: current + increment,
                lastUsedAt: now
            )
        }
        return AppUsageRecord(launchCount: 1, decayedScore: increment, lastUsedAt: now)
    }

    private func pruneExpiredRecords(in snapshot: inout UsageSnapshot, at now: Date) {
        snapshot.apps = snapshot.apps.filter { decayedScore(for: $0.value, at: now) >= Self.minimumRetainedScore }
        for (query, entries) in snapshot.queryAffinity {
            let filtered = entries.filter { decayedScore(for: $0.value, at: now) >= Self.minimumRetainedScore }
            if filtered.isEmpty {
                snapshot.queryAffinity.removeValue(forKey: query)
            } else {
                snapshot.queryAffinity[query] = filtered
            }
        }
    }

    private func scheduleSave(_ snapshot: UsageSnapshot) {
        guard let fileURL else { return }
        ioQueue.async {
            do {
                let directory = fileURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                let data = try encoder.encode(snapshot)
                try data.write(to: fileURL, options: .atomic)
            } catch {
                // Persistence errors must never crash or block launching apps.
            }
        }
    }

    private static func loadSnapshot(from fileURL: URL) -> UsageSnapshot? {
        guard let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(UsageSnapshot.self, from: data)
    }
}
