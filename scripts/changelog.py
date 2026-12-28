#!/usr/bin/env python3
"""Turns CHANGELOG.md into everything that shows it.

  changelog.py latest                               the newest version in the file
  changelog.py check 1.0.0                          fails unless 1.0.0 has a date and notes. A beta needs no date
  changelog.py notes 1.0.0                          its notes, in Markdown
  changelog.py appcast 1.0.0 BUILD URL LENGTH SIG   the feed the updater reads. A beta is marked, so only copies that
                                                    want betas see it
  changelog.py beta 1.0.0 < TAGS                    the tag of the newest beta after 1.0.0, or nothing
  changelog.py merge FULL.xml BETA.xml              one feed with the full version and the beta
  changelog.py page [1.0.0]                         the website's version history, up to 1.0.0. Without a version:
                                                    nothing is released yet, and the newest one is announced
"""
import html
import re
import sys
import xml.etree.ElementTree as xml
from datetime import date, datetime, timezone
from pathlib import Path

FILE = Path(__file__).resolve().parent.parent / "CHANGELOG.md"
SITE = "https://mohitkap12-a11y.github.io/shipdeck"
SPARKLE = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"


def releases():
    parts = re.split(r"^## (\d+\.\d+\.\d+)(?: - (.+))?$", FILE.read_text(encoding="utf-8"), flags=re.M)
    return [(parts[i], (parts[i + 1] or "").strip(), parts[i + 2].strip()) for i in range(1, len(parts), 3)]


def find(version):
    base = version.split("-")[0]
    for release in releases():
        if release[0] == base:
            return release
    sys.exit(f"error: CHANGELOG.md has no '## {base}' heading")


def number(version):
    return [int(n) for n in version.split("-")[0].split(".")]


def check(version):
    _, day, notes = find(version)
    if "-" not in version and not re.fullmatch(r"\d{4}-\d\d-\d\d", day):
        sys.exit(f"error: write the release date in CHANGELOG.md: '## {version} - {date.today()}'")
    if not notes or "### " not in notes:
        sys.exit(f"error: {version} has no notes in CHANGELOG.md")
    if "]]>" in notes:
        sys.exit("error: the notes contain ']]>', which would cut the update feed short")


def appcast(version, build, url, length, signature):
    notes = find(version)[2]
    now = datetime.now(timezone.utc).strftime("%a, %d %b %Y %H:%M:%S +0000")
    e = html.escape
    channel = "\n      <sparkle:channel>beta</sparkle:channel>" if "-beta." in version else ""
    return f"""<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Shipdeck</title>
    <item>
      <title>Shipdeck {e(version)}</title>
      <pubDate>{now}</pubDate>
      <sparkle:version>{e(build)}</sparkle:version>
      <sparkle:shortVersionString>{e(version)}</sparkle:shortVersionString>{channel}
      <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
      <sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
      <description sparkle:format="markdown"><![CDATA[{notes}]]></description>
      <sparkle:fullReleaseNotesLink>{SITE}/changelog.html</sparkle:fullReleaseNotesLink>
      <enclosure url="{e(url)}" length="{int(length)}" type="application/octet-stream" sparkle:edSignature="{e(signature)}"/>
    </item>
  </channel>
</rss>
"""


def beta(newest, tags):
    """The newest beta that leads to a version after `newest`. Older ones have nothing to offer any more."""
    found = [(tuple(map(int, m.groups())), t) for t in tags if (m := re.fullmatch(r"v(\d+)\.(\d+)\.(\d+)-beta\.(\d+)", t))]
    found = [f for f in found if list(f[0][:3]) > number(newest)]
    return max(found)[1] if found else ""


