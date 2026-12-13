#!/usr/bin/env python3
"""Tests for scripts/appcast.py. No network, no DMG, no Keychain.

Run: python3 scripts/tests/test_appcast.py
Each run writes its files to build/appcast-tests/runN/ (nothing is deleted).
"""

import base64
import os
import shutil
import subprocess
import sys
import unittest
import xml.etree.ElementTree as ET

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import appcast  # noqa: E402

NS = {"sparkle": appcast.SPARKLE_NS}
SIG = base64.b64encode(bytes(range(64))).decode()
SIG2 = base64.b64encode(bytes(range(1, 65))).decode()
DATE = "Sun, 13 Dec 2026 10:00:00 +0000"


def run_dir():
    base = os.path.join(ROOT, "build", "appcast-tests")
    n = 1
    while True:
        d = os.path.join(base, f"run{n}")
        try:
            os.makedirs(d)
            return d
        except FileExistsError:
            n += 1


RUN = run_dir()
_counter = 0


def fresh(name, from_docs=False):
    global _counter
    _counter += 1
    path = os.path.join(RUN, f"{_counter:02d}-{name}.xml")
    if from_docs:
        shutil.copyfile(os.path.join(ROOT, "docs", "appcast.xml"), path)
    return path


def add(path, version, short, sig=SIG, length=1234, extra=()):
    url = f"https://github.com/XploreDatum/profilify/releases/download/v{short}/Profilify.dmg"
    return appcast.main(["--appcast", path, "--version", version, "--short-version", short,
                         "--signature", f'sparkle:edSignature="{sig}" length="{length}"',
                         "--url", url, "--pub-date", DATE, *extra])


def items(path):
    return ET.parse(path).getroot().find("channel").findall("item")


def xmllint_ok(path):
    return subprocess.run(["xmllint", "--noout", path], capture_output=True).returncode == 0


class AppcastTests(unittest.TestCase):
    def test_committed_appcast_is_valid(self):
        path = os.path.join(ROOT, "docs", "appcast.xml")
        self.assertTrue(xmllint_ok(path))
        root = ET.parse(path).getroot()
        self.assertEqual(root.tag, "rss")
        self.assertIsNotNone(root.find("channel"))

    def test_adds_complete_item_to_committed_feed(self):
        path = fresh("first", from_docs=True)
        self.assertEqual(add(path, "3", "1.2"), 0)
        self.assertTrue(xmllint_ok(path))
        with open(path, encoding="utf-8") as f:
            self.assertIn('xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"', f.read())
        (item,) = items(path)
        self.assertEqual(item.findtext("title"), "Version 1.2")
        self.assertEqual(item.findtext("pubDate"), DATE)
        self.assertEqual(item.findtext("sparkle:version", namespaces=NS), "3")
        self.assertEqual(item.findtext("sparkle:shortVersionString", namespaces=NS), "1.2")
        self.assertEqual(item.findtext("sparkle:minimumSystemVersion", namespaces=NS), "14.0")
        self.assertIn("release notes", item.findtext("description"))
        enc = item.find("enclosure")
        self.assertEqual(enc.get("url"), "https://github.com/XploreDatum/profilify/releases/download/v1.2/Profilify.dmg")
        self.assertEqual(enc.get("type"), "application/octet-stream")
        self.assertEqual(enc.get("length"), "1234")
        self.assertEqual(enc.get(f"{{{appcast.SPARKLE_NS}}}edSignature"), SIG)

    def test_creates_missing_file(self):
        path = fresh("missing")
        self.assertEqual(add(path, "3", "1.2"), 0)
        self.assertTrue(xmllint_ok(path))
        self.assertEqual(len(items(path)), 1)

    def test_newest_first_and_older_items_kept(self):
        path = fresh("order", from_docs=True)
        add(path, "3", "1.2")
        add(path, "4", "1.3")
        versions = [i.findtext("sparkle:version", namespaces=NS) for i in items(path)]
        self.assertEqual(versions, ["4", "3"])
        self.assertTrue(xmllint_ok(path))

    def test_rerun_replaces_same_version(self):
        path = fresh("rerun", from_docs=True)
        add(path, "3", "1.2")
        add(path, "4", "1.3")
        add(path, "4", "1.3", sig=SIG2, length=999)
        found = items(path)
        self.assertEqual([i.findtext("sparkle:version", namespaces=NS) for i in found], ["4", "3"])
        enc = found[0].find("enclosure")
        self.assertEqual(enc.get("length"), "999")
        self.assertEqual(enc.get(f"{{{appcast.SPARKLE_NS}}}edSignature"), SIG2)

    def test_refuses_older_build_than_newest(self):
        path = fresh("older", from_docs=True)
        add(path, "4", "1.3")
        self.assertEqual(add(path, "3", "1.2"), 1)
        self.assertEqual(len(items(path)), 1)

    def test_notes_file_used_as_description(self):
        notes = os.path.join(RUN, "notes.html")
        with open(notes, "w", encoding="utf-8") as f:
            f.write("<ul><li>Auto-updates & more</li></ul>\n")
        path = fresh("notes", from_docs=True)
        self.assertEqual(add(path, "3", "1.2", extra=["--notes-html", notes]), 0)
        self.assertEqual(items(path)[0].findtext("description"), "<ul><li>Auto-updates & more</li></ul>")
        self.assertTrue(xmllint_ok(path))

    def test_rejects_bad_input_without_touching_file(self):
        path = fresh("reject", from_docs=True)
        add(path, "3", "1.2")
        with open(path, "rb") as f:
            before = f.read()
        bad = [
            dict(sig="notbase64!!"),
            dict(sig=base64.b64encode(b"short").decode()),
            dict(length=0),
        ]
        for kwargs in bad:
            self.assertEqual(add(path, "4", "1.3", **kwargs), 1, kwargs)
        self.assertEqual(add(path, "four", "1.3"), 1)
        self.assertEqual(appcast.main(["--appcast", path, "--version", "4", "--short-version", "1.3",
                                       "--signature", "garbage", "--url", "https://x/y.dmg"]), 1)
        self.assertEqual(appcast.main(["--appcast", path, "--version", "4", "--short-version", "1.3",
                                       "--signature", f'sparkle:edSignature="{SIG}" length="5"',
                                       "--url", "http://insecure/y.dmg"]), 1)
        with open(path, "rb") as f:
            self.assertEqual(f.read(), before)

    def test_rejects_non_rss_file(self):
        path = fresh("notrss")
        with open(path, "w", encoding="utf-8") as f:
            f.write("<html/>")
        self.assertEqual(add(path, "3", "1.2"), 1)

    def test_parse_sign_update_output(self):
        line = f'sparkle:edSignature="{SIG}" length="1832110"\n'
        self.assertEqual(appcast.parse_sign_update(line), (SIG, 1832110))


if __name__ == "__main__":
    print(f"Output: {RUN}")
    unittest.main(verbosity=2)
