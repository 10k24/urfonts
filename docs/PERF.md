# Real-window performance

The headless harness measures layout and display offscreen. It cannot measure the
Core Animation commit a visible window performs. These checks close that gap.
Record results in `BENCH.md` with the machine, OS, toolchain and library size.

## Before measuring

- `./scripts/ci.sh` is green.
- Power is connected, Low Power Mode is off, and no other heavy app is running.
- The Release bundle is current: `./scripts/build-app.sh`.
- The real library is indexed and the warm snapshot has been built once.

## Warm launch

The automated pass records three App Launch traces and reports the median time
from process start to the initial frame:

```sh
./scripts/perf-launch.sh 3
```

This is not a first-painted-row measurement; the App Launch template stops at
the initial frame. For the manual trace:

```sh
./scripts/perf-window.sh launch 20
```

Read the launch duration to first frame. Budget: under 400 ms from launch to the
first painted row. Run it three times and keep the median.

## List scroll

The automated pass drives the real browser window and records Core Animation
Commits:

```sh
./scripts/perf-scroll.sh 30
```

It builds the app, launches the internal `--perf-scroll` driver, records for 30
seconds, samples RSS every 200 ms, then opens the trace. No manual scrolling or
focus is required. Use the commit-interval table for app main-thread commit
durations. The gap between commits includes the driver's own 60 Hz wait, so it is
not a frame-time gate; the `scrollStep`, `rowFont` and `rowLayout` signposts
isolate app work. Display-wide frame lifetimes from the Hitches instrument are
not a substitute for the manual trackpad protocol.

The run prints RSS p50, p95 and max at the end. Budget: under 300 MB.

For hitch counts and a manual trackpad pass:

1. Open `build/UrFonts.app`, choose All Fonts, List, and the 42 pt sample.
2. Run:

```sh
./scripts/perf-window.sh scroll 30
```

3. Scroll the list continuously up and down with a trackpad for the full
   recording.
4. In the `Animation Hitches` trace, record hitch time ratio, hitch count and
   longest hitch. A hitch longer than 8.3 ms is a missed frame.

Repeat for a search result and for a collection with a few hundred families.

## Grid scroll

The automated pass runs the same driver in grid mode:

```sh
./scripts/perf-scroll.sh 30 --grid
```

Use the commit-interval table for grid commit durations and the printed RSS
figures. The budget is 60 fps; commit work must stay under 8.3 ms. For a manual
trackpad pass, select Grid, record with `./scripts/perf-window.sh scroll 30`, and
read FPS and the longest hitch. Keep the grid at four columns if the window is
wide enough.

## Steady RSS

The automated list and grid runs already sample RSS every 200 ms and print p50,
p95 and max. Budget: under 300 MB.

For a manual sample after a 30-second scroll:

```sh
pid=$(pgrep -n -f 'UrFonts.app/Contents/MacOS/UrFonts')
while kill -0 "$pid" 2>/dev/null; do
  ps -o rss= -p "$pid"
  sleep 1
done
```

Stop the loop after a minute. Divide the kilobytes by 1024 for MiB. Budget: under
300 MB steady, flat with library size.

## Background CPU

Automatic scanning is focus-gated. With Ur Fonts inactive or the session locked,
no folder is enumerated and no database row is written. FSEvents may buffer
paths; they are applied when the app becomes active. Cloud provider roots get no
automatic full scan until focus, at most once per six hours while focused.

On relaunch, a valid FSEvents cursor replays changes since the last applied
event instead of rescanning watched roots. A missing or invalid cursor falls
back to the launch rescan.

Verify on a running build after startup settles:

1. Activate another app so Ur Fonts is not frontmost.
2. Watch `last_scan_at` in the library database; it must not change.
3. Sample the process with `top -l 2 -pid <pid> -stats pid,cpu`. Idle CPU must
   stay under 5%.

Do not measure while the initial scan or an explicit rescan is running.

## Activation

`./scripts/register-spike.sh` registers and unregisters real fonts through fontd.
Run it only when that is acceptable on the machine. Budget: one family to
confirmed scope under 250 ms.

## Record

Copy the numbers into `BENCH.md` under Real-window results. Keep the historical
fixture and offscreen rows separate. Add the method and any caveat next to the
table, including which template produced each number. Do not adjust a budget to
make a run pass; fix the cause or record the miss.
