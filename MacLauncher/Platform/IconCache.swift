import AppKit
import Foundation

final class IconCache: @unchecked Sendable {
    private let cache = NSCache<NSString, NSImage>()
    private let iconPointSize: CGFloat = 32
    private var prewarmTask: Task<Void, Never>?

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

    func prewarm(apps: [AppEntry]) {
        prewarmTask?.cancel()
        let snapshot = apps
        let pointSize = iconPointSize
        let cache = self.cache

        prewarmTask = Task.detached(priority: .utility) {
            for app in snapshot {
                if Task.isCancelled { return }
                let key = app.iconCacheKey as NSString
                if cache.object(forKey: key) != nil { continue }
                let rendered = Self.loadRenderedIcon(forFile: app.url.path, pointSize: pointSize)
                cache.setObject(rendered, forKey: key)
            }
        }
    }

    func clear() {
        prewarmTask?.cancel()
        cache.removeAllObjects()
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
