import AppKit
import Foundation
import os

final class IconCache: @unchecked Sendable {
    private let cache = NSCache<NSString, NSImage>()
    private let iconPointSize: CGFloat = 32
    private let prewarmTask = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)

    init(countLimit: Int = 600) {
        cache.countLimit = countLimit
    }

    func icon(for app: AppEntry) -> NSImage {
        let key = app.iconCacheKey as NSString
        if let cached = cache.object(forKey: key) {
            return cached
        }
        let rendered = Self.loadRenderedIcon(forFile: app.url.path, pointSize: iconPointSize)
        cache.setObject(rendered, forKey: key)
        return rendered
    }

    func prewarm(apps: [AppEntry], priorityAppKeys: [String] = [], limit: Int = 40) {
        guard limit > 0, !apps.isEmpty else {
            cancelPrewarm()
            return
        }

        let orderedApps = Self.selectAppsToPrewarm(apps: apps, priorityAppKeys: priorityAppKeys, limit: limit)
        let pointSize = iconPointSize
        let cache = self.cache

        let newTask = Task.detached(priority: .utility) {
            for app in orderedApps {
                if Task.isCancelled { return }
                let key = app.iconCacheKey as NSString
                if cache.object(forKey: key) != nil { continue }
                let rendered = Self.loadRenderedIcon(forFile: app.url.path, pointSize: pointSize)
                cache.setObject(rendered, forKey: key)
            }
        }

        prewarmTask.withLock { current in
            current?.cancel()
            current = newTask
        }
    }

    func clear() {
        cancelPrewarm()
        cache.removeAllObjects()
    }

    private func cancelPrewarm() {
        prewarmTask.withLock { current in
            current?.cancel()
            current = nil
        }
    }

    static func selectAppsToPrewarm(
        apps: [AppEntry],
        priorityAppKeys: [String],
        limit: Int
    ) -> [AppEntry] {
        guard limit > 0, !apps.isEmpty else { return [] }
        if apps.count <= limit, priorityAppKeys.isEmpty {
            return apps
        }

        var selected: [AppEntry] = []
        selected.reserveCapacity(min(limit, apps.count))
        var seenIDs: Set<String> = []

        if !priorityAppKeys.isEmpty {
            var byAppKey: [String: [AppEntry]] = [:]
            for app in apps {
                byAppKey[app.appKey, default: []].append(app)
            }
            for key in priorityAppKeys {
                guard let matches = byAppKey[key] else { continue }
                for app in matches {
                    if seenIDs.insert(app.id).inserted {
                        selected.append(app)
                        if selected.count >= limit {
                            return selected
                        }
                    }
                }
            }
        }

        for app in apps where seenIDs.insert(app.id).inserted {
            selected.append(app)
            if selected.count >= limit {
                break
            }
        }

        return selected
    }

    private static func loadRenderedIcon(forFile path: String, pointSize: CGFloat) -> NSImage {
        let rawIcon = NSWorkspace.shared.icon(forFile: path)
        let targetSize = NSSize(width: pointSize, height: pointSize)
        let pixelDimension = Int(pointSize * 2)

        guard let bitmapRep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelDimension,
            pixelsHigh: pixelDimension,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            rawIcon.size = targetSize
            return rawIcon
        }

        bitmapRep.size = targetSize
        NSGraphicsContext.saveGraphicsState()
        if let context = NSGraphicsContext(bitmapImageRep: bitmapRep) {
            NSGraphicsContext.current = context
            context.imageInterpolation = .high
            rawIcon.draw(
                in: NSRect(origin: .zero, size: targetSize),
                from: .zero,
                operation: .copy,
                fraction: 1.0
            )
        }
        NSGraphicsContext.restoreGraphicsState()

        let result = NSImage(size: targetSize)
        result.addRepresentation(bitmapRep)
        return result
    }
}
