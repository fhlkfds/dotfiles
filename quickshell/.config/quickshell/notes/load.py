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


def read_notes(folder):
    try:
        entries = list(os.scandir(folder))
    except FileNotFoundError:
        return
    for entry in entries:
        if entry.name.startswith(".") or not entry.name.endswith(".md"):
            continue
        try:
            if not entry.is_file():
                continue
            with open(entry.path, encoding="utf-8", errors="replace") as handle:
                text = handle.read(MAX_TEXT)
            yield {"path": entry.path, "mtime": entry.stat().st_mtime_ns // 1_000_000, "text": text}
        except OSError as error:
            print(f"notes: skipped {entry.path}: {error.strerror}", file=sys.stderr)


def main(argv):
    if len(argv) != 2:
        print("usage: load.py SHARED_DIR STATE_DIR", file=sys.stderr)
        return 2
    shared, state = argv
    os.makedirs(shared, exist_ok=True)
    os.makedirs(state, mode=0o700, exist_ok=True)
    os.chmod(state, 0o700)
    notes = [*read_notes(shared), *read_notes(os.path.join(state, "private"))]
    notes.sort(key=lambda note: note["mtime"], reverse=True)
    json.dump(notes, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
