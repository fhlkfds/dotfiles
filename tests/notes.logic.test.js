"use strict"
// Pure logic for quick notes. Run by tests/notes.test.sh with the path to NotesLogic.js.
const assert = require("node:assert")
const logic = require(require("node:path").resolve(process.argv[2]))

let count = 0
const check = (name, actual, expected) => {
  assert.deepStrictEqual(actual, expected, name)
  count += 1
}

const at = new Date(2026, 0, 5, 9, 4, 7, 32)
check("a file name sorts by when the note was started", logic.stamp(at), "2026-01-05-090407-032")
check("a second copy keeps the first copy's name in front",
  logic.variantPath("/n/2026-01-05-090407-032.md", "mine", at), "/n/2026-01-05-090407-032-mine-090407-032.md")
check("a file name is the last part of a path", logic.fileName("/a/b.c/d.md"), "d.md")

check("a note in the folder is inside it", logic.isInside("/n/private/a.md", "/n/private"), true)
check("a folder with a longer name is a different folder", logic.isInside("/n/private-2/a.md", "/n/private"), false)

check("the title is the first line with text", logic.title("\n\n  # Shopping list \nmilk"), "Shopping list")
check("a tag is not a heading", logic.title("#idea for later"), "#idea for later")
check("a blank note has a title", logic.title(" \n"), "Empty note")
check("the preview is the rest on one line", logic.preview("One\n\ntwo\n  three"), "two three")
check("a one-line note has no preview", logic.preview("One"), "")

const now = new Date(2026, 5, 10, 12, 0, 0).getTime()
const minutes = value => now - value * 60000
check("just now", logic.age(minutes(0.5), now), "now")
check("a clock that ran ahead", logic.age(now + 90000, now), "now")
check("minutes", logic.age(minutes(59), now), "59 min")
check("hours", logic.age(minutes(60), now), "1 h")
check("days show the date", logic.age(new Date(2026, 4, 3).getTime(), now), "May 3")
check("another year shows the year", logic.age(new Date(2025, 11, 23).getTime(), now), "Dec 23, 2025")

const notes = [
  { path: "/n/b.md", mtime: 2, text: "Router password is on the shelf" },
  { path: "/n/a.md", mtime: 1, text: "Shelf brackets (50 mm)" }
]
const hits = query => logic.matching(notes, query).map(note => note.path)
check("no search shows everything", hits("  "), ["/n/b.md", "/n/a.md"])
check("case does not matter", hits("SHELF"), ["/n/b.md", "/n/a.md"])
check("every word has to match, in any order", hits("shelf router"), ["/n/b.md"])
check("symbols are plain text", hits("(50"), ["/n/a.md"])
check("nothing found", hits("shelf zebra"), [])

const saved = { path: "/n/a.md", mtime: 3, text: "new" }
check("a saved note moves to the top once", logic.withSaved(notes, saved), [saved, notes[0]])
check("a removed note is gone", logic.without(notes, "/n/b.md"), [notes[1]])
check("the list keeps only the start of a huge note", logic.withSaved([], { path: "/n/c.md", mtime: 1, text: "x".repeat(150000) })[0].text.length, logic.MAX_TEXT)

check("pins are read", logic.parsePins('["/n/a.md"]'), ["/n/a.md"])
check("a missing file has no pins", logic.parsePins(""), [])
check("a damaged file has no pins", logic.parsePins('{"a":1}'), [])
check("bad pins are dropped", logic.parsePins('[1,"","/a","/b","/c","/d"]'), ["/a", "/b", "/c"])

console.log(`ok: notes logic (${count} assertions)`)
