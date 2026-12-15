# OPEN ISSUES - Ur Fonts

Kanban board. State is the H2 heading an item sits under, and nothing else:
**TODO** is open work, **Needs Verification** is implemented and covered by tests
but needs a real window to confirm, **Done** is finished. A finished item never
carries its state in the text. Done items are one line; the reusable reasoning
lives in `AGENTS.md` or the code, never here.

No counts, no dates, no `file:line` refs. Gates are the numbers in
`AGENTS.md` section Performance budget.

## Scope

A native macOS font manager for very large libraries. Replaces FontBase for the
work that matters: browse, preview, activate in place, organize, keep up with
watched folders. Built for a large library that must scroll smoothly.

Locked decisions:

| Decision | Value |
|---|---|
| Display name | Ur Fonts, bundle `UrFonts.app` |
| Bundle ID | `com.10k24.urfonts` |
| Deployment | macOS 15.0+ |
| License | Apache-2.0, NOTICE for MIT-derived code |
| Distribution | Direct, Developer ID, notarized, Sparkle, Homebrew cask later |
| Sandbox | Off |
| Activation | Global only, `CTFontManagerRegisterFontURLs(.user)` |
| Adobe | No integration. Manual activation. Document preflight only |
| Plugins | None |
| List unit | Family-first, style expansion |
| Storage | SQLite via GRDB, in-memory catalog snapshot |
| UI | SwiftUI, fixed-height lazy rows, Canvas previews |

## TODO

### Phase 0 - Spikes

- **Competitor benchmark.** Compare Cicero against Ur Fonts on the same machine
  and two libraries: the large fixture library and the real folders.
  Measure cold launch to first row, scroll p50/p99 and worst hitch, RSS after
  load and after scrolling, search latency, one-family activation, and cold
  index. Cicero is GUI-only and needs manual or scripted driving; Ur Fonts has
  headless modes, so state that asymmetry in the write-up. Record method,
  versions and raw frames in `BENCH.md`, and add a short summary to the README
  only when the comparison is fair.

### Phase 2 - Browser

- **Preview prefetch.** Load the next viewport's fonts before they scroll in,
  skip prefetch above a scroll velocity threshold, and verify the LRU stays
  bounded while flinging through the full library.
- **Slider debounce check.** Confirm the size slider is smooth with derived
  fonts on the full library in a real window; add debounce only if a
  measurement shows it is needed.
- **Offscreen scroll baseline.** The historical offscreen row-step p99 is above
  the 8.3 ms budget, while real-window commit and signpost work is under it (see
  `BENCH.md`). Keep the offscreen figure as a regression signal; do not relax
  the real-window budget without a reason in `AGENTS.md`.

### Phase 3 - Activation

- **Activation UI.** Temporary activation from the UI and an "activate more than
  N families" warning.
- **Activation failure feedback.** Reveal in Finder and a one-click retry after
  a failed activation or a duplicate owner conflict.
- **Style activation from the page.** Keyboard focus and bulk style toggles in
  the font sheet.

### Phase 4 - Watcher

- **Watcher tests in CI.** The FSEvents test is opt-in; decide whether a CI
  runner can own it reliably.

### Phase 5 - Viewing

- **Glyph names.** CoreText exposes no public glyph-name API; read `post` table
  names if this is worth the parser work.
- **Quick Look.** Space on selection, follows arrow keys.

### Phase 6 - Organize

- **Collection polish.** Nested collections, multi-select adds. Reordering needs
  an AppKit or custom-list solution; `List`/`OutlineGroup` swallow row drag and
  drop.
- **Restore lost collection entries.** The current database has only the
  surviving Jamati entries; `10k24`, `30 Love` and `Midjourney` have none.
  Recover only from an approved backup or the user's explicit font list, through
  the collection UI. Never import silently.
- **Tags.** User tags with colors, auto tags from PANOSE, name and outline
  heuristics.
- **Notes and ratings.**

Gate: the warnings page reports the same set the database holds.

### Phase 7 - Document preflight

- **Readers.** IDML `Resources/Fonts.xml`, INDD XMP, AI XMP `stFnt`, PDF
  `BaseFont`, PSD text-layer font names.
- **Fonts in document sheet.** Active, inactive, missing. Activate all.
- **Save-watch prewarm.** Optional; advisory only, never writes into project
  folders.

Gate: for one real document from each app, the reader's font list matches what
the app reports. No writes anywhere in the document's folder.

