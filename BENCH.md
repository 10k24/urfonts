# Benchmarks

Release-build measurements on the development machine. These are regression
data, not marketing numbers. Re-run the commands before trusting a row after a
code change.

## Environment

- Machine: MacBook Pro (M1 Pro, 16-inch, 2021)
- OS: macOS 27.2
- Toolchain: Xcode 27.2, Swift 6.4.2
- Build: `swift build -c release`
- Real library: 24,184 fonts for the current real-window rows. The historical
  offscreen rows below were measured earlier against 24,901 fonts across 3,211
  families, cloud-synced folders materialized locally. Re-run before comparing
  against the current library.

## Commands

```sh
# Full scripted run against the real library (no indexing)
./scripts/bench.sh --db "$HOME/Library/Application Support/Ur Fonts/library.sqlite3"

# Snapshot load and synchronous search rebuild
.build/release/UrFonts --headless bench

# Real browser rows, one row per scroll step
.build/release/UrFonts --headless scroll --rows

# Worst-case jumps across the list
.build/release/UrFonts --headless scroll

# Cold index of the 23,000-font fixture
.build/release/urfonts-cli index build/fixtures/library --db /tmp/bench.sqlite3

# One-file delta after the index. Touch only a generated fixture file.
touch build/fixtures/library/<file>.ttf
.build/release/urfonts-cli scan-changes build/fixtures/library \
    build/fixtures/library/<file>.ttf --db /tmp/bench.sqlite3

# Real-window launch median, then list and grid commits plus RSS
./scripts/perf-launch.sh 3
./scripts/perf-scroll.sh 30
./scripts/perf-scroll.sh 30 --grid
```

`--headless scroll` measures an offscreen window. It includes layout and display
but not the Core Animation commit a real window performs, so treat its p99 as a
lower bound until a signpost run confirms it. The real-window protocol is in
`docs/PERF.md`.

## Historical results

Recorded before the current real-window pass. The scroll rows use the offscreen
harness against the earlier 24,901-font library; cold index and delta use the
23,000-font fixture. Keep these rows for regression context; they are not the
current real-window gate, and the scroll p99 is a lower bound because the harness
never commits.

| Measurement | Result | Budget | Status |
|---|---|---|---|
| Cold index, 23,000 files | 3.51 s | under 30 s | pass |
| Single-file delta, 23,000-file fixture | 10.12 ms | under 50 ms | pass |
| Snapshot load, real library | 691.3 ms | not a gate | — |
| Search rebuild p50 | 5.65 ms | — | — |
| Search rebuild p99 | 7.03 ms | under 16 ms | pass |
| Scroll rows p50 | 6.51 ms | — | — |
| Scroll rows p99 | 10.28 ms | under 8.3 ms | fail |
| Scroll rows max | 15.25 ms | — | — |
| Scroll RSS p50 | 216.5 MiB | under 300 MB | pass |
| Scroll RSS p95 | 321.6 MiB | under 300 MB | fail |
| Scroll RSS max | 334.2 MiB | under 300 MB | fail |
| Scroll jump p99 | 26.84 ms | — | stress |
| Scroll jump peak RSS | 463.1 MiB | under 300 MB | — |

## Real-window results

Current library: 24,184 fonts. Release build, macOS 27.2. All of these run in an
onscreen window with no manual input.

### Launch

`./scripts/perf-launch.sh 3` records three App Launch traces and reports the
median from process start to the initial frame:

| Measurement | Result | Budget | Status |
|---|---|---|---|
| Launch to initial frame, run 1 | 528.0 ms | — | — |
| Launch to initial frame, run 2 | 694.1 ms | — | — |
| Launch to initial frame, run 3 | 879.8 ms | — | — |
| Launch to initial frame, median | 694.1 ms | under 400 ms to first painted row | not comparable |

The App Launch template stops at the initial frame, so this is not the
first-painted-row budget. Do not read the median as a pass or fail for that gate.

### Background

The app was launched without focus against a copy of the real library database
with every `last_scan_at` forced to zero. This makes every watched root due if a
background scan is possible.

| Measurement | Result | Budget | Status |
|---|---|---|---|
| Unfocused CPU over 80 s | 0.0% | under 5% | pass |
| `last_scan_at` changes | none | none | pass |

The initial scan and explicit rescans run only while focused. Their CPU is not
part of the background budget. On this library the warm full scan now completes
in about 4–5 s; the old five-minute sweep took 3m08s because it fetched multiple
URL resource values per item and rewrote every cloud row. With a valid FSEvents
cursor, a warm relaunch replays deltas and does not full-scan the watched roots.

### Snapshot delta

Release, 23,000-font fixture, one changed file:

