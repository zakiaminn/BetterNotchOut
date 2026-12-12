#!/usr/bin/env bash
# Measures BetterNotchOut's idle cost against its budgets.
#
# Samples the running app every 10 s for 7 windows, discards the first window (launch and warm-up
# noise), and prints the median CPU %, wakeups per second and memory of the remaining 6. Exits 1
# when a median is over budget.
#
# CPU and memory come from `top`. Wakeups come from Scripts/wakeups.swift, which reads the kernel's
# count of every timer and interrupt wakeup: `top`'s idle-wakeup column counts only wakeups that
# bring the CPU out of package idle, which on a busy Mac is almost none, so it can read 0 for a
# process waking several times a second. That idle-wakeup count is still shown, for comparison.
#
# Usage: Scripts/measure-idle.sh [process-name]   (default: BetterNotchOut)
# Leave the island closed and the Mac alone while it runs (about 70 s).

# Stop on errors, unset variables and failed pipeline stages.
set -euo pipefail

# The process to measure.
PROCESS_NAME="${1:-BetterNotchOut}"
# Seconds per window.
INTERVAL=10
# Windows kept for the medians.
KEPT_WINDOWS=6
# Budget: CPU percent of one core.
CPU_BUDGET=0.3
# Budget: wakeups per second.
WAKEUP_BUDGET=1
# Budget: memory in megabytes.
MEMORY_BUDGET_MB=50
# The folder holding this script, for the wakeup counter's source.
HERE="$(cd "$(dirname "$0")" && pwd)"
# The repository root.
ROOT="$(cd "$HERE/.." && pwd)"
# Where the compiled wakeup counter goes (gitignored).
TOOL="$ROOT/build/tools/wakeups"

# Find the newest matching process; -x matches the exact name only.
PID="$(pgrep -nx "$PROCESS_NAME" || true)"
# Without a process there's nothing to measure.
if [[ -z "$PID" ]]; then
    # Explain and fail.
    echo "error: $PROCESS_NAME is not running" >&2
    # Non-zero exit for scripts.
    exit 2
fi

# Make the build folder.
mkdir -p "$(dirname "$TOOL")"
# Compile the counter when it's missing or older than its source, before measuring starts.
if [[ ! -x "$TOOL" || "$HERE/wakeups.swift" -nt "$TOOL" ]]; then
    # Optimized, though it only wakes once a window.
    xcrun swiftc -O "$HERE/wakeups.swift" -o "$TOOL"
fi

# top prints a baseline sample first, then one sample per window: baseline + discarded + kept.
SAMPLES=$((KEPT_WINDOWS + 2))
# Tell the user what's happening and for how long.
echo "measuring $PROCESS_NAME (pid $PID): $((SAMPLES - 1)) windows of ${INTERVAL}s, first discarded…"

# A temporary file for the counter's output.
WAKE_FILE="$(mktemp -t measure-idle)"
# Start counting wakeups in the background, sampling at the same moments as top.
"$TOOL" "$PID" "$INTERVAL" "$SAMPLES" >"$WAKE_FILE" &
# The counter's process ID, to wait for it and to stop it if this script stops early.
WAKE_PID=$!
# On any exit, stop the counter if it's still running and remove its file.
trap 'kill "$WAKE_PID" 2>/dev/null || true; rm -f "$WAKE_FILE"' EXIT

# Sample CPU and memory; keep only our process's rows.
RAW="$(top -l "$SAMPLES" -s "$INTERVAL" -pid "$PID" -stats pid,cpu,mem | awk -v pid="$PID" '$1 == pid')"
# Wait for the counter's last sample; it explains on its own if it couldn't read the process.
if ! wait "$WAKE_PID"; then
    # Fail like any other failure to measure.
    exit 2
fi
# It has finished, so there's nothing for the exit trap to stop.
WAKE_PID=""