### Phase 8 - Power features

- **Character filter on the real library.** The filter is exact when ranges are
  indexed; confirm the UI and speed after indexing the full library.
- **Glyph map extras.** Check section picker, code-point search and SVG copy on a
  real Latin and CJK font; copied SVG should open in a vector editor.
- **Coverage search.** Find fonts containing every character of a string, or a
  named language or character set. Depends on indexing cmap coverage per face.
- **Character presence filter.** A filter for "has character X" and "has every
  character in this string", using the same coverage index. Belongs in the
  advanced search workflow, not only in the font page glyph map.
- **SuperSearch.** Measured x-height, weight, contrast, proportion, slant, in
  ranges; combine with tags and name.
- **Similar fonts.** Shape-based nearest neighbours.
- **Compare.** Shared baseline, stacked and overlaid.
- **CSS export.** `@font-face` per style, copy per family.
- **Menu bar.** Quick search and activate.
- **Smart folders.** Rule-based, evaluated against the catalog snapshot.

Gate: coverage and metrics match reference measurements; every filter path stays
under 16 ms at full scale.

### Phase 10 - Ship

- **Bundle.** `scripts/build-app.sh` assembles `UrFonts.app` with Info.plist
  document types, icon, hardened runtime, Sparkle framework.
- **Release.** Sign, notarize, staple, DMG, appcast.
- **Homebrew cask.**
- **Donation option.** Add a Buy Me a Coffee (or equivalent) link to the README,
  the About panel, and the first release notes.
- **Manual-use gate.** Launch only after several weeks of the author using it as
  the daily manager, with the core workflows holding up on the real library.

Gate: notarized `UrFonts.app` launches on a clean macOS 15 account and activates
a font.

### Cross-cutting

- **Bench gate in CI.** Index, search and scroll budgets fail the build when
  exceeded.
- **Database recovery.** A failed migration or corrupt database must show a
  readable recovery path, not a blank app. Keep a backup before migrations.
- **Attribution.** `NOTICE` records MIT-derived Cicero code and bundled data
  licenses.
- **App icon.** Manual design tasks:
  - Keep the mark inside the macOS 824 px icon body. The circle guide is not
    the macOS mask; the system applies a rounded rectangle.
  - In `design/icon/UrFonts.icon`, keep the background full-bleed and opaque.
    Do not bake corners, borders or shadows into layers.
  - Keep the legacy `design/icon/legacy/icon-1024.png` as the Big Sur rounded
    square with the standard 824 px body, 100 px margin and baked shadow.
  - Check the mark at Dock sizes 16, 32, 64, 128 and 512 px on light and dark
    desktops, including tinted and clear appearances.
  - Run `./scripts/build-icons.sh` and `./scripts/build-app.sh`, then inspect
    `macos/Assets.car`, `macos/UrFonts.icns` and `Info.plist`.
- **No telemetry.** Network access only for updates and Google Fonts downloads.

### Open Source Gate

- **Scroll and grid bench gate.** Real-window scripts and measurements exist
  (`scripts/perf-scroll.sh`, `BENCH.md`); define a non-Instruments gate that CI
  can run without requiring a GUI session.
- **Performance run.** Warm launch to first painted row, one-family activation
  and steady RSS under a real drag remain. List/grid commits, RSS, launch to
  initial frame and the snapshot patch benchmark are recorded in `BENCH.md`.
- **Release automation.** Run the signed and notarized release once a Developer
  ID certificate is available.

### FontBase parity verification

Everything to clear before claiming parity with FontBase's free tier. Missing
features are listed too, so the gap is explicit rather than implied.

**Library and indexing**

- The real library across the Dropbox folders: cold index, warm start, full
  rescan, memory.
- CFF/OTF, TTC/OTC, variable fonts: names, axes, units per em, feature tags.
- Cloud-backed folders: no hang on placeholders, sane behavior when offline.
- Delta: add, modify, delete and rename one file; watched event, cursor replay
  and focused sweep all see it.
- Duplicate PostScript names across folders are reported, not silently merged.

**Activation**

- Activate/deactivate from list, font sheet and collection; confirmation and
  dots update.
- Quit and relaunch: journal reconciles, dots match fontd.
- Reboot persistence.
- Fonts in `~/Library/Fonts`, `/Library/Fonts` and system folders stay locked.
- Duplicate registration errors are treated as success only when scope matches.
- Removing or ignoring a folder deactivates its active faces first.
- Another app sees an activated font; Adobe may need a relaunch.

