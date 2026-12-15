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
            family: "ITC New Baskerville",
            style: "Regular",
            postscriptName: "ITCNewBaskerville-Regular",
            weightClass: 400,
            isItalic: false,
            isBold: false
        ),
        MinimalFontSpec(
            family: "ITC New Baskerville",
            style: "Bold Italic",
            postscriptName: "ITCNewBaskerville-BoldItalic",
            weightClass: 700,
            isItalic: true,
            isBold: true
        ),
        MinimalFontSpec(
            family: "Referential Mono 0.96",
            style: "Regular",
            postscriptName: "ReferentialMono096-Regular",
            weightClass: 400,
            isItalic: false,
            isBold: false
        ),
        MinimalFontSpec(
            family: "Clash Display",
            style: "Regular",
            postscriptName: "ClashDisplay-Regular",
            weightClass: 400,
            isItalic: false,
            isBold: false
        ),
        MinimalFontSpec(
            family: "Café Grotesk",
            style: "Regular",
            postscriptName: "CafeGrotesk-Regular",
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
        let expected = ["ITC New Baskerville"]

        for query in [
            "itc new baskerville",
            "ITC NEW BASKERVILLE",
            "Baskerville New ITC",
            "bAsKeRvIlLe nEw ItC",
        ] {
            #expect(snapshot.families(matching: query).map(\.name) == expected)
        }

        for order in permutations(["itc", "new", "baskerville"]) {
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

        #expect(snapshot.families(matching: "bask new itc").map(\.name)
            == ["ITC New Baskerville"])
        #expect(snapshot.families(matching: "BaSk NeW iTc").map(\.name)
            == ["ITC New Baskerville"])
        #expect(snapshot.families(matching: "skerv new itc").map(\.name)
            == ["ITC New Baskerville"])
        #expect(snapshot.families(matching: "erville new itc").map(\.name)
            == ["ITC New Baskerville"])
        #expect(snapshot.families(matching: "baskerville bold").map(\.name)
            == ["ITC New Baskerville"])
        #expect(snapshot.families(matching: "bold baskerville").map(\.name)
            == ["ITC New Baskerville"])
        #expect(snapshot.families(matching: "ITCNewBaskerville-Bold").map(\.name)
            == ["ITC New Baskerville"])
        #expect(snapshot.families(matching: "itcnewbaskerville-bold").map(\.name)
            == ["ITC New Baskerville"])
        #expect(snapshot.families(matching: "newbask boldital").map(\.name)
            == ["ITC New Baskerville"])
        #expect(snapshot.families(matching: "refer 0.96").map(\.name)
            == ["Referential Mono 0.96"])
        #expect(snapshot.families(matching: "0.9 ReFeR").map(\.name)
            == ["Referential Mono 0.96"])
        #expect(snapshot.families(matching: "referential 96").map(\.name)
            == ["Referential Mono 0.96"])
        #expect(snapshot.families(matching: "REFERENTIAL MONO 0.96").map(\.name)
            == ["Referential Mono 0.96"])
        #expect(snapshot.families(matching: "0.").map(\.name)
            == ["Referential Mono 0.96"])
        #expect(snapshot.families(matching: "clash disp").map(\.name)
            == ["Clash Display"])
        #expect(snapshot.families(matching: "CAFÉ gro").map(\.name)
            == ["Café Grotesk"])
        #expect(snapshot.families(matching: "cAFé GRO").map(\.name)
            == ["Café Grotesk"])
        #expect(Set(snapshot.families(matching: "egul").map(\.name))
            == Set(["Café Grotesk", "Clash Display", "ITC New Baskerville",
                    "Referential Mono 0.96"]))
        #expect(snapshot.families(matching: "itc refer").isEmpty)
        #expect(snapshot.families(matching: "ervillebask").isEmpty)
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
        let expected = ["ITC New Baskerville"]

        #expect(snapshot.families(matching: "  ITC   itc   New\nBaskerville\t")
            .map(\.name) == expected)
        #expect(snapshot.families(matching: "ITC\u{00A0}New\r\nBaskerville")
            .map(\.name) == expected)
        #expect(snapshot.families(matching: "BASKERVILLE itc new baskerville")
            .map(\.name) == expected)
        #expect(snapshot.families(matching: "itcnewbaskerville-regular").map(\.name)
            == expected)
        #expect(snapshot.families(matching: "itcnew baskerville-regular").map(\.name)
            == expected)
        #expect(snapshot.families(matching: "").count == 4)
        #expect(snapshot.families(matching: "   \t\n ").count == 4)
        #expect(snapshot.families(matching: "baskerville missing").isEmpty)
        #expect(snapshot.families(matching: "erutxif").isEmpty)
        #expect(snapshot.families(matching: "itc new baskerville refer").isEmpty)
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

        let first = snapshot.families(matching: "itc bold", filter: filter).map(\.name)
        let second = snapshot.families(matching: "bold itc", filter: filter).map(\.name)
        #expect(first == ["ITC New Baskerville"])
        #expect(first == second)
    }
}
