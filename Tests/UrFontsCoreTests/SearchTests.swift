import Foundation
import Testing
import UrFontsCore
import UrFontsFixtures

@Suite("Search")
struct SearchTests {
    private func snapshot(for specs: [MinimalFontSpec]) async throws -> CatalogSnapshot {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("urfonts-search-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        for (index, spec) in specs.enumerated() {
            let url = root.appendingPathComponent("\(spec.postscriptName)-\(index).ttf")
            try MinimalFont.data(for: spec).write(to: url)
        }
        let database = try LibraryDatabase(inMemory: true)
        _ = try await LibraryScanner(database: database).scan(folder: root)
        return try database.snapshot()
    }

    private func permutations<T>(_ values: [T]) -> [[T]] {
        if values.count <= 1 { return [values] }
        var result: [[T]] = []
        for index in values.indices {
            var rest = values
            let head = rest.remove(at: index)
            for tail in permutations(rest) {
                result.append([head] + tail)
            }
        }
        return result
    }

    private let searchableSpecs: [MinimalFontSpec] = [
        MinimalFontSpec(
            family: "Acme Type Serif",
            style: "Regular",
            postscriptName: "AcmeTypeSerif-Regular",
            weightClass: 400,
            isItalic: false,
            isBold: false
        ),
        MinimalFontSpec(
            family: "Acme Type Serif",
            style: "Bold Italic",
            postscriptName: "AcmeTypeSerif-BoldItalic",
            weightClass: 700,
            isItalic: true,
            isBold: true
        ),
        MinimalFontSpec(
            family: "Example Mono 0.96",
            style: "Regular",
            postscriptName: "ExampleMono096-Regular",
            weightClass: 400,
            isItalic: false,
            isBold: false
        ),
        MinimalFontSpec(
            family: "Demo Display",
            style: "Regular",
            postscriptName: "DemoDisplay-Regular",
            weightClass: 400,
            isItalic: false,
            isBold: false
        ),
        MinimalFontSpec(
            family: "Café Specimen",
            style: "Regular",
            postscriptName: "CafeSpecimen-Regular",
            weightClass: 400,
            isItalic: false,
            isBold: false
        ),
    ]

    @Test("SearchQuery ignores whitespace, duplicates and term order")
    func sharedMatcher() {
        let haystack = Data("alpha\u{1}beta".utf8)

        #expect(SearchQuery("").isEmpty)
        #expect(SearchQuery(" \t\n ").isEmpty)
        #expect(SearchQuery("beta alpha").matches(haystack))
        #expect(SearchQuery("ALPHA beta").matches(haystack))
        #expect(SearchQuery("alpha alpha BETA").matches(haystack))
        #expect(!SearchQuery("alpha gamma").matches(haystack))
        #expect(!SearchQuery("ahpla beta").matches(haystack))
    }