**Browsing and preview**

- Trackpad scroll through the full family list and a search result without lag.
- Search; kind, italic, bold, script and character filters; system toggle;
  sorting; font/file counts.
- List/grid, wrapping, truncation, presets, status bar size, colors, swap,
  separators over light and dark preview backgrounds.
- Saved samples: create, update, select, delete, relaunch.
- Collections: create, rename, delete, add/remove family, filter, missing-file
  retention.
- Nested folder tree: expand/collapse, selection by subfolder, counts, watched
  icon and folder context menus.
- Sidebar counts are fonts (faces) for All Fonts, folder tree nodes and
  collections; folder tooltips keep file counts.
- Active sidebar: count matches the activation journal; activating and
  deactivating a family moves it in and out; partial families appear; the empty
  state explains how to populate it.
- Window subtitle: All Fonts shows the library font total; a folder or collection
  shows its own face total; search shows "x of scope total fonts"; hiding system
  fonts moves the hidden faces into the "of" denominator; Warnings shows only
  its warning count. The footer shows the latest action and preview size.
- Add Fonts: choose files and drop files/folders on the browser; files inside an
  indexed folder join it, outside files appear under their parent directory.
- Warnings: badge matches duplicate plus missing counts; duplicate names exclude
  missing files; each type collapses and expands; reveal and copy path work.

**Coverage and scripts**

- Coverage index on the full library: time, progress, stop and resume.
- Script and character filters return the expected fonts.
- Script-aware previews; native-speaker review per script (backlog).

**Font page**

- Styles, variable axes, glyph map, sections, search, SVG copy, OpenType feature
  list, info.
- Missing characters render .notdef without crashing.

**Settings**

- Export/import round trip; newer-version file rejected; usable from a dotfiles
  repo.

**FontBase handoff**

- Deactivate all in FontBase and quit. Ignore its cache folder in the sidebar
  (or move it out) so copies do not appear as installed duplicates.
- Add its folders manually; compare family and collection counts with FontBase.
- Recreate collections, activate the previous set, confirm no duplicate
  PostScript conflicts.
- Decide whether manual folders are enough or a read-only importer is worth it.

**Missing for parity (not verification)**

- OpenType feature filtering.
- GlyphsApp language parity.

**Release**

- Notarization, Sparkle, Homebrew cask, README/help, donation, Apache/NOTICE.

### Backlog (lowest priority)

- **Accessibility audit.** Canvas rows could expose labels, values and
  activation actions to VoiceOver without materializing every row. Deferred;
  not an MVP gate.
- **Favorites.** Red heart toggle on individual fonts and families, plus a
  Favorites section in the sidebar with a count. Store face IDs; a family
  favorite covers all of its faces. Survives reindexing and settings export.
- **Font designer workflow.** Re-exporting a font over an existing file is the
  common authoring loop and a known source of stale caches. Detect replacement
  by content hash delta, not only size and mtime. Reload the changed face
  automatically or on demand, refresh its activation, and offer a targeted
  font-cache purge for macOS and Adobe apps when a replaced file was active.
  Warn that a running app may need a relaunch.
- **Hash-based change detection.** Add a content hash to the file stamp so a
  re-export with identical size and timestamp still triggers a reload.
- **GlyphsApp language parity.** Support every language GlyphsApp supports, not
  just the current script list. Take the language inventory from GlyphsInfo
  rather than memory: language tags, required characters, sample strings and
  RTL/BiDi expectations. Index language-level coverage per face, extend the
  script mask accordingly, and add language filters and samples per language.
  Ship in tiers by script family, not all at once.
- **Native-speaker verification.** Rendering correctness for each script needs a
  native speaker or type designer: shaping, joining, mark placement, RTL order,
  line breaking, sample text quality. Build a small review checklist per script
  and record who verified it in the repo. Do not claim coverage parity without
  this pass.
- **Windows and Linux.** Port the library, scanner and activation model to
  Windows and Linux, with platform-specific font registration.
- **OpenType feature filter.** Feature tags are now read and shown on the font
  page. Filtering the library by small caps, lining/oldstyle numerals, stylistic
  sets and similar is still to do. Low priority, after language parity.