def merge(full, extra):
    """Checked before it goes out: a wrong mark would send a beta to everyone, and a broken feed would cut everyone off."""
    full, extra = Path(full).read_text(encoding="utf-8"), Path(extra).read_text(encoding="utf-8")
    item = re.search(r"    <item>.*</item>\n", extra, flags=re.S)
    if not item or full.count("  </channel>\n</rss>") != 1:
        sys.exit("error: these are not two update feeds")
    text = full.replace("  </channel>\n</rss>", item[0] + "  </channel>\n</rss>")
    channels = [i.findtext(SPARKLE + "channel") for i in xml.fromstring(text.encode()).iter("item")]
    if channels != [None, "beta"]:
        sys.exit(f"error: the feed should offer one full version and one beta, not {channels}")
    return text


def inline(text):
    text = html.escape(text, quote=False)
    text = re.sub(r"`([^`]+)`", r"<code>\1</code>", text)
    text = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", text)
    return re.sub(r"\[([^\]]+)\]\((https://[^)\s]+)\)", r'<a href="\2">\1</a>', text)


def body(notes):
    out, items, words = [], [], []

    def flush():
        if words:
            out.append(f"<p>{inline(' '.join(words))}</p>")
            words.clear()
        if items:
            out.append("<ul>" + "".join(f"<li>{inline(i)}</li>" for i in items) + "</ul>")
            items.clear()

    for line in map(str.strip, notes.splitlines()):
        if line.startswith("### "):
            flush()
            out.append(f"<h3>{html.escape(line[4:])}</h3>")
        elif line.startswith("- "):
            items.append(line[2:])
        elif line and items:
            items[-1] += " " + line
        elif line:
            words.append(line)
    flush()
    return "\n".join(out)


def page(newest=None):
    rows = []
    get = f'<a class="get" href="Shipdeck-{newest}.dmg">Download</a>' if newest else ""
    for version, day, notes in releases():
        if newest and number(version) > number(newest):
            continue
        if newest and re.fullmatch(r"\d{4}-\d\d-\d\d", day):
            when = f'<time datetime="{day}">{datetime.strptime(day, "%Y-%m-%d").strftime("%-d %B %Y")}</time>'
        else:
            when = "<p>In testing, not released yet</p>"
        rows.append(f'<article id="v{version}"><header><h2>{version}</h2>{when}</header><div>{body(notes)}</div></article>')
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>What’s new in Shipdeck</title>
<meta name="description" content="Every version of Shipdeck and what changed in it.">
<meta name="theme-color" content="#0b1826">
<link rel="canonical" href="{SITE}/changelog.html">
<link rel="icon" type="image/png" href="img/icon-64.png">
<link rel="stylesheet" href="style.css">
</head>
<body class="log">
<header class="nav solid"><div class="wrap">
  <a class="brand" href="./"><img src="img/icon-64.png" width="32" height="32" alt="">Shipdeck</a>
  <nav aria-label="Main"><a href="./#live">Live view</a><a href="./#features">Features</a><a class="github" href="https://github.com/mohitkap12-a11y"><svg width="18" height="18" viewBox="0 0 16 16" aria-hidden="true"><path fill="currentColor" d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27s1.36.09 2 .27c1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8Z"/></svg><span>GitHub</span></a>{get}</nav>
</div></header>
<main><div class="wrap">
<h1>What’s new in Shipdeck</h1>
{chr(10).join(rows)}
</div></main>
<footer><div class="wrap"><p>© 2026 Mohit Kapoor. Shipdeck is not affiliated with GitHub. GitHub is a trademark of GitHub, Inc.</p></div></footer>
</body>
</html>
"""


if __name__ == "__main__":
    what, *rest = sys.argv[1:] or [""]
    if what == "latest":
        print(releases()[0][0])
    elif what == "check":
        check(*rest)
    elif what == "notes":
        print(find(*rest)[2])
    elif what == "appcast":
        print(appcast(*rest), end="")
    elif what == "beta":
        print(beta(*rest, sys.stdin.read().split()))
    elif what == "merge":
        print(merge(*rest), end="")
    elif what == "page":
        print(page(*rest), end="")
    else:
        sys.exit(__doc__)