# Put each top row beside the wakeup totals taken at the same moment, then compute and judge.
paste -d ' ' <(echo "$RAW") "$WAKE_FILE" | awk \
    -v interval="$INTERVAL" \
    -v cpu_budget="$CPU_BUDGET" \
    -v wake_budget="$WAKEUP_BUDGET" \
    -v mem_budget="$MEMORY_BUDGET_MB" '
    # Converts top memory strings like 14M, 1024K, 1.2G (optionally ending in + or -) to megabytes.
    function to_mb(value,    number, unit) {
        # Drop the trend marker top appends.
        gsub(/[+-]$/, "", value)
        # The unit is the last character.
        unit = substr(value, length(value), 1)
        # The number is everything before it.
        number = substr(value, 1, length(value) - 1) + 0
        # Kilobytes.
        if (unit == "K") return number / 1024
        # Megabytes.
        if (unit == "M") return number
        # Gigabytes.
        if (unit == "G") return number * 1024
        # Plain bytes (no unit letter).
        return value / 1048576
    }
    # Sorts the first n entries of array a in place (insertion sort; n is tiny).
    function sort_values(a, n,    i, j, v) {
        # Walk each element.
        for (i = 2; i <= n; i++) {
            # The value to place.
            v = a[i]
            # Shift larger values right.
            for (j = i - 1; j >= 1 && a[j] > v; j--) a[j + 1] = a[j]
            # Drop it into the gap.
            a[j + 1] = v
        }
    }
    # Median of the first n entries of array a.
    function median(a, n,    copy, i) {
        # Copy so the per-window table keeps its order.
        for (i = 1; i <= n; i++) copy[i] = a[i]
        # Sort the copy.
        sort_values(copy, n)
        # Odd count: the middle value.
        if (n % 2) return copy[(n + 1) / 2]
        # Even count: the mean of the two middle values.
        return (copy[n / 2] + copy[n / 2 + 1]) / 2
    }
    # One row per sample, in order: pid, cpu, memory from top, then the two wakeup totals.
    {
        # A row missing a field means top and the counter returned different numbers of samples.
        if (NF != 5) { print "error: top and the wakeup counter disagree" > "/dev/stderr"; mismatched = 1; exit 2 }
        # Row index, starting at 0 for the baseline.
        row = NR - 1
        # CPU percent over the preceding window.
        cpu[row] = $2 + 0
        # Memory in megabytes.
        mem[row] = to_mb($3)
        # Running total of every timer and interrupt wakeup.
        total[row] = $4 + 0
        # Running total of wakeups out of package idle, which is what top reports.
        idle_total[row] = $5 + 0
    }
    # After the last sample: compute, print and judge.
    END {
        # awk runs this block even after the exit above, so pass that failure on rather than judging.
        if (mismatched) exit 2
        # Row 0 is the baseline and row 1 the discarded window; need both plus at least one kept.
        if (NR < 3) { print "error: top returned too few samples" > "/dev/stderr"; exit 2 }
        # Header for the per-window table.
        printf "%-8s %8s %12s %12s %10s\n", "window", "cpu %", "wakeups/s", "idle wake/s", "mem MB"
        # Kept windows are rows 2..NR-1.
        for (row = 2; row < NR; row++) {
            # Position in the kept arrays.
            k = row - 1
            # CPU for this window.
            kept_cpu[k] = cpu[row]
            # Wakeups per second: the change in the running total over the window.
            kept_wake[k] = (total[row] - total[row - 1]) / interval
            # Wakeups out of package idle per second, the same way.
            kept_idle[k] = (idle_total[row] - idle_total[row - 1]) / interval
            # Memory at the end of the window.
            kept_mem[k] = mem[row]
            # Print the window.
            printf "%-8d %8.2f %12.2f %12.2f %10.1f\n", k, kept_cpu[k], kept_wake[k], kept_idle[k], kept_mem[k]
        }
        # How many windows were kept.
        n = NR - 2
        # The four medians.
        mcpu = median(kept_cpu, n); mwake = median(kept_wake, n); midle = median(kept_idle, n); mmem = median(kept_mem, n)
        # Blank line before the summary.
        print ""
        # Each median with its budget and verdict.
        printf "median cpu             %6.2f %%   (budget %s %%)   %s\n", mcpu, cpu_budget, (mcpu <= cpu_budget ? "ok" : "OVER")
        # Wakeups.
        printf "median wakeups/s       %6.2f     (budget %s)     %s\n", mwake, wake_budget, (mwake <= wake_budget ? "ok" : "OVER")
        # Idle wakeups: shown to compare with top and Activity Monitor, not judged.
        printf "median idle wakeups/s  %6.2f     (as top counts them; not judged)\n", midle
        # Memory.
        printf "median memory          %6.1f MB  (budget %s MB)  %s\n", mmem, mem_budget, (mmem <= mem_budget ? "ok" : "OVER")
        # Exit 1 if anything is over budget.
        exit (mcpu <= cpu_budget && mwake <= wake_budget && mmem <= mem_budget) ? 0 : 1
    }'