- **FontBase migration.** Simplified: no IndexedDB/V8 reader for now. Add its
  folders manually, then use Export/Import Settings JSON to carry folders,
  collections, samples and preview between machines or dotfiles. Revisit a
  read-only FontBase importer only if manual folder setup proves painful.
- **FontBase handoff notes.** Document deactivating all fonts in FontBase,
  quitting it, and ignoring its cache folder in Ur Fonts before activating the
  same fonts, to avoid duplicate PostScript registrations.
- **Sparkle updates.** In-app update framework, hosted appcast and EdDSA key
  management. Deferred until there is a distribution feed and a way to hold the
  signing key outside the repo.

## Needs Verification

- **Registration behavior.** Single, small and large batches, persistence across
  processes, double registration and duplicate PostScript behavior measured with
  `scripts/register-spike.sh` and the opt-in duplicate fixture test. Still needs
  an external volume, a cloud-synced folder, Font Book's view of a registered
  fixture, and a reboot.
- **Real library.** The Dropbox folders are indexed and were split from the
  provider root without re-reading. Still needs a spot check of parsed names
  after the file-name fallback, and a timed full rescan per folder.
- **Real window scroll.** Real-window commit and signpost timings are recorded
  in `BENCH.md`. First-paint-to-row timing and steady RSS under an actual
  trackpad drag still need verification.
- **Bug batch after first launch.** All Fonts selection, grid fitting, slider
  smoothness and the no-results footer were fixed and checked in headless
  captures; each still needs one pass in the live window.
- **Duplicate metadata in third-party files.** A file can carry another font's
  name table: a file named `Manera-Regular.otf` reports family `New Font` and
  PostScript `NewFont-Regular`, so it groups with the real New Font file. This is
  font metadata, not a preview-cache leak. The detail page shows each file path
  and marks the shared PostScript name. Never rewrite the font file.
- **Duplicate file versions.** Under `wk13_exports`, `Referential Mono 0.970_1`
  shows its wk13 preview and checkbox; its missing FontBase copy is disabled as
  missing; activating the preferred copy disables the same-style alternate.
  Different styles that share a PostScript name can activate together.
- **Duplicate PostScript styles.** Activate a family whose styles all share one
  PostScript name; every preferred style must register and journal. An installed
  font that owns the name stays an orange warning and remains activatable.
- **Activation in the real app.** Click a library family, confirm another app
  sees the font, quit and relaunch, and confirm the dot and journal survive.
  No fontd integration test runs in CI.
- **Watching a real folder.** Drop a font into a watched Dropbox folder and
  confirm it appears within the debounce without a full rescan. Quit, change a
  watched folder while closed, and relaunch: confirm cursor replay applies the
  delta without a full scan, and that no scan runs while the app is backgrounded.
  Confirm the rare cloud sweep still reconciles materialized files.
- **Cloud placeholders.** Dataless and iCloud placeholders are skipped with
  `skippedCloud`; files never indexed create no row and no warning. Indexed files
  that become online-only keep their faces and show as unavailable; materialized
  files index normally. Covered with an injected placeholder predicate. Still
  needs one real online-only Dropbox/iCloud folder and a read-timeout check.
- **Cloud access errors.** URLError and POSIX timeout/offline failures map to a
  retryable cloud message and raise an alert after a scan. Needs a real
  disconnected/timeout check against a provider-backed folder.
- **Coverage on the real library.** Index the full library and confirm the time
  is acceptable on the Dropbox-backed folders; check that script filters and
  script-aware previews match the drawn faces, especially CJK and Arabic.
- **Scroll isolation and smoothness.** Scroll each folder, switch away and back,
  and confirm it returns to its own top family. Scroll the full family list and
  a search result with a trackpad; `--headless scroll --rows` reports the
  offscreen baseline.
- **Saved samples in the live UI.** Create two samples, switch between them,
  edit one, delete one, and relaunch to confirm they persist.
- **Collections in the live UI.** Create one from the sidebar and one from a
  family, add/remove members, select the collection, rename and delete it.
- **System fonts in the live UI.** Toggle Show system fonts off and on; confirm
  the count changes and leading dots disappear from Apple families. Confirm the
  former "." family now shows its filename or real name, including TWK Everett.
- **Presets and sorting.** Check the four presets wrap or truncate correctly in
  list and grid, the status bar size slider is independent, and system families
  sort alphabetically with dots stripped.
