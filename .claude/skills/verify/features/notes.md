# Quick notes

A scratchpad on SUPER+Z. A panel opens with an empty note, saves while you
type, and lists every note beside the editor. Each note is one Markdown file
that any editor or agent can read. Private and deleted notes live in a separate
folder. Up to three notes can be pinned to the desktop.

## Sub-features

- `notes-open`: SUPER+Z or lmenu opens the panel on an empty note; Escape, a click outside, the key again and SUPER+Q close it and keep the text.
- `notes-save`: saved 400 ms after the first unsaved letter, and on close. A refused save keeps the text and retries.
- `notes-clash`: a file changed by another program is loaded, or kept beside yours when both changed.
- `notes-find`: Ctrl+F searches all text in any word order; Ctrl+Up and Ctrl+Down move through the list.
- `notes-private`: Ctrl+L moves the note between the shared folder and the private one.
- `notes-pin`: Ctrl+P shows the note on the desktop, three at most.
- `notes-delete`: Ctrl+Delete moves the note to the trash folder.

## How to get to it (user POV)

- Press SUPER+Z and type. Press Escape when done.
- Press SUPER+Z, then Ctrl+F, to find an older note.
- Open lmenu (SUPER+SHIFT+A), Trigger, Quick notes.
- Scripts: `quickshell ipc call notes toggle`.

## Driving it with verify

Preconditions:

- `$V launch` printed `ready: run <id>`, and `$V doctor` printed `doctor: ok to drive`.
- `quickshell`, `node` and `python3` are installed. `doctor` notes any that are missing.

- **Walk the journey and picture it.** Run `$V shot notes`. Expect
  `PASS notes: typed, saved, searched, opened a private note and pinned two; 5 PNGs`.
  Open `notes-empty.png`, `notes-typed.png`, `notes-search.png`,
  `notes-private.png` and `notes-pinned.png`. The list is on the left, the
  editor on the right, the state of the save bottom left. The private row reads
  `Private: hidden from agents`.
- **Check every rule.** Run
  `$V run --label notes-test -- bash tests/notes.test.sh`. Expect
  `ok: NotesSmoke.qml (… assertions)` and `ok: 6 crashes while typing, worst: …`
  with a loss under 1000 ms. The smoke needs `NOTES_DIR` and `NOTES_STATE_DIR`,
  which the test sets. Without them it fails on purpose.
- **See the menu row.** `$V lmenu trigger` lists `trigger.notes`.
- **See the key in the palette.** Run `python3 tests/keybinds-collector.test.py`
  on the host.

## Gotchas

- `NotesPanel.qml` and `NotesPinned.qml` are layer-shell windows, which cannot
  load headless. The key, the click outside, keyboard focus and clicks passing
  through a pinned note stay unverified without a Wayland session.
- FileView skips a `setText` equal to its last one until it has read the file
  again, and sends no signal. `NotesState.flush` reads before every save for
  that reason.
- A crash can leave a half-written `<note>.md.XXXXXX`, or a `<note>.md.removing`
  that was about to be deleted, in the folder. The list ignores both.
- `$V shot` copies `quickshell/.config/quickshell/` when the shot runs. Re-run
  it after every edit.
