#!/usr/bin/env python3
"""Adds or replaces one release <item> in a Sparkle appcast (docs/appcast.xml).

The newest item goes first; items for other versions are kept unchanged. An item whose
sparkle:version matches is replaced, so re-running a release is safe. The file is written
atomically (temp file in the same folder, then renamed over the original).

Example (release.sh does this):
  scripts/appcast.py --appcast docs/appcast.xml --version 3 --short-version 1.2 \
      --signature "$(sign_update output)" --url https://.../v1.2/Profilify.dmg
where --signature takes the line sign_update prints:
  sparkle:edSignature="..." length="..."
"""

import argparse
import base64
import email.utils
import html
import os
import re
import sys
import xml.etree.ElementTree as ET

SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
ET.register_namespace("sparkle", SPARKLE_NS)

FEED_TITLE = "Profilify"
FEED_LINK = "https://xploredatum.github.io/profilify/"
RELEASES = "https://github.com/XploreDatum/profilify/releases"


def sp(tag):
    return f"{{{SPARKLE_NS}}}{tag}"


class AppcastError(Exception):
    pass


def parse_sign_update(text):
    """Returns (signature, length) from sign_update's output line."""
    sig = re.search(r'sparkle:edSignature="([^"]+)"', text)
    length = re.search(r'\blength="(\d+)"', text)
    if not sig or not length:
        raise AppcastError(f"not sign_update output: {text.strip()!r}")
    return sig.group(1), int(length.group(1))


def validate(version, short_version, signature, length, url, min_system):
    if not re.fullmatch(r"\d+(\.\d+)*", version):
        raise AppcastError(f"--version must be numeric like CFBundleVersion: {version!r}")
    if not re.fullmatch(r"\d+(\.\d+)*", short_version):
        raise AppcastError(f"--short-version must look like 1.2: {short_version!r}")
    if not re.fullmatch(r"\d+(\.\d+)*", min_system):
        raise AppcastError(f"--minimum-system-version must look like 14.0: {min_system!r}")
    try:
        raw = base64.b64decode(signature, validate=True)
    except ValueError:
        raw = b""
    if len(raw) != 64:
        raise AppcastError("signature is not a base64 Ed25519 signature (64 bytes)")
    if length <= 0:
        raise AppcastError("length must be positive")
    if not url.startswith("https://"):
        raise AppcastError(f"enclosure URL must be https: {url!r}")


def empty_feed():
    rss = ET.Element("rss", {"version": "2.0"})
    channel = ET.SubElement(rss, "channel")
    ET.SubElement(channel, "title").text = FEED_TITLE
    ET.SubElement(channel, "link").text = FEED_LINK
    ET.SubElement(channel, "description").text = "Updates for Profilify."
    ET.SubElement(channel, "language").text = "en"
    return ET.ElementTree(rss)


def load(path):
    if not os.path.exists(path) or os.path.getsize(path) == 0:
        return empty_feed()
    try:
        tree = ET.parse(path)
    except ET.ParseError as e:
        raise AppcastError(f"{path} is not valid XML: {e}") from e
    root = tree.getroot()
    if root.tag != "rss" or root.find("channel") is None:
        raise AppcastError(f"{path} is not an RSS feed with a <channel>")
    return tree


def build_item(version, short_version, signature, length, url, min_system, pub_date, notes_html):
    item = ET.Element("item")
    ET.SubElement(item, "title").text = f"Version {short_version}"
    ET.SubElement(item, "pubDate").text = pub_date
    ET.SubElement(item, sp("version")).text = version
    ET.SubElement(item, sp("shortVersionString")).text = short_version
    ET.SubElement(item, sp("minimumSystemVersion")).text = min_system
    ET.SubElement(item, sp("fullReleaseNotesLink")).text = RELEASES
    if notes_html is None:
        tag_url = f"{RELEASES}/tag/v{short_version}"
        notes_html = (f"<h2>Profilify {html.escape(short_version)}</h2>"
                      f'<p>See the <a href="{tag_url}">release notes on GitHub</a>.</p>')
    ET.SubElement(item, "description").text = notes_html
    ET.SubElement(item, "enclosure", {
        "url": url,
        "type": "application/octet-stream",
        "length": str(length),
        sp("edSignature"): signature,
    })
    return item


def version_key(v):
    return tuple(int(x) for x in re.findall(r"\d+", v))


def upsert(tree, item, version):
    channel = tree.getroot().find("channel")
    newer = [v for v in (i.findtext(sp("version")) or "" for i in channel.findall("item"))
             if v.strip() and version_key(v) > version_key(version)]
    if newer:
        raise AppcastError(f"build {version} is older than build {max(newer, key=version_key)} already in the appcast")
    for old in channel.findall("item"):
        if (old.findtext(sp("version")) or "").strip() == version:
            channel.remove(old)
    items = channel.findall("item")
    index = list(channel).index(items[0]) if items else len(channel)
    channel.insert(index, item)


def write(tree, path):
    ET.indent(tree, space="  ")
    tmp = f"{path}.tmp-{os.getpid()}"
    with open(tmp, "wb") as f:
        tree.write(f, encoding="utf-8", xml_declaration=True)
        f.write(b"\n")
    os.replace(tmp, path)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--appcast", required=True, help="appcast file to update (created if missing)")
    p.add_argument("--version", required=True, help="CFBundleVersion, e.g. 3")
    p.add_argument("--short-version", required=True, help="CFBundleShortVersionString, e.g. 1.2")
    p.add_argument("--signature", required=True, help='sign_update output: sparkle:edSignature="..." length="..."')
    p.add_argument("--url", required=True, help="enclosure URL (immutable, per version)")
    p.add_argument("--minimum-system-version", default="14.0")
    p.add_argument("--pub-date", help="RFC 822 date (default: now)")
    p.add_argument("--notes-html", help="file with HTML release notes for <description>")
    a = p.parse_args(argv)
    try:
        signature, length = parse_sign_update(a.signature)
        validate(a.version, a.short_version, signature, length, a.url, a.minimum_system_version)
        pub_date = a.pub_date or email.utils.formatdate(usegmt=True)
        if email.utils.parsedate_tz(pub_date) is None:
            raise AppcastError(f"--pub-date is not an RFC 822 date: {pub_date!r}")
        notes = None
        if a.notes_html:
            with open(a.notes_html, encoding="utf-8") as f:
                notes = f.read().strip()
        tree = load(a.appcast)
        upsert(tree, build_item(a.version, a.short_version, signature, length, a.url,
                                a.minimum_system_version, pub_date, notes), a.version)
        write(tree, a.appcast)
    except (AppcastError, OSError) as e:
        print(f"appcast.py: error: {e}", file=sys.stderr)
        return 1
    print(f"appcast.py: {a.appcast}: Version {a.short_version} (build {a.version}) -> {a.url}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