- **Settings round trip.** Export settings, quit, clear a folder/collection,
  import, and confirm folders, collections, samples, preview and ignored folder
  paths return.
- **No font fallback.** Type Arabic or another unsupported string into a Latin
  font preview; missing characters show the font's `.notdef`, never GeezaPro or
  another installed font. The Arabic auto-sample is not chosen unless the drawn
  face covers every sample character, including in a family that mixes a
  Latin-only preferred file with a script-covering sibling.
- **Text growth direction.** Drag the status bar size slider from small to
  large; text should grow downward (or symmetrically while it fits), never only
  upward. The slider stays accent blue while the window is active.
- **Google Fonts.** Select Hosts → Google Fonts and confirm host rows and
  grid tiles match the library: inline preview from the configured sample before
  download, shared search and view picker, progress ring, automatic activation.
  Open the family sheet and confirm every style row has a preview; activate a
  style in a static family independently. In a variable family confirm styles
  sharing one file show the same activation state and explain it. Check the
  license label against the path. Quit and relaunch to confirm the managed
  folder is still indexed.
- **Folder order.** Right-click Move Up/Move Down and relaunch: the order
  sticks. A newly added folder lands at the bottom. On a clean library the three
  macOS font folders are present, watched, and ordered first.
- **Collection bulk activation.** Activate All and Deactivate All in a
  collection context menu; dots update and other apps see the change.
- **Style paths.** Open a family with multiple files; every style shows its
  absolute path. Files with the same PostScript name show the duplicate triangle
  and explanation.
- **Installed marker.** System-font rows show a gray checked square at the same
  size as the open activation square.
- **Warning copy.** Right-click a warning row or its file path and copy the
  message; copying a whole warning type includes every entry.
- **Swap and counts.** Swap text/background colors and confirm samples mark
  dirty; confirm folder badges match All Fonts units and tooltips show files.
- **Folder UX.** Two add flows, magnifier icon for watched folders, rename that
  changes only the label, watched checkbox with a rescan confirmation, reveal in
  Finder, removal that reports active fonts and deactivates them first, and
  Settings → Ignored Folders with detection suggestions.
  Implemented and unit-tested at the store level; menu and Settings behaviour
  need a live window.
- **Axis slider smoothness.** The sheet now draws a fixed point size and changes
  only the variation, so weight changes no longer rescale the sample. Confirm
  300–400 interpolates smoothly on a real variable font.

## Done

- **Fixture library.** `FixtureGen` writes a large batch of valid TTFs with
  unique family, style and PostScript names; CoreText and the checksum test read
  them back.
- **Headless harness.** `--headless focus-check` proves the process never
  activates while creating and backing a window; `render`, `browser`, `scroll`,
  `detail`, `settings` and `google-detail` cover the real views offscreen.
- **CI gate.** `.github/workflows/ci.yml` runs `scripts/ci.sh` on `macos-15`;
  `actionlint` validates it because `act` cannot emulate macOS runners.
- **Project docs.** `docs/ARCHITECTURE.md` maps modules and data flow;
  `CONTRIBUTING.md` covers setup, gate, style and support; `CHANGELOG.md` tracks
  unreleased changes.
- **Bench harness.** `--headless bench` times snapshot load and the search
  rebuild; `scripts/bench.sh` times a cold fixture index and row scrolling;
  `BENCH.md` records the method, environment and raw numbers.
- **Index, search and delta gate.** `scripts/ci.sh` fails when the full fixture
  cold index exceeds 30 s, a one-file delta exceeds 50 ms, or search p99 exceeds
  16 ms.
- **Release templates.** Bug and feature issue forms, a pull request checklist
  and a versioning policy.
- **Release DMG.** `scripts/make-dmg.sh` builds and verifies
  `build/UrFonts-<version>.dmg` and optionally signs and notarizes it;
  `docs/RELEASING.md` is the release checklist.
- **App icon artwork.** New UR mark from the flattened Icon Composer export,
  compiled into `Assets.car` and `UrFonts.icns`. Explicit default, dark and
  tinted fills in `icon.json`; `Assets.car` exposes Aqua, DarkAqua and tintable
  renditions.
- **Help and first run.** ⌘? help window and a one-time welcome sheet covering
  read-only files, adding a folder and global activation.
- **About panel.** Studio byline, version, build number, copyright and a
  repository link in the standard macOS About panel; local builds also show a
  development timestamp.
