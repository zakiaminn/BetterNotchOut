#!/usr/bin/env bash
# Measures BetterNotchOut's idle cost against its CPU, wakeup and memory budgets (set below).
#
# Samples the running app with `top` every 10 s for 7 windows, discards the first window
# (launch and warm-up noise), and prints the median CPU %, idle wakeups per second and memory
# of the remaining 6. Exits 1 when a median is over budget.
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
# Budget: idle wakeups per second.
WAKEUP_BUDGET=1
# Budget: memory in megabytes.
MEMORY_BUDGET_MB=50

# Find the newest matching process; -x matches the exact name only.
PID="$(pgrep -nx "$PROCESS_NAME" || true)"
# Without a process there's nothing to measure.
if [[ -z "$PID" ]]; then
    # Explain and fail.
    echo "error: $PROCESS_NAME is not running" >&2
    # Non-zero exit for scripts.
    exit 2
fi

# top prints a baseline sample first, then one sample per window: baseline + discarded + kept.
SAMPLES=$((KEPT_WINDOWS + 2))
# Tell the user what's happening and for how long.
echo "measuring $PROCESS_NAME (pid $PID): $((SAMPLES - 1)) windows of ${INTERVAL}s, first discarded…"

# Sample CPU, cumulative idle wakeups and memory; keep only our process's rows.
RAW="$(top -l "$SAMPLES" -s "$INTERVAL" -pid "$PID" -stats pid,cpu,idlew,mem | awk -v pid="$PID" '$1 == pid')"

# Turn the rows into per-window numbers and medians.
echo "$RAW" | awk \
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
    # One row per sample, in order.
    {
        # Row index, starting at 0 for the baseline.
        row = NR - 1
        # CPU percent over the preceding window.
        cpu[row] = $2 + 0
        # Cumulative idle wakeups (top marks them with a trailing +).
        wakeups = $3
        # Strip the marker.
        gsub(/[+-]$/, "", wakeups)
        # Keep the running total.
        total[row] = wakeups + 0
        # Memory in megabytes.
        mem[row] = to_mb($4)
    }
    # After the last sample: compute, print and judge.
    END {
        # Row 0 is the baseline and row 1 the discarded window; need both plus at least one kept.
        if (NR < 3) { print "error: top returned too few samples" > "/dev/stderr"; exit 2 }
        # Header for the per-window table.
        printf "%-8s %8s %12s %10s\n", "window", "cpu %", "wakeups/s", "mem MB"
        # Kept windows are rows 2..NR-1.
        for (row = 2; row < NR; row++) {
            # Position in the kept arrays.
            k = row - 1
            # CPU for this window.
            kept_cpu[k] = cpu[row]
            # Wakeups per second: the change in the running total over the window.
            kept_wake[k] = (total[row] - total[row - 1]) / interval
            # Memory at the end of the window.
            kept_mem[k] = mem[row]
            # Print the window.
            printf "%-8d %8.2f %12.2f %10.1f\n", k, kept_cpu[k], kept_wake[k], kept_mem[k]
        }
        # How many windows were kept.
        n = NR - 2
        # The three medians.
        mcpu = median(kept_cpu, n); mwake = median(kept_wake, n); mmem = median(kept_mem, n)
        # Blank line before the summary.
        print ""
        # Each median with its budget and verdict.
        printf "median cpu        %6.2f %%   (budget %s %%)   %s\n", mcpu, cpu_budget, (mcpu <= cpu_budget ? "ok" : "OVER")
        # Wakeups.
        printf "median wakeups/s  %6.2f     (budget %s)     %s\n", mwake, wake_budget, (mwake <= wake_budget ? "ok" : "OVER")
        # Memory.
        printf "median memory     %6.1f MB  (budget %s MB)  %s\n", mmem, mem_budget, (mmem <= mem_budget ? "ok" : "OVER")
        # Exit 1 if anything is over budget.
        exit (mcpu <= cpu_budget && mwake <= wake_budget && mmem <= mem_budget) ? 0 : 1
    }'
