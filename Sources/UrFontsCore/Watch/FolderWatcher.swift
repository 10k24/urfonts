import CoreServices
import Foundation

/// One FSEvents change, already mapped to the watched root the library stores.
public struct WatchEvent: Sendable {
    public let root: String
    public let path: String
    public let isDirectory: Bool
    public let isFile: Bool
    /// Drops, wrapped IDs, root replacement or a mount change: the root's
    /// incremental state is no longer trustworthy.
    public let requiresFullScan: Bool
    public let eventID: UInt64

    public init(
        root: String,
        path: String,
        isDirectory: Bool,
        isFile: Bool,
        requiresFullScan: Bool,
        eventID: UInt64
    ) {
        self.root = root
        self.path = path
        self.isDirectory = isDirectory
        self.isFile = isFile
        self.requiresFullScan = requiresFullScan
        self.eventID = eventID
    }
}

public struct WatchBatch: Sendable {
    public let events: [WatchEvent]
    public let lastEventID: UInt64
    public let historyDone: Bool

    public init(events: [WatchEvent], lastEventID: UInt64, historyDone: Bool) {
        self.events = events
        self.lastEventID = lastEventID
        self.historyDone = historyDone
    }
}

/// Watches root folders with FSEvents and reports which paths changed.
///
/// Events are advisory: the scanner still compares stamps, so a duplicate event
/// costs one stat, not a parse. Persistent event IDs let the app replay changes
/// made while it was closed; the periodic sweep remains the final backstop.
public final class FolderWatcher: @unchecked Sendable {
    public typealias Handler = @Sendable (WatchBatch) -> Void

    private let queue = DispatchQueue(label: "com.10k24.urfonts.watcher")
    private let lock = NSLock()
    /// FSEvents reports canonical paths (`/private/var/...`), while the library
    /// stores what the user picked. Keep both forms.
    private var roots: [(original: String, resolved: String)] = []
    private var handler: Handler?
    private var stream: FSEventStreamRef?

    public init() {}

    /// A replay checkpoint is only meaningful for the exact volume set the
    /// stream watches. The scope is stored beside the event ID.
    public static func scope(for roots: [String]) -> String? {
        var uuids = Set<String>()
        for root in roots {
            var info = stat()
            guard stat(root, &info) == 0 else { continue }
            guard let uuid = FSEventsCopyUUIDForDevice(info.st_dev) else {
                continue
            }
            uuids.insert(CFUUIDCreateString(nil, uuid) as String)
        }
        guard !uuids.isEmpty else { return nil }
        return "fsevents-v1:" + uuids.sorted().joined(separator: ",")
    }

    /// Global per-host event ID. This is the seed for a new scope before its
    /// first full scan; events after it replay on the next launch.
    public static var currentEventID: UInt64 {
        FSEventsGetCurrentEventId()
    }

    @discardableResult
    public func start(
        roots: [String],
        since eventID: UInt64?,
        handler: @escaping Handler
    ) -> Bool {
        stop()
        lock.lock()
        self.roots = roots.map {
            ($0, LibraryPath.canonical($0))
        }
        self.handler = handler
        lock.unlock()

        var context = FSEventStreamContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        let flags = UInt32(
            kFSEventStreamCreateFlagUseCFTypes
                | kFSEventStreamCreateFlagFileEvents
                | kFSEventStreamCreateFlagWatchRoot
        )
        let since = eventID.map { FSEventStreamEventId($0) }
            ?? FSEventStreamEventId(kFSEventStreamEventIdSinceNow)
        guard let stream = FSEventStreamCreate(
            kCFAllocatorDefault,
            folderWatcherCallback,
            &context,
            roots as CFArray,
            since,
            1.0,
            flags
        ) else {
            return false
        }
        FSEventStreamSetDispatchQueue(stream, queue)
        guard FSEventStreamStart(stream) else {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
            return false
        }
        self.stream = stream
        return true
    }

    public func stop() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    fileprivate func receive(
        paths: [String],
        flags: [FSEventStreamEventFlags],
        eventIDs: [FSEventStreamEventId]
    ) {
        lock.lock()
        let roots = self.roots
        let handler = self.handler
        lock.unlock()
        guard let handler, !roots.isEmpty else { return }

        var events: [String: WatchEvent] = [:]
        var lastEventID: UInt64 = 0
        var historyDone = false

        for index in paths.indices {
            let path = paths[index]
            let flags = index < flags.count ? flags[index] : 0
            let eventID = index < eventIDs.count ? eventIDs[index] : 0
            lastEventID = max(lastEventID, eventID)
            if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagHistoryDone) != 0 {
                historyDone = true
            }

            let requiresFullScan = flags
                & FSEventStreamEventFlags(
                    kFSEventStreamEventFlagMustScanSubDirs
                        | kFSEventStreamEventFlagUserDropped
                        | kFSEventStreamEventFlagKernelDropped
                        | kFSEventStreamEventFlagEventIdsWrapped
                        | kFSEventStreamEventFlagRootChanged
                        | kFSEventStreamEventFlagMount
                        | kFSEventStreamEventFlagUnmount
                ) != 0
            let isDirectory = flags
                & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsDir) != 0
            let isFile = flags
                & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile) != 0

            let resolved = LibraryPath.canonical(path)
            for root in roots
            where LibraryPath.isInside(resolved, root: root.resolved) {
                let suffix = resolved.dropFirst(root.resolved.count)
                let originalPath = root.original + suffix
                let key = root.original + "\u{0}" + originalPath
                if var existing = events[key] {
                    existing = WatchEvent(
                        root: existing.root,
                        path: existing.path,
                        isDirectory: existing.isDirectory || isDirectory,
                        isFile: existing.isFile || isFile,
                        requiresFullScan: existing.requiresFullScan || requiresFullScan,
                        eventID: max(existing.eventID, eventID)
                    )
                    events[key] = existing
                } else {
                    events[key] = WatchEvent(
                        root: root.original,
                        path: originalPath,
                        isDirectory: isDirectory,
                        isFile: isFile,
                        requiresFullScan: requiresFullScan,
                        eventID: eventID
                    )
                }
            }
        }

        // HistoryDone can arrive without a path that maps to a watched root.
        guard !events.isEmpty || historyDone else { return }
        handler(WatchBatch(
            events: Array(events.values),
            lastEventID: lastEventID,
            historyDone: historyDone
        ))
    }
}

private func folderWatcherCallback(
    _ stream: ConstFSEventStreamRef,
    _ info: UnsafeMutableRawPointer?,
    _ numEvents: Int,
    _ eventPaths: UnsafeMutableRawPointer,
    _ eventFlags: UnsafePointer<FSEventStreamEventFlags>,
    _ eventIds: UnsafePointer<FSEventStreamEventId>
) {
    guard let info else { return }
    let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
    let paths = unsafeBitCast(eventPaths, to: CFArray.self) as? [String] ?? []
    let flags = Array(UnsafeBufferPointer(start: eventFlags, count: numEvents))
    let ids = Array(UnsafeBufferPointer(start: eventIds, count: numEvents))
    watcher.receive(paths: paths, flags: flags, eventIDs: ids)
}