- **Style dedupe.** Family counts are unique styles, not files. One preferred
  file per style (readable, non-WEB, OTF then TTF, path order); the family
  checkbox activates all preferred styles. Alternates are marked in the sheet.
  Placeholder name tables (`false`, `none`, …) are ignored, which removes the
  bogus Fontshare WEB families.
- **Scoped reload.** The toolbar reload scans the selected folder or subfolder
  only and skips the snapshot rebuild when the scan finds no changes.
- **Repo hygiene.** No fonts, databases, signing material or generated icons are
  tracked; `scripts/ci.sh` rejects forbidden files.
- **Real-window perf capture.** `scripts/perf-window.sh` records App Launch and
  Animation Hitches traces; `scripts/perf-launch.sh` reports a three-run launch
  median; `scripts/perf-scroll.sh` records list/grid Core Animation commits and
  samples RSS without manual scrolling. `docs/PERF.md` defines the protocol and
  `BENCH.md` records the results.
- **In-app help.** A ⌘? Help window covers the library, activation, previews,
  warnings, Google Fonts and known limits; `--headless help` renders it.
- **List container.** Fixed-height SwiftUI lazy stack chosen over `NSTableView`
  by `--headless list-spike`; the real browser re-measures in Phase 2.
- **Core skeleton.** SwiftPM package, GRDB schema with WAL, and `LibraryLocation`
  for the default database path.
- **Font parser.** Reads `head`, `hhea`, `OS/2`, `name`, `fvar`, handles `.ttc`
  collections, and normalizes metrics by units per em. Damaged data throws, never
  crashes.
- **Scanner.** Prefetched resource keys, stamp-map delta detection, bounded
  parallel parse, removed files marked missing, one transaction per scan.
- **Catalog and CLI.** Immutable family/face snapshot with in-memory search;
  `urfonts-cli index`, `search`, `stats`; fixture library indexes and rescans
  inside the budget.
- **Browser shell.** Sidebar with All Fonts, Active, Hosts, folders, warnings,
  collections, toolbar search, list/grid toggle and filters.
- **Rows and previews.** Uniform family rows whose height fits the longest
  visible sample, fixed-height grid tiles, one `CTLine` per row in `Canvas`,
  `FontLoader` LRU with process-local CTFonts, variable-font badge.
- **Preview face identity.** Catalog faces resolve through `FontLoader` by
  PostScript name; a variable font or collection never previews or maps glyphs
  from a named instance of another face.
- **Preview settings.** Sample text, size, text color and background color,
  applied live to every row and tile.
- **Browser snapshot.** `--headless browser` renders the real window offscreen,
  asserts it never activates, and writes a PNG.
- **App bundle.** `scripts/build-app.sh` assembles and ad-hoc signs
  `build/UrFonts.app` so the app launches as a normal foreground app.
- **Sidebar selection.** All Fonts and folders use a real selection enum, so
  every row selects and highlights.
- **Footer layout.** Detail content and the status bar are a pinned VStack; the
  no-results state no longer lifts the footer or leaves a gap.
- **Preview sizing.** One CTFont per face; size changes derive with
  `CTFontCreateCopyWithAttributes`, so the slider cannot blank or reload previews.
- **Grid fitting.** Tiles honor the sample size, shrink only for tile height and
  truncate with ASCII periods; list rows wrap and truncate.
- **Folder management.** Remove Folder with confirmation, `urfonts-cli folders`
  and `remove-folder`, and `split-folder` to adopt existing rows into subfolders
  without re-reading fonts.
- **Dropbox library split.** The Dropbox root was replaced by its font folders,
  keeping parsed data.
- **Activation engine.** Actor with activate, deactivate and reconcile; success
  measured with `CTFontManagerGetScopeForURL`; every confirmed face journaled.
- **Activation safety.** System Fonts folders are skipped and locked; library
  files with duplicate PostScript names activate together; an installed
  PostScript owner is an orange warning; re-parse preserves the journal.
- **Activation UI.** Trailing activation square on rows and tiles with none,
  partial, all and installed states; click activates or deactivates the whole
  family.
- **Watcher.** FSEvents carries file/directory flags and event IDs; file events
  delta-scan, directory events scan their subtree, and dropped/root events force
  a full root scan. Focus-gated sweeps and a persisted `sync_cursor` replay close
  the gap across relaunches.
