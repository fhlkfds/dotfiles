#!/usr/bin/env python3
"""List quick notes for the notes panel: load.py SHARED_DIR STATE_DIR

Prints a JSON array of {path, mtime, text}, newest first, for the shared notes
and the private ones in STATE_DIR/private. NotesState.qml runs it after the
panel is on screen, so reading a big folder never delays the first letter.

It also makes both folders, and closes STATE_DIR to other users, because that
is where private and deleted notes live.
"""
import json
import os
import sys

# The panel searches this much of each note. Opening one reads the whole file.
MAX_TEXT = 100_000
# The shell parses the whole list at once, so past this much text the older
# notes come with only their first lines.
MAX_TOTAL = 2_000_000
FIRST_LINES = 300


def find_notes(folder):
    try:
        entries = list(os.scandir(folder))
    except FileNotFoundError:
        return
    for entry in entries:
        if entry.name.startswith(".") or not entry.name.endswith(".md"):
            continue
        try:
            if entry.is_file():
                yield entry.stat().st_mtime_ns, entry.path
        except OSError as error:
            skipped(entry.path, error)


def read_notes(found):
    left = MAX_TOTAL
    for mtime, path in found:
        try:
            with open(path, encoding="utf-8", errors="replace") as handle:
                text = handle.read(max(FIRST_LINES, min(MAX_TEXT, left)))
        except OSError as error:
            skipped(path, error)
            continue
        left -= len(text)
        yield {"path": path, "mtime": mtime // 1_000_000, "text": text}


def skipped(path, error):
    print(f"notes: skipped {path}: {error.strerror}", file=sys.stderr)


def main(argv):
    if len(argv) != 2:
        print("usage: load.py SHARED_DIR STATE_DIR", file=sys.stderr)
        return 2
    shared, state = argv
    os.makedirs(shared, exist_ok=True)
    os.makedirs(state, mode=0o700, exist_ok=True)
    os.chmod(state, 0o700)
    found = [*find_notes(shared), *find_notes(os.path.join(state, "private"))]
    json.dump(list(read_notes(sorted(found, reverse=True))), sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
