import Foundation

public struct ScanReport: Sendable, Equatable {
    public let folder: String
    public let scannedFiles: Int
    public let newFiles: Int
    public let changedFiles: Int
    public let unchangedFiles: Int
    public let removedFiles: Int
    public let failedFiles: Int
    public let skippedCloud: Int
    public let cloudErrors: Int
    /// Existing indexed files that became online-only during this scan.
    public let updatedCloudFiles: Int
    public let faces: Int
    public let seconds: Double
    /// File rows whose faces or status changed. Used to patch the snapshot.
    public let changedFileIDs: Set<String>

    /// A scan with no changed rows does not need a full snapshot rebuild.
    public var hasChanges: Bool {
        newFiles > 0
            || changedFiles > 0
            || removedFiles > 0
            || failedFiles > 0
            || updatedCloudFiles > 0
    }

    public var summary: String {
        let summary = String(
            format: "Scanned %d files, new %d, changed %d, unchanged %d, removed %d, failed %d, cloud errors %d, fonts %d, %.2f s",
            scannedFiles, newFiles, changedFiles, unchangedFiles,
            removedFiles, failedFiles, cloudErrors, faces, seconds
        )
        return summary
    }
}

public enum ScanError: Error, Equatable {
    case unreadableFolder
}

/// Walks a folder, parses only what changed, commits in one transaction.
///
/// The stamp map makes a rescan of an unchanged large library mostly stat calls.
/// Parsing runs in bounded task groups; each file is read once.
public actor LibraryScanner {
    private let database: LibraryDatabase
    private let fontExtensions: Set<String> = ["ttf", "otf", "ttc", "otc", "dfont"]
    private let cloudPlaceholderCheck: (@Sendable (URL, URLResourceValues?) -> Bool)?

    public init(
        database: LibraryDatabase,
        cloudPlaceholderCheck: (@Sendable (URL, URLResourceValues?) -> Bool)? = nil
    ) {
        self.database = database
        self.cloudPlaceholderCheck = cloudPlaceholderCheck
    }

    public func scan(
        folder url: URL,
        kind: FolderKind = .staticFolder,
        force: Bool = false
    ) async throws -> ScanReport {
        let started = Date()
        // FileManager and FSEvents return `/private/var/...` for `/var/...`.
        // Foundation's URL helpers do not normalize that firmlink; realpath does.
        let folderPath = canonicalPath(url.path)
        let folderID = try database.upsertFolder(path: folderPath, kind: kind)
        let roots = try database.folders()
        let skip = try skipPrefixes(for: folderPath, roots: roots)
        try adoptFromAncestors(folderID: folderID, path: folderPath, roots: roots)
        let existing = try database.existingFiles(folderID: folderID)

        guard let enumeration = try enumerate(
            folder: URL(fileURLWithPath: folderPath),
            ignoring: skip
        ) else {
            throw ScanError.unreadableFolder
        }
        let candidates = enumeration.files
        let skippedCloud = enumeration.skippedCloud
        // Already-cloud rows are not rewritten on every sweep. File Provider
        // roots can hold tens of thousands of placeholders.
        let cloudToMark = skippedCloud.filter {
            existing[$0]?.stamp.status != "cloud"
        }
        let updatedCloud = try database.markCloudFiles(paths: Array(cloudToMark))

        let currentVersion = FontFileParser.version
        var pending: [(url: URL, stamp: FileStamp)] = []
        var seen = skippedCloud
        seen.reserveCapacity(candidates.count + skippedCloud.count)
        var unchanged = 0
        var newFiles = 0
        var changedFiles = 0

        for candidate in candidates {
            guard seen.insert(candidate.url.path).inserted else { continue }
            if let known = existing[candidate.url.path],
               !force,
               known.stamp.status == "ok",
               known.stamp.size == candidate.stamp.size,
               known.stamp.modifiedNs == candidate.stamp.modifiedNs,
               known.stamp.inode == candidate.stamp.inode,
               known.stamp.parseVersion == currentVersion {
                unchanged += 1
                continue
            }
            pending.append(candidate)
            if existing[candidate.url.path] == nil {
                newFiles += 1
            } else {
                changedFiles += 1
            }
        }

        let removed: [String] = existing.compactMap { path, file in
            if seen.contains(path) { return nil }
            if file.stamp.status == "ok" || file.stamp.status == "cloud" {
                return path
            }
            return nil
        }

        let outcomes = await parse(candidates: pending)
        try Task.checkCancellation()
        let parsed = outcomes.compactMap(\.file)
        let failed = outcomes.filter { $0.file == nil }.count
        let cloudErrors = outcomes.filter(\.cloudError).count

        let touched = try database.apply(
            folderID: folderID,
            parsed: parsed,
            removed: removed,
            existing: existing
        )
        let changedFileIDs = touched
            .union(removed.compactMap { existing[$0]?.id })
            .union(cloudToMark.compactMap { existing[$0]?.id })
        try database.finishScan(folderID: folderID)

        return ScanReport(
            folder: folderPath,
            scannedFiles: candidates.count,
            newFiles: newFiles,
            changedFiles: changedFiles,
            unchangedFiles: unchanged,
            removedFiles: removed.count,
            failedFiles: failed,
            skippedCloud: skippedCloud.count,
            cloudErrors: cloudErrors,
            updatedCloudFiles: updatedCloud,
            faces: parsed.reduce(0) { $0 + $1.faces.count },
            seconds: Date().timeIntervalSince(started),
            changedFileIDs: changedFileIDs
        )
    }

    /// Delta scan driven by watcher paths. Only those files are statted and,
    /// when changed, parsed. A directory event is the caller's cue to do a full
    /// scan of that folder.
    public func scan(
        changes paths: [String],
        folder url: URL,
        kind: FolderKind = .watched
    ) async throws -> ScanReport {
        let started = Date()
        let folderPath = canonicalPath(url.path)
        let folderID = try database.upsertFolder(path: folderPath, kind: kind)
        let roots = try database.folders()
        let skip = try skipPrefixes(for: folderPath, roots: roots)
        try adoptFromAncestors(folderID: folderID, path: folderPath, roots: roots)
        let canonicalChanges = Set(paths.map(canonicalPath))
        let existing = try database.existingFiles(
            folderID: folderID,
            paths: Array(canonicalChanges)
        )

        var pending: [(url: URL, stamp: FileStamp)] = []
        var removed: [String] = []
        var unchanged = 0
        var newFiles = 0
        var changedFiles = 0
        var skippedCloud = Set<String>()
        var seen = 0

        for path in canonicalChanges {
            try Task.checkCancellation()
            guard !skip.contains(where: { LibraryPath.isInside(path, root: $0) }) else {
                continue
            }
            let fileURL = URL(fileURLWithPath: path)
            guard fontExtensions.contains(fileURL.pathExtension.lowercased()) else { continue }
            seen += 1

            guard let metadata = metadata(for: fileURL) else {
                if let known = existing[path], known.stamp.status != "missing" {
                    removed.append(path)
                }
                continue
            }
            guard !metadata.isDirectory else { continue }
            if isPlaceholder(fileURL, metadata: metadata) {
                skippedCloud.insert(path)
                continue
            }
            guard metadata.isRegularFile else { continue }
            let stamp = metadata.stamp

            if let known = existing[path],
               known.stamp.status == "ok",
               known.stamp.size == stamp.size,
               known.stamp.modifiedNs == stamp.modifiedNs,
               known.stamp.inode == stamp.inode,
               known.stamp.parseVersion == stamp.parseVersion {
                unchanged += 1
                continue
            }
            pending.append((fileURL, stamp))
            if existing[path] == nil {
                newFiles += 1
            } else {
                changedFiles += 1
            }
        }

        let outcomes = await parse(candidates: pending)
        try Task.checkCancellation()
        let parsed = outcomes.compactMap(\.file)
        let failed = outcomes.filter { $0.file == nil }.count
        let cloudErrors = outcomes.filter(\.cloudError).count
        let cloudToMark = skippedCloud.filter {
            existing[$0]?.stamp.status != "cloud"
        }
        let updatedCloud = try database.markCloudFiles(paths: Array(cloudToMark))
        let touched = try database.apply(
            folderID: folderID,
            parsed: parsed,
            removed: removed,
            existing: existing
        )
        let changedFileIDs = touched
            .union(removed.compactMap { existing[$0]?.id })
            .union(cloudToMark.compactMap { existing[$0]?.id })
        try database.finishScan(folderID: folderID)

        return ScanReport(
            folder: folderPath,
            scannedFiles: seen,
            newFiles: newFiles,
            changedFiles: changedFiles,
            unchangedFiles: unchanged,
            removedFiles: removed.count,
            failedFiles: failed,
            skippedCloud: skippedCloud.count,
            cloudErrors: cloudErrors,
            updatedCloudFiles: updatedCloud,
            faces: parsed.reduce(0) { $0 + $1.faces.count },
            seconds: Date().timeIntervalSince(started),
            changedFileIDs: changedFileIDs
        )
    }

    /// Rescans one subtree inside an indexed root without walking the rest of
    /// the library. Existing rows under the subtree are included so deleted
    /// files are still removed.
    public func scan(
        subtree path: String,
        folder url: URL,
        kind: FolderKind = .staticFolder
    ) async throws -> ScanReport {
        let rootPath = canonicalPath(url.path)
        let subtreePath = canonicalPath(path)
        let folderID = try database.upsertFolder(path: rootPath, kind: kind)
        var paths = Set(
            try database.filePaths(folderID: folderID, under: subtreePath)
        )
        guard let subtreePaths = fontPaths(inSubtree: subtreePath) else {
            throw ScanError.unreadableFolder
        }
        paths.formUnion(subtreePaths)
        return try await scan(changes: Array(paths), folder: url, kind: kind)
    }

    private func fontPaths(inSubtree path: String) -> Set<String>? {
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: path),
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        var paths = Set<String>()
        while let item = enumerator.nextObject() as? URL {
            if Task.isCancelled { return paths }
            if fontExtensions.contains(item.pathExtension.lowercased()) {
                paths.insert(canonicalPath(item.path))
            }
        }
        return paths
    }

    // MARK: - Internals

    // MARK: - Internals

    /// Kept as a private seam so scanner call sites stay short.
    private func canonicalPath(_ path: String) -> String {
        LibraryPath.canonical(path)
    }

    private struct FileMetadata {
        let isDirectory: Bool
        let isRegularFile: Bool
        let dataless: Bool
        let stamp: FileStamp
    }

    /// One `stat` supplies type, size, inode, mtime and the dataless flag.
    /// Letting URL fetch the same properties costs an extra File Provider round
    /// trip per item on cloud roots.
    private func metadata(for url: URL) -> FileMetadata? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        let mode = info.st_mode & S_IFMT
        let mtime = info.st_mtimespec
        return FileMetadata(
            isDirectory: mode == S_IFDIR,
            isRegularFile: mode == S_IFREG,
            dataless: (info.st_flags & UInt32(SF_DATALESS)) != 0,
            stamp: FileStamp(
                inode: Int64(info.st_ino),
                size: Int64(info.st_size),
                modifiedNs: Int64(mtime.tv_sec) * 1_000_000_000
                    + Int64(mtime.tv_nsec),
                parseVersion: FontFileParser.version,
                status: "ok"
            )
        )
    }

    private func enumerate(
        folder: URL,
        ignoring ignored: [String]
    ) throws -> (files: [(url: URL, stamp: FileStamp)], skippedCloud: Set<String>)? {
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles],
            errorHandler: { _, _ in true }
        ) else {
            return nil
        }

        var result: [(url: URL, stamp: FileStamp)] = []
        var skippedCloud = Set<String>()
        var visited = 0
        while let item = enumerator.nextObject() as? URL {
            visited += 1
            if visited.isMultiple(of: 256) {
                try Task.checkCancellation()
            }
            guard let metadata = metadata(for: item) else { continue }
            let path = item.path
            if ignored.contains(where: { LibraryPath.isInside(path, root: $0) }) {
                // Skip the whole subtree; an ignored folder can hold many files.
                if metadata.isDirectory {
                    enumerator.skipDescendants()
                }
                continue
            }
            if isPlaceholder(item, metadata: metadata) {
                skippedCloud.insert(path)
                if metadata.isDirectory {
                    enumerator.skipDescendants()
                }
                continue
            }
            guard metadata.isRegularFile else { continue }
            guard fontExtensions.contains(item.pathExtension.lowercased()) else {
                continue
            }
            result.append((item, metadata.stamp))
        }
        return (result, skippedCloud)
    }

    private func isPlaceholder(_ url: URL, metadata: FileMetadata) -> Bool {
        if let cloudPlaceholderCheck {
            return cloudPlaceholderCheck(url, nil)
        }
        if metadata.dataless {
            return true
        }
        // iCloud Drive placeholders use the same dataless flag on current
        // systems. Keep the provider status as a fallback for older volumes.
        guard url.path.contains("/Library/Mobile Documents/") else {
            return false
        }
        let values = try? url.resourceValues(
            forKeys: [.ubiquitousItemDownloadingStatusKey]
        )
        return values?.ubiquitousItemDownloadingStatus == .notDownloaded
    }

    /// Ignored subtrees plus subtrees owned by a deeper indexed root. A parent
    /// scan must not touch files that belong to a nested root.
    private func skipPrefixes(
        for folderPath: String,
        roots: [LibraryFolder]
    ) throws -> [String] {
        let deeper = roots
            .map(\.path)
            .filter { $0 != folderPath && LibraryPath.isInside($0, root: folderPath) }
        return Array(Set(try ignoredPrefixes()).union(deeper))
    }

    /// The deepest root owns each file. When a nested root starts scanning it
    /// takes over rows from every ancestor instead of failing on the unique
    /// file path.
    private func adoptFromAncestors(
        folderID: String,
        path folderPath: String,
        roots: [LibraryFolder]
    ) throws {
        let prefix = folderPath.hasSuffix("/") ? folderPath : folderPath + "/"
        for root in roots
        where root.id != folderID && LibraryPath.isInside(folderPath, root: root.path) {
            try database.adoptFiles(
                fromFolderID: root.id,
                toFolderID: folderID,
                pathPrefix: prefix
            )
        }
    }

    /// Canonical ignored prefixes with no trailing slash.
    private func ignoredPrefixes() throws -> [String] {
        try database.ignoredPaths().map {
            $0.hasSuffix("/") ? String($0.dropLast()) : $0
        }
    }

    private struct ParseOutcome {
        let file: ScannedFile?
        let cloudError: Bool
    }

    private func parse(
        candidates: [(url: URL, stamp: FileStamp)]
    ) async -> [ParseOutcome] {
        guard !candidates.isEmpty else { return [] }

        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let chunkSize = max(1, candidates.count / (cores * 2))
        var chunks: [[(url: URL, stamp: FileStamp)]] = []
        var index = 0
        while index < candidates.count {
            let end = min(index + chunkSize, candidates.count)
            chunks.append(Array(candidates[index..<end]))
            index = end
        }

        return await withTaskGroup(of: [ParseOutcome].self) { group in
            for chunk in chunks {
                group.addTask {
                    if Task.isCancelled { return [] }
                    return chunk.map { candidate in
                        do {
                            let faces = try FontFileParser.parse(url: candidate.url)
                            return ParseOutcome(
                                file: ScannedFile(
                                    url: candidate.url,
                                    stamp: candidate.stamp,
                                    faces: faces
                                ),
                                cloudError: false
                            )
                        } catch {
                            return ParseOutcome(
                                file: nil,
                                cloudError: CloudAccess.isUnavailable(error)
                            )
                        }
                    }
                }
            }
            var outcomes: [ParseOutcome] = []
            outcomes.reserveCapacity(candidates.count)
            for await chunk in group {
                outcomes.append(contentsOf: chunk)
            }
            return outcomes
        }
    }
}
