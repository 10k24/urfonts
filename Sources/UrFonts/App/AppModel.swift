import AppKit
import Foundation
import Observation
import OSLog
import SwiftUI
import UrFontsCore
import UrFontsUserData

enum BrowserViewMode: String, CaseIterable {
    case list
    case grid
}

/// Window appearance choice. `system` follows the macOS setting live; the
/// explicit modes pin every window, panel and menu of the app.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
}

/// `nil` selection would make the All Fonts row unselectable: SwiftUI reads a
/// nil tag as "no selection". A real enum gives every row an identity.
enum SidebarSelection: Hashable {
    case active
    case all
    case folder(String)
    case subfolder(String)
    case collection(String)
    case problems
    case googleFonts
}

enum FamilyActivation: Equatable {
    case none
    case partial
    case all
    case installed
    case missing
    case cloud

    var canToggle: Bool {
        switch self {
        case .installed, .missing, .cloud:
            return false
        case .none, .partial, .all:
            return true
        }
    }
}

/// Per-file state shown in the font sheet. Alternates are disabled; a duplicate
/// PostScript name owned by an installed font is a visible warning, not a block.
enum FaceActivationState: Equatable {
    case available
    case active
    case installed
    case missing
    case cloud
    case alternate(preferredPath: String)
    case variableAlternate(preferredPath: String)
    case systemConflict(ownerPath: String)

    var canActivate: Bool {
        switch self {
        case .available, .systemConflict, .variableAlternate:
            return true
        case .active, .installed, .missing, .cloud, .alternate:
            return false
        }
    }
}

struct FolderAddEntry: Identifiable, Sendable {
    let id = UUID()
    let url: URL
    let kind: FolderKind
}

/// A user add that overlaps the library or ignored list. The warning is shown
/// once, then the add proceeds if the user confirms.
struct PendingFolderAdd: Identifiable {
    let id = UUID()
    let entries: [FolderAddEntry]
    let warnings: [String]
}

@MainActor
@Observable
final class AppModel {
    var snapshot: CatalogSnapshot = .empty
    var folders: [LibraryFolder] = [] {
        didSet {
            rebuildVisible()
            rebuildFolderCounts()
            rebuildFolderTrees()
        }
    }
    var selection: SidebarSelection = .all {
        didSet {
            rebuildVisible()
            if selection == .problems {
                isLoadingProblems = true
                Task { await loadProblems() }
            }
        }
    }
    var query: String = "" {
        didSet { rebuildVisible() }
    }
    var filter = CatalogFilter() {
        didSet { rebuildVisible() }
    }
    var visibleFamilies: [CatalogFamily] = []
    /// Longest script sample across the visible families. Uniform rows must fit
    /// it even when the user's sample is shorter.
    private var visibleScriptSampleLength = 0
    var selectionFontCount = 0
    var visibleFontCount = 0
    var collections: [FontCollection] = []
    var collectionFontCounts: [String: Int] = [:]
    var folderFontCounts: [String: Int] = [:]
    var folderTreeRoots: [FolderNode] = []
    /// Canonical directories excluded from indexing. The sidebar keeps a row so
    /// the exclusion stays reversible.
    var ignoredPaths: [String] = [] {
        didSet { rebuildFolderTrees() }
    }
    var viewMode: BrowserViewMode = .list

    var showSystemFonts: Bool =
        UserDefaults.standard.object(forKey: AppModel.showSystemFontsKey) as? Bool ?? true {
        didSet {
            if !suppressSystemFontPersistence {
                UserDefaults.standard.set(showSystemFonts, forKey: AppModel.showSystemFontsKey)
            }
            rebuildVisible()
        }
    }

    private static let showSystemFontsKey = "urfonts.showSystemFonts"

    var appearanceMode: AppearanceMode =
        AppearanceMode(
            rawValue: UserDefaults.standard
                .string(forKey: AppModel.appearanceKey) ?? ""
        ) ?? .system {
        didSet {
            UserDefaults.standard.set(
                appearanceMode.rawValue,
                forKey: AppModel.appearanceKey
            )
            applyAppearance()
        }
    }

    private static let appearanceKey = "urfonts.appearance"

