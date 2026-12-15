import Foundation
import Testing
import UrFontsCore

@Suite("Scan policy")
struct ScanPolicyTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test("local roots sweep after thirty minutes")
    func localInterval() {
        let policy = ScanPolicy(localInterval: 30 * 60, cloudInterval: 6 * 60 * 60)
        let path = "/Users/test/Library/Fonts"
        #expect(!policy.isDue(
            path: path,
            kind: .watched,
            lastScanAt: now.addingTimeInterval(-29 * 60),
            now: now
        ))
        #expect(policy.isDue(
            path: path,
            kind: .watched,
            lastScanAt: now.addingTimeInterval(-31 * 60),
            now: now
        ))
    }

    @Test("cloud roots wait six hours")
    func cloudInterval() {
        let policy = ScanPolicy(localInterval: 30 * 60, cloudInterval: 6 * 60 * 60)
        let path = NSHomeDirectory() + "/Library/CloudStorage/ExampleProvider/fonts"
        #expect(!policy.isDue(
            path: path,
            kind: .watched,
            lastScanAt: now.addingTimeInterval(-5 * 60 * 60),
            now: now
        ))
        #expect(policy.isDue(
            path: path,
            kind: .watched,
            lastScanAt: now.addingTimeInterval(-7 * 60 * 60),
            now: now
        ))
    }

    @Test("never-scanned watched roots are due")
    func neverScanned() {
        let policy = ScanPolicy()
        #expect(policy.isDue(
            path: "/Users/test/Library/Fonts",
            kind: .watched,
            lastScanAt: nil,
            now: now
        ))
    }

    @Test("static and managed roots are never swept")
    func nonWatchedRoots() {
        let policy = ScanPolicy(localInterval: 0, cloudInterval: 0)
        #expect(!policy.isDue(
            path: "/Users/test/Fonts",
            kind: .staticFolder,
            lastScanAt: nil,
            now: now
        ))
        #expect(!policy.isDue(
            path: "/Users/test/Application Support/Ur Fonts/GoogleFonts/Fonts",
            kind: .managed,
            lastScanAt: nil,
            now: now
        ))
    }
}

@Suite("Library path")
struct LibraryPathTests {
    @Test("file provider roots are recognized")
    func cloudProviders() {
        let home = NSHomeDirectory()
        #expect(LibraryPath.isCloudProvider(home + "/Library/CloudStorage/ExampleProvider/fonts"))
        #expect(LibraryPath.isCloudProvider(home + "/Library/Mobile Documents/com~apple~CloudDocs/fonts"))
        #expect(LibraryPath.isCloudProvider("/Library/CloudStorage/ExampleDrive/fonts"))
        #expect(!LibraryPath.isCloudProvider(home + "/Library/Fonts"))
        #expect(!LibraryPath.isCloudProvider("/System/Library/Fonts"))
    }
}
