import Foundation
import GRDB
import UrFontsCore

/// One font entry in a collection. `faceKey` is an opaque, stable identity;
/// the metadata is retained so the entry survives the font disappearing.
public struct CollectionEntry: Sendable, Equatable {
    public let faceKey: String
    public let postscriptName: String
    public let familyName: String
    public let styleName: String

    public init(
        faceKey: String,
        postscriptName: String,
        familyName: String,
        styleName: String
    ) {
        self.faceKey = faceKey
        self.postscriptName = postscriptName
        self.familyName = familyName
        self.styleName = styleName
    }
}

public struct CollectionState: Sendable, Equatable {
    public let collections: [FontCollection]
    public let entries: [String: [CollectionEntry]]
    public let membership: [String: Set<String>]

    public init(
        collections: [FontCollection],
        entries: [String: [CollectionEntry]],
        membership: [String: Set<String>]
    ) {
        self.collections = collections
        self.entries = entries
        self.membership = membership
    }
}

public enum CollectionStoreError: Error, Equatable {
    case unsupportedSchema(Int)
    case legacyMigrationMismatch
    case backupVerificationFailed
}

/// Authoritative storage for user-owned collection data.
///
/// Collections are an append-only event log in a database file that no library
/// scanner opens. There are no foreign keys to fonts and no mutable collection
/// tables. Every mutation is an append; the read model is folded on demand.
public final class CollectionStore: @unchecked Sendable {
    public static let databaseName = "collections.sqlite3"
    /// Backup cadence. Each tick is a read-only sequence check unless events
    /// changed since the last verified backup.
    public static let automaticBackupInterval: Duration = .seconds(120)

    private let queue: DatabaseQueue
    private let path: URL?
    private let schemaVersion: Int32 = 1
    private let backupStateLock = NSLock()
    private var lastBackedUpSequence: Int?
    private var lastBackupURL: URL?

    public init(path: URL) throws {
        self.path = path
        let existed = FileManager.default.fileExists(atPath: path.path)
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        queue = try DatabaseQueue(path: path.path)
        let version = try Self.userVersion(queue)
        if existed, version < schemaVersion {
            try backup()
        }
        try Self.migrate(queue, to: schemaVersion)
    }

    public init(inMemory: Bool = true) throws {
        self.path = nil
        queue = try DatabaseQueue()
        try Self.migrate(queue, to: schemaVersion)
    }

    // MARK: - Schema

    private static func userVersion(_ queue: DatabaseQueue) throws -> Int32 {
        try queue.read { db in
            try Int32.fetchOne(db, sql: "PRAGMA user_version") ?? 0
        }
    }

    private static func migrate(_ queue: DatabaseQueue, to version: Int32) throws {
        let current = try userVersion(queue)
        guard current <= version else {
            throw CollectionStoreError.unsupportedSchema(Int(current))
        }
        guard current < version else { return }
        try queue.write { db in
            try db.execute(sql: """
                CREATE TABLE IF NOT EXISTS collection_events (
                    seq INTEGER PRIMARY KEY AUTOINCREMENT,
                    event_id TEXT NOT NULL UNIQUE,
                    kind TEXT NOT NULL CHECK(kind IN (
                        'collection_created',
                        'collection_renamed',
                        'collection_deleted',
                        'item_added',
                        'item_removed'
                    )),
                    collection_id TEXT NOT NULL,
                    name TEXT,
                    sort INTEGER,
                    face_key TEXT,
                    postscript_name TEXT,
                    family_name TEXT,
                    style_name TEXT,
                    source TEXT NOT NULL CHECK(source = 'ui'),
                    created_at REAL NOT NULL
                )
                """)
            try db.execute(sql: """
                CREATE TRIGGER IF NOT EXISTS collection_events_immutable_update
                BEFORE UPDATE ON collection_events
                BEGIN
                    SELECT RAISE(ABORT, 'collection events are append-only');
                END
                """)
            try db.execute(sql: """
                CREATE TRIGGER IF NOT EXISTS collection_events_immutable_delete
                BEFORE DELETE ON collection_events
                BEGIN
                    SELECT RAISE(ABORT, 'collection events are append-only');
                END
                """)
            try db.execute(sql: "PRAGMA user_version = \(version)")
        }
    }

    // MARK: - Backup

