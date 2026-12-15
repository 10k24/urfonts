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
- **Sidebar row inset.** Flat sidebar rows keep extra leading padding from the
  outline gutter; fix and verify in a live window.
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
- **Attribution.** `NOTICE` records third-party dependencies, derived code and
  bundled data licenses.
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
- **Real library.** Provider-backed folders are indexed and were split from the
  provider root without re-reading. Still needs a spot check of parsed names
  after the file-name fallback, and a timed full rescan per folder.
- **Real window scroll.** Real-window commit and signpost timings are recorded
  in `BENCH.md`. First-paint-to-row timing and steady RSS under an actual
  trackpad drag still need verification.
- **Bug batch after first launch.** All Fonts selection, grid fitting, slider
  smoothness and the no-results footer were fixed and checked in headless
  captures; each still needs one pass in the live window.
- **Duplicate metadata in third-party files.** A file can carry another font's
  name table, so its filename can disagree with its family and PostScript names
  and it groups with the family named in the metadata. This is font metadata,
  not a preview-cache leak. The detail page shows each file path and marks the
  shared PostScript name. Never rewrite the font file.
- **Duplicate file versions.** Versioned copies of a family show their own
  preview and checkbox; a missing installed copy is disabled as missing, and
  activating the preferred copy disables the same-style alternate. Different
  styles that share a PostScript name can activate together.
- **Duplicate PostScript styles.** Activate a family whose styles all share one
  PostScript name; every preferred style must register and journal. An installed
  font that owns the name stays an orange warning and remains activatable.
- **Activation in the real app.** Click a library family, confirm another app
  sees the font, quit and relaunch, and confirm the dot and journal survive.
  No fontd integration test runs in CI.
- **Watching a real folder.** Drop a font into a watched folder and confirm it
  appears within the debounce without a full rescan. Quit, change a watched
  folder while closed, and relaunch: confirm cursor replay applies the delta
  without a full scan, and that no scan runs while the app is backgrounded.
  Confirm the rare cloud sweep still reconciles materialized files.
- **Cloud placeholders.** Dataless and online-only placeholders are skipped with
  `skippedCloud`; files never indexed create no row and no warning. Indexed files
  that become online-only keep their faces and show as unavailable; materialized
  files index normally. Covered with an injected placeholder predicate. Still
  needs one real cloud-synced folder and a read-timeout check.
- **Cloud access errors.** URLError and POSIX timeout/offline failures map to a
  retryable cloud message and raise an alert after a scan. Needs a real
  disconnected/timeout check against a provider-backed folder.
- **Coverage on the real library.** Index the full library and confirm the time
  is acceptable on cloud-backed folders; check that script filters and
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
  the count changes and leading dots disappear from Apple families. Confirm a
  former "." family now shows its filename or real name.
- **Presets and sorting.** Check the four presets wrap or truncate correctly in
  list and grid, the status bar size slider is independent, and system families
  sort alphabetically with dots stripped.
- **Settings round trip.** Export settings, quit, clear a folder/collection,
  import, and confirm folders, collections, samples, preview and ignored folder
  paths return.
- **No font fallback.** Type Arabic or another unsupported string into a Latin
  font preview; missing characters show the font's `.notdef`, never another
  installed font. The Arabic auto-sample is not chosen unless the drawn face
  covers every sample character, including in a family that mixes a Latin-only
  preferred file with a script-covering sibling.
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
  weight changes interpolate smoothly on a real variable font.

## Done

