import CoreServices
import Foundation
import os

final class DirectoryWatcher: @unchecked Sendable {
    private final class CallbackBox: @unchecked Sendable {
        let onEvent: () -> Void
        init(_ onEvent: @escaping () -> Void) {
            self.onEvent = onEvent
        }
    }

    private let directories: [URL]
    private let debounceInterval: TimeInterval
    private let onChange: @Sendable () -> Void
    private let queue = DispatchQueue(label: "com.tsndr.MacLauncher.DirectoryWatcher", qos: .utility)
    private let lock = OSAllocatedUnfairLock()

    private var stream: FSEventStreamRef?
    private var pendingWorkItem: DispatchWorkItem?
    private var watchedPaths: Set<String> = []

    init(directories: [URL], debounceInterval: TimeInterval = 0.15, onChange: @escaping @Sendable () -> Void) {
        self.directories = directories
        self.debounceInterval = debounceInterval
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    func start() {
        lock.withLock {
            startLocked()
        }
    }

    func restartIfDirectoriesChanged() {
        lock.withLock {
            let currentExisting = Set(existingPaths())
            if currentExisting != watchedPaths {
                stopLocked()
                startLocked()
            }
        }
    }

    func stop() {
        lock.withLock {
            stopLocked()
        }
    }

    private func existingPaths() -> [String] {
        let fm = FileManager.default
        return directories
            .map(\.path)
            .filter { path in
                var isDir: ObjCBool = false
                return fm.fileExists(atPath: path, isDirectory: &isDir) && isDir.boolValue
            }
    }

    private func startLocked() {
        guard stream == nil else { return }
        let paths = existingPaths()
        watchedPaths = Set(paths)
        guard !paths.isEmpty else { return }

        let box = CallbackBox { [weak self] in
            self?.scheduleDebouncedNotification()
        }

        let retainInfo: CFAllocatorRetainCallBack = { info in
            guard let info else { return nil }
            _ = Unmanaged<CallbackBox>.fromOpaque(info).retain()
            return info
        }
        let releaseInfo: CFAllocatorReleaseCallBack = { info in
            guard let info else { return }
            Unmanaged<CallbackBox>.fromOpaque(info).release()
        }

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(box).toOpaque(),
            retain: retainInfo,
            release: releaseInfo,
            copyDescription: nil
        )

        let callback: FSEventStreamCallback = { _, clientCallBackInfo, _, _, _, _ in
            guard let clientCallBackInfo else { return }
            let box = Unmanaged<CallbackBox>.fromOpaque(clientCallBackInfo).takeUnretainedValue()
            box.onEvent()
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagNoDefer
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagIgnoreSelf
        )

        guard let createdStream = FSEventStreamCreate(
            kCFAllocatorDefault,
            callback,
            &context,
            paths as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
            0.05,
            flags
        ) else {
            return
        }

        FSEventStreamSetDispatchQueue(createdStream, queue)
        FSEventStreamStart(createdStream)
        stream = createdStream
    }

    private func stopLocked() {
        pendingWorkItem?.cancel()
        pendingWorkItem = nil
        if let activeStream = stream {
            FSEventStreamStop(activeStream)
            FSEventStreamInvalidate(activeStream)
            FSEventStreamRelease(activeStream)
            stream = nil
        }
        watchedPaths.removeAll()
    }

    private func scheduleDebouncedNotification() {
        let onChange = self.onChange
        let interval = self.debounceInterval
        let queue = self.queue

        lock.withLock {
            pendingWorkItem?.cancel()
            let item = DispatchWorkItem {
                onChange()
            }
            pendingWorkItem = item
            queue.asyncAfter(deadline: .now() + interval, execute: item)
        }
    }
}