    @Test("all word orders return identical results")
    func wordOrder() async throws {
        let snapshot = try await snapshot(for: searchableSpecs)
        let expected = ["Acme Type Serif"]

        for query in [
            "acme type serif",
            "ACME TYPE SERIF",
            "Serif Type Acme",
            "sErIf tYpE aCmE",
        ] {
            #expect(snapshot.families(matching: query).map(\.name) == expected)
        }

        for order in permutations(["acme", "type", "serif"]) {
            let query = order.joined(separator: " ")
            #expect(snapshot.families(matching: query).map(\.name) == expected)
            #expect(
                snapshot.families(matching: order.joined(separator: "   ").uppercased())
                    .map(\.name) == expected
            )
        }
    }

    @Test("partial words, partial numbers and mixed caps match")
    func partialTokens() async throws {
        let snapshot = try await snapshot(for: searchableSpecs)

        #expect(snapshot.families(matching: "acme typ serif").map(\.name)
            == ["Acme Type Serif"])
        #expect(snapshot.families(matching: "AcMe TyPe SeRiF").map(\.name)
            == ["Acme Type Serif"])
        #expect(snapshot.families(matching: "cme typ serif").map(\.name)
            == ["Acme Type Serif"])
        #expect(snapshot.families(matching: "me typ serif").map(\.name)
            == ["Acme Type Serif"])
        #expect(snapshot.families(matching: "serif bold").map(\.name)
            == ["Acme Type Serif"])
        #expect(snapshot.families(matching: "bold serif").map(\.name)
            == ["Acme Type Serif"])
        #expect(snapshot.families(matching: "AcmeTypeSerif-Bold").map(\.name)
            == ["Acme Type Serif"])
        #expect(snapshot.families(matching: "acmetypeserif-bold").map(\.name)
            == ["Acme Type Serif"])
        #expect(snapshot.families(matching: "typeserif boldital").map(\.name)
            == ["Acme Type Serif"])
        #expect(snapshot.families(matching: "exam 0.96").map(\.name)
            == ["Example Mono 0.96"])
        #expect(snapshot.families(matching: "0.9 ExAm").map(\.name)
            == ["Example Mono 0.96"])
        #expect(snapshot.families(matching: "example 96").map(\.name)
            == ["Example Mono 0.96"])
        #expect(snapshot.families(matching: "EXAMPLE MONO 0.96").map(\.name)
            == ["Example Mono 0.96"])
        #expect(snapshot.families(matching: "0.").map(\.name)
            == ["Example Mono 0.96"])
        #expect(snapshot.families(matching: "demo disp").map(\.name)
            == ["Demo Display"])
        #expect(snapshot.families(matching: "CAFÉ spec").map(\.name)
            == ["Café Specimen"])
        #expect(snapshot.families(matching: "cAFé SPEC").map(\.name)
            == ["Café Specimen"])
        #expect(Set(snapshot.families(matching: "egul").map(\.name))
            == Set(["Acme Type Serif", "Café Specimen", "Demo Display",
                    "Example Mono 0.96"]))
        #expect(snapshot.families(matching: "acme exam").isEmpty)
        #expect(snapshot.families(matching: "cmespec").isEmpty)
    }

    @Test("partial numeric tokens are order independent")
    func partialNumbers() async throws {
        let snapshot = try await snapshot(
            for: [MinimalFontSpec(index: 0), MinimalFontSpec(index: 4)]
        )
        let all = ["Fixture Family 00001", "Fixture Family 00002"]
        let second = ["Fixture Family 00002"]

        #expect(snapshot.families(matching: "0000").map(\.name) == all)
        #expect(snapshot.families(matching: "00002").map(\.name) == second)
        #expect(snapshot.families(matching: "002").map(\.name) == second)
        #expect(snapshot.families(matching: "2").map(\.name) == second)
        #expect(snapshot.families(matching: "fixt 002").map(\.name) == second)
        #expect(snapshot.families(matching: "002 FiXt").map(\.name) == second)
        #expect(snapshot.families(matching: "REG 00001").map(\.name)
            == ["Fixture Family 00001"])
        #expect(snapshot.families(matching: "00003").isEmpty)

        for order in permutations(["fixt", "fam", "002"]) {
            #expect(
                snapshot.families(matching: order.joined(separator: " "))
                    .map(\.name) == second
            )
        }
    }

    @Test("whitespace, duplicates, punctuation and non-matches")
    func normalization() async throws {
        let snapshot = try await snapshot(for: searchableSpecs)
        let expected = ["Acme Type Serif"]

        #expect(snapshot.families(matching: "  Acme   acme   Type\nSerif\t")
            .map(\.name) == expected)
        #expect(snapshot.families(matching: "Acme\u{00A0}Type\r\nSerif")
            .map(\.name) == expected)
        #expect(snapshot.families(matching: "SERIF type acme serif")
            .map(\.name) == expected)
        #expect(snapshot.families(matching: "acmetypeserif-regular").map(\.name)
            == expected)
        #expect(snapshot.families(matching: "acmetype serif-regular").map(\.name)
            == expected)
        #expect(snapshot.families(matching: "").count == 4)
        #expect(snapshot.families(matching: "   \t\n ").count == 4)
        #expect(snapshot.families(matching: "serif missing").isEmpty)
        #expect(snapshot.families(matching: "erutxif").isEmpty)
        #expect(snapshot.families(matching: "acme type serif exam").isEmpty)
    }

    @Test("sort order and limit stay stable across word order")
    func stableOrdering() async throws {
        let snapshot = try await snapshot(
            for: [MinimalFontSpec(index: 0), MinimalFontSpec(index: 4)]
        )
        let expected = ["Fixture Family 00001", "Fixture Family 00002"]

        for order in permutations(["fixture", "family", "0000"]) {
            let query = order.joined(separator: " ")
            #expect(snapshot.families(matching: query).map(\.name) == expected)
            #expect(snapshot.families(matching: query, limit: 1).map(\.name)
                == [expected[0]])
        }
    }

    @Test("filters compose with order-independent search")
    func withFilters() async throws {
        let snapshot = try await snapshot(for: searchableSpecs)
        var filter = CatalogFilter()
        filter.requiresItalic = true

        let first = snapshot.families(matching: "acme bold", filter: filter).map(\.name)
        let second = snapshot.families(matching: "bold acme", filter: filter).map(\.name)
        #expect(first == ["Acme Type Serif"])
        #expect(first == second)
    }
}
