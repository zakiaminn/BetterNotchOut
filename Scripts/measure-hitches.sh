#!/usr/bin/env bash
# Measures dropped frames during island open/close transitions against the PRD §6 budget
# (at most 2 per transition).
#
# Launches a build that listens for Terminal commands (Debug, or Release built with
# SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG), records Instruments' Animation Hitches template plus
# signposts while toggling the island, then prints one row per transition from
# Scripts/hitch-report.py. Exits 1 when the median transition is over budget.
#
# Usage: Scripts/measure-hitches.sh <path/to/BetterNotchOut.app> [toggles] [output-dir]
# Leave the pointer over the notch's display and the Mac alone while it runs (about 45 s).

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail
# Job control, so background jobs keep SIGINT and the recording can be stopped like Ctrl-C.
set -m

# The app bundle to measure.
APP="${1:?usage: $0 <path/to/BetterNotchOut.app> [toggles] [output-dir]}"
# How many toggles: opens and closes alternate, starting with an open.
TOGGLES="${2:-10}"
# Where the trace and exports go.
OUT="${3:-build/hitches}"
# Seconds between toggles: long enough for the slowest spring to settle.
GAP=2.3
# A safety limit for the trace; it's normally stopped right after the last toggle settles.
TRACE_SECONDS=$((20 + TOGGLES * 5))
# The folder holding this script, for the report helper and the command script.
HERE="$(cd "$(dirname "$0")" && pwd)"

# Start from an empty output folder; xctrace refuses to overwrite a trace.
rm -rf "$OUT"
# Create it.
mkdir -p "$OUT"
# Quit any copy already running, so the new one isn't refused as a second instance.
pkill -x BetterNotchOut 2>/dev/null || true
# Give it a moment to leave.
sleep 1
# Launch the executable directly so we learn its process ID.
"$APP/Contents/MacOS/BetterNotchOut" >/dev/null 2>&1 &
# Its process ID.
PID=$!
# Let it put the island on screen and go idle.
sleep 3
# Tell the user what's happening.
echo "recording pid $PID: $TOGGLES toggles ${GAP}s apart…"
# A marker, so the raw recording Instruments leaves in the temp folder can be found afterwards.
touch "$OUT/.started"
# Record hitches and signposts (the island's transition intervals) from the running app.
xcrun xctrace record --template 'Animation Hitches' --instrument 'Points of Interest' --attach "$PID" \
    --time-limit "${TRACE_SECONDS}s" --output "$OUT/hitches.trace" >"$OUT/record.log" 2>&1 &
# The recorder's process ID, to wait for it.
RECORDER=$!
# Keep the app's log, which says why each transition happened.
/usr/bin/log stream --level debug --predicate 'subsystem == "io.github.zakiaminn.betternotchout"' >"$OUT/app.log" &
# The log watcher's process ID, to stop it.
WATCHER=$!
# Give Instruments time to attach before the first transition.
sleep 6
# When the toggles start, to check later that nobody touched the Mac.
STARTED=$SECONDS
# Open and close the island.
for _ in $(seq "$TOGGLES"); do
    # Same as the toggle shortcut.
    "$HERE/island-command.sh" toggle
    # Let the transition settle.
    sleep "$GAP"
done
# Seconds since the last keyboard, mouse or trackpad input.
IDLE=$(ioreg -c IOHIDSystem | awk '/HIDIdleTime/ && !seen {print int($NF / 1000000000); seen = 1}')
# Input during the run moves the pointer or clicks, which skews the count.
if ((IDLE < SECONDS - STARTED)); then
    # Warn rather than fail; the numbers may still be useful.
    echo "warning: someone used the keyboard or pointer during the run" >&2
fi
# Stop the log watcher.
kill "$WATCHER" 2>/dev/null || true
# Stop the recording the way Ctrl-C would, so it saves.
kill -INT "$RECORDER" 2>/dev/null || true
# Wait for the trace to be written.
wait "$RECORDER" || true
# Quit the app.
kill "$PID" 2>/dev/null || true
# Instruments leaves several gigabytes of raw data in the temp folder per run; remove this run's.
find "${TMPDIR:-/tmp}" -maxdepth 1 -name 'instruments*.ktrace' -newer "$OUT/.started" -delete
# The table of contents: start date and the tables recorded.
xcrun xctrace export --input "$OUT/hitches.trace" --toc >"$OUT/toc.xml"
# The hitches, one row per late frame.
xcrun xctrace export --input "$OUT/hitches.trace" \
    --xpath '/trace-toc/run[@number="1"]/data/table[@schema="hitches"]' >"$OUT/hitches.xml"
# The signposts: the island's transitions.
xcrun xctrace export --input "$OUT/hitches.trace" \
    --xpath '/trace-toc/run[@number="1"]/data/table[@schema="os-signpost"]' >"$OUT/signposts.xml"
# The app's frame updates, to check Instruments really saw it draw.
xcrun xctrace export --input "$OUT/hitches.trace" \
    --xpath '/trace-toc/run[@number="1"]/data/table[@schema="hitches-updates"]' >"$OUT/updates.xml"
# One row per transition, with a budget verdict as the exit status.
python3 -I "$HERE/hitch-report.py" "$OUT/hitches.xml" "$OUT/signposts.xml" "$OUT/updates.xml"
