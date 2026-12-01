#!/usr/bin/env bash
# Automated real-window scroll trace. Launches the app with the perf scroll
# driver, attaches Instruments, samples RSS, and stops after the requested window.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

seconds=30
mode=list
for argument in "$@"; do
    case "$argument" in
        --grid)
            mode=grid
            ;;
        ''|*[!0-9]*)
            echo "usage: scripts/perf-scroll.sh [seconds] [--grid]" >&2
            exit 1
            ;;
        *)
            seconds="$argument"
            ;;
    esac
done

app="$root/build/UrFonts.app"
stamp="$(date +%Y%m%d-%H%M%S)"
trace="$root/build/perf-commits-$mode-$stamp.trace"
rss_log="$root/build/perf-rss-$mode-$stamp.txt"
ready="${TMPDIR:-/tmp}/urfonts-perf-ready-$stamp"

./scripts/build-app.sh >/dev/null
pkill -9 -f "$app/Contents/MacOS/UrFonts" || true
sleep 1

launch_args=(--perf-scroll "$ready")
if [ "$mode" = grid ]; then
    launch_args+=(--grid)
fi
open -n "$app" --args "${launch_args[@]}"
for _ in $(seq 1 150); do
    [ -f "$ready" ] && break
    sleep 0.2
done
if [ ! -f "$ready" ]; then
    echo "perf scroll driver did not become ready" >&2
    pkill -9 -f "$app/Contents/MacOS/UrFonts" || true
    exit 1
fi

pid="$(pgrep -n -f "$app/Contents/MacOS/UrFonts")"
if [ -z "$pid" ]; then
    echo "could not find the running app" >&2
    exit 1
fi

echo "Recording Core Animation Commits for ${seconds}s. mode=$mode pid=$pid"
echo "trace: $trace"
xcrun xctrace record \
    --instrument 'Core Animation Commits' \
    --attach "$pid" \
    --output "$trace" &
record_pid=$!

(
    while kill -0 "$record_pid" 2>/dev/null; do
        rss="$(ps -o rss= -p "$pid" 2>/dev/null | tr -d ' ' || true)"
        if [ -n "$rss" ]; then
            echo "$rss" >> "$rss_log"
        fi
        sleep 0.2
    done
) &
rss_pid=$!

sleep "$seconds"
if kill -0 "$record_pid" 2>/dev/null; then
    kill -INT "$record_pid" 2>/dev/null || true
fi
wait "$record_pid" || true
kill "$rss_pid" 2>/dev/null || true
wait "$rss_pid" 2>/dev/null || true
pkill -9 -f "$app/Contents/MacOS/UrFonts" || true

du -sh "$trace" 2>/dev/null || true

if [ -s "$rss_log" ]; then
    sort -n "$rss_log" -o "$rss_log.sorted"
    count="$(wc -l < "$rss_log.sorted" | tr -d ' ')"
    p50_line=$(( (count + 1) / 2 ))
    p95_line=$(( (count * 95 + 99) / 100 ))
    max_line="$count"
    p50="$(sed -n "${p50_line}p" "$rss_log.sorted")"
    p95="$(sed -n "${p95_line}p" "$rss_log.sorted")"
    max="$(sed -n "${max_line}p" "$rss_log.sorted")"
    awk -v p50="$p50" -v p95="$p95" -v max="$max" \
        'BEGIN { printf "RSS MiB p50=%.1f p95=%.1f max=%.1f\n", p50 / 1024, p95 / 1024, max / 1024 }'
fi

open "$trace"