- **Fixture library.** `FixtureGen` writes valid TTFs with unique metadata for tests and benchmarks.
- **Headless harness.** Offscreen scenarios exercise production views and assert the process never activates.
- **CI gate.** `scripts/ci.sh` runs tests, Release build, fixture budgets, headless scenarios and bundle assembly.
- **Project docs.** Architecture, contributing, changelog, performance and release docs track current behavior.
- **Bench harness.** `scripts/bench.sh` and `--headless bench` record release measurements in `BENCH.md`.
- **Index, search and delta gate.** CI enforces cold-index, one-file delta and search latency budgets.
- **Release templates.** Bug and feature issue forms, a pull request checklist and a versioning policy.
- **Release DMG.** `scripts/make-dmg.sh` builds and verifies a DMG and optionally signs and notarizes it.
- **App icon artwork.** UR mark compiled into `Assets.car` and the legacy `.icns` with light, dark and tinted variants.
- **Help and first run.** ⌘? help window and a one-time welcome sheet cover read-only files, folders and global activation.
- **About panel.** Studio byline, version, build number, copyright and repository link; local builds show a development stamp.
- **Style dedupe.** Families count unique styles, prefer one file per style and mark alternates; placeholder-only names are ignored.
- **Scoped reload.** Toolbar reload scans the selected folder or subfolder and skips snapshot rebuilds on unchanged scans.
- **Repo hygiene.** CI rejects fonts, databases, signing material and generated icons in the tree.
- **Real-window perf capture.** Scripts record launch, list/grid commits and RSS; protocol and results live in `docs/PERF.md` and `BENCH.md`.
- **In-app help.** The ⌘? Help window covers the library, activation, previews, warnings, Google Fonts and known limits.
- **List container.** Fixed-height SwiftUI lazy stack selected over `NSTableView` by the list spike.
- **Core skeleton.** SwiftPM package, GRDB schema with WAL and canonical default database path.
- **Font parser.** Reads `head`, `hhea`, `OS/2`, `name`, `fvar`, TTC/OTC collections and normalized metrics; damaged data throws safely.
- **Scanner.** One stat per item, stamp-map delta detection, bounded parallel parsing, missing-file status and one transaction per scan.
- **Catalog and CLI.** Immutable family/face snapshot with in-memory search and CLI index, search, stats and coverage commands.
- **Browser shell.** Sidebar scopes, toolbar search, list/grid toggle and filters.
- **Rows and previews.** Uniform family rows and fixed tiles draw one `CTLine` per row in `Canvas` with a bounded `FontLoader` LRU and VF badge.
- **Preview face identity.** Faces resolve by PostScript name, avoiding wrong named-instance previews in variable fonts and collections.
- **Preview settings.** Sample text, size, text color and background color apply live to rows and tiles.
- **Browser snapshot.** `--headless browser` renders the real window offscreen, asserts no activation and writes a PNG.
- **App bundle.** `scripts/build-app.sh` assembles and ad-hoc signs `build/UrFonts.app`.
- **Sidebar selection.** All Fonts and folders use a selection enum so every row selects and highlights.
- **Footer layout.** Detail content and status bar stay pinned; no-results states keep the footer in place.
- **Preview sizing.** Point sizes derive from one cached `CTFont` per face without reopening files or blanking previews.
- **Grid fitting.** Tiles honor sample size, shrink only for tile height and truncate with ASCII periods; list rows wrap and truncate.
- **Folder management.** Remove Folder, folder listing/removal commands and split-folder subfolder adoption preserve parsed rows.
- **Activation engine.** Actor registers, unregisters and reconciles through CoreText with read-back confirmation and one journal row per confirmed face.
- **Activation safety.** Installed fonts stay locked, duplicate library names activate together, installed owners warn, and reparse preserves the journal.
- **Activation UI.** Rows and tiles show none, partial, all and installed states; clicking toggles the family.
- **Watcher.** FSEvents flags and IDs drive file deltas, subtree scans and full resets; focus-gated sweeps and `sync_cursor` replay close relaunch gaps.
- **Focus-gated scanning.** Automatic scans pause when inactive or locked; cloud roots full-scan only after focus and in-flight scans cancel on focus loss.
- **Delta snapshot patch.** Small deltas rebuild only affected families; large batches, fallback names and collisions rebuild fully.
- **CLI inspection.** `urfonts-cli inspect` reports stored SFNT faces, not every CoreText named instance.
- **Scan serialization and safe errors.** One shared `LibraryScanner` serializes work, existing file rows are reused and raw errors stay out of alerts.
- **Cloud placeholders and errors.** Online-only placeholders are skipped or marked unavailable; timeouts map to retryable cloud messages.
- **Watched folders in the UI.** Add Folder offers Watch or One-time Scan with sidebar status and Watch/Stop Watching actions.
- **Canonical paths.** Scanner and watcher share `realpath`, and delta scans touch only changed paths.
- **Font page.** Sheet with large preview, style activation, variable axes, info, reveal/copy actions, style and file counts.
- **Variable preview.** Axis sliders rebuild the `CTFont` with a variation descriptor and update live.
- **Glyph map.** Character grid from `CTFontCopyCharacterSet` with code-point search and copy actions.
- **Naming fallback.** Punctuation-only names fall back to file stem, full name and PostScript name at snapshot build.
- **Saved samples.** Named preview samples store text, size and colors; select, update and save-as-sample workflows persist.
- **Scroll performance.** Scroll bookkeeping avoids per-tick SwiftUI invalidation; search scans UTF-8 bytes and filtered rows are cached.
- **Facet filters.** Static/variable, italic, bold and script filters combine with text search in tested value logic.
- **Coverage index.** Batched `cmap` coverage scan produces script masks and ranges and can be run from CLI or the filter popover.
- **Character filter.** Contains-characters filtering uses loaded coverage ranges and combines with other facets.
- **Collections.** Append-only separate user-data store supports create, rename, delete, family membership, filtering and bulk activation.
- **Collection isolation.** Scanner, watcher, snapshot patcher and CLI cannot compile against or alter collection data.
- **Collection backup cadence.** Launch and periodic checks create a verified backup only when the event log changed.
- **Nested folders.** Sidebar mirrors indexed directories with path-prefix selection, counts and watched icons.
- **Add Fonts.** Picker and Finder drop add files inside or outside indexed folders.
- **Folder exclusions.** Ignored folders share one list with suggestions, confirmation, row deletion and scan skipping.
- **Nested roots.** Deepest indexed root owns each file; adoption and removal re-parent files correctly.
- **Missing cleanup.** Warnings Remove Missing Entries deletes only stale library rows and never touches files or collection data.
- **Warnings.** Duplicate PostScript names and missing files appear in collapsible groups with copy and reveal actions.
- **Per-file availability.** Preferred files and alternates, shared PostScript names, variable alternates, missing and installed states are represented distinctly.
- **No font fallback.** Fallback runs render as `.notdef`; script samples come from the drawn face's full coverage.
- **System font visibility.** Show system fonts defaults on and the Filters toggle hides all-system families.
- **System name display.** Leading dots are stripped for display only when the whole family is a system family.
- **Sorting.** Families sort by displayed name so stripped system names sort in place.
- **Preview presets.** Alphabet, pangram, glyph set and numeral presets change sample text without changing size.
- **Preview layout.** List rows wrap with ink-based spacing; grid tiles stay single-line; the 12–108 pt size slider keeps the accent tint.
- **Appearance setting.** System, Light and Dark persisted as `urfonts.appearance` and applied through `NSApp.appearance`.
- **Missing glyphs.** Preview rendering replaces CoreText fallback runs with the primary font's `.notdef`.
- **OpenType feature display.** GSUB/GPOS tags are read off the main actor and shown with readable numbered names.
- **Google Fonts provider.** Host rows share search, layout and activation controls; styles download and activate with licenses and CSS subset previews.
- **Contrast-aware separators.** List and grid separators choose neutral gray from preview background luminance.
- **Color swap.** One button swaps preview text and background colors.
- **Consistent counts.** Sidebar rows, folder nodes and collections count fonts (faces); file counts live in tooltips.
- **Export/import settings.** Versioned JSON carries folders, collections by PostScript name, samples, preview settings and ignored paths.
- **Broken-name fallback.** Names without letters or digits fall back to filename, full name, then PostScript name.
- **Glyph sections.** Glyph map includes Unicode section picker, search and SVG copy alongside character and code-point copy.
- **Script-aware previews.** Covered scripts preview with their own samples per drawn face, never a sibling's script or family-wide union.
