#!/usr/bin/env python3
"""Writes the list of versions the updater reads (an "appcast", see docs/adr/0012).

The list holds at most two versions: the newest ordinary one and, if it's newer than that, the newest
beta. The other one is taken over from the list that's online now.

Usage: appcast.py --old <file> --out <file> --version 1.0.0 --build 812 --url https://… --length 123
                  --signature … --notes <markdown file> --bundle-id … [--beta]
"""

# Reads the command line.
import argparse
# Writes dates the way feeds want them.
import email.utils
# Finds out whether there is an old list.
import pathlib
# Reads and writes XML.
import xml.etree.ElementTree as ET

# Sparkle's own names in the feed.
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
# The oldest macOS the app runs on.
MINIMUM_SYSTEM = "14.0"


def named(name):
    """One of Sparkle's names, as ElementTree writes them."""
    # {address}name
    return f"{{{SPARKLE}}}{name}"


def build_number(item):
    """The build number of a version in the list."""
    # Counted up with every commit, so a plain number.
    return int(item.findtext(named("version"), "0"))


def is_beta(item):
    """Whether a version in the list is a beta."""
    # Ordinary ones have no channel.
    return item.findtext(named("channel")) == "beta"


def new_item(options, notes):
    """Describes the version that was just built."""
    # An empty entry.
    item = ET.Element("item")
    # What the update window calls it.
    ET.SubElement(item, "title").text = f"BetterNotchOut {options.version}"
    # Now, in the feed's own format.
    ET.SubElement(item, "pubDate").text = email.utils.formatdate()
    # Only for people who turned betas on.
    if options.beta:
        # Sparkle leaves out channels it wasn't asked for.
        ET.SubElement(item, named("channel")).text = "beta"
    # What Sparkle compares.
    ET.SubElement(item, named("version")).text = str(options.build)
    # What people see.
    ET.SubElement(item, named("shortVersionString")).text = options.version
    # Older Macs aren't offered it.
    ET.SubElement(item, named("minimumSystemVersion")).text = MINIMUM_SYSTEM
    # What changed, part of the signed list.
    ET.SubElement(item, "description", {named("format"): "markdown"}).text = notes.strip()
    # The download, with the signature it must have.
    ET.SubElement(
        item, "enclosure",
        {"url": options.url, "length": str(options.length), "type": "application/octet-stream",
         named("edSignature"): options.signature})
    # Ready.
    return item


def kept_item(old, new):
    """The one version of the old list that stays beside the new one, or None."""
    # Those of the other kind.
    others = [item for item in old if is_beta(item) != is_beta(new)]
    # A beta that's older than the new ordinary version is of no use any more.
    if not is_beta(new):
        # Only newer ones.
        others = [item for item in others if build_number(item) > build_number(new)]
    # The newest of them.
    return max(others, key=build_number, default=None)


def main():
    """Reads the old list, puts the new version in and writes the new list."""
    # What it's told.
    parser = argparse.ArgumentParser(description="Writes the list of versions the updater reads.")
    # Everything it needs.
    for name in ["--old", "--out", "--version", "--url", "--signature", "--notes", "--bundle-id"]:
        # Each one is needed.
        parser.add_argument(name, required=True)
    # Two numbers.
    for name in ["--build", "--length"]:
        # Each one is needed.
        parser.add_argument(name, required=True, type=int)
    # Only for betas.
    parser.add_argument("--beta", action="store_true")
    # Read.
    options = parser.parse_args()
    # Written as "sparkle:" and not as "ns0:".
    ET.register_namespace("sparkle", SPARKLE)
    # The list that's online now; none before the first release with an updater.
    old_path = pathlib.Path(options.old)
    # Its versions.
    old = list(ET.parse(old_path).getroot().iter("item")) if old_path.is_file() else []
    # The new one.
    new = new_item(options, pathlib.Path(options.notes).read_text(encoding="utf-8"))
    # A list that went backwards would stop every update.
    same_kind = [build_number(item) for item in old if is_beta(item) == is_beta(new)]
    # Older or equal is a mistake.
    if same_kind and max(same_kind) >= options.build:
        # Stop.
        raise SystemExit(f"error: build {options.build} isn't newer than {max(same_kind)}, which is online")
    # An empty feed.
    root = ET.Element("rss", {"version": "2.0"})
    # With one list.
    channel = ET.SubElement(root, "channel")
    # Its name.
    ET.SubElement(channel, "title").text = "BetterNotchOut"
    # The app it's for; the updater refuses it for any other.
    ET.SubElement(channel, named("bundleIdentifier")).text = options.bundle_id
    # The new one first, then the other kind.
    channel.extend(item for item in [new, kept_item(old, new)] if item is not None)
    # Readable.
    ET.indent(root)
    # Written; Scripts/release.sh signs it afterwards.
    ET.ElementTree(root).write(options.out, encoding="utf-8", xml_declaration=True)


# Only when run, not when a test loads it.
if __name__ == "__main__":
    # Go.
    main()
