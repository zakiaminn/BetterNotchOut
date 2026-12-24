#!/usr/bin/env python3
"""Tests for appcast.py. Scripts/ci.sh runs them."""

# Runs the script.
import pathlib
# Starts it the way Scripts/release.sh does.
import subprocess
# Files that go away again.
import tempfile
# The test cases.
import unittest
# Reads the result.
import xml.etree.ElementTree as ET

# The script beside this one.
SCRIPT = pathlib.Path(__file__).with_name("appcast.py")
# Sparkle's names.
NAMES = {"sparkle": "http://www.andymatuschak.org/xml-namespaces/sparkle"}


class AppcastTests(unittest.TestCase):
    """The list holds the right versions, whatever comes after what."""

    def setUp(self):
        """An empty folder and some notes."""
        # Gone after the test.
        self.folder = tempfile.TemporaryDirectory()
        # Also if it fails.
        self.addCleanup(self.folder.cleanup)
        # The list, which each run reads and writes.
        self.list = pathlib.Path(self.folder.name, "appcast.xml")
        # With signs that mean something in XML.
        pathlib.Path(self.folder.name, "notes.md").write_text("- Tips & <b>tricks</b> ]]>\n", encoding="utf-8")

    def add(self, version, build, beta=False):
        """Adds a version the way a release does and returns whether that worked."""
        # Every option.
        command = [
            SCRIPT, "--old", self.list, "--out", self.list, "--version", version, "--build", str(build),
            "--url", f"https://example.com/{version}.dmg", "--length", "5", "--signature", "c2ln",
            "--notes", pathlib.Path(self.folder.name, "notes.md"), "--bundle-id", "com.example.app",
        ]
        # Betas are marked.
        return subprocess.run(command + (["--beta"] if beta else []), capture_output=True).returncode == 0

    def versions(self):
        """The versions in the list, with their channel."""
        # Every entry.
        items = ET.parse(self.list).getroot().iter("item")
        # Its name and channel.
        return [
            (item.findtext("sparkle:shortVersionString", None, NAMES), item.findtext("sparkle:channel", None, NAMES))
            for item in items
        ]

    def test_newest_of_each_kind(self):
        """An ordinary version replaces the last one, and a beta stays only while it's newer."""
        # The first one, without an old list.
        self.assertTrue(self.add("1.0.0", 10))
        # A beta after it.
        self.assertTrue(self.add("1.1.0-beta.1", 20, beta=True))
        # Both.
        self.assertEqual(self.versions(), [("1.1.0-beta.1", "beta"), ("1.0.0", None)])
        # A fix in between keeps the beta, which has more commits.
        self.assertTrue(self.add("1.0.1", 15))
        # Both.
        self.assertEqual(self.versions(), [("1.0.1", None), ("1.1.0-beta.1", "beta")])
        # The finished version ends the beta.
        self.assertTrue(self.add("1.1.0", 30))
        # Only that one.
        self.assertEqual(self.versions(), [("1.1.0", None)])

    def test_never_backwards(self):
        """An older build isn't put online."""
        # The newest.
        self.assertTrue(self.add("1.0.0", 10))
        # An older one.
        self.assertFalse(self.add("0.9.0", 9))
        # The list is as it was.
        self.assertEqual(self.versions(), [("1.0.0", None)])

    def test_content(self):
        """Notes, app and signature arrive as they are."""
        # One version.
        self.assertTrue(self.add("1.0.0", 10))
        # The list.
        channel = ET.parse(self.list).getroot().find("channel")
        # The app it's for.
        self.assertEqual(channel.findtext("sparkle:bundleIdentifier", None, NAMES), "com.example.app")
        # The notes, with their signs.
        self.assertEqual(channel.findtext("item/description"), "- Tips & <b>tricks</b> ]]>")
        # The download.
        download = channel.find("item/enclosure")
        # Its signature.
        self.assertEqual(download.get(f"{{{NAMES['sparkle']}}}edSignature"), "c2ln")


# Only when run.
if __name__ == "__main__":
    # Go.
    unittest.main()
