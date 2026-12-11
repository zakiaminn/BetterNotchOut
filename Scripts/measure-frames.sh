#!/usr/bin/env bash
# Measures missed and uneven frames during island open/close transitions, as the display shows
# them, against the PRD §6 budget (at most 2 dropped frames per transition).
#
# Launches a build that listens for Terminal commands (Debug, or Release built with
# SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG), records the app's own windows at the top of the main
# display with ScreenCaptureKit while toggling the island, and prints one row per transition from
# Scripts/frame-pacing.swift. Exits 1 when the median transition misses more than 2 frames.
#
# Usage: Scripts/measure-frames.sh <path/to/BetterNotchOut.app> [toggles] [verbose]
# BNO_ARGS passes launch arguments, which override settings for this run only without saving them,
# e.g. BNO_ARGS='-feature.sample.enabled <true/>' to open on the Sample tab.
# Needs Screen Recording permission for the app running this script. Leave the Mac alone while it
# runs (about 30 s); the island must be on the main display.

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail

# The app bundle to measure.
APP="${1:?usage: $0 <path/to/BetterNotchOut.app> [toggles] [verbose]}"
# How many toggles: opens and closes alternate, starting with an open.
TOGGLES="${2:-10}"
# Any third argument lists every frame's step.
VERBOSE="${3:-}"
# Seconds between toggles: long enough for the slowest spring to settle.
GAP=2.3
# The folder holding this script, for the measuring tool's source.
HERE="$(cd "$(dirname "$0")" && pwd)"
# The repository root.
ROOT="$(cd "$HERE/.." && pwd)"
# Where the compiled tool goes (gitignored).
TOOL="$ROOT/build/tools/frame-pacing"

# Make the build folder.
mkdir -p "$(dirname "$TOOL")"
# Compile the tool when it's missing or older than its source.
if [[ ! -x "$TOOL" || "$HERE/frame-pacing.swift" -nt "$TOOL" ]]; then
    # Optimized: it sums a few hundred thousand pixels per frame.
    xcrun swiftc -O "$HERE/frame-pacing.swift" -o "$TOOL"
fi
# Quit any copy already running, so the new one isn't refused as a second instance.
pkill -x BetterNotchOut 2>/dev/null || true
# Give it a moment to leave.
sleep 1
# Launch arguments for this run, split on spaces (none by default).
read -r -a LAUNCH_ARGS <<<"${BNO_ARGS:-}"
# Launch the executable directly so we learn its process ID.
"$APP/Contents/MacOS/BetterNotchOut" ${LAUNCH_ARGS[@]+"${LAUNCH_ARGS[@]}"} >/dev/null 2>&1 &
# Its process ID.
PID=$!
# Let it put the island on screen and go idle.
sleep 3
# Tell the user what's happening.
echo "recording pid $PID: $TOGGLES toggles ${GAP}s apart…"
# When the toggles start, to check later that nobody touched the Mac.
STARTED=$SECONDS
# Record and toggle; keep its verdict for the end.
STATUS=0
# The tool posts the toggles itself, so it knows exactly when each one went out.
"$TOOL" "$PID" "$TOGGLES" "$GAP" ${VERBOSE:+verbose} || STATUS=$?
# Seconds since the last keyboard, mouse or trackpad input.
IDLE=$(ioreg -c IOHIDSystem | awk '/HIDIdleTime/ && !seen {print int($NF / 1000000000); seen = 1}')
# Input during the run moves the pointer or clicks, which skews the count.
if ((IDLE < SECONDS - STARTED)); then
    # Warn rather than fail; the numbers may still be useful.
    echo "warning: someone used the keyboard or pointer during the run" >&2
fi
# Quit the app.
kill "$PID" 2>/dev/null || true
# Pass on the verdict.
exit "$STATUS"
