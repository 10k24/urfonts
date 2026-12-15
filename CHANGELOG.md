# Changelog

All notable changes are recorded here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project uses
[Semantic Versioning](https://semver.org/spec/v2.0.0.html). Before 1.0, minor
versions may change behavior.

## [Unreleased]

Current pre-release: **0.2**. Source-only; not released.

### Added

- Collections now live in `collections.sqlite3`, an append-only event log owned
  by the `UrFontsUserData` target. The store has no foreign keys to the font
  index, records automatic backups, and is not linked into the scanner or CLI.
  Backups are checked on launch and every 120 seconds through a read-only
  sequence check, then created only when the event log changed.
- Automated real-window performance capture: `scripts/perf-launch.sh` for the
  three-run launch median and `scripts/perf-scroll.sh` for list/grid commits,
  RSS sampling and signpost timing.
- `urfonts-cli inspect` reports the SFNT faces the scanner stores instead of
  every CoreText named instance.
- Folder indexing with static and watched roots, FSEvents deltas, persistent
  event-ID replay, focus-gated fallback sweeps and a nested folder tree built
  from indexed paths.
- Read-only font parsing for `head`, `hhea`, `OS/2`, `name` and `fvar`, including
  TTC/OTC collections and variable font axes.
- Family-first browser with list and grid layouts, fixed-height CoreText rows,
  search by family, style and PostScript name, and kind, italic, bold and script
  filters.
- Preview text, presets and a 12–108 pt size slider in the status bar, with text
  and background colors.
- Global activation through CoreText with a journal, launch reconciliation,
  duplicate PostScript detection and installed-font protection.
- Font sheet with per-style activation, variable axes, glyph map, OpenType
  feature tags, file paths and info.
- Collections with create, rename, delete and bulk activation, always sorted
  alphabetically.
- Saved preview samples with text, size and colors. The selected sample is
  remembered across launches.
- In-app help window (⌘?) covering library behavior, activation, previews,
  warnings, Google Fonts and known limits.
- About panel with the 10k24 Studio credit and a repository link. Local builds
  show a development timestamp and a timestamp build number.
- First-run welcome sheet explaining the read-only model, adding a folder and
  global activation.
- Warnings for duplicate PostScript names and missing files.
- Google Fonts host with inline subset previews, per-style downloads, license
  labels and the same activation controls as local fonts.
- Versioned settings export and import for folders, collections, samples,
  preview settings and ignored folder paths.
- Settings for appearance (System, Light, Dark) and ignored folders, both
  persisted across launches.
- Headless scenarios that render real views offscreen and prove the process never
  takes focus.
- Font sheet style rows have a context menu for copying the filename, PostScript
  name or full path, and revealing the file in Finder. The Info actions include
  Copy Family Name.
- The family sheet header shows style and distinct file counts, and Info is
  labeled Preview File with the preview style named.
- New UR mark app icon with a dark background, compiled into `Assets.car` and the
  legacy `.icns`.
- CI gate covering tests, a Release build, fixtures, CLI round trip, headless
  scenarios and app bundle assembly.

### Changed

- Small deltas patch only the affected catalog families instead of rebuilding
  the full snapshot. The full build remains the fallback for large batches,
  fallback-name mode and family-key collisions.
- The development bundle is now `UrFonts.app`; the executable remains `UrFonts`.
- Toolbar reload is scope-aware: folder and subfolder selections scan only that
  scope, and unchanged scans skip the full snapshot rebuild.
- Default preview text is `Hamburgerfontsiv`.
- Export/import and the filename fallback moved from the preview popover to
  Settings (⌘,).

### Fixed

- Search treats the query as whitespace-separated terms that may appear in any
  order, so `baskerville new itc` and every other word order return the same
  families. Browser, CLI and Google Fonts host search share one matcher.
- Re-parsing a changed file preserves collection membership. Face deletion for a
  re-parse cascaded `collection_item` rows away; collections are now an
  append-only user-data store with no foreign keys to faces, and the legacy rows
  were migrated with a verified backup.
- Background scans no longer run while Ur Fonts is inactive or the session is
  locked. FSEvents buffers paths and applies them on activation. Cloud roots get
  no automatic full scan until focus, at most once per six hours, and already
  cloud rows are not rewritten on every sweep.
- Relaunches replay FSEvents from a stored checkpoint instead of rescanning
  every watched folder. Directory events scan only their subtree. Dropped or
  wrapped events still force a full root scan.
- Family checkboxes activate every unique style. Duplicate OTF/TTF and WEB files
  collapse into one style with a preferred file; alternates remain visible but
  disabled. Placeholder name tables such as `false` no longer create fake
  families or block family activation.
- Library files that share a PostScript name now activate together. An installed
  font that already owns the name is an orange warning, not a block.
- A variable file stays activatable when a static copy is preferred. Activating
  it replaces the family's static styles and exposes distinct named-instance
  PostScript names.
- Activating a family no longer changes its row preview. Representative faces
  are chosen from files only, preferring the upright weight closest to 400.
- Online-only cloud files are skipped without creating warning rows; previously
  indexed files that become online-only remain visible as unavailable.
- Network, timeout and offline failures show a retryable message instead of a
  database or file-system error.
- A file owned by two overlapping roots is moved to one folder rather than
  failing the scan.
- Preview rows no longer reload a font when only the point size changes.
- Family previews no longer show tofu when a sibling file covers a script the
  preview file does not. Sample text follows the face being drawn.
- Variable fonts and collections resolve previews and glyph maps by PostScript
  name. A system collection face no longer shows a named instance of another
  face, including Devanagari rendering as Bangla or tofu.
- Uniform list row height accounts for script samples. A short user sample no
  longer clips Hangul, Devanagari and other script previews at large sizes.
- OpenType feature tags are read off the main actor when the family sheet opens.
- Cmd+Q quits while any sheet is open. SwiftUI sheets prevent app termination
  by default; each sheet opts out with `allowsAppTermination()` (macOS 15.4+).