    /// Consistent snapshot of the user-data database. The source database is
    /// untouched. `VACUUM INTO` requires a new destination path.
    @discardableResult
    public func backup() throws -> URL? {
        guard let path else { return nil }
        let directory = path.deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let stamp = Self.timestamp()
        var destination = directory.appendingPathComponent(
            "collections-\(stamp).sqlite3"
        )
        var suffix = 1
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = directory.appendingPathComponent(
                "collections-\(stamp)-\(suffix).sqlite3"
            )
            suffix += 1
        }
        try queue.vacuum(into: destination.path)
        let check = try DatabaseQueue(
            path: destination.path,
            configuration: {
                var configuration = Configuration()
                configuration.readonly = true
                return configuration
            }()
        )
        let integrity = try check.read { db in
            try String.fetchOne(db, sql: "PRAGMA integrity_check") ?? "unknown"
        }
        guard integrity == "ok" else {
            throw CollectionStoreError.legacyMigrationMismatch
        }
        return destination
    }

    private func maxSequence() throws -> Int {
        try queue.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(MAX(seq), 0) FROM collection_events"
            ) ?? 0
        }
    }

    private func backupSequence(at url: URL) throws -> Int? {
        var configuration = Configuration()
        configuration.readonly = true
        let check = try DatabaseQueue(path: url.path, configuration: configuration)
        let integrity = try check.read { db in
            try String.fetchOne(db, sql: "PRAGMA integrity_check") ?? "unknown"
        }
        guard integrity == "ok" else { return nil }
        return try check.read { db in
            try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(MAX(seq), 0) FROM collection_events"
            ) ?? 0
        }
    }

    private func latestBackup() throws -> (sequence: Int, url: URL)? {
        guard let path else { return nil }
        let directory = path.deletingLastPathComponent()
            .appendingPathComponent("Backups", isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        let backups = files
            .filter {
                $0.lastPathComponent.hasPrefix("collections-")
                    && $0.pathExtension == "sqlite3"
            }
            .sorted { left, right in
                let leftDate = (try? left.resourceValues(
                    forKeys: [.contentModificationDateKey]
                ))?.contentModificationDate ?? .distantPast
                let rightDate = (try? right.resourceValues(
                    forKeys: [.contentModificationDateKey]
                ))?.contentModificationDate ?? .distantPast
                return leftDate > rightDate
            }
        for url in backups {
            if let sequence = try? backupSequence(at: url) {
                return (sequence, url)
            }
        }
        return nil
    }

    /// Creates a backup only when events were appended since the last verified
    /// backup. With no deltas this is one read-only `MAX(seq)` query.
    @discardableResult
    public func backupIfChanged() throws -> URL? {
        guard path != nil else { return nil }
        backupStateLock.lock()
        defer { backupStateLock.unlock() }

        let current = try maxSequence()
        guard current > 0 else { return nil }

        if let last = lastBackedUpSequence,
           last == current,
           let lastURL = lastBackupURL,
           FileManager.default.fileExists(atPath: lastURL.path) {
            return nil
        }

        if lastBackedUpSequence == nil,
           let latest = try latestBackup(),
           latest.sequence == current {
            lastBackedUpSequence = current
            lastBackupURL = latest.url
            return nil
        }

        let destination = try backup()
        guard let destination else { return nil }
        let verified = try backupSequence(at: destination)
        guard verified == current else {
            throw CollectionStoreError.backupVerificationFailed
        }
        lastBackedUpSequence = current
        lastBackupURL = destination
        return destination
    }

    // MARK: - Reads

    public func state() throws -> CollectionState {
        let rows = try queue.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT seq, kind, collection_id, name, sort, face_key,
                           postscript_name, family_name, style_name, created_at
                    FROM collection_events
                    ORDER BY seq
                    """
            )
        }
        var byID: [String: WorkingCollection] = [:]
        for row in rows {
            let kind: String = row["kind"]
            let id: String = row["collection_id"]
            switch kind {
            case "collection_created":
                let name: String = row["name"] ?? "Untitled"
                let sort: Int = row["sort"] ?? 0
                let created: Double = row["created_at"] ?? 0
                byID[id] = WorkingCollection(
                    id: id,
                    name: name,
                    sort: sort,
                    createdAt: created,
                    entries: [:]
                )
            case "collection_renamed":
                guard var collection = byID[id], let name: String = row["name"] else {
                    continue
                }
                collection.name = name
                byID[id] = collection
            case "collection_deleted":
                byID.removeValue(forKey: id)
            case "item_added":
                guard var collection = byID[id],
                      let faceKey: String = row["face_key"] else {
                    continue
                }
                collection.entries[faceKey] = CollectionEntry(
                    faceKey: faceKey,
                    postscriptName: row["postscript_name"] ?? "",
                    familyName: row["family_name"] ?? "",
                    styleName: row["style_name"] ?? ""
                )
                byID[id] = collection
            case "item_removed":
                guard var collection = byID[id],
                      let faceKey: String = row["face_key"] else {
                    continue
                }
                collection.entries.removeValue(forKey: faceKey)
                byID[id] = collection
            default:
                continue
            }
        }

        let sorted = byID.values.sorted { left, right in
            let order = left.name.localizedStandardCompare(right.name)
            if order == .orderedSame {
                return left.createdAt < right.createdAt
            }
            return order == .orderedAscending
        }
        let collections = sorted.map {
            FontCollection(
                id: $0.id,
                name: $0.name,
                sort: $0.sort,
                createdAt: $0.createdAt,
                faceCount: $0.entries.count
            )
        }
        var entries: [String: [CollectionEntry]] = [:]
        var membership: [String: Set<String>] = [:]
        for collection in sorted {
            let sortedEntries = collection.entries.values.sorted { left, right in
                if left.familyName != right.familyName {
                    return left.familyName.localizedStandardCompare(right.familyName)
                        == .orderedAscending
                }
                if left.styleName != right.styleName {
                    return left.styleName.localizedStandardCompare(right.styleName)
                        == .orderedAscending
                }
                if left.postscriptName != right.postscriptName {
                    return left.postscriptName.localizedStandardCompare(right.postscriptName)
                        == .orderedAscending
                }
                return left.faceKey < right.faceKey
            }
            entries[collection.id] = sortedEntries
            for entry in sortedEntries {
                membership[entry.faceKey, default: []].insert(collection.id)
            }
        }
        return CollectionState(
            collections: collections,
            entries: entries,
            membership: membership
        )
    }

    public func collections() throws -> [FontCollection] {
        try state().collections
    }

    public func entries(in collectionID: String) throws -> [CollectionEntry] {
        try state().entries[collectionID] ?? []
    }

    public func membership() throws -> [String: Set<String>] {
        try state().membership
    }

    public func faceKeys(in collectionID: String) throws -> Set<String> {
        Set(try entries(in: collectionID).map(\.faceKey))
    }

    // MARK: - User mutations

    public func createCollection(name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = UUID().uuidString
        let sort = (try state().collections.map(\.sort).max() ?? -1) + 1
        try append([
            Event(
                kind: "collection_created",
                collectionID: id,
                name: trimmed.isEmpty ? "Untitled" : trimmed,
                sort: sort
            )
        ])
        return id
    }

    public func renameCollection(id: String, name: String) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        guard try state().collections.contains(where: { $0.id == id }) else {
            return
        }
        try append([
            Event(kind: "collection_renamed", collectionID: id, name: trimmed)
        ])
    }

    public func deleteCollection(id: String) throws {
        guard try state().collections.contains(where: { $0.id == id }) else {
            return
        }
        try append([
            Event(kind: "collection_deleted", collectionID: id)
        ])
    }

    public func addEntries(
        _ entries: [CollectionEntry],
        to collectionID: String
    ) throws {
        guard !entries.isEmpty else { return }
        guard try state().collections.contains(where: { $0.id == collectionID }) else {
            return
        }
        try append(entries.map {
            Event(
                kind: "item_added",
                collectionID: collectionID,
                entry: $0
            )
        })
    }

    public func removeEntries(
        _ faceKeys: Set<String>,
        from collectionID: String
    ) throws {
        guard !faceKeys.isEmpty else { return }
        guard try state().collections.contains(where: { $0.id == collectionID }) else {
            return
        }
        try append(faceKeys.map {
            Event(
                kind: "item_removed",
                collectionID: collectionID,
                faceKey: $0
            )
        })
    }

    // MARK: - Legacy migration

    /// Copies the old mutable collection tables into this append-only store.
    /// This is the only migration path that reads collection rows from the
    /// library database. It never writes them.
    @discardableResult
    public func migrateLegacyCollections(from libraryURL: URL) throws -> Bool {
        guard try eventCount() == 0 else { return false }
        guard FileManager.default.fileExists(atPath: libraryURL.path) else {
            return false
        }
        var configuration = Configuration()
        configuration.readonly = true
        let legacy = try DatabaseQueue(path: libraryURL.path, configuration: configuration)
        let hasCollections = try legacy.read { db in
            (try Int.fetchOne(
                db,
                sql: """
                    SELECT COUNT(*) FROM sqlite_master
                    WHERE type = 'table' AND name = 'collection'
                    """
            ) ?? 0) > 0
        }
        guard hasCollections else { return false }

        let collections = try legacy.read { db in
            try Row.fetchAll(
                db,
                sql: "SELECT id, name, sort, created_at FROM collection ORDER BY created_at"
            )
        }
        guard !collections.isEmpty else { return false }
        let items = try legacy.read { db in
            try Row.fetchAll(
                db,
                sql: """
                    SELECT ci.collection_id, ci.face_id, f.postscript_name,
                           f.family_name, f.style_name
                    FROM collection_item ci
                    LEFT JOIN face f ON f.id = ci.face_id
                    ORDER BY ci.collection_id, ci.face_id
                    """
            )
        }

        var events: [Event] = []
        var expectedCounts: [String: Int] = [:]
        var expectedNames: [String: String] = [:]
        for row in collections {
            let id: String = row["id"]
            let name: String = row["name"]
            expectedNames[id] = name
            expectedCounts[id] = 0
            events.append(Event(
                kind: "collection_created",
                collectionID: id,
                name: name,
                sort: row["sort"] ?? 0,
                createdAt: row["created_at"] ?? 0
            ))
        }
        for row in items {
            let collectionID: String = row["collection_id"]
            guard expectedCounts[collectionID] != nil,
                  let faceKey: String = row["face_id"] else {
                continue
            }
            expectedCounts[collectionID, default: 0] += 1
            events.append(Event(
                kind: "item_added",
                collectionID: collectionID,
                entry: CollectionEntry(
                    faceKey: faceKey,
                    postscriptName: row["postscript_name"] ?? "",
                    familyName: row["family_name"] ?? "",
                    styleName: row["style_name"] ?? ""
                )
            ))
        }
        try append(events)

        let migrated = try state()
        guard migrated.collections.count == expectedCounts.count else {
            throw CollectionStoreError.legacyMigrationMismatch
        }
        for collection in migrated.collections {
            guard expectedNames[collection.id] == collection.name,
                  expectedCounts[collection.id] == collection.faceCount else {
                throw CollectionStoreError.legacyMigrationMismatch
            }
        }
        return true
    }

    private func eventCount() throws -> Int {
        try queue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM collection_events") ?? 0
        }
    }

    // MARK: - Internals

    private struct WorkingCollection {
        let id: String
        var name: String
        let sort: Int
        let createdAt: Double
        var entries: [String: CollectionEntry]
    }

    private struct Event {
        let kind: String
        let collectionID: String
        var name: String?
        var sort: Int?
        var faceKey: String?
        var entry: CollectionEntry?
        var createdAt: Double

        init(
            kind: String,
            collectionID: String,
            name: String? = nil,
            sort: Int? = nil,
            faceKey: String? = nil,
            entry: CollectionEntry? = nil,
            createdAt: Double = Date().timeIntervalSince1970
        ) {
            self.kind = kind
            self.collectionID = collectionID
            self.name = name
            self.sort = sort
            self.faceKey = faceKey
            self.entry = entry
            self.createdAt = createdAt
        }
    }

    private func append(_ events: [Event]) throws {
        guard !events.isEmpty else { return }
        try queue.write { db in
            for event in events {
                try db.execute(
                    sql: """
                        INSERT INTO collection_events (
                            event_id, kind, collection_id, name, sort, face_key,
                            postscript_name, family_name, style_name, source,
                            created_at
                        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'ui', ?)
                        """,
                    arguments: [
                        UUID().uuidString,
                        event.kind,
                        event.collectionID,
                        event.name,
                        event.sort,
                        event.entry?.faceKey ?? event.faceKey,
                        event.entry?.postscriptName,
                        event.entry?.familyName,
                        event.entry?.styleName,
                        event.createdAt,
                    ]
                )
            }
        }
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}
