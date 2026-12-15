import Foundation

/// When an automatic background sweep may touch a root.
///
/// FSEvents is the primary change source. This policy only decides the fallback
/// sweep: local folders are cheap, File Provider roots are not. The app also
/// gates every automatic scan on focus; this type only decides staleness.
public struct ScanPolicy: Sendable, Equatable {
    public let localInterval: TimeInterval
    public let cloudInterval: TimeInterval
    public let tickInterval: TimeInterval

    public init(
        localInterval: TimeInterval = 30 * 60,
        cloudInterval: TimeInterval = 6 * 60 * 60,
        tickInterval: TimeInterval = 60
    ) {
        self.localInterval = localInterval
        self.cloudInterval = cloudInterval
        self.tickInterval = tickInterval
    }

    public func interval(for path: String) -> TimeInterval {
        LibraryPath.isCloudProvider(path) ? cloudInterval : localInterval
    }

    /// A watched root is due when it has never completed a scan or when its last
    /// completed scan is older than its interval. Static and managed folders are
    /// never swept automatically.
    public func isDue(
        path: String,
        kind: FolderKind,
        lastScanAt: Date?,
        now: Date
    ) -> Bool {
        guard kind == .watched else { return false }
        guard let lastScanAt else { return true }
        return now.timeIntervalSince(lastScanAt) >= interval(for: path)
    }
}
