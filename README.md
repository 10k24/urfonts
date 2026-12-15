# Ur Fonts

A native macOS font manager for very large libraries. Browse, preview and
activate fonts in place, and keep folders in sync without copying or modifying a
font file.

Built for libraries with tens of thousands of fonts: family-first rows,
uniform-height CoreText previews, in-place activation and a delta scanner.

[![CI](https://github.com/10k24/urfonts/actions/workflows/ci.yml/badge.svg)](https://github.com/10k24/urfonts/actions/workflows/ci.yml)

**Status:** pre-release. **Source only:** no `.app` or DMG binaries are
published. Build from source with Xcode 26 or newer.

## What works

- Index watched or static folders, seed the standard macOS font folders, add
  files individually or by drop, and keep font files read-only. Automatic scans
  pause while the app is inactive or locked; relaunches replay FSEvents and
  small deltas patch only the affected families.
- Family-first list and grid for very large libraries, with search, filters,
  sorting and a nested folder tree.
- In-app previews with sample text, presets, size and colors. Unsupported
  characters show `.notdef`; previews never substitute another font.
- Global in-place activation through CoreText, with a journal, launch
  reconciliation, installed-font protection and variable font support.
- Font sheet with styles, per-style activation, file paths, variable axes,
  OpenType feature tags, glyph map and file info.
- Collections sorted alphabetically with bulk activation, plus saved preview
  samples.
- Warnings for duplicate PostScript names and missing files. Cleanup removes
  library rows, never files.
- Google Fonts under Hosts with inline previews, per-style download and
  activation, and saved licenses.
- Settings for appearance, filename fallback and ignored folders, plus versioned
  settings export/import, in-app help, first-run guidance and an About panel.
- Headless test modes that never take focus.

Not there yet: favorites, tags, Quick Look, document preflight, font-cache repair
for re-exported fonts, full GlyphsApp language parity, signed/notarized builds.

## Requirements

- macOS 15 or later
- Xcode 26 or newer, or a Swift 6.2+ toolchain

## Build and run

```sh
git clone https://github.com/10k24/urfonts.git
cd urfonts
./scripts/build-app.sh
open "build/UrFonts.app"
```

No prebuilt apps are published. Build locally from source.

```sh
swift test
./scripts/ci.sh            # deterministic gate
./scripts/test.sh          # ci.sh plus the network Google render
```

## Where your data lives

- **Library database:** `~/Library/Application Support/Ur Fonts/library.sqlite3`.
  Folders, files, faces, activation journal, saved samples and ignored folder
  paths. Index data can be rebuilt from font folders; saved samples and ignored
  paths are user data, so export settings to keep a copy.
- **Collections:** `~/Library/Application Support/Ur Fonts/collections.sqlite3`.
  Append-only user data with no foreign keys to the font index. Automatic
  backups go in `.../Ur Fonts/Backups`; launch and periodic checks write a backup
  only when the event log changed.
- **App preferences:** `~/Library/Preferences/com.10k24.urfonts.plist`.
  Appearance, system-font visibility, file-name fallback, first-run state and
  the selected saved sample. Inspect with `defaults read com.10k24.urfonts`.
- **Google Fonts:** `~/Library/Application Support/Ur Fonts/GoogleFonts` for
  downloads, catalog cache and licenses.
- **Google host previews:** `~/Library/Caches/Ur Fonts/HostPreviews`. Safe to
  delete.
- **Exported settings:** versioned JSON, written wherever you choose.

Font files are never modified, moved or copied. The library stores paths and
metadata only.

## Command line

After building, run the CLI from `.build/release/urfonts-cli` or with
`swift run -c release urfonts-cli`:

```sh
urfonts-cli index <folder> --db <path>
urfonts-cli search <query> --db <path>
urfonts-cli stats --db <path>
urfonts-cli folders --db <path>
urfonts-cli index-coverage --db <path>
urfonts-cli google-catalog
urfonts-cli google-download <family>
```

## Docs

- `docs/ARCHITECTURE.md` — modules and data flow
- `docs/PERF.md` — real-window performance protocol
- `docs/RELEASING.md` — release checklist
- `CONTRIBUTING.md` — setup, gate, style and support
- `CHANGELOG.md` — notable changes
- `BENCH.md` — measured performance
- `AGENTS.md` and `OPEN_ISSUES.md` — invariants and backlog

## Who

Built by [Shakeel Mohamed](https://shakeel.design) at [10k24 Studio](https://10k24.com).

## License

Apache-2.0. See `LICENSE` and `NOTICE`.
