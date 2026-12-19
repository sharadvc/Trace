import CoreServices
import Foundation

/// Batch of filesystem events delivered by `FSEventsMonitor`.
public struct FSEventBatch: Sendable {
    public let folderId: String
    public let paths: [String]
    public let latestEventId: UInt64
    public let requiresFullRescan: Bool
    public let rescanReason: String?

    public init(
        folderId: String,
        paths: [String],
        latestEventId: UInt64,
        requiresFullRescan: Bool,
        rescanReason: String?
    ) {
        self.folderId = folderId
        self.paths = paths
        self.latestEventId = latestEventId
        self.requiresFullRescan = requiresFullRescan
        self.rescanReason = rescanReason
    }
}

/// Native macOS FSEvents monitor for a single indexed folder root.
/// Uses persistent event IDs and explicitly detects event loss (`MustScanSubDirs`,
/// `UserDropped`, `KernelDropped`, `RootChanged`, `Mount`, `Unmount`) so the coordinator
/// triggers bounded incremental reconciliation when events may have been dropped.
public final class FSEventsMonitor: @unchecked Sendable {
    public let folderId: String
    public let rootPath: String

    private let queue: DispatchQueue
    private let onBatch: @Sendable (FSEventBatch) -> Void
    private var stream: FSEventStreamRef?
    private var isRunning = false

    public init(
        folderId: String,
        rootPath: String,
        onBatch: @escaping @Sendable (FSEventBatch) -> Void
    ) {
        self.folderId = folderId
        self.rootPath = URL(fileURLWithPath: rootPath).standardizedFileURL.path
        self.queue = DispatchQueue(label: "com.trace.fsevents.\(folderId)", qos: .utility)
        self.onBatch = onBatch
    }

    deinit {
        stop()
    }

    public func start(sinceEventId: UInt64 = 0) {
        queue.sync {
            guard !isRunning else { return }

            let pathsToWatch = [rootPath] as CFArray
            let sinceWhen: FSEventStreamEventId = sinceEventId > 0
                ? FSEventStreamEventId(sinceEventId)
                : FSEventStreamEventId(kFSEventStreamEventIdSinceNow)

            let box = Unmanaged.passRetained(CallbackBox(monitor: self))
            var context = FSEventStreamContext(
                version: 0,
                info: box.toOpaque(),
                retain: nil,
                release: { ptr in
                    guard let ptr else { return }
                    Unmanaged<CallbackBox>.fromOpaque(ptr).release()
                },
                copyDescription: nil
            )

            let flags = FSEventStreamCreateFlags(
                kFSEventStreamCreateFlagFileEvents
                    | kFSEventStreamCreateFlagUseCFTypes
                    | kFSEventStreamCreateFlagNoDefer
                    | kFSEventStreamCreateFlagWatchRoot
            )

            guard let created = FSEventStreamCreate(
                kCFAllocatorDefault,
                Self.eventCallback,
                &context,
                pathsToWatch,
                sinceWhen,
                0.35, // 350ms coalescing latency — snappy yet gentle on battery/CPU
                flags
            ) else {
                box.release()
                return
            }

            FSEventStreamSetDispatchQueue(created, queue)
            if FSEventStreamStart(created) {
                self.stream = created
                self.isRunning = true
            } else {
                FSEventStreamInvalidate(created)
                FSEventStreamRelease(created)
            }
        }
    }

    public func stop() {
        queue.sync {
            guard let stream else { return }
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            self.stream = nil
            self.isRunning = false
        }
    }

    private final class CallbackBox {
        weak var monitor: FSEventsMonitor?
        init(monitor: FSEventsMonitor) {
            self.monitor = monitor
        }
    }

    private static let eventCallback: FSEventStreamCallback = { _, clientInfo, numEvents, eventPaths, eventFlags, eventIds in
        guard let clientInfo,
              let monitor = Unmanaged<CallbackBox>.fromOpaque(clientInfo).takeUnretainedValue().monitor
        else { return }

        let cfArray = Unmanaged<CFArray>.fromOpaque(eventPaths).takeUnretainedValue()
        let count = min(numEvents, CFArrayGetCount(cfArray))

        var paths: [String] = []
        paths.reserveCapacity(count)
        var maxEventId: UInt64 = 0
        var requiresFullRescan = false
        var reasons: [String] = []

        for i in 0..<count {
            let flag = eventFlags[i]
            let eventId = UInt64(eventIds[i])
            if eventId > maxEventId {
                maxEventId = eventId
            }

            if (flag & FSEventStreamEventFlags(kFSEventStreamEventFlagUserDropped)) != 0 {
                requiresFullRescan = true
                reasons.append("User event buffer dropped")
            }
            if (flag & FSEventStreamEventFlags(kFSEventStreamEventFlagKernelDropped)) != 0 {
                requiresFullRescan = true
                reasons.append("Kernel event buffer dropped")
            }
            if (flag & FSEventStreamEventFlags(kFSEventStreamEventFlagMustScanSubDirs)) != 0 {
                requiresFullRescan = true
                reasons.append("Directory rescan required")
            }
            if (flag & FSEventStreamEventFlags(kFSEventStreamEventFlagRootChanged)) != 0 {
                requiresFullRescan = true
                reasons.append("Watched root changed")
            }
            if (flag & FSEventStreamEventFlags(kFSEventStreamEventFlagMount)) != 0 {
                requiresFullRescan = true
                reasons.append("Volume mounted")
            }
            if (flag & FSEventStreamEventFlags(kFSEventStreamEventFlagUnmount)) != 0 {
                requiresFullRescan = true
                reasons.append("Volume unmounted")
            }
            if (flag & FSEventStreamEventFlags(kFSEventStreamEventFlagEventIdsWrapped)) != 0 {
                requiresFullRescan = true
                reasons.append("Event ID wrapped")
            }

            if let rawStr = CFArrayGetValueAtIndex(cfArray, i) {
                let cfStr = Unmanaged<CFString>.fromOpaque(rawStr).takeUnretainedValue()
                paths.append(cfStr as String)
            }
        }

        // Deduplicate paths preserving order (important so deleted+created rename pairs both arrive cleanly)
        var seen: Set<String> = []
        var uniquePaths: [String] = []
        for p in paths {
            let std = URL(fileURLWithPath: p).standardizedFileURL.path
            if seen.insert(std).inserted {
                uniquePaths.append(std)
            }
        }

        let batch = FSEventBatch(
            folderId: monitor.folderId,
            paths: uniquePaths,
            latestEventId: maxEventId,
            requiresFullRescan: requiresFullRescan,
            rescanReason: reasons.isEmpty ? nil : Array(Set(reasons)).sorted().joined(separator: "; ")
        )
        monitor.onBatch(batch)
    }
}
