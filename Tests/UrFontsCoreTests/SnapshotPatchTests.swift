import Foundation
import Testing
import UrFontsCore
import UrFontsFixtures

@Suite("Snapshot patch")
struct SnapshotPatchTests {
    private func makeRoot(count: Int) throws -> URL {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("urfonts-patch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for index in 0..<count {
            let spec = MinimalFontSpec(index: index)
            try MinimalFont.data(for: spec)
                .write(to: root.appendingPathComponent("\(spec.postscriptName).ttf"))
        }
        return root
    }

    @Test("incremental update matches a full rebuild")
    func incrementalMatchesFull() async throws {
        let root = try makeRoot(count: 8)
        defer { try? FileManager.default.removeItem(at: root) }

        let database = try LibraryDatabase(inMemory: true)
        let scanner = LibraryScanner(database: database)
        _ = try await scanner.scan(folder: root)
        let before = try database.snapshot()

        let added = MinimalFontSpec(
            family: "Fixture Family 00001",
            style: "Black",
            postscriptName: "FixtureFamily00001-Black",
            weightClass: 900,
            isItalic: false,
            isBold: true
        )
        let addedURL = root.appendingPathComponent("added.ttf")
        try MinimalFont.data(for: added).write(to: addedURL)

        let addReport = try await scanner.scan(
            changes: [addedURL.path],
            folder: root
        )
        #expect(addReport.changedFileIDs.count == 1)
        let patched = try #require(try database.snapshot(
            updating: before,
            changedFileIDs: addReport.changedFileIDs
        ))
        let full = try database.snapshot()
        #expect(patched.faceCount == full.faceCount)
        #expect(patched.families == full.families)
        #expect(patched.faces.map(\.id) == full.faces.map(\.id))
        #expect(patched.installedPostScriptOwners == full.installedPostScriptOwners)
        #expect(
            patched.families
                .first { $0.name == "Fixture Family 00001" }?
                .styleCount == 5
        )

        try FileManager.default.removeItem(at: addedURL)
        let removeReport = try await scanner.scan(
            changes: [addedURL.path],
            folder: root
        )
        #expect(removeReport.removedFiles == 1)
        let patchedAgain = try #require(try database.snapshot(
            updating: patched,
            changedFileIDs: removeReport.changedFileIDs
        ))
        let fullAgain = try database.snapshot()
        #expect(patchedAgain.families == fullAgain.families)
        #expect(patchedAgain.faces.map(\.id) == fullAgain.faces.map(\.id))
        #expect(
            patchedAgain.families
                .first { $0.name == "Fixture Family 00001" }?
                .missingFaceCount == 1
        )
    }

    @Test("incremental update keeps normalized family siblings")
    func normalizedFamilySiblings() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("urfonts-case-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let regular = MinimalFontSpec(
            family: "Case Family",
            style: "Regular",
            postscriptName: "CaseFamily-Regular",
            weightClass: 400,
            isItalic: false,
            isBold: false
        )
        let bold = MinimalFontSpec(
            family: "case family",
            style: "Bold",
            postscriptName: "CaseFamily-Bold",
            weightClass: 700,
            isItalic: false,
            isBold: true
        )
        try MinimalFont.data(for: regular)
            .write(to: root.appendingPathComponent("regular.ttf"))
        try MinimalFont.data(for: bold)
            .write(to: root.appendingPathComponent("bold.ttf"))

        let database = try LibraryDatabase(inMemory: true)
        let scanner = LibraryScanner(database: database)
        _ = try await scanner.scan(folder: root)
        let before = try database.snapshot()
        #expect(before.familyCount == 1)
        #expect(before.faceCount == 2)

        let added = MinimalFontSpec(
            family: "Case Family",
            style: "Black",
            postscriptName: "CaseFamily-Black",
            weightClass: 900,
            isItalic: false,
            isBold: true
        )
        let addedURL = root.appendingPathComponent("black.ttf")
        try MinimalFont.data(for: added).write(to: addedURL)
        let report = try await scanner.scan(changes: [addedURL.path], folder: root)
        let patched = try #require(try database.snapshot(
            updating: before,
            changedFileIDs: report.changedFileIDs
        ))
        let full = try database.snapshot()
        #expect(patched.familyCount == 1)
        #expect(patched.faceCount == 3)
        #expect(patched.families == full.families)
        #expect(patched.faces.map(\.id) == full.faces.map(\.id))
    }

    @Test("a new family is inserted in sort order")
    func newFamilySortsIntoSnapshot() async throws {
        let root = try makeRoot(count: 8)
        defer { try? FileManager.default.removeItem(at: root) }
        let database = try LibraryDatabase(inMemory: true)
        let scanner = LibraryScanner(database: database)
        _ = try await scanner.scan(folder: root)
        let before = try database.snapshot()

        let spec = MinimalFontSpec(
            family: "Aardvark",
            style: "Regular",
            postscriptName: "Aardvark-Regular",
            weightClass: 400,
            isItalic: false,
            isBold: false
        )
        let url = root.appendingPathComponent("aardvark.ttf")
        try MinimalFont.data(for: spec).write(to: url)
        let report = try await scanner.scan(changes: [url.path], folder: root)
        let patched = try #require(try database.snapshot(
            updating: before,
            changedFileIDs: report.changedFileIDs
        ))
        let full = try database.snapshot()
        #expect(patched.families.first?.name == "Aardvark")
        #expect(patched.families == full.families)
        #expect(patched.faces.map(\.id) == full.faces.map(\.id))
    }

    @Test(
        "large snapshot patch benchmark",
        .enabled(if: ProcessInfo.processInfo.environment["URFONTS_PATCH_BENCH"] == "1")
    )
    func largePatchBenchmark() async throws {
        let root = URL(fileURLWithPath: "build/fixtures/library")
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        let database = try LibraryDatabase(inMemory: true)
        let scanner = LibraryScanner(database: database)
        _ = try await scanner.scan(folder: root)
        let before = try database.snapshot()
        let fileID = try #require(before.faces.first?.fileID)
        let clock = ContinuousClock()

        let patchDuration = try clock.measure {
            _ = try database.snapshot(
                updating: before,
                changedFileIDs: [fileID]
            )
        }
        let fullDuration = try clock.measure {
            _ = try database.snapshot()
        }
        print("snapshot patch: \(patchDuration), full: \(fullDuration)")
    }
}