- **Scanner.** One `stat` per item for type, size, inode, mtime and dataless
  state; stamp-map delta detection, bounded parallel parse, removed files marked
  missing, one transaction per scan. Already-cloud rows are not rewritten.
- **Focus-gated scanning.** No automatic scan runs while the app is inactive or
  the session is locked. Buffered FSEvents paths apply on activation; cloud
  provider roots full-scan only after focus, at most once per six hours. A scan
  in flight is cancelled when focus is lost.
- **Delta snapshot patch.** Deltas of up to 200 changed files rebuild only the
  affected families and merge them into the previous snapshot; larger deltas,
  fallback-name mode and family-key collisions fall back to a full rebuild.
- **CLI inspection.** `urfonts-cli inspect` reports the SFNT faces the scanner
  stores, not every CoreText named instance of a variable font.
- **Scan serialization and safe errors.** One shared `LibraryScanner` actor
  serializes watcher, sweep, rescan and import scans. `apply` reuses a globally
  existing file row instead of inserting a duplicate. Raw database errors are
  logged and replaced with safe UI text; no SQL reaches an alert.
- **Cloud placeholders and errors.** Online-only placeholders are skipped with
  `skippedCloud`; files never indexed create no row and no warning. Indexed files
  that become online-only keep their faces and show as unavailable. Materialized
  files return on the next scan. Timeouts and offline failures map to a retryable
  cloud message through `CloudAccess`.
- **Watched folders in the UI.** Add Folder offers Watch or One-time Scan;
  sidebar eye icon and Watch/Stop Watching actions.
- **Canonical paths.** Scanner and watcher agree on `realpath`; delta scans
  touch only the changed paths.
- **Font page.** Double-click or context menu opens a sheet with a large preview,
  style list with per-style activation, variable axes, info, reveal and copy.
  Each style row has a context menu for Copy Filename, Copy PostScript Name,
  Copy File Path and Reveal in Finder. The Info actions include Copy Family
  Name. The header shows style and file counts; Info is labeled Preview File and
  names the preview style.
- **Variable preview.** Axis sliders rebuild the CTFont from a variation
  descriptor; preview updates live.
- **Glyph map.** Character grid from `CTFontCopyCharacterSet`, search by
  character or code point, click copies the character, context menu copies the
  code point.
- **Naming fallback.** A setting substitutes the file stem for punctuation-only
  family names and `Regular` for punctuation-only styles; applied at snapshot
  build, no rescan.
- **Saved samples.** Named preview samples stored in SQLite with text, size and
  hex colors. Preview text is the first field, autofocused from ⌘E; picking a
  sample applies it, Update stores edits, Save as Sample always creates a new one.
- **Scroll performance.** Per-tick `@State` writes moved to a reference-type
  cache; filtered rows are a stored array rebuilt only on input changes; search
  scans UTF-8 bytes. The status line and window subtitle report fonts in the
  current sidebar scope. Offscreen row-step benchmark stays near one frame at
  the median on the full library.
- **Facet filters.** Static versus variable, has italic, has bold, script, all
  combined with text search; logic lives in `CatalogFilter` and is unit-tested.
- **Coverage index.** `cmap` parsing for formats 4 and 12, script mask and exact
  codepoint ranges per face, batched background indexer, CLI `index-coverage`,
  and an Index Coverage action in the filter popover.
- **Character filter.** "Contains characters" requires every scalar in the
  loaded ranges; filters combine with script, kind, italic and bold.
- **Collections.** Append-only `collections.sqlite3` via `UrFontsUserData`;
  create, rename, delete; add or remove a family from the row context menu;
  sidebar selection filters by collection; entries survive a missing font.
  Context menu activates or deactivates all stored faces. The list is always
  alphabetical because there is no drag reordering.
- **Collection isolation.** The library scanner, watcher, snapshot patcher and
  CLI cannot compile against or open the collection store. Reparse, deletion,
  ignore, missing cleanup and folder removal cannot alter collection data.
- **Collection backup cadence.** Launch and every 120 seconds call
  `backupIfChanged()`: one read-only sequence check when unchanged, one verified
  `VACUUM INTO` backup when events changed. Backups are not pruned.
- **Nested folders.** The sidebar mirrors indexed directories with native
  List/OutlineGroup rows, path-prefix selection, family counts, and watched
  icons.
- **Add Fonts.** Picker and Finder drop add individual files; files inside an
  indexed folder join it, outside files get a parent-directory root.
