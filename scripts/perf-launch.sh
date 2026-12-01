#!/usr/bin/env bash
# Repeated App Launch traces. Reports the median time from process start to the
# initial frame; it is not a first-painted-row measurement.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
runs="${1:-3}"
seconds="${2:-20}"
app="$root/build/UrFonts.app"
stamp="$(date +%Y%m%d-%H%M%S)"
python="${PYTHON:-/usr/bin/python3}"

./scripts/build-app.sh >/dev/null

values=()
for run in $(seq 1 "$runs"); do
    trace="$root/build/perf-launch-$stamp-$run.trace"
    xml="$root/build/perf-launch-$stamp-$run.xml"
    pkill -9 -f "$app/Contents/MacOS/UrFonts" || true
    sleep 1
    xcrun xctrace record \
        --template 'App Launch' \
        --launch "$app" \
        --time-limit "${seconds}s" \
        --output "$trace" >/dev/null 2>&1 &
    record_pid=$!
    # --time-limit is not reliable on every launch; stop explicitly.
    sleep "$((seconds + 5))"
    if kill -0 "$record_pid" 2>/dev/null; then
        kill -INT "$record_pid" 2>/dev/null || true
    fi
    wait "$record_pid" || true
    pkill -9 -f "$app/Contents/MacOS/UrFonts" || true
    xcrun xctrace export \
        --input "$trace" \
        --xpath '/trace-toc/run[@number="1"]/data/table[@schema="life-cycle-period"]' \
        > "$xml"
    value="$("$python" - "$xml" <<'PY'
import sys
import xml.etree.ElementTree as ET

root = ET.parse(sys.argv[1]).getroot()
by_id = {element.get("id"): element for element in root.iter() if element.get("id")}

def resolve(element):
    while element is not None and element.get("ref"):
        element = by_id.get(element.get("ref"))
    return element

starts, ends = [], []
for row in root.iter("row"):
    fields = list(row)
    if len(fields) < 6:
        continue
    start = resolve(fields[0])
    duration = resolve(fields[3])
    period = resolve(fields[5])
    if start is None or duration is None or period is None:
        continue
    if not start.text or not duration.text:
        continue
    begin = int(start.text)
    end = begin + int(duration.text)
    starts.append(begin)
    if "Initial Frame Rendering" in (period.get("fmt") or ""):
        ends.append(end)

if not starts or not ends:
    sys.exit(1)
print(f"{(ends[0] - min(starts)) / 1_000_000:.1f}")
PY
)"
    echo "run $run: ${value} ms"
    values+=("$value")
done

printf '%s\n' "${values[@]}" | sort -n > "$root/build/perf-launch-$stamp.txt"
median="$(sed -n "$(( (${#values[@]} + 1) / 2 ))p" "$root/build/perf-launch-$stamp.txt")"
echo "median: ${median} ms to initial frame"
echo "traces: $root/build/perf-launch-$stamp-*.trace"
