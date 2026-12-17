"""Release notes as the HTML that Sparkle shows before updating.

    notes-html.py 1.8.0 RELEASE_NOTES.md

The first line must be "# 1.8.0", so a release can't ship the previous version's notes.
"""
import html
import re
import sys

version, path = sys.argv[1:]
lines = open(path, encoding="utf-8").read().strip().splitlines()
if lines[0] != f"# {version}":
    sys.exit(f"{path} starts with {lines[0]!r}; write the notes for {version} first")

out, in_list = [], False
for line in lines[1:]:
    text = re.sub(r"\*\*(.+?)\*\*", r"<b>\1</b>", html.escape(line.strip(), quote=False))
    item = text.startswith("- ")
    if item != in_list:
        out.append("<ul>" if item else "</ul>")
        in_list = item
    if text:
        out.append(f"<li>{text[2:]}</li>" if item else f"<p>{text}</p>")
if in_list:
    out.append("</ul>")
print("<style>:root{color-scheme:light dark}body{font:13px -apple-system}ul{padding-left:18px}li{margin:4px 0}</style>" + "".join(out))