- **Folder exclusions.** Ignore This Folder and Settings → Ignored Folders share
  one list: resolved paths, add/remove, warnings before an overlapping add,
  deactivation, row deletion, and skipped full/delta scans. The list persists as
  `excluded_path` rows in the library database. FontBase cache suggestions come
  from a manager-agnostic detector protocol.
- **Nested roots.** Deepest indexed root owns each file; adding a nested root
  adopts rows, parent scans skip deeper subtrees, and removal re-parents rows to
  the deepest remaining ancestor.
- **Missing cleanup.** Remove Missing Entries in Warnings deletes stale rows
  after confirmation. Collection entries are in the separate user-data store
  and are unaffected. No file on disk is touched.
- **Warnings.** Live duplicate PostScript names and missing files, grouped in
  collapsible disclosure sections, with right-click copy and reveal/copy-path.
  Duplicate names are informational; activation is still allowed.
- **Per-file availability.** Same-style static alternate copies stay disabled
  and name the preferred file. Different styles that share a PostScript name
  remain activatable; an installed font with the same name is marked orange.
  A variable-file alternate is activatable: it deactivates the family's active
  faces first and replaces the static styles with its named instances. Missing
  and installed files are distinct states.
- **No font fallback.** Previews draw primary runs normally and render fallback
  runs as the primary font's `.notdef`; script samples are selected from the
  drawn face's complete coverage, never a family-wide union.
- **System font visibility.** Show system fonts defaults on; the Filters toggle
  hides families whose faces all live under `/System/Library/Fonts`.
- **System name display.** Apple's leading dot is stripped for display when the
  whole family is a system family.
- **Sorting.** Families sort by displayed name, so stripped system names sit
  alphabetically instead of at the top.
- **Preview presets.** Alphabet, AaBbCcDdEeFf, pangram and numbers; selectable
  without changing size.
- **Preview layout.** List rows wrap to two or four lines with ink-based line
  spacing and grow with the size slider and the longest script sample in the
  visible set; grid tiles stay single-line, honor the size, and truncate. Size
  slider lives in the status bar (12-108 pt) so it keeps the accent tint. The
  42 pt default sits at the visual midpoint: `PreviewSizeScale` maps 12-42 to the
  lower half and 42-108 to the upper half, so a linear slider never reads as if
  the default were the low end.
- **Appearance setting.** System default, Light and Dark, persisted as
  `urfonts.appearance` and applied through `NSApp.appearance`.
- **Missing glyphs.** Preview rendering replaces CoreText fallback runs with the
  primary font's `.notdef`. The CoreText glyph test covers missing-character
  mapping; the headless render covers the drawn result.
- **OpenType feature display.** GSUB/GPOS feature tags read per face off the
  main actor and listed on the font page with readable names; stylistic sets and
  character variants numbered.
- **Google Fonts provider.** Runtime catalog from the public metadata endpoint,
  TTF files from the official `google/fonts` repository, license copied, cache
  under Application Support, downloads indexed as a hidden managed folder.
  Hosts use the library list/grid rows, shared search and view picker, inline
  subset previews from the configured sample, and library activation controls
  with download progress. The family sheet lists every style with its own
  preview; variable families map styles to their owning file. Standard license
  bodies get a readable label. CLI `google-catalog` and `google-download`.
- **Contrast-aware separators.** List and grid separators use a neutral gray
  chosen from the preview background luminance, not the app appearance.
- **Color swap.** One button swaps preview text and background colors.
- **Consistent counts.** Sidebar rows, folder tree nodes and collections count
  fonts (faces), matching All Fonts; file counts moved to the tooltip.
- **Export/Import Settings.** Versioned JSON (`urfonts-settings.json`) with
  folders, collections (fonts by PostScript name), samples and preview settings;
  designed for a user's dotfiles repo.
- **Broken-name fallback.** Names with no letter or digit, including `.` plus
  control characters, fall back to filename, full name, then PostScript name.
- **Glyph sections.** The map has a Unicode section picker, search and SVG copy
  alongside character and code-point copy.
- **Script-aware previews.** CJK, Hangul, Kana, Arabic, Hebrew, Devanagari and
  Thai faces preview in their own script once coverage is indexed. The sample
  follows the face being drawn, so a mixed-coverage family uses each face's own
  sample and never borrows a sibling's script. Latin and Latin-plus-Greek/Cyrillic
  keep the user sample.
