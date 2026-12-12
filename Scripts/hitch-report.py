#!/usr/bin/env python3
"""Matches Instruments hitches to island transitions and prints one row per transition.

Reads three `xctrace export` files from Scripts/measure-hitches.sh: the `hitches` table, the
`os-signpost` table and the `hitches-updates` table. The island's own "island transition"
signposts mark when each transition starts and settles. A hitch belongs to the transition whose
interval (plus a short tail for the frame that was already late) contains it. The app's frame
updates show whether Instruments actually saw the app draw: after a recording is cut short,
frame tracing can stay broken until the Mac restarts, and every hitch count then reads zero.
Exits 1 when the median transition drops more frames than the budget of 2 allows, and 2 when
the recording can't be trusted.

Usage: hitch-report.py <hitches.xml> <signposts.xml> <updates.xml>
"""

# Command-line arguments and the exit status.
import sys
# The XML parser for xctrace's exports.
import xml.etree.ElementTree as ElementTree
# Medians for the summary.
from statistics import median

# The budget: at most this many dropped frames per transition.
FRAME_BUDGET = 2
# One frame at 120 Hz, in nanoseconds.
FRAME_NS = 8_333_333
# Hitches up to this long after a transition settles still count for it, in nanoseconds.
TAIL_NS = 120_000_000
# The app's logging subsystem.
SUBSYSTEM = "io.github.zakiaminn.betternotchout"
# Fewer app frame updates than this per transition means Instruments didn't see the app draw.
MIN_UPDATES_PER_TRANSITION = 10


def rows(path):
    """Yields each row of an xctrace export as a list of resolved cells.

    xctrace writes a value once with an `id` and later repeats it as `ref`; this swaps every
    reference for the element it points at.
    """
    # Parse the whole file.
    tree = ElementTree.parse(path)
    # Every element that carries an id, so references can be resolved.
    by_id = {element.get("id"): element for element in tree.iter() if element.get("id")}
    # Walk every row in every exported table.
    for row in tree.iter("row"):
        # Resolve each cell.
        yield [by_id.get(cell.get("ref"), cell) if cell.get("ref") else cell for cell in row]


def text(cell):
    """The display text of a cell: its `fmt` attribute, or its text."""
    # Prefer the formatted value Instruments shows.
    return cell.get("fmt") or (cell.text or "")


def load_hitches(path):
    """Returns (start ns, duration ns, note) for every hitch in the app's process."""
    # Collected hitches.
    hitches = []
    # One row per late frame.
    for cells in rows(path):
        # Columns: start, duration, process, is-system, swap id, label, display, note.
        start, duration = int(cells[0].text), int(cells[1].text)
        # The note, when Instruments has one ("Potentially expensive app update(s)").
        note = text(cells[7]) if len(cells) > 7 else ""
        # Keep it.
        hitches.append((start, duration, note))
    # In time order.
    return sorted(hitches)


def count_rows(path):
    """Returns how many rows an xctrace export holds."""
    # One per row, resolved or not.
    return sum(1 for _ in rows(path))


def load_signposts(path):
    """Returns the island's transitions as (begin ns, end ns, presentation)."""
    # Begin events waiting for their end, by signpost identifier.
    open_intervals = {}
    # Finished transitions.
    transitions = []
    # One row per signpost event.
    for cells in rows(path):
        # Columns by mnemonic position: time, thread, process, event type, scope, id, name, …
        time, event_type, identifier, name = int(cells[0].text), text(cells[3]), text(cells[5]), text(cells[6])
        # The subsystem and message are further along.
        subsystem, message = text(cells[9]), text(cells[11])
        # Only the island's own signposts.
        if subsystem != SUBSYSTEM or name != "island transition":
            # Skip anything else.
            continue
        # A transition started; the message is the presentation it goes to.
        if event_type == "Begin":
            # Wait for its end.
            open_intervals[identifier] = (time, message.strip())
        # A transition settled (or was interrupted by the next one).
        elif event_type == "End" and identifier in open_intervals:
            # Pair it with its beginning.
            begin, target = open_intervals.pop(identifier)
            # Keep it.
            transitions.append((begin, time, target))
    # In time order.
    return sorted(transitions)


def main():
    """Prints the per-transition table and the median, and sets the exit status."""
    # All three exports are required.
    if len(sys.argv) != 4:
        # Explain.
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        # Usage error.
        return 2
    # The two tables.
    hitches = load_hitches(sys.argv[1])
    # The island's transitions.
    transitions = load_signposts(sys.argv[2])
    # Nothing to report without transitions.
    if not transitions:
        # Explain.
        print("no island transitions found in the trace", file=sys.stderr)
        # Failure.
        return 2
    # How many frame updates Instruments saw from the app.
    updates = count_rows(sys.argv[3])
    # Each transition draws a dozen frames or more; far fewer means frame tracing is broken.
    if updates < MIN_UPDATES_PER_TRANSITION * len(transitions):
        # Explain, with the usual cure.
        print(
            f"only {updates} app frame updates for {len(transitions)} transitions: Instruments didn't see the "
            "app draw, so its hitch counts can't be trusted (restarting the Mac usually fixes this)",
            file=sys.stderr,
        )
        # Untrustworthy recording.
        return 2
    # Late frames per transition, for the median.
    frames_per_transition = []
    # Hitches already counted, so none counts twice.
    counted = set()
    # The table header.
    print(f"{'#':>2}  {'to':<7} {'ms':>5}  {'hitches':>7}  {'late ms':>7}  {'frames':>6}  {'worst':>6}  notes")
    # One row per transition.
    for number, (begin, end, target) in enumerate(transitions, start=1):
        # The window the hitches may fall in: the interval plus a short tail.
        window_end = end + TAIL_NS
        # The hitches inside it.
        mine = [h for h in hitches if begin <= h[0] <= window_end and h not in counted]
        # Don't count them again for a later transition.
        counted.update(mine)
        # Total lateness.
        late = sum(duration for _, duration, _ in mine)
        # As whole frames.
        frames = round(late / FRAME_NS)
        # The worst single hitch.
        worst = max((duration for _, duration, _ in mine), default=0)
        # How many hitches Instruments annotated.
        noted = sum(1 for *_, note in mine if note)
        # Remember the frame count.
        frames_per_transition.append(frames)
        # The row.
        print(
            f"{number:>2}  {target:<7} {(end - begin) / 1e6:>5.0f}  {len(mine):>7}  {late / 1e6:>7.0f}  {frames:>6}"
            f"  {worst / 1e6:>6.1f}  {noted} annotated"
        )
    # Hitches outside every transition (the app is otherwise idle, so this should be near zero).
    outside = [h for h in hitches if h not in counted]
    # The summary.
    middle = median(frames_per_transition)
    # Print it.
    print(f"\nmedian late frames per transition: {middle:g} (budget {FRAME_BUDGET})")
    # And the stray ones.
    print(f"hitches outside transitions: {len(outside)}")
    # Over budget fails.
    return 0 if middle <= FRAME_BUDGET else 1


# Run when executed as a script.
if __name__ == "__main__":
    # Exit with the verdict.
    sys.exit(main())