    /// `NSApp.appearance` is the only writer: one value covers the main window,
    /// the Settings window, sheets, open/save panels and menus. Per-window
    /// `preferredColorScheme` would leave panels following the system.
    func applyAppearance() {
        // Headless renders construct the model before any NSApplication exists.
        // `start()` applies the choice once the app is up.
        guard NSApp != nil else { return }
        switch appearanceMode {
        case .system:
            NSApp.appearance = nil
        case .light:
            NSApp.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Headless runs must not rewrite the user's saved preference.
    func setShowSystemFonts(_ value: Bool, persist: Bool) {
        suppressSystemFontPersistence = !persist
        showSystemFonts = value
        suppressSystemFontPersistence = false
    }
    var isLoading = true
    var status = ""
    var errorMessage: String?
    var pendingFolderAdd: PendingFolderAdd?
    var googleRefreshRequest = 0

    private static let log = Logger(
        subsystem: "com.10k24.urfonts",
        category: "library"
    )

    /// Raw errors go to the log. The UI gets only safe, mapped text.
    func report(_ error: Error, context: String = "library") {
        errorMessage = userMessage(for: error, context: context)
    }

    func userMessage(for error: Error, context: String = "library") -> String {
        Self.log.error(
            "\(context, privacy: .public): \(String(describing: error), privacy: .public)"
        )
        if let settings = error as? SettingsError,
           let text = settings.errorDescription {
            return text
        }
        return LibraryErrorText.message(for: error)
    }

    private func present(_ report: ScanReport) {
        status = report.summary
        if report.cloudErrors > 0 {
            errorMessage = CloudAccess.message
        }
    }
    var activeFaceIDs: Set<String> = []
    private var systemConflictByFamily: [String: String] = [:]
    var duplicateCount = 0
    var missingFileCount = 0
    var duplicates: [DuplicatePostScriptName] = []
    var problemFiles: [ProblemFile] = []
    var isLoadingProblems = false

    var problemCount: Int { duplicateCount + missingFileCount }
    var coverageIndexed = 0
    var coverageTotal = 0
    var isIndexingCoverage = false
    var samples: [SavedSample] = []
    var selectedSampleID: String? {
        didSet {
            guard !CommandLine.arguments.contains("--headless") else { return }
            if let selectedSampleID {
                UserDefaults.standard.set(
                    selectedSampleID,
                    forKey: AppModel.selectedSampleKey
                )
            } else {
                UserDefaults.standard.removeObject(
                    forKey: AppModel.selectedSampleKey
                )
            }
        }
    }
    private static let selectedSampleKey = "urfonts.selectedSampleID"

    var selectedSample: SavedSample? {
        guard let selectedSampleID else { return nil }
        return samples.first { $0.id == selectedSampleID }
    }

    var sampleIsDirty: Bool {
        guard let baseline = selectedSample else { return false }
        return baseline.text != sampleText
            || baseline.size != sampleSize
            || baseline.textColor != textColor.hexRGBA
            || baseline.backgroundColor != backgroundColor.hexRGBA
    }

    // Preview settings. Persisted later with the rest of the user data.
    var sampleText = "Hamburgerfontsiv"
    var sampleSize: Double = 42
    var textColor: Color = Color(nsColor: .labelColor)
    var backgroundColor: Color = Color(nsColor: .textBackgroundColor)

    /// Trial fonts sometimes carry a bare "." as their family name. When this
    /// is on, the snapshot falls back to the file name instead.
    var fallbackFileNames: Bool =
        UserDefaults.standard.object(forKey: AppModel.fallbackNamesKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(fallbackFileNames, forKey: AppModel.fallbackNamesKey)
            Task { await reload() }
        }
    }

    private static let fallbackNamesKey = "urfonts.fallbackFileNames"

    @ObservationIgnored private var database: LibraryDatabase?
    @ObservationIgnored private var collectionStore: CollectionStore?
    @ObservationIgnored private var scanner: LibraryScanner?
    @ObservationIgnored private var activationEngine: ActivationEngine?
    @ObservationIgnored private var coverageIndexer: CoverageIndexer?
    @ObservationIgnored private var coverageRangesByFace: [String: CoverageRanges]?
    @ObservationIgnored private var catalogRevision = 0
    @ObservationIgnored private var suppressSystemFontPersistence = false
    @ObservationIgnored private var visibleCache: VisibleResult?
    @ObservationIgnored private var collectionFaceIDsCache: [String: Set<String>] = [:]
    @ObservationIgnored private var collectionMembershipCache: [String: Set<String>]?
    @ObservationIgnored private var googleFacesCache: (
        revision: Int,
        byFolder: [String: [CatalogFace]],
        byPath: [String: [CatalogFace]]
    )?

    private struct VisibleKey: Equatable {
        let query: String
        let filter: CatalogFilter
        let selection: SidebarSelection
        let revision: Int
        let showSystemFonts: Bool
    }

    /// Rows and their face counts live together so the status text never has
    /// to walk the snapshot on a render.
    private struct VisibleResult {
        let key: VisibleKey
        let rows: [CatalogFamily]
        let selectionFonts: Int
        let visibleFonts: Int
        let scriptSampleLength: Int
    }

    /// The face set behind a sidebar selection. Family rows can include faces
    /// from outside a folder, so counts use paths and collection membership,
    /// never the sum of a family's faces.
    private enum VisibleScope {
        case all
        case active
        case path(String)
        case faces(Set<String>)
    }

    private func scopeFaceCount(
        _ scope: VisibleScope,
        familyIDs: Set<String>?
    ) -> Int {
        switch scope {
        case .all:
            guard let familyIDs else { return snapshot.faceCount }
            return snapshot.families.reduce(0) {
                $0 + (familyIDs.contains($1.id) ? $1.faceCount : 0)
            }
        case .active:
            return snapshot.faces.reduce(0) { count, face in
                guard activeFaceIDs.contains(face.id) else { return count }
                if let familyIDs, !familyIDs.contains(face.familyKey) {
                    return count
                }
                return count + 1
            }
        case .path(let path):
            return snapshot.faces.reduce(0) { count, face in
                guard LibraryPath.isInside(face.path, root: path) else { return count }
                if let familyIDs, !familyIDs.contains(face.familyKey) {
                    return count
                }
                return count + 1
            }
        case .faces(let ids):
            return snapshot.faces.reduce(0) { count, face in
                guard ids.contains(face.id) else { return count }
                if let familyIDs, !familyIDs.contains(face.familyKey) {
                    return count
                }
                return count + 1
            }
        }
    }
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var pendingChanges: [String: [String: WatchEvent]] = [:]
    @ObservationIgnored private var pendingCursorEventID: UInt64 = 0
    @ObservationIgnored private var appliedCursorEventID: UInt64 = 0
    @ObservationIgnored private var watchScope: String?
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private var sweepTask: Task<Void, Never>?
    @ObservationIgnored private var automaticTask: Task<Void, Never>?
    @ObservationIgnored private var collectionBackupTask: Task<Void, Never>?
    @ObservationIgnored private var focusObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var isForeground = false
    @ObservationIgnored private var isSessionActive = true
    @ObservationIgnored private var pendingInitialScan = false
    @ObservationIgnored private var pendingSweep = false
    @ObservationIgnored private var pendingReload = false
    @ObservationIgnored private var pendingGoogleSync = false
    @ObservationIgnored private let scanPolicy = ScanPolicy()
    @ObservationIgnored private var lastAttemptByRoot: [String: Date] = [:]
    @ObservationIgnored private var folderFamilyIDs: [String: Set<String>] = [:]
    @ObservationIgnored private let initialFolders: [URL]
    @ObservationIgnored private let databaseURL: URL?

    init() {
        var folders: [URL] = []
        var databasePath: String?
        var arguments = CommandLine.arguments.dropFirst().makeIterator()
        while let argument = arguments.next() {
            switch argument {
            case "--folder":
                if let value = arguments.next() {
                    folders.append(
                        URL(fileURLWithPath: LibraryPath.resolve(value))
                    )
                }
            case "--db":
                databasePath = arguments.next()
            default:
                break
            }
        }
        initialFolders = folders
        databaseURL = databasePath.map {
            URL(fileURLWithPath: LibraryPath.resolve($0))
        } ?? (try? LibraryLocation.defaultDatabaseURL())
        // Apply before the first window is shown so a pinned Light/Dark choice
        // does not flash the system appearance on launch.
        applyAppearance()
    }

    // MARK: - Lifecycle

    func start() async {
        applyAppearance()
        guard database == nil else { return }
        guard let databaseURL else {
            errorMessage = "No library database location."
            isLoading = false
            return
        }
        do {
            let database = try LibraryDatabase(url: databaseURL)
            self.database = database
            let store = try openCollectionStore(libraryURL: databaseURL)
            collectionStore = store
            startCollectionBackupTimer()
            scanner = LibraryScanner(database: database)
            activationEngine = ActivationEngine(database: database)
            coverageIndexer = CoverageIndexer(database: database)

            var seededDefaults = false
            if initialFolders.isEmpty,
               !CommandLine.arguments.contains("--headless"),
               try database.folders().isEmpty {
                for url in LibraryLocation.defaultFontFolders() {
                    await addFolder(url, kind: .watched)
                }
                seededDefaults = true
            }

            await reload()
            refreshActive()
            refreshCoverage()
            samples = try database.samples()
            restoreSelectedSample()
            folders = try database.folders()
            collections = try store.collections()
            rebuildCollectionCounts()
            isLoading = false

            let watchedRoots = folders
                .filter { $0.kind == .watched && !isIgnored($0.path) }
                .map(\.path)
            // Static folders have no FSEvents history. Any static folder means
            // the launch pass must still scan the library.
            let hasStaticFolders = folders.contains { $0.kind == .staticFolder }
            let scope = hasStaticFolders
                ? nil
                : FolderWatcher.scope(for: watchedRoots)
            let currentEventID = FolderWatcher.currentEventID
            let cursor = scope.flatMap { try? database.scanCursor(scope: $0) }
                .flatMap { $0.eventID > 0 && $0.eventID <= currentEventID ? $0 : nil }
            let watcherStarted = setupWatching(since: cursor?.eventID)
            appliedCursorEventID = cursor?.eventID ?? 0
            if cursor == nil || !watcherStarted {
                // Seed a checkpoint before the first full scan. Events after it
                // replay next launch; the scan itself is authoritative now.
                pendingCursorEventID = currentEventID
            }
            startFocusTracking()
            Task { await reconcileActivation() }
            pendingGoogleSync = true

            if !initialFolders.isEmpty {
                for folder in initialFolders {
                    await addFolder(folder)
                }
            } else if !seededDefaults,
                      !folders.isEmpty,
                      !CommandLine.arguments.contains("--no-rescan") {
                pendingInitialScan = !watcherStarted || cursor == nil
            }
            runAutomaticWork()
        } catch {
            report(error)
            isLoading = false
        }
    }

    private func openCollectionStore(libraryURL: URL) throws -> CollectionStore {
        let storeURL = libraryURL
            .deletingLastPathComponent()
            .appendingPathComponent(CollectionStore.databaseName)
        let store = try CollectionStore(path: storeURL)
        try store.migrateLegacyCollections(from: libraryURL)

        if let database, try database.legacyCollectionTablesExist() {
            let backupDirectory = libraryURL
                .deletingLastPathComponent()
                .appendingPathComponent("Backups", isDirectory: true)
            try FileManager.default.createDirectory(
                at: backupDirectory,
                withIntermediateDirectories: true
            )
            let backupURL = backupDirectory.appendingPathComponent(
                "library-before-collections-drop-\(UUID().uuidString).sqlite3"
            )
            try database.backup(to: backupURL)
            try database.dropLegacyCollectionTables()
        }
        do {
            try store.backupIfChanged()
        } catch {
            report(error, context: "collection backup")
        }
        return store
    }

    private func startCollectionBackupTimer() {
        guard !CommandLine.arguments.contains("--headless") else { return }
        collectionBackupTask?.cancel()
        collectionBackupTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: CollectionStore.automaticBackupInterval)
                guard !Task.isCancelled, let self else { return }
                do {
                    try self.collectionStore?.backupIfChanged()
                } catch {
                    self.report(error, context: "collection backup")
                }
            }
        }
    }

    func reload(changedFileIDs: Set<String> = []) async {
        guard let database else { return }
        let fallback = fallbackFileNames
        let previous = snapshot
        do {
            let snapshot = try await Task.detached(priority: .userInitiated) {
                if !changedFileIDs.isEmpty,
                   let patched = try database.snapshot(
                       updating: previous,
                       changedFileIDs: changedFileIDs,
                       fallbackFileNames: fallback
                   ) {
                    return patched
                }
                return try database.snapshot(fallbackFileNames: fallback)
            }.value
            self.snapshot = snapshot
            systemConflictByFamily = Self.systemConflictOwners(in: snapshot)
            let ignored = (try? database.ignoredPaths()) ?? []
            if ignoredPaths != ignored {
                ignoredPaths = ignored
            }
            folderFamilyIDs.removeAll(keepingCapacity: true)
            coverageRangesByFace = nil
            collectionMembershipCache = nil
            collectionFaceIDsCache.removeAll()
            catalogRevision &+= 1
            visibleCache = nil
            rebuildVisible()
            rebuildFolderCounts()
            rebuildFolderTrees()
            rebuildCollectionCounts()
            refreshCoverage()
            refreshProblemCounts()
            folders = (try? database.folders()) ?? folders
            if selection == .problems {
                await loadProblems()
            }
        } catch {
            report(error)
        }
    }

    // MARK: - Problems

    func refreshProblemCounts() {
        guard let database else { return }
        if let counts = try? database.problemCounts() {
            duplicateCount = counts.duplicates
            missingFileCount = counts.missing
        }
    }

    /// The row paths are loaded only when the page opens. Counts stay available
    /// for the sidebar badge.
    func loadProblems() async {
        guard let database else { return }
        isLoadingProblems = true
        let result = await Task.detached(priority: .userInitiated) {
            () -> ([DuplicatePostScriptName], [ProblemFile]) in
            let duplicates = (try? database.duplicatePostScriptNames()) ?? []
            let files = (try? database.problemFiles()) ?? []
            return (duplicates, files)
        }.value
        duplicates = result.0
        problemFiles = result.1
        isLoadingProblems = false
    }

    // MARK: - Coverage

    func refreshCoverage() {
        guard let database else { return }
        if let counts = try? database.coverageCounts() {
            coverageIndexed = counts.indexed
            coverageTotal = counts.total
        }
    }

    func indexCoverage() async {
        guard let coverageIndexer else { return }
        guard !isIndexingCoverage else { return }
        isIndexingCoverage = true
        do {
            _ = try await coverageIndexer.index { [weak self] progress in
                Task { @MainActor in
                    self?.coverageIndexed = progress.indexed
                    self?.coverageTotal = progress.total
                }
            }
            await reload()
        } catch {
            report(error)
        }
        refreshCoverage()
        isIndexingCoverage = false
    }

    // MARK: - Collections

    private func collectionFaceIDs(_ id: String) -> Set<String> {
        if let cached = collectionFaceIDsCache[id] { return cached }
        guard let collectionStore else { return [] }
        let ids = (try? collectionStore.faceKeys(in: id)) ?? []
        collectionFaceIDsCache[id] = ids
        return ids
    }

    private func collectionMembership() -> [String: Set<String>] {
        if let collectionMembershipCache { return collectionMembershipCache }
        let loaded = (try? collectionStore?.membership()) ?? [:]
        collectionMembershipCache = loaded
        return loaded
    }

    func isInCollection(_ family: CatalogFamily, _ collectionID: String) -> Bool {
        let membership = collectionMembership()
        return snapshot.faces(in: family).contains { face in
            membership[face.id]?.contains(collectionID) == true
        }
    }

    func rebuildFolderCounts() {
        guard !folders.isEmpty else {
            folderFontCounts = [:]
            return
        }
        var fontsByFolder: [String: Int] = [:]
        for face in snapshot.faces {
            for folder in folders
            where LibraryPath.isInside(face.path, root: folder.path) {
                fontsByFolder[folder.id, default: 0] += 1
            }
        }
        folderFontCounts = fontsByFolder
    }

    func rebuildFolderTrees() {
        final class Builder {
            let name: String
            let path: String
            var children: [String: Builder] = [:]
            var fonts = 0
            var ignored = false

            init(name: String, path: String) {
                self.name = name
                self.path = path
            }
        }

        func convert(
            _ builder: Builder,
            folderID: String?,
            watched: Bool
        ) -> FolderNode {
            let children = builder.children.values
                .sorted {
                    $0.name.localizedStandardCompare($1.name) == .orderedAscending
                }
                .map { convert($0, folderID: nil, watched: false) }
            return FolderNode(
                id: builder.path,
                name: builder.name,
                fontCount: builder.fonts,
                children: children.isEmpty ? nil : children,
                folderID: folderID,
                isWatched: watched,
                isIgnored: builder.ignored
            )
        }

        /// Walks an ignored path, creating the intermediate rows so the
        /// exclusion stays visible and can be undone.
        func markIgnored(_ ignoredPath: String, from root: Builder) {
            var node = root
            var path = root.path.hasSuffix("/") ? root.path : root.path + "/"
            guard ignoredPath.hasPrefix(path) else { return }
            for component in ignoredPath.dropFirst(path.count).split(separator: "/") {
                path += String(component) + "/"
                let key = String(component)
                let child = node.children[key] ?? Builder(name: key, path: path)
                node.children[key] = child
                node = child
            }
            node.ignored = true
        }

        var roots: [FolderNode] = []
        for folder in displayFolders {
            let root = Builder(
                name: folderTitles[folder.id] ?? folder.name,
                path: folder.path
            )
            let prefix = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
            for face in snapshot.faces where face.path.hasPrefix(prefix) {
                root.fonts += 1
                let components = face.path
                    .dropFirst(prefix.count)
                    .split(separator: "/")
                    .dropLast()
                var node = root
                var path = prefix
                for component in components {
                    path += String(component) + "/"
                    let key = String(component)
                    let child = node.children[key]
                        ?? Builder(name: key, path: path)
                    node.children[key] = child
                    child.fonts += 1
                    node = child
                }
            }
            if ignoredPaths.contains(where: {
                folder.path == $0 || folder.path.hasPrefix($0 + "/")
            }) {
                root.ignored = true
            }
            for ignoredPath in ignoredPaths {
                if ignoredPath == folder.path {
                    root.ignored = true
                } else {
                    markIgnored(ignoredPath, from: root)
                }
            }
            roots.append(convert(
                root,
                folderID: folder.id,
                watched: folder.kind == .watched
            ))
        }
        folderTreeRoots = roots
    }

    func rebuildCollectionCounts() {
        collectionFontCounts = Dictionary(
            uniqueKeysWithValues: collections.map { ($0.id, $0.faceCount) }
        )
    }

    func refreshCollections() {
        guard collectionStore != nil else { return }
        collections = (try? collectionStore?.collections()) ?? []
        collectionFaceIDsCache.removeAll()
        collectionMembershipCache = nil
        rebuildCollectionCounts()
    }

    @discardableResult
    func createCollection(named name: String, family: CatalogFamily? = nil) -> String? {
        guard let collectionStore else { return nil }
        do {
            let id = try collectionStore.createCollection(name: name)
            if let family {
                try collectionStore.addEntries(
                    collectionEntries(for: family),
                    to: id
                )
            }
            refreshCollections()
            return id
        } catch {
            report(error)
            return nil
        }
    }

    func renameCollection(_ collection: FontCollection, to name: String) {
        guard let collectionStore else { return }
        do {
            try collectionStore.renameCollection(id: collection.id, name: name)
            refreshCollections()
        } catch {
            report(error)
        }
    }

    func deleteCollection(_ collection: FontCollection) {
        guard let collectionStore else { return }
        do {
            try collectionStore.deleteCollection(id: collection.id)
            if selection == .collection(collection.id) {
                selection = .all
            }
            refreshCollections()
        } catch {
            report(error)
        }
    }

    func toggleCollection(_ collectionID: String, family: CatalogFamily) {
        guard let collectionStore else { return }
        let entries = collectionEntries(for: family)
        let faceKeys = Set(entries.map(\.faceKey))
        do {
            if isInCollection(family, collectionID) {
                try collectionStore.removeEntries(faceKeys, from: collectionID)
            } else {
                try collectionStore.addEntries(entries, to: collectionID)
            }
            refreshCollection(collectionID)
        } catch {
            report(error)
        }
    }

    private func collectionEntries(for family: CatalogFamily) -> [CollectionEntry] {
        snapshot.faces(in: family).map { face in
            CollectionEntry(
                faceKey: face.id,
                postscriptName: face.postscriptName,
                familyName: family.name,
                styleName: face.style
            )
        }
    }

    /// Activates or deactivates every face stored in a collection. Installed
    /// faces are skipped by the engine.
    func setCollectionActive(_ collection: FontCollection, active: Bool) async {
        guard let activationEngine else { return }
        let ids = collectionFaceIDs(collection.id)
        let candidates = snapshot.faces.filter { face in
            guard ids.contains(face.id) else { return false }
            return active ? face.fileStatus == "ok" : true
        }
        let faces = active
            ? candidates
            : candidates.filter { activeFaceIDs.contains($0.id) }
        guard !faces.isEmpty else {
            status = active
                ? "No fonts in: \(collection.name)"
                : "No active fonts in: \(collection.name)"
            return
        }
        let targets = faces.map {
            ActivationTarget(
                faceID: $0.id,
                path: $0.path,
                postscriptName: $0.postscriptName
            )
        }
        status = "\(active ? "Activating" : "Deactivating") \(collection.name)…"
        let outcome = active
            ? await activationEngine.activate(targets, scope: .user, source: "manual")
            : await activationEngine.deactivate(targets)
        refreshActive()
        status = outcome.summary.isEmpty ? "No change" : outcome.summary
    }

    private func refreshCollection(_ collectionID: String) {
        collectionMembershipCache = nil
        collectionFaceIDsCache.removeValue(forKey: collectionID)
        collections = (try? collectionStore?.collections()) ?? collections
        rebuildCollectionCounts()
        visibleCache = nil
        rebuildVisible()
    }

    // MARK: - Google Fonts

    var displayFolders: [LibraryFolder] {
        folders.filter { $0.kind != .managed }
    }

    func googleFontsRoot() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let root = base
            .appendingPathComponent("Ur Fonts", isDirectory: true)
            .appendingPathComponent("GoogleFonts", isDirectory: true)
            .appendingPathComponent("Fonts", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func googleFontCatalog(forceRefresh: Bool = false) async throws -> [GoogleFontFamily] {
        try await GoogleFontsService.shared.catalog(forceRefresh: forceRefresh)
    }

    /// Indexes downloads made outside the app (for example by the CLI) and
    /// keeps the managed folder in the library across launches.
    func syncGoogleFonts() async {
        guard isForeground || CommandLine.arguments.contains("--headless") else {
            pendingGoogleSync = true
            return
        }
        guard let scanner,
              let root = try? googleFontsRoot(),
              let contents = try? FileManager.default.contentsOfDirectory(atPath: root.path),
              !contents.isEmpty else {
            return
        }
        do {
            let report = try await scanner.scan(
                folder: root,
                kind: .managed
            )
            if report.hasChanges {
                await reload(changedFileIDs: report.changedFileIDs)
            }
        } catch is CancellationError {
            pendingGoogleSync = true
        } catch {
            report(error)
        }
    }

    // MARK: - Google Fonts activation

    /// Faces downloaded under the managed Google folder, keyed by family folder
    /// and by exact local path. Rebuilt when the catalog snapshot reloads.
    private func googleFaceCache() -> (
        byFolder: [String: [CatalogFace]],
        byPath: [String: [CatalogFace]]
    ) {
        if let cache = googleFacesCache, cache.revision == catalogRevision {
            return (cache.byFolder, cache.byPath)
        }
        var byFolder: [String: [CatalogFace]] = [:]
        var byPath: [String: [CatalogFace]] = [:]
        if let root = try? googleFontsRoot() {
            let rootPath = LibraryPath.resolve(root.path)
            for face in snapshot.faces
            where LibraryPath.isInside(face.path, root: rootPath) {
                let relative = face.path.dropFirst(rootPath.count + 1)
                guard let folder = relative.split(separator: "/").first else {
                    continue
                }
                byFolder[String(folder), default: []].append(face)
                byPath[face.path, default: []].append(face)
            }
        }
        googleFacesCache = (catalogRevision, byFolder, byPath)
        return (byFolder, byPath)
    }

    private func googleLocalURL(_ family: GoogleFontFamily, _ file: GoogleFontFile) throws -> URL {
        let root = try googleFontsRoot()
        return root
            .appendingPathComponent(GoogleFontFamily.folderName(for: family), isDirectory: true)
            .appendingPathComponent(file.filename)
    }

    func googleAllFilesDownloaded(_ family: GoogleFontFamily) -> Bool {
        family.files.allSatisfy { file in
            guard let url = try? googleLocalURL(family, file) else { return false }
            return FileManager.default.fileExists(atPath: url.path)
        }
    }

    func googleFace(family: GoogleFontFamily, file: GoogleFontFile) -> CatalogFace? {
        guard let url = try? googleLocalURL(family, file) else { return nil }
        return googleFaceCache().byPath[LibraryPath.resolve(url.path)]?.first
    }

    func googleFileActivation(
        family: GoogleFontFamily,
        file: GoogleFontFile
    ) -> FaceActivationState? {
        guard let url = try? googleLocalURL(family, file),
              FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let faces = googleFaceCache().byPath[LibraryPath.resolve(url.path)] ?? []
        guard !faces.isEmpty else { return nil }
        switch activationState(for: faces) {
        case .all:
            return .active
        case .installed:
            return .installed
        case .missing:
            return .missing
        case .cloud:
            return .cloud
        case .none, .partial:
            return .available
        }
    }

    func googleFamilyActivation(_ family: GoogleFontFamily) -> FamilyActivation {
        let folder = GoogleFontFamily.folderName(for: family)
        let faces = googleFaceCache().byFolder[folder] ?? []
        return activationState(for: faces)
    }

    func googleFamilyPreviewFace(_ family: GoogleFontFamily) -> CatalogFace? {
        let folder = GoogleFontFamily.folderName(for: family)
        let faces = googleFaceCache().byFolder[folder] ?? []
        return faces.first { !$0.isItalic } ?? faces.first
    }

    func googlePreviewURL(
        family: GoogleFontFamily,
        text: String,
        style: GoogleFontStyle? = nil
    ) async -> URL? {
        // The subset must include the truncation periods; otherwise a clipped
        // grid tile shows three .notdef boxes.
        await GoogleFontPreviewService.shared.previewURL(
            familyName: family.name,
            text: text + " .",
            style: style
        )
    }

    private func activationState(for faces: [CatalogFace]) -> FamilyActivation {
        let present = faces.filter { $0.fileStatus == "ok" }
        guard !present.isEmpty else {
            return faces.contains { $0.fileStatus == "cloud" } ? .cloud : .missing
        }
        let activatable = present.filter { !ActivationEngine.isInstalledPath($0.path) }
        guard !activatable.isEmpty else { return .installed }

        let active = activatable.reduce(0) {
            $0 + (activeFaceIDs.contains($1.id) ? 1 : 0)
        }
        if active == 0 {
            return .none
        }
        return active == activatable.count ? .all : .partial
    }

    private func toggle(faces: [CatalogFace], label: String) async {
        guard let activationEngine else { return }
        let present = faces.filter { $0.fileStatus == "ok" }
        guard !present.isEmpty else {
            status = "No readable files in \(label)"
            return
        }
        let activatable = present.filter { !ActivationEngine.isInstalledPath($0.path) }
        guard !activatable.isEmpty else {
            status = "\(label) is installed"
            return
        }

        let state = activationState(for: faces)
        let targetsFaces: [CatalogFace]
        switch state {
        case .all:
            targetsFaces = activatable.filter { activeFaceIDs.contains($0.id) }
        case .none, .partial:
            targetsFaces = activatable.filter {
                faceActivationState($0).canActivate
            }
        case .installed, .missing, .cloud:
            return
        }
        guard !targetsFaces.isEmpty else {
            status = "No activatable files in \(label)"
            return
        }
        let targets = targetsFaces.map {
            ActivationTarget(
                faceID: $0.id,
                path: $0.path,
                postscriptName: $0.postscriptName
            )
        }
        status = state == .all
            ? "Deactivating: \(label)…"
            : "Activating: \(label)…"
        let outcome = state == .all
            ? await activationEngine.deactivate(targets)
            : await activationEngine.activate(targets, scope: .user, source: "manual")
        refreshActive()
        status = outcome.summary.isEmpty ? "No change" : outcome.summary
    }

    private func scanGoogleFiles(_ urls: [URL]) async throws {
        guard let scanner else { return }
        let root = try googleFontsRoot()
        let report = try await scanner.scan(
            changes: urls.map(\.path),
            folder: root,
            kind: .managed
        )
        status = "Indexed \(report.faces) Google fonts"
        await reload()
    }

    private func downloadGoogleFiles(
        _ family: GoogleFontFamily,
        files: [GoogleFontFile],
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws {
        let root = try googleFontsRoot()
        let directory = root.appendingPathComponent(
            GoogleFontFamily.folderName(for: family),
            isDirectory: true
        )
        _ = try await GoogleFontsService.shared.download(
            family,
            files: files,
            to: directory,
            progress: progress
        )
    }

    func toggleGoogleFile(
        _ family: GoogleFontFamily,
        file: GoogleFontFile,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws {
        let local = try googleLocalURL(family, file)
        var needsScan = false
        if !FileManager.default.fileExists(atPath: local.path) {
            try await downloadGoogleFiles(family, files: [file], progress: progress)
            needsScan = true
        }
        let localPath = LibraryPath.resolve(local.path)
        if googleFaceCache().byPath[localPath] == nil {
            needsScan = true
        }
        if needsScan {
            try await scanGoogleFiles([local])
        }
        let faces = googleFaceCache().byPath[localPath] ?? []
        guard !faces.isEmpty else { throw GoogleFontsError.notIndexed }
        await toggle(faces: faces, label: file.filename)
    }

    func toggleGoogleFamily(
        _ family: GoogleFontFamily,
        progress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws {
        let missing = family.files.filter { file in
            guard let url = try? googleLocalURL(family, file) else { return true }
            return !FileManager.default.fileExists(atPath: url.path)
        }
        if !missing.isEmpty {
            try await downloadGoogleFiles(family, files: missing, progress: progress)
        }
        let folder = GoogleFontFamily.folderName(for: family)
        var needsScan = !missing.isEmpty
        let localPaths = family.files.compactMap { try? googleLocalURL(family, $0) }
        let currentFaces = googleFaceCache().byFolder[folder] ?? []
        if currentFaces.count < localPaths.count {
            needsScan = true
        }
        if needsScan {
            try await scanGoogleFiles(localPaths)
        }
        let faces = googleFaceCache().byFolder[folder] ?? []
        guard !faces.isEmpty else { throw GoogleFontsError.notIndexed }
        await toggle(faces: faces, label: family.name)
    }

    // MARK: - Settings export

    private enum SettingsError: LocalizedError {
        case unsupportedVersion(Int)

        var errorDescription: String? {
            switch self {
            case .unsupportedVersion(let version):
                "This settings file is version \(version); this build understands up to \(LibraryConfiguration.currentVersion)."
            }
        }
    }

    func configuration() -> LibraryConfiguration {
        let folderConfigs = displayFolders.map {
            LibraryConfiguration.Folder(
                path: $0.path,
                kind: $0.kind.rawValue,
                label: $0.displayName
            )
        }
        let collectionConfigs = collections.map { collection in
            let entries = (try? collectionStore?.entries(in: collection.id)) ?? []
            let fonts = entries
                .map(\.postscriptName)
                .filter { !$0.isEmpty }
                .sorted()
            return LibraryConfiguration.Collection(
                name: collection.name,
                sort: collection.sort,
                fonts: fonts
            )
        }
        let sampleConfigs = samples.map {
            LibraryConfiguration.Sample(
                name: $0.name,
                text: $0.text,
                size: $0.size,
                textColor: $0.textColor,
                backgroundColor: $0.backgroundColor,
                alignment: $0.alignment
            )
        }
        let preview = LibraryConfiguration.Preview(
            text: sampleText,
            size: sampleSize,
            textColor: textColor.hexRGBA,
            backgroundColor: backgroundColor.hexRGBA,
            showSystemFonts: showSystemFonts,
            fallbackFileNames: fallbackFileNames
        )
        return LibraryConfiguration(
            exportedAt: ISO8601DateFormatter().string(from: Date()),
            folders: folderConfigs,
            collections: collectionConfigs,
            samples: sampleConfigs,
            preview: preview,
            ignoredPaths: ignoredPaths
        )
    }

    func exportSettings(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(configuration())
        try data.write(to: url, options: .atomic)
        status = "Exported settings"
    }

    func importSettings(from url: URL) async throws {
        guard let database else { return }
        let data = try Data(contentsOf: url)
        let config = try JSONDecoder().decode(LibraryConfiguration.self, from: data)
        guard config.version <= LibraryConfiguration.currentVersion else {
            throw SettingsError.unsupportedVersion(config.version)
        }

        sampleText = config.preview.text
        sampleSize = config.preview.size
        textColor = Color(hex: config.preview.textColor) ?? .primary
        backgroundColor = Color(hex: config.preview.backgroundColor)
            ?? Color(nsColor: .textBackgroundColor)
        showSystemFonts = config.preview.showSystemFonts
        fallbackFileNames = config.preview.fallbackFileNames

        for folder in config.folders {
            let kind = FolderKind(rawValue: folder.kind) ?? .staticFolder
            await addFolder(URL(fileURLWithPath: folder.path), kind: kind)
            if let label = folder.label, !label.isEmpty {
                let canonical = LibraryPath.resolve(folder.path)
                if let stored = folders.first(where: { $0.path == canonical }) {
                    try? database.setDisplayName(folderID: stored.id, name: label)
                }
            }
        }
        folders = (try? database.folders()) ?? folders
        await reload()

        var orderedFolderIDs: [String] = []
        for item in config.folders {
            let path = LibraryPath.resolve(item.path)
            if let folder = folders.first(where: { $0.path == path }) {
                orderedFolderIDs.append(folder.id)
            }
        }
        for folder in folders where !orderedFolderIDs.contains(folder.id) {
            orderedFolderIDs.append(folder.id)
        }
        try database.setFolderOrder(orderedFolderIDs)
        folders = (try? database.folders()) ?? folders

        for path in config.ignoredPaths ?? [] {
            let canonical = LibraryPath.resolve(path)
            try database.ignorePath(canonical)
            try database.deleteFiles(under: canonical)
        }
        ignoredPaths = (try? database.ignoredPaths()) ?? ignoredPaths
        await reload()

        for item in config.collections {
            guard let collectionStore else { continue }
            let collectionID: String
            if let existing = collections.first(where: { $0.name == item.name }) {
                collectionID = existing.id
            } else {
                collectionID = try collectionStore.createCollection(name: item.name)
            }
            let names = Set(item.fonts.map { $0.lowercased() })
            var entries: [CollectionEntry] = []
            var matched = Set<String>()
            for face in snapshot.faces where names.contains(face.postscriptName.lowercased()) {
                matched.insert(face.postscriptName.lowercased())
                entries.append(CollectionEntry(
                    faceKey: face.id,
                    postscriptName: face.postscriptName,
                    familyName: face.family,
                    styleName: face.style
                ))
            }
            for name in names where !matched.contains(name) {
                entries.append(CollectionEntry(
                    faceKey: "missing:\(name)",
                    postscriptName: name,
                    familyName: "",
                    styleName: ""
                ))
            }
            try collectionStore.addEntries(entries, to: collectionID)
        }
        refreshCollections()

        for sample in config.samples
        where !samples.contains(where: { $0.name == sample.name }) {
            try database.upsertSample(SavedSample(
                id: UUID().uuidString,
                name: sample.name,
                text: sample.text,
                size: sample.size,
                textColor: sample.textColor,
                backgroundColor: sample.backgroundColor,
                alignment: sample.alignment,
                sort: samples.count,
                createdAt: Date().timeIntervalSince1970
            ))
        }
        samples = (try? database.samples()) ?? samples
        status = "Imported settings"
    }

    // MARK: - Saved samples

    private func restoreSelectedSample() {
        let stored = UserDefaults.standard.string(
            forKey: AppModel.selectedSampleKey
        )
        guard let stored,
              let sample = samples.first(where: { $0.id == stored }) else {
            if selectedSampleID != nil {
                selectedSampleID = nil
            }
            return
        }
        applySample(sample)
    }

    func applySample(_ sample: SavedSample) {
        sampleText = sample.text
        sampleSize = sample.size
        textColor = Color(hex: sample.textColor) ?? .primary
        backgroundColor = Color(hex: sample.backgroundColor)
            ?? Color(nsColor: .textBackgroundColor)
        selectedSampleID = sample.id
    }

    func saveCurrentSample(named name: String, asNew: Bool = false) {
        guard let database else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = asNew ? nil : selectedSampleID.flatMap { id in
            samples.first { $0.id == id }
        }
        let id = existing?.id ?? UUID().uuidString
        let record = SavedSample(
            id: id,
            name: trimmed.isEmpty
                ? (existing?.name ?? "Sample \(samples.count + 1)")
                : trimmed,
            text: sampleText,
            size: sampleSize,
            textColor: textColor.hexRGBA,
            backgroundColor: backgroundColor.hexRGBA,
            alignment: existing?.alignment ?? "left",
            sort: existing?.sort ?? samples.count,
            createdAt: existing?.createdAt ?? Date().timeIntervalSince1970
        )
        do {
            try database.upsertSample(record)
            samples = try database.samples()
            selectedSampleID = id
        } catch {
            report(error)
        }
    }

    func deleteSelectedSample() {
        guard let database, let id = selectedSampleID else { return }
        do {
            try database.deleteSample(id: id)
            samples = try database.samples()
            selectedSampleID = nil
        } catch {
            report(error)
        }
    }

    /// Coverage ranges are loaded on first use; they are not part of the
    /// snapshot, and the cache is dropped whenever coverage or the library
    /// changes.
    private func characterCoverage() -> [String: CoverageRanges] {
        if let coverageRangesByFace { return coverageRangesByFace }
        guard let database else { return [:] }
        let loaded = (try? database.coverageRanges()) ?? [:]
        coverageRangesByFace = loaded
        return loaded
    }

    /// Long presets need a third line. Row height stays uniform across the list;
    /// only a sample change alters it.
    /// Lines a preset is allowed to use. Independent of the row height: a
    /// large short sample must not silently become a four-line row.
    var previewLineBudget: Int {
        effectivePreviewTextLength > 48 ? 4 : 2
    }

    var previewMaxLines: Int { previewLineBudget }

    /// Longest preview text any visible row can draw. Rows are uniform, so a
    /// short user sample must not set the height for a family that selects a
    /// longer script sample.
    private var effectivePreviewTextLength: Int {
        max(sampleText.count, visibleScriptSampleLength)
    }

    /// Uniform row height for the current sample and available preview width.
    ///
    /// The line count is estimated from the longest text a visible row can draw,
    /// so script samples do not clip when the user's sample is shorter. A
    /// single-line preview does not carry a second line's padding when the
    /// slider grows. Multi-line previews keep their breathing room. Quantized to
    /// 8 pt so dragging the slider does not relayout on every tick.
    func previewRowHeight(previewWidth: CGFloat) -> CGFloat {
        let textLength = effectivePreviewTextLength
        let base: CGFloat
        if textLength > 48 {
            base = 224
        } else if textLength > 28 {
            base = 176
        } else {
            base = 128
        }

        let size = max(1, CGFloat(sampleSize))
        // Average advance is about 0.65 em for the mixed-case samples. Wider
        // display faces wrap earlier; that is a safe overestimate for padding.
        let charactersPerLine = max(1, Int(previewWidth / (size * 0.65)))
        let estimatedLines = min(
            previewLineBudget,
            max(1, Int(ceil(Double(textLength) / Double(charactersPerLine))))
        )
        let lineHeight = size * 1.3
        let padding: CGFloat = estimatedLines > 1 ? 12 : 8
        let needed = CGFloat(estimatedLines) * lineHeight + padding
        let step: CGFloat = 8
        let quantized = (needed / step).rounded(.up) * step
        return max(base, quantized)
    }

    // MARK: - Activation

    func refreshActive() {
        guard let database else { return }
        let updated = (try? database.activeFaceIDs()) ?? []
        guard updated != activeFaceIDs else { return }
        activeFaceIDs = updated
        visibleCache = nil
        if selection == .active {
            rebuildVisible()
        }
    }

    func reconcileActivation() async {
        guard let activationEngine else { return }
        _ = await activationEngine.reconcile()
        refreshActive()
    }

    func familyActivation(_ family: CatalogFamily) -> FamilyActivation {
        let faces = Array(snapshot.faces(in: family))
        let preferredIDs = Set(family.preferredFaceIDs)
        let preferred = faces.filter { preferredIDs.contains($0.id) }
        let present = preferred.filter { $0.fileStatus == "ok" }
        guard !present.isEmpty else {
            return preferred.contains { $0.fileStatus == "cloud" } ? .cloud : .missing
        }
        let activatable = present.filter { !ActivationEngine.isInstalledPath($0.path) }
        guard !activatable.isEmpty else { return .installed }

        // A variable alternate stands in for the family's static styles.
        if faces.contains(where: { $0.isVariable && activeFaceIDs.contains($0.id) }) {
            return .all
        }

        let active = activatable.reduce(0) { count, face in
            count + (activeFaceIDs.contains(face.id) ? 1 : 0)
        }
        if active == 0 {
            return .none
        }
        return active == activatable.count ? .all : .partial
    }

    /// Installed font that owns a preferred style's PostScript name. Cached when
    /// the snapshot loads: rows read this during scroll, so it must not walk the
    /// family again.
    func systemConflictOwner(for family: CatalogFamily) -> String? {
        systemConflictByFamily[family.id]
    }

    private static func systemConflictOwners(
        in snapshot: CatalogSnapshot
    ) -> [String: String] {
        var owners: [String: String] = [:]
        for family in snapshot.families {
            let preferred = Set(family.preferredFaceIDs)
            for face in snapshot.faces(in: family) where preferred.contains(face.id) {
                guard !ActivationEngine.isInstalledPath(face.path) else { continue }
                if let owner = snapshot.installedPostScriptOwners[
                    face.postscriptName.lowercased()
                ] {
                    owners[family.id] = owner
                    break
                }
            }
        }
        return owners
    }

    func faceActivationState(_ face: CatalogFace) -> FaceActivationState {
        if face.fileStatus == "cloud" {
            return .cloud
        }
        guard face.fileStatus == "ok" else { return .missing }
        if ActivationEngine.isInstalledPath(face.path) {
            return .installed
        }
        if activeFaceIDs.contains(face.id) {
            return .active
        }
        if let family = snapshot.family(id: face.familyKey),
           !family.preferredFaceIDs.contains(face.id),
           let preferred = snapshot.faces(in: family).first(where: {
               family.preferredFaceIDs.contains($0.id)
                   && $0.styleKey == face.styleKey
           }) {
            if face.isVariable {
                return .variableAlternate(preferredPath: preferred.path)
            }
            return .alternate(preferredPath: preferred.path)
        }
        if let owner = snapshot.installedPostScriptOwners[
            face.postscriptName.lowercased()
        ] {
            return .systemConflict(ownerPath: owner)
        }
        return .available
    }

    func toggle(face: CatalogFace) async {
        guard let activationEngine else { return }
        let state = faceActivationState(face)
        switch state {
        case .installed:
            return
        case .missing:
            status = "\((face.path as NSString).lastPathComponent) is missing"
            return
        case .cloud:
            status = "\((face.path as NSString).lastPathComponent) is not downloaded from cloud"
            return
        case .alternate(let preferredPath):
            status = "Alternate file; use \((preferredPath as NSString).lastPathComponent)"
            return
        case .systemConflict, .variableAlternate:
            break
        case .available, .active:
            break
        }
        let target = ActivationTarget(
            faceID: face.id,
            path: face.path,
            postscriptName: face.postscriptName
        )
        let activating = state.canActivate
        var deactivated = 0
        if activating, case .variableAlternate = state,
           let family = snapshot.family(id: face.familyKey) {
            let activeFamilyFaces = snapshot.faces(in: family).filter {
                $0.id != face.id && activeFaceIDs.contains($0.id)
            }
            if !activeFamilyFaces.isEmpty {
                let deactivation = await activationEngine.deactivate(
                    activeFamilyFaces.map {
                        ActivationTarget(
                            faceID: $0.id,
                            path: $0.path,
                            postscriptName: $0.postscriptName
                        )
                    }
                )
                deactivated = deactivation.deactivated
                guard deactivation.failures.isEmpty else {
                    refreshActive()
                    status = deactivation.summary
                    return
                }
                refreshActive()
            }
        }
        status = activating
            ? "Activating: \(face.style)…"
            : "Deactivating: \(face.style)…"
        let outcome = activating
            ? await activationEngine.activate([target], scope: .user, source: "manual")
            : await activationEngine.deactivate([target])
        refreshActive()
        if deactivated > 0, outcome.failures.isEmpty {
            status = "Activated variable font; deactivated \(deactivated) static "
                + "\(deactivated == 1 ? "style" : "styles")"
        } else {
            status = outcome.summary.isEmpty ? "No change" : outcome.summary
        }
    }

    func revealInFinder(_ face: CatalogFace) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: face.path)])
    }

    func toggle(_ family: CatalogFamily) async {
        guard let activationEngine else { return }
        let faces = Array(snapshot.faces(in: family))
        let preferredIDs = Set(family.preferredFaceIDs)
        let preferred = faces.filter { preferredIDs.contains($0.id) }
        let present = preferred.filter { $0.fileStatus == "ok" }
        guard !present.isEmpty else {
            status = "No readable files in \(family.name)"
            return
        }
        let activatable = present.filter { !ActivationEngine.isInstalledPath($0.path) }
        guard !activatable.isEmpty else {
            status = "\(family.name) is installed"
            return
        }

        let state = familyActivation(family)

        // An alternate file can hold the style's PostScript name from an older
        // per-file toggle. Clear those before activating the preferred files.
        if state != .all {
            let activeAlternates = faces.filter {
                !preferredIDs.contains($0.id) && activeFaceIDs.contains($0.id)
            }
            if !activeAlternates.isEmpty {
                _ = await activationEngine.deactivate(activeAlternates.map {
                    ActivationTarget(
                        faceID: $0.id,
                        path: $0.path,
                        postscriptName: $0.postscriptName
                    )
                })
                refreshActive()
            }
        }

        let targetsFaces: [CatalogFace]
        switch state {
        case .all:
            targetsFaces = faces.filter { activeFaceIDs.contains($0.id) }
        case .none, .partial:
            targetsFaces = activatable.filter {
                faceActivationState($0).canActivate
            }
        case .installed, .missing, .cloud:
            return
        }
        guard !targetsFaces.isEmpty else {
            status = "No activatable files in \(family.name)"
            return
        }
        let targets = targetsFaces.map {
            ActivationTarget(
                faceID: $0.id,
                path: $0.path,
                postscriptName: $0.postscriptName
            )
        }
        status = state == .all
            ? "Deactivating: \(family.name)…"
            : "Activating: \(family.name)…"
        let outcome = state == .all
            ? await activationEngine.deactivate(targets)
            : await activationEngine.activate(targets, scope: .user, source: "manual")
        refreshActive()
        status = outcome.summary.isEmpty ? "No change" : outcome.summary
    }

    /// Adds or rescans a folder. Overlap warnings live in
    /// `requestAddFolders`; this is the low-level path used by scans, seeding,
    /// settings import and confirmed adds.
    func addFolder(_ url: URL, kind: FolderKind = .staticFolder) async {
        guard let database, let scanner else { return }
        let resolved = URL(fileURLWithPath: LibraryPath.resolve(url.path))
        status = "Scanning: \(resolved.lastPathComponent)…"
        do {
            let report = try await scanner.scan(folder: resolved, kind: kind)
            present(report)
            if report.hasChanges {
                await reload(changedFileIDs: report.changedFileIDs)
            }
            folders = try database.folders()
            setupWatching()
            await reconcileActivation()
        } catch {
            report(error)
        }
    }

    // MARK: - User folder adds

    func requestAddFolder(_ url: URL, kind: FolderKind) {
        requestAddFolders([FolderAddEntry(url: url, kind: kind)])
    }

    func requestAddFolders(_ entries: [FolderAddEntry]) {
        var seen = Set<String>()
        let resolved = entries.compactMap { entry -> FolderAddEntry? in
            let path = LibraryPath.resolve(entry.url.path)
            guard !path.isEmpty, seen.insert(path).inserted else { return nil }
            return FolderAddEntry(
                url: URL(fileURLWithPath: path),
                kind: entry.kind
            )
        }
        guard !resolved.isEmpty else { return }
        var seenWarnings = Set<String>()
        let warnings = resolved
            .flatMap { folderAddWarnings(for: $0.url.path) }
            .filter { seenWarnings.insert($0).inserted }
        if warnings.isEmpty {
            Task { await addFolders(resolved) }
        } else {
            pendingFolderAdd = PendingFolderAdd(entries: resolved, warnings: warnings)
        }
    }

    func confirmPendingFolderAdd() async {
        guard let pending = pendingFolderAdd else { return }
        pendingFolderAdd = nil
        await addFolders(pending.entries)
    }

    func cancelPendingFolderAdd() {
        pendingFolderAdd = nil
    }

    private func addFolders(_ entries: [FolderAddEntry]) async {
        for entry in entries {
            await addFolder(entry.url, kind: entry.kind)
        }
    }

    /// Warnings shown before an add proceeds. Paths are already canonical.
    func folderAddWarnings(for path: String) -> [String] {
        let candidate = LibraryPath.resolve(path)
        var warnings: [String] = []
        var seen = Set<String>()

        func append(_ warning: String) {
            if seen.insert(warning).inserted {
                warnings.append(warning)
            }
        }

        for ignored in ignoredPaths {
            switch LibraryPath.relation(candidate, ignored) {
            case .same:
                append("This folder is already ignored.")
            case .descendant:
                append("This folder is inside an ignored folder: \(ignored). "
                    + "Its fonts will not be indexed.")
            case .ancestor:
                append("This folder contains an ignored folder: \(ignored). "
                    + "That subtree stays excluded.")
            case .unrelated:
                break
            }
        }

        for folder in folders {
            switch LibraryPath.relation(candidate, folder.path) {
            case .same:
                append("This folder is already in the library.")
            case .descendant:
                append("This folder is already inside a library folder: \(folder.displayPath).")
            case .ancestor:
                append("This folder contains a library folder: \(folder.displayPath).")
            case .unrelated:
                break
            }
        }
        return warnings
    }

    func isPathIgnored(_ path: String) -> Bool {
        isIgnored(LibraryPath.resolve(path))
    }

    /// Adds individual font files. Files already inside an indexed folder join
    /// that folder; other files join a one-time folder for their directory, so
    /// the sidebar still has a path to show and reveal.
    func addFontFiles(_ urls: [URL]) async {
        guard let database, let scanner, !urls.isEmpty else { return }
        let extensions: Set<String> = ["ttf", "otf", "ttc", "otc", "dfont"]
        let files = urls.filter {
            extensions.contains($0.pathExtension.lowercased())
        }
        guard !files.isEmpty else {
            errorMessage = "No font files were selected."
            return
        }
        if let blocked = files.first(where: {
            isPathIgnored($0.deletingLastPathComponent().path)
        }) {
            errorMessage = "Ignored folder: "
                + "\(blocked.deletingLastPathComponent().lastPathComponent). "
                + "Stop ignoring it in the settings first."
            return
        }

        var grouped: [String: [URL]] = [:]
        for file in files {
            let directory = LibraryPath.resolve(
                file.deletingLastPathComponent().path
            )
            grouped[directory, default: []].append(file)
        }

        status = "Adding: \(files.count) \(files.count == 1 ? "font" : "fonts")…"
        do {
            var addedFaces = 0
            var cloudErrors = 0
            var changedIDs = Set<String>()
            for (directory, directoryFiles) in grouped {
                let covering = folders
                    .filter { LibraryPath.isInside(directory, root: $0.path) }
                    .max { $0.path.count < $1.path.count }
                let folderURL = URL(fileURLWithPath: covering?.path ?? directory)
                let report = try await scanner.scan(
                    changes: directoryFiles.map(\.path),
                    folder: folderURL,
                    kind: covering?.kind ?? .staticFolder
                )
                addedFaces += report.faces
                cloudErrors += report.cloudErrors
                changedIDs.formUnion(report.changedFileIDs)
            }
            status = "Added: \(addedFaces) \(addedFaces == 1 ? "font" : "fonts") from \(files.count) \(files.count == 1 ? "file" : "files")"
            if cloudErrors > 0 {
                errorMessage = CloudAccess.message
            }
            if !changedIDs.isEmpty {
                await reload(changedFileIDs: changedIDs)
            }
            folders = try database.folders()
            setupWatching()
        } catch {
            report(error)
        }
    }

    /// A mixed drop: folders become indexed folders, font files are added
    /// individually. Anything else is ignored.
    func importURLs(_ urls: [URL]) async {
        var directories: [URL] = []
        var files: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
               isDirectory.boolValue {
                directories.append(url)
            } else {
                files.append(url)
            }
        }
        if !directories.isEmpty {
            requestAddFolders(
                directories.map {
                    FolderAddEntry(url: $0, kind: .staticFolder)
                }
            )
        }
        if !files.isEmpty {
            await addFontFiles(files)
        }
    }

    func renameFolder(_ folder: LibraryFolder, to name: String) async {
        guard let database else { return }
        do {
            try database.setDisplayName(folderID: folder.id, name: name)
            folders = try database.folders()
            status = "Renamed to: \(name)"
        } catch {
            report(error)
        }
    }

    func revealFolder(_ folder: LibraryFolder) {
        revealPath(folder.path)
    }

    /// Moves a sidebar root before another root. Managed folders stay hidden at
    /// the end of the stored order.
    func moveFolder(id sourceID: String, by offset: Int) {
        guard offset != 0 else { return }
        var ordered = displayFolders
        guard let from = ordered.firstIndex(where: { $0.id == sourceID }) else { return }
        let destination = from + offset
        guard ordered.indices.contains(destination) else { return }
        let item = ordered.remove(at: from)
        ordered.insert(item, at: destination)
        persistFolderOrder(ordered, moved: item)
    }

    private func persistFolderOrder(_ ordered: [LibraryFolder], moved: LibraryFolder) {
        guard let database else { return }
        var ids = ordered.map(\.id)
        ids.append(contentsOf: folders.filter { $0.kind == .managed }.map(\.id))
        do {
            try database.setFolderOrder(ids)
            folders = try database.folders()
            status = "Moved: \(moved.name)"
        } catch {
            report(error)
        }
    }

    func revealPath(_ path: String) {
        let url = URL(fileURLWithPath: path)
        // A missing file cannot be selected in Finder; show its folder instead.
        let target = FileManager.default.fileExists(atPath: path)
            ? url
            : url.deletingLastPathComponent()
        NSWorkspace.shared.activateFileViewerSelecting([target])
    }

    func activeFaceCount(in folder: LibraryFolder) -> Int {
        snapshot.faces.reduce(0) { count, face in
            count + (activeFaceIDs.contains(face.id)
                && LibraryPath.isInside(face.path, root: folder.path) ? 1 : 0)
        }
    }

    func setWatched(_ folder: LibraryFolder, _ watched: Bool) async {
        guard let database else { return }
        if watched {
            // Turning watching on is a full sync, confirmed by the caller.
            await addFolder(URL(fileURLWithPath: folder.path), kind: .watched)
            status = "Watching: \(folder.displayPath)"
            return
        }
        do {
            try database.setKind(folderID: folder.id, kind: .staticFolder)
            folders = try database.folders()
            setupWatching()
            status = "Stopped watching: \(folder.displayPath)"
        } catch {
            report(error)
        }
    }

    func removeFolder(_ folder: LibraryFolder) async {
        guard let database else { return }
        // Deactivate first: removing rows would otherwise leave fonts active
        // with no journal entry to turn them off later.
        let activeTargets = snapshot.faces
            .filter {
                LibraryPath.isInside($0.path, root: folder.path)
                    && activeFaceIDs.contains($0.id)
            }
            .map {
                ActivationTarget(
                    faceID: $0.id,
                    path: $0.path,
                    postscriptName: $0.postscriptName
                )
            }
        if !activeTargets.isEmpty, let activationEngine {
            let outcome = await activationEngine.deactivate(activeTargets)
            refreshActive()
            if !outcome.failures.isEmpty {
                errorMessage = outcome.summary
                return
            }
        }

        do {
            let pathPrefix = folder.path.hasSuffix("/") ? folder.path : folder.path + "/"
            try await Task.detached {
                // Nested roots: hand this root's files back to the deepest
                // remaining ancestor before deleting the folder row.
                let remaining = try database.folders().filter { $0.id != folder.id }
                let parent = remaining
                    .filter {
                        $0.path != folder.path
                            && LibraryPath.isInside(folder.path, root: $0.path)
                    }
                    .max { $0.path.count < $1.path.count }
                if let parent {
                    try database.adoptFiles(
                        fromFolderID: folder.id,
                        toFolderID: parent.id,
                        pathPrefix: pathPrefix
                    )
                }
                try database.removeFolder(id: folder.id)
            }.value
            if selection == .folder(folder.id) {
                selection = .all
            }
            if case .subfolder(let path) = selection,
               LibraryPath.isInside(path, root: folder.path) {
                selection = .all
            }
            await reload()
            folders = try database.folders()
            setupWatching()
            status = "Removed: \(folder.displayPath)"
        } catch {
            report(error)
        }
    }

    /// Excludes a folder subtree from indexing. Font files stay on disk; their
    /// rows and any active registrations go away. The sidebar keeps an ignored
    /// row so the exclusion stays reversible.
    func ignoreFolder(path: String) async {
        guard let database else { return }
        let canonical = LibraryPath.resolve(path)
        let activeTargets = snapshot.faces
            .filter {
                LibraryPath.isInside($0.path, root: canonical)
                    && activeFaceIDs.contains($0.id)
            }
            .map {
                ActivationTarget(
                    faceID: $0.id,
                    path: $0.path,
                    postscriptName: $0.postscriptName
                )
            }
        if !activeTargets.isEmpty, let activationEngine {
            let outcome = await activationEngine.deactivate(activeTargets)
            refreshActive()
            if !outcome.failures.isEmpty {
                errorMessage = outcome.summary
                return
            }
        }

        do {
            try await Task.detached {
                try database.ignorePath(canonical)
                try database.deleteFiles(under: canonical)
            }.value
            if case .subfolder(let selected) = selection,
               LibraryPath.isInside(selected, root: canonical) {
                selection = .all
            }
            await reload()
            setupWatching()
            status = "Ignoring: \((canonical as NSString).lastPathComponent)"
        } catch {
            report(error)
        }
    }

    func unignoreFolder(path: String) async {
        guard let database else { return }
        let canonical = LibraryPath.resolve(path)
        do {
            try await Task.detached {
                try database.unignorePath(canonical)
            }.value
            ignoredPaths = (try? database.ignoredPaths()) ?? ignoredPaths
            let affected = folders
                .filter {
                    LibraryPath.isInside($0.path, root: canonical)
                        || LibraryPath.isInside(canonical, root: $0.path)
                }
                .map(\.path)
            if affected.isEmpty {
                await reload()
            } else {
                await scan(rootPaths: affected)
            }
            setupWatching()
            status = "Indexing: \((canonical as NSString).lastPathComponent) again"
        } catch {
            report(error)
        }
    }

    /// Removes every file row whose status is not `ok`. Missing rows persist by
    /// default so collections survive an offline volume; this is the explicit
    /// cleanup from the Warnings page.
    func removeMissingFiles() async {
        guard let database else { return }
        // A missing file can still own a journal row until reconcile runs.
        // Clear those first so the rows are never dropped while fontd still
        // holds a registration.
        let stale = snapshot.faces
            .filter {
                $0.fileStatus != "ok"
                    && $0.fileStatus != "cloud"
                    && activeFaceIDs.contains($0.id)
            }
            .map {
                ActivationTarget(
                    faceID: $0.id,
                    path: $0.path,
                    postscriptName: $0.postscriptName
                )
            }
        if !stale.isEmpty, let activationEngine {
            let outcome = await activationEngine.deactivate(stale)
            refreshActive()
            if !outcome.failures.isEmpty {
                errorMessage = outcome.summary
                return
            }
        }
        do {
            let removed = try await Task.detached {
                try database.deleteMissingFiles()
            }.value
            refreshActive()
            await reload()
            status = removed == 0
                ? "No missing entries to remove"
                : "Removed \(removed) missing \(removed == 1 ? "entry" : "entries")"
        } catch {
            report(error)
        }
    }

    private func isIgnored(_ path: String) -> Bool {
        ignoredPaths.contains { LibraryPath.isInside(path, root: $0) }
    }

    // MARK: - Watching

    @discardableResult
    private func setupWatching(since eventID: UInt64? = nil) -> Bool {
        guard !CommandLine.arguments.contains("--headless") else { return false }
        watcher?.stop()
        watcher = nil
        debounceTask?.cancel()
        debounceTask = nil
        sweepTask?.cancel()
        sweepTask = nil
        automaticTask?.cancel()
        automaticTask = nil
        watchScope = nil
        pendingCursorEventID = 0
        appliedCursorEventID = 0

        let roots = folders
            .filter { $0.kind == .watched && !isIgnored($0.path) }
            .map(\.path)
        guard !roots.isEmpty else { return false }

        watchScope = FolderWatcher.scope(for: roots)
        let watcher = FolderWatcher()
        let started = watcher.start(roots: roots, since: eventID) { [weak self] batch in
            Task { @MainActor in
                self?.receivedChanges(batch)
            }
        }
        guard started else { return false }
        self.watcher = watcher
        scheduleSweep()
        return true
    }

    private func startFocusTracking() {
        guard NSApp != nil, !CommandLine.arguments.contains("--headless") else {
            isForeground = false
            return
        }
        isForeground = NSApplication.shared.isActive

        let appCenter = NotificationCenter.default
        focusObservers.append(appCenter.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applicationDidBecomeActive() }
        })
        focusObservers.append(appCenter.addObserver(
            forName: NSApplication.didResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.applicationDidResignActive() }
        })

        let workspaceCenter = NSWorkspace.shared.notificationCenter
        focusObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.sessionDidResignActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.sessionDidResignActive() }
        })
        focusObservers.append(workspaceCenter.addObserver(
            forName: NSWorkspace.sessionDidBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.sessionDidBecomeActive() }
        })
    }

    private func applicationDidBecomeActive() {
        guard isSessionActive else { return }
        isForeground = true
        pendingSweep = true
        runAutomaticWork()
    }

    private func applicationDidResignActive() {
        isForeground = false
        automaticTask?.cancel()
        automaticTask = nil
        debounceTask?.cancel()
        debounceTask = nil
        pendingSweep = true
    }

    private func sessionDidResignActive() {
        isSessionActive = false
        applicationDidResignActive()
    }

    private func sessionDidBecomeActive() {
        isSessionActive = true
        guard NSApplication.shared.isActive else { return }
        applicationDidBecomeActive()
    }

    private func receivedChanges(_ batch: WatchBatch) {
        // FSEvents can redeliver the event at the checkpoint. It was already
        // applied before the cursor was written; do not scan it again.
        if appliedCursorEventID > 0,
           batch.lastEventID > 0,
           batch.lastEventID <= appliedCursorEventID,
           batch.events.allSatisfy({ $0.eventID <= appliedCursorEventID }) {
            return
        }
        for event in batch.events {
            let existing = pendingChanges[event.root]?[event.path]
            pendingChanges[event.root, default: [:]][event.path] = WatchEvent(
                root: event.root,
                path: event.path,
                isDirectory: event.isDirectory || (existing?.isDirectory ?? false),
                isFile: event.isFile || (existing?.isFile ?? false),
                requiresFullScan: event.requiresFullScan
                    || (existing?.requiresFullScan ?? false),
                eventID: max(event.eventID, existing?.eventID ?? 0)
            )
        }
        if batch.lastEventID > 0 {
            pendingCursorEventID = max(pendingCursorEventID, batch.lastEventID)
        }
        trimPendingChanges()
        guard isForeground else { return }
        schedulePendingChangeWork()
    }

    private func schedulePendingChangeWork() {
        debounceTask?.cancel()
        guard isForeground else { return }
        debounceTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.runAutomaticWork()
        }
    }

    /// A long background stretch must not retain every changed path. At the cap,
    /// the root path becomes a directory event, which promotes the next scan to
    /// one full scan of that root.
    private func trimPendingChanges() {
        let oversized = pendingChanges
            .filter { $0.value.count > 4096 }
            .map(\.key)
        for root in oversized {
            pendingChanges[root] = [
                root: WatchEvent(
                    root: root,
                    path: root,
                    isDirectory: true,
                    isFile: false,
                    requiresFullScan: true,
                    eventID: pendingCursorEventID
                ),
            ]
        }
    }

    private func mergePendingChanges(_ changes: [String: [String: WatchEvent]]) {
        for (root, events) in changes {
            for (path, event) in events {
                let existing = pendingChanges[root]?[path]
                pendingChanges[root, default: [:]][path] = WatchEvent(
                    root: event.root,
                    path: event.path,
                    isDirectory: event.isDirectory || (existing?.isDirectory ?? false),
                    isFile: event.isFile || (existing?.isFile ?? false),
                    requiresFullScan: event.requiresFullScan
                        || (existing?.requiresFullScan ?? false),
                    eventID: max(event.eventID, existing?.eventID ?? 0)
                )
            }
        }
        trimPendingChanges()
    }

    private func runAutomaticWork() {
        guard isForeground, isSessionActive, automaticTask == nil else { return }
        automaticTask = Task { [weak self] in
            await self?.drainAutomaticWork()
            guard let self else { return }
            self.automaticTask = nil
            if self.hasPendingAutomaticWork() {
                self.runAutomaticWork()
            }
        }
    }

    private func hasPendingAutomaticWork() -> Bool {
        pendingReload
            || pendingInitialScan
            || pendingSweep
            || pendingGoogleSync
            || pendingCursorEventID != 0
            || !pendingChanges.isEmpty
            || anyRootDue(now: Date())
    }

    private func anyRootDue(now: Date) -> Bool {
        folders.contains { isDue($0, now: now) }
    }

    private func isDue(_ folder: LibraryFolder, now: Date) -> Bool {
        guard !isIgnored(folder.path) else { return false }
        guard scanPolicy.isDue(
            path: folder.path,
            kind: folder.kind,
            lastScanAt: folder.lastScanAt,
            now: now
        ) else {
            return false
        }
        if let lastAttempt = lastAttemptByRoot[folder.path],
           now.timeIntervalSince(lastAttempt) < 15 * 60 {
            return false
        }
        return true
    }

    private func drainAutomaticWork() async {
        while isForeground, isSessionActive, !Task.isCancelled {
            if pendingReload {
                pendingReload = false
                await reload()
                continue
            }

            if pendingGoogleSync {
                pendingGoogleSync = false
                await syncGoogleFonts()
                continue
            }

            if pendingInitialScan {
                pendingInitialScan = false
                do {
                    try await rescanAllRoots()
                } catch is CancellationError {
                    pendingInitialScan = true
                    pendingReload = true
                    return
                } catch {
                    report(error)
                }
                continue
            }

            if !pendingChanges.isEmpty {
                let changes = pendingChanges
                pendingChanges.removeAll()
                do {
                    try await applyChanges(changes)
                } catch is CancellationError {
                    mergePendingChanges(changes)
                    pendingReload = true
                    pendingSweep = true
                    return
                } catch {
                    report(error)
                }
                continue
            }

            if pendingSweep || anyRootDue(now: Date()) {
                pendingSweep = false
                do {
                    try await sweepOnce()
                } catch is CancellationError {
                    pendingReload = true
                    pendingSweep = true
                    return
                } catch {
                    report(error)
                }
                continue
            }

            if pendingCursorEventID != 0,
               pendingChanges.isEmpty,
               !pendingInitialScan {
                await persistWatchCursor()
            }
            break
        }
    }

    private func persistWatchCursor() async {
        guard pendingCursorEventID != 0 else { return }
        guard let database, let scope = watchScope else {
            pendingCursorEventID = 0
            return
        }
        let eventID = pendingCursorEventID
        do {
            try await Task.detached {
                try database.setScanCursor(scope: scope, eventID: eventID)
            }.value
            appliedCursorEventID = max(appliedCursorEventID, eventID)
            if pendingCursorEventID == eventID {
                pendingCursorEventID = 0
            }
        } catch {
            // A lost checkpoint means replay next launch; never spin on it.
            pendingCursorEventID = 0
            report(error)
        }
    }

    private func applyChanges(_ changes: [String: [String: WatchEvent]]) async throws {
        guard let scanner else { return }
        var reloadNeeded = false
        var changedIDs = Set<String>()
        let manager = FileManager.default

        for (root, eventMap) in changes {
            try Task.checkCancellation()
            guard let folder = folders.first(where: { $0.path == root }) else { continue }
            guard !isIgnored(root) else { continue }
            let events = eventMap.values.filter { !isIgnored($0.path) }
            guard !events.isEmpty else { continue }

            var needsFullScan = events.contains {
                $0.requiresFullScan || $0.path == root
            }
            var filePaths = Set<String>()
            var directoryPaths = Set<String>()

            for event in events {
                if event.isDirectory {
                    directoryPaths.insert(event.path)
                } else if event.isFile {
                    filePaths.insert(event.path)
                } else {
                    // Coalesced events can omit type flags. A stat is cheaper
                    // than a full root scan; this is only for those events.
                    var isDirectory: ObjCBool = false
                    let exists = manager.fileExists(
                        atPath: event.path,
                        isDirectory: &isDirectory
                    )
                    if exists, isDirectory.boolValue {
                        directoryPaths.insert(event.path)
                    } else if !exists,
                              (event.path as NSString).pathExtension.isEmpty {
                        // A removed directory cannot be delta-scanned by path.
                        needsFullScan = true
                    } else {
                        filePaths.insert(event.path)
                    }
                }
            }

            // Shallowest directory wins; scanning a parent already covers a
            // child event.
            var directories: [String] = []
            for path in directoryPaths.sorted(by: { $0.count < $1.count })
            where !directories.contains(where: {
                LibraryPath.isInside(path, root: $0)
            }) {
                directories.append(path)
            }

            for directory in directories where !needsFullScan {
                var isDirectory: ObjCBool = false
                if !manager.fileExists(
                    atPath: directory,
                    isDirectory: &isDirectory
                ) || !isDirectory.boolValue {
                    // A removed or renamed directory: reconcile the root.
                    needsFullScan = true
                }
            }

            if !needsFullScan {
                filePaths = filePaths.filter { path in
                    !directories.contains {
                        LibraryPath.isInside(path, root: $0)
                    }
                }
            }

            do {
                if needsFullScan {
                    let report = try await scanner.scan(
                        folder: URL(fileURLWithPath: root),
                        kind: folder.kind
                    )
                    try Task.checkCancellation()
                    present(report)
                    reloadNeeded = reloadNeeded || report.hasChanges
                    changedIDs.formUnion(report.changedFileIDs)
                    continue
                }

                if !filePaths.isEmpty {
                    let report = try await scanner.scan(
                        changes: Array(filePaths),
                        folder: URL(fileURLWithPath: root),
                        kind: folder.kind
                    )
                    try Task.checkCancellation()
                    present(report)
                    reloadNeeded = reloadNeeded || report.hasChanges
                    changedIDs.formUnion(report.changedFileIDs)
                }

                for directory in directories {
                    let report = try await scanner.scan(
                        subtree: directory,
                        folder: URL(fileURLWithPath: root),
                        kind: folder.kind
                    )
                    try Task.checkCancellation()
                    present(report)
                    reloadNeeded = reloadNeeded || report.hasChanges
                    changedIDs.formUnion(report.changedFileIDs)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                report(error)
            }
        }

        if reloadNeeded {
            await reload(changedFileIDs: changedIDs)
            await reconcileActivation()
        } else if let database {
            // A delta/full scan still advanced last_scan_at. Refresh the
            // folder stamps so the sweep policy does not immediately repeat it.
            folders = (try? database.folders()) ?? folders
        }
    }

    private func scanRoots(_ rootPaths: [String]) async throws {
        guard let scanner else { return }
        var changed = false
        var changedIDs = Set<String>()
        for path in rootPaths {
            try Task.checkCancellation()
            guard let folder = folders.first(where: { $0.path == path }) else { continue }
            guard !isIgnored(path) else { continue }
            lastAttemptByRoot[path] = Date()
            do {
                let report = try await scanner.scan(
                    folder: URL(fileURLWithPath: path),
                    kind: folder.kind
                )
                try Task.checkCancellation()
                present(report)
                changed = changed || report.hasChanges
                changedIDs.formUnion(report.changedFileIDs)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                report(error)
            }
        }
        if changed {
            await reload(changedFileIDs: changedIDs)
            await reconcileActivation()
        } else if let database {
            folders = (try? database.folders()) ?? folders
        }
    }

    /// Compatibility wrapper for user-initiated folder rescans. Automatic
    /// scans go through `scanRoots` so cancellation can propagate.
    private func scan(rootPaths: [String]) async {
        do {
            try await scanRoots(rootPaths)
        } catch is CancellationError {
            pendingReload = true
            pendingSweep = true
        } catch {
            report(error)
        }
    }

    private func sweepOnce() async throws {
        guard isForeground else {
            pendingSweep = true
            return
        }
        let now = Date()
        let due = folders
            .filter { isDue($0, now: now) }
            .map(\.path)
        guard !due.isEmpty else { return }
        try await scanRoots(due)
    }

    private func scheduleSweep() {
        sweepTask?.cancel()
        sweepTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                try? await Task.sleep(for: .seconds(self.scanPolicy.tickInterval))
                guard !Task.isCancelled else { return }
                guard self.isForeground, self.isSessionActive else { continue }
                self.pendingSweep = true
                self.runAutomaticWork()
            }
        }
    }

    func rescanAll() async {
        do {
            try await rescanAllRoots()
        } catch is CancellationError {
            pendingInitialScan = true
            pendingReload = true
        } catch {
            report(error)
        }
    }

    private func rescanAllRoots() async throws {
        guard let database, let scanner else { return }
        var changed = false
        var changedIDs = Set<String>()
        for folder in folders {
            try Task.checkCancellation()
            guard !isIgnored(folder.path) else { continue }
            status = "Scanning: \(folder.name)…"
            do {
                let report = try await scanner.scan(
                    folder: URL(fileURLWithPath: folder.path),
                    kind: folder.kind
                )
                try Task.checkCancellation()
                present(report)
                changed = changed || report.hasChanges
                changedIDs.formUnion(report.changedFileIDs)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                report(error)
            }
        }
        if changed {
            await reload(changedFileIDs: changedIDs)
            await reconcileActivation()
        } else {
            status = "No changes"
            folders = (try? database.folders()) ?? folders
        }
    }

    /// Context-aware toolbar reload. A folder or subfolder reloads only that
    /// subtree; scopes without a folder keep the all-folders action.
    func rescanCurrentScope() async {
        switch selection {
        case .folder(let id):
            guard let folder = folders.first(where: { $0.id == id }) else { return }
            await rescan(folder: folder, subtree: nil)
        case .subfolder(let path):
            guard let root = owningFolder(for: path) else { return }
            await rescan(folder: root, subtree: path)
        default:
            await rescanAll()
        }
    }

    private func rescan(folder: LibraryFolder, subtree: String?) async {
        guard let database, let scanner else { return }
        let label = subtree.map {
            ($0 as NSString).lastPathComponent
        } ?? folder.name
        status = "Scanning: \(label)…"
        do {
            let report: ScanReport
            if let subtree {
                report = try await scanner.scan(
                    subtree: subtree,
                    folder: URL(fileURLWithPath: folder.path),
                    kind: folder.kind
                )
            } else {
                report = try await scanner.scan(
                    folder: URL(fileURLWithPath: folder.path),
                    kind: folder.kind
                )
            }
            present(report)
            if report.hasChanges {
                await reload(changedFileIDs: report.changedFileIDs)
                folders = (try? database.folders()) ?? folders
                await reconcileActivation()
            } else {
                status = "No changes"
                folders = (try? database.folders()) ?? folders
            }
        } catch {
            report(error)
        }
    }

    private func owningFolder(for path: String) -> LibraryFolder? {
        folders
            .filter {
                path == $0.path || LibraryPath.isInside(path, root: $0.path)
            }
            .max { $0.path.count < $1.path.count }
    }

    var rescanScopeTitle: String {
        switch selection {
        case .folder, .subfolder:
            Messages.Rescan.folder
        default:
            Messages.Rescan.all
        }
    }

    var rescanScopeHelp: String {
        switch selection {
        case .folder(let id):
            let name = folders.first(where: { $0.id == id })?.displayPath ?? ""
            return Messages.Rescan.folderHelp(name: name)
        case .subfolder(let path):
            return Messages.Rescan.folderHelp(
                name: (path as NSString).lastPathComponent
            )
        default:
            return Messages.Rescan.allHelp
        }
    }

    // MARK: - Visible rows

    private func rebuildVisible() {
        let key = VisibleKey(
            query: query,
            filter: filter,
            selection: selection,
            revision: catalogRevision,
            showSystemFonts: showSystemFonts
        )
        if let visibleCache, visibleCache.key == key {
            if visibleFamilies.count != visibleCache.rows.count {
                visibleFamilies = visibleCache.rows
            }
            if selectionFontCount != visibleCache.selectionFonts {
                selectionFontCount = visibleCache.selectionFonts
            }
            if visibleFontCount != visibleCache.visibleFonts {
                visibleFontCount = visibleCache.visibleFonts
            }
            visibleScriptSampleLength = visibleCache.scriptSampleLength
            return
        }

        var families = snapshot.families
        let scope: VisibleScope
        switch selection {
        case .active:
            families = snapshot.families(containingAny: activeFaceIDs)
            scope = .active
        case .all:
            scope = .all
        case .folder(let folderID):
            if let folder = folders.first(where: { $0.id == folderID }) {
                let ids = familyIDs(forFolderPath: folder.path)
                families = families.filter { ids.contains($0.id) }
                scope = .path(folder.path)
            } else {
                scope = .all
            }
        case .subfolder(let path):
            let ids = familyIDs(forFolderPath: path)
            families = families.filter { ids.contains($0.id) }
            scope = .path(path)
        case .collection(let collectionID):
            let ids = collectionFaceIDs(collectionID)
            families = snapshot.families(containingAny: ids)
            scope = .faces(ids)
        case .problems:
            families = []
            scope = .faces([])
        case .googleFonts:
            families = []
            scope = .faces([])
        }
        // The denominator is the current sidebar item, including system fonts
        // that a global toggle may hide. It is never the whole library unless
        // All Fonts is selected.
        let selectionFonts = scopeFaceCount(scope, familyIDs: nil)
        if !showSystemFonts {
            families = families.filter { !snapshot.isSystemFamily($0) }
        }
        let needle = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if !needle.isEmpty {
            let bytes = Data(needle.utf8)
            families = families.filter { $0.searchBlob.range(of: bytes) != nil }
        }
        if filter.isActive {
            let scalars = filter.characterScalars
            let coverage = scalars.isEmpty ? [:] : characterCoverage()
            families = families.filter { family in
                snapshot.matches(family, filter: filter)
                    && (scalars.isEmpty
                        || snapshot.family(family, covers: scalars, coverage: coverage))
            }
        }
        // Store one array instance per input change. Filtering in the view body
        // on every scroll tick made SwiftUI diff thousands of rows.
        let visibleFonts = scopeFaceCount(
            scope,
            familyIDs: Set(families.map(\.id))
        )
        let scriptSampleLength = families.reduce(0) {
            max($0, $1.scriptSampleLength)
        }
        visibleCache = VisibleResult(
            key: key,
            rows: families,
            selectionFonts: selectionFonts,
            visibleFonts: visibleFonts,
            scriptSampleLength: scriptSampleLength
        )
        visibleFamilies = families
        visibleScriptSampleLength = scriptSampleLength
        selectionFontCount = selectionFonts
        visibleFontCount = visibleFonts
    }

    /// Leaf names are enough until two folders share one. Three "Fonts"
    /// folders exist, so those show a path that starts distinctively.
    var folderTitles: [String: String] {
        var leafCounts: [String: Int] = [:]
        for folder in displayFolders {
            leafCounts[folder.name, default: 0] += 1
        }
        var titles: [String: String] = [:]
        for folder in displayFolders {
            titles[folder.id] = (leafCounts[folder.name] ?? 0) > 1
                ? folder.displayPath
                : folder.name
        }
        return titles
    }

    var visibleStatus: String {
        if selection == .problems {
            return "\(problemCount.formatted()) "
                + (problemCount == 1 ? "warning" : "warnings")
        }
        if selection == .googleFonts {
            return "Google Fonts"
        }
        let visible = visibleFontCount.formatted()
        let total = selectionFontCount.formatted()
        if visibleFontCount == selectionFontCount {
            return "\(visible) \(visibleFontCount == 1 ? "font" : "fonts")"
        }
        return "\(visible) of \(total) \(selectionFontCount == 1 ? "font" : "fonts")"
    }

    func representativeFace(for family: CatalogFamily) -> CatalogFace? {
        family.representativeFace(in: snapshot.faces(in: family))
    }

    private func familyIDs(forFolderPath path: String) -> Set<String> {
        if let cached = folderFamilyIDs[path] { return cached }
        var ids = Set<String>()
        for face in snapshot.faces
        where LibraryPath.isInside(face.path, root: path) {
            ids.insert(face.familyKey)
        }
        folderFamilyIDs[path] = ids
        return ids
    }
}