| Measurement | Result |
|---|---|
| Patched snapshot | 65.5 ms |
| Full snapshot rebuild | 410.0 ms |

Run with `URFONTS_PATCH_BENCH=1 swift test -c release --filter SnapshotPatch`.
The patch rebuilds only the affected families; the full rebuild remains the
fallback for large deltas.

### List scroll

`./scripts/perf-scroll.sh 30` drives the real browser list and records Core
Animation Commits while sampling RSS. It is deterministic continuous scrolling,
not a trackpad session.

| Measurement | Result | Budget | Status |
|---|---|---|---|
| Commits over 27.2s | 1,190 | — | — |
| Commit duration p50 | 0.07 ms | — | — |
| Commit duration p95 | 2.14 ms | — | — |
| Commit duration p99 | 2.51 ms | under 8.3 ms | pass |
| Commit duration max | 3.14 ms | — | — |
| Commit gap p50 | 18.13 ms | — | driver pacing |
| Commit gap p95 | 69.68 ms | — | driver pacing |
| Commit gap p99 | 108.37 ms | — | driver pacing |
| Commit gap max | 162.00 ms | — | driver pacing |

Commit work is under budget. The gaps include the driver's own 60 Hz wait and
display scheduling, so they are not an app frame-time gate.

A 12-second signpost pass breaks the same scroll into:

| Signpost interval | p99 |
|---|---|
| `scrollStep` work | 5.81 ms |
| `rowFont` load | 6.35 ms |
| `rowLayout` | 1.55 ms |

All are under 8.3 ms. The automated driver is a regression signal, not the manual
trackpad protocol; the display-wide Hitches frame-lifetime table is not used as
an app gate.

RSS sampled every 200 ms through that run:

| Measurement | Result | Budget | Status |
|---|---|---|---|
| List RSS p50 | 213.3 MiB | under 300 MB | pass |
| List RSS p95 | 290.9 MiB | under 300 MB | pass |
| List RSS max | 292.0 MiB | under 300 MB | pass |

### Grid scroll

`./scripts/perf-scroll.sh 30 --grid` runs the same driver in grid mode:

| Measurement | Result | Budget | Status |
|---|---|---|---|
| Commits over 27.2s | 1,632 | — | — |
| Commit duration p50 | 0.07 ms | — | — |
| Commit duration p95 | 0.63 ms | — | — |
| Commit duration p99 | 4.03 ms | under 8.3 ms | pass |
| Commit duration max | 7.11 ms | — | — |
| Commit gap p50 | 18.56 ms | — | driver pacing |
| Commit gap p95 | 21.64 ms | — | driver pacing |
| Commit gap p99 | 23.35 ms | — | driver pacing |
| Commit gap max | 24.36 ms | — | driver pacing |
| Grid RSS p50 | 187.8 MiB | under 300 MB | pass |
| Grid RSS p95 | 221.5 MiB | under 300 MB | pass |
| Grid RSS max | 222.3 MiB | under 300 MB | pass |

Grid commit work and RSS are under budget. The frame-rate budget is at least
60 fps; these commit durations are consistent with it, but the driver's own
pacing is not a display-refresh measurement.

## Notes

- Snapshot load is the database open plus the in-memory catalog build. It is not
  launch to first painted row, which still needs a first-row signpost in a real
  window.
- The historical offscreen RSS rows sample every 200 ms. Their median stayed
  under budget while p95 and max crossed it (row run 334.2 MiB, jump stress
  463.1 MiB). The real-window list and grid runs now stay under 300 MB at p95
  and max as well.
- The historical row-step p99 misses the 8.3 ms budget in the offscreen harness.
  The harness itself fails only above 16 ms, and the jump stress mode fails that
  limit. Do not relax the budget without a real-window measurement and a reason
  in `AGENTS.md`.
- The delta timer starts after the database opens and covers only the scan, not
  FSEvents delivery or process startup. Before this change the scanner loaded
  all 23,000 stamps and the delta measured 50.11 ms; it now loads only the
  changed path and measures 9.13 ms standalone, 10.12 ms in CI.
- Not measured yet: one-family activation and steady RSS under an actual drag.
  `scripts/register-spike.sh` covers a per-font registration sample; the
  automated scroll driver covers deterministic list and grid motion.
- Warm launch is now the three-run median from `scripts/perf-launch.sh`: 694.1 ms
  to the initial frame, runs 528.0, 694.1 and 879.8 ms. The App Launch template
  stops before first painted row, so it does not settle the 400 ms gate. Most
  sampled startup time was AppKit/CoreUI/SwiftUI initialization, not font
  scanning.
- CI enforces the cold-index, delta and search budgets on the 23,000-font
  fixture. The scroll and RSS rows stay local because Instruments needs a GUI
  session.
