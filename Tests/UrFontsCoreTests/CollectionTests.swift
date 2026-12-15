import Foundation
import GRDB
import Testing
import UrFontsCore
import UrFontsFixtures
import UrFontsUserData

@Suite("Collections")
struct CollectionTests {
    private func makeLibrary(count: Int) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("urfonts-collection-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for index in 0..<count {
            let spec = MinimalFontSpec(index: index)
            try MinimalFont.data(for: spec)
                .write(to: root.appendingPathComponent("\(spec.postscriptName).ttf"))
        }
        return root
    }

    private func entries(
        for family: CatalogFamily,
        in snapshot: CatalogSnapshot
    ) -> [CollectionEntry] {
        snapshot.faces(in: family).map { face in
            CollectionEntry(
                faceKey: face.id,
                postscriptName: face.postscriptName,
                familyName: family.name,
                styleName: face.style
            )
        }
    }

    @Test("a re-parse cannot alter collections")
    func reparsePreservesMembership() async throws {
        let root = try makeLibrary(count: 4)
        defer { try? FileManager.default.removeItem(at: root) }

        let database = try LibraryDatabase(inMemory: true)
        let scanner = LibraryScanner(database: database)
        _ = try await scanner.scan(folder: root)
        let snapshot = try database.snapshot()
        let family = try #require(snapshot.families.first)
        let faceEntries = entries(for: family, in: snapshot)

        let store = try CollectionStore(inMemory: true)
        let id = try store.createCollection(name: "Keep")
        try store.addEntries(faceEntries, to: id)

        _ = try await scanner.scan(folder: root, force: true)
        #expect(try store.faceKeys(in: id) == Set(faceEntries.map(\.faceKey)))
        #expect(try #require(try store.collections().first).faceCount == faceEntries.count)
    }

    @Test("create, add, rename and delete a collection")
    func lifecycle() async throws {
        let root = try makeLibrary(count: 8)
        defer { try? FileManager.default.removeItem(at: root) }

        let database = try LibraryDatabase(inMemory: true)
        _ = try await LibraryScanner(database: database).scan(folder: root)
        let snapshot = try database.snapshot()
        let family = try #require(snapshot.families.first)
        let faceEntries = entries(for: family, in: snapshot)

        let store = try CollectionStore(inMemory: true)
        let id = try store.createCollection(name: "Client A")
        try store.addEntries(faceEntries, to: id)

        let collections = try store.collections()
        #expect(collections.count == 1)
        #expect(collections[0].name == "Client A")
        #expect(collections[0].faceCount == faceEntries.count)
        #expect(try store.faceKeys(in: id) == Set(faceEntries.map(\.faceKey)))
        #expect(try store.membership()[faceEntries[0].faceKey]?.contains(id) == true)

        let contained = snapshot.families(containingAny: try store.faceKeys(in: id))
        #expect(contained.map(\.id) == [family.id])

        try store.renameCollection(id: id, name: "Client B")
        #expect(try store.collections()[0].name == "Client B")

        try store.removeEntries([faceEntries[0].faceKey], from: id)
        #expect(try store.faceKeys(in: id).count == faceEntries.count - 1)

        try store.deleteCollection(id: id)
        #expect(try store.collections().isEmpty)
        #expect(try store.membership().isEmpty)
    }

    @Test("a missing file keeps its collection entry")
    func missingFile() async throws {
        let root = try makeLibrary(count: 4)
        defer { try? FileManager.default.removeItem(at: root) }

        let database = try LibraryDatabase(inMemory: true)
        let scanner = LibraryScanner(database: database)
        _ = try await scanner.scan(folder: root)
        let snapshot = try database.snapshot()
        let face = try #require(snapshot.faces.first)

        let store = try CollectionStore(inMemory: true)
        let id = try store.createCollection(name: "Temp")
        try store.addEntries([
            CollectionEntry(
                faceKey: face.id,
                postscriptName: face.postscriptName,
                familyName: face.family,
                styleName: face.style
            ),
        ], to: id)

        try FileManager.default.removeItem(at: URL(fileURLWithPath: face.path))
        _ = try await scanner.scan(folder: root)

        #expect(try store.faceKeys(in: id) == [face.id])
    }

    @Test("collection events reject update and delete")
    func eventsAreImmutable() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("urfonts-events-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let path = directory.appendingPathComponent("collections.sqlite3")
        let store = try CollectionStore(path: path)
        _ = try store.createCollection(name: "Immutable")

        let queue = try DatabaseQueue(path: path.path)
        #expect(throws: (any Error).self) {
            try queue.write { db in
                try db.execute(sql: "UPDATE collection_events SET name = 'changed'")
            }
        }
        #expect(throws: (any Error).self) {
            try queue.write { db in
                try db.execute(sql: "DELETE FROM collection_events")
            }
        }
        #expect(try store.collections().map(\.name) == ["Immutable"])
    }

    @Test("legacy collection rows migrate without loss")
    func legacyMigration() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("urfonts-legacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let legacyPath = directory.appendingPathComponent("library.sqlite3")
        let legacy = try DatabaseQueue(path: legacyPath.path)
        try legacy.write { db in
            try db.execute(sql: """
                CREATE TABLE collection (
                    id TEXT PRIMARY KEY, name TEXT, sort INTEGER, created_at REAL
                );
                CREATE TABLE collection_item (
                    collection_id TEXT, face_id TEXT
                );
                CREATE TABLE face (
                    id TEXT PRIMARY KEY, postscript_name TEXT,
                    family_name TEXT, style_name TEXT
                );
                INSERT INTO collection VALUES ('c1', 'Client', 0, 1);
                INSERT INTO face VALUES ('f1', 'Client-Regular', 'Client', 'Regular');
                INSERT INTO collection_item VALUES ('c1', 'f1');
                """)
        }

        let store = try CollectionStore(
            path: directory.appendingPathComponent("collections.sqlite3")
        )
        #expect(try store.migrateLegacyCollections(from: legacyPath))
        #expect(try store.collections().map(\.name) == ["Client"])
        #expect(try store.faceKeys(in: "c1") == ["f1"])
        #expect(try store.entries(in: "c1").first?.postscriptName == "Client-Regular")
        #expect(try store.migrateLegacyCollections(from: legacyPath) == false)
    }

    @Test("backup runs only when events change")
    func backupIfChanged() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("urfonts-backup-noop-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let url = directory.appendingPathComponent("collections.sqlite3")
        let store = try CollectionStore(path: url)
        #expect(try store.backupIfChanged() == nil)

        _ = try store.createCollection(name: "First")
        let first = try #require(try store.backupIfChanged())
        let backups = directory.appendingPathComponent("Backups")
        let firstFiles = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        #expect(firstFiles.count == 1)

        #expect(try store.backupIfChanged() == nil)
        let unchangedFiles = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        #expect(unchangedFiles.count == 1)

        _ = try store.createCollection(name: "Second")
        let second = try #require(try store.backupIfChanged())
        #expect(second != first)
        let changedFiles = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        #expect(changedFiles.count == 2)

        let queue = try DatabaseQueue(
            path: second.path,
            configuration: {
                var configuration = Configuration()
                configuration.readonly = true
                return configuration
            }()
        )
        let sequence = try queue.read { db in
            try Int.fetchOne(db, sql: "SELECT MAX(seq) FROM collection_events")
        }
        #expect(sequence == 2)

        let reopened = try CollectionStore(path: url)
        #expect(try reopened.backupIfChanged() == nil)
    }

    @Test("collection backups open and retain the event log")
    func backup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("urfonts-backup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let store = try CollectionStore(
            path: directory.appendingPathComponent("collections.sqlite3")
        )
        _ = try store.createCollection(name: "Keep")
        let backup = try #require(try store.backup())
        let queue = try DatabaseQueue(
            path: backup.path,
            configuration: {
                var configuration = Configuration()
                configuration.readonly = true
                return configuration
            }()
        )
        let count = try queue.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM collection_events")
        }
        #expect(count == 1)
    }

    @Test("collections are listed alphabetically")
    func alphabetical() throws {
        let store = try CollectionStore(inMemory: true)
        _ = try store.createCollection(name: "zebra")
        _ = try store.createCollection(name: "Alpha")
        _ = try store.createCollection(name: "beta")
        #expect(try store.collections().map(\.name) == ["Alpha", "beta", "zebra"])
    }
}
