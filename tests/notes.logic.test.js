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

check("a heading marker needs a space after it", logic.title("#\n# \n##  Two"), "#")
check("a line break from Windows is not part of the title", logic.title("# One\r\n\r\ntwo\r\n"), "One")
check("a long title is cut at 200", logic.title("x".repeat(500)), "x".repeat(200))
check("a long preview is cut at 200", logic.preview("t\n" + "ab\n".repeat(500)), ("ab ".repeat(100)).slice(0, 200))

// The row helpers once split the whole note (up to 100000 characters) for every row.
// They are checked against that first version on seeded random notes, so a change
// to what a row shows fails here, then for how much of a huge note they read.
const reference = {
  filled: text => text.split("\n").map(line => line.trim()).filter(line => line !== ""),
  title(text) { const lines = this.filled(text); return lines.length === 0 ? "Empty note" : lines[0].replace(/^#+\s+/, "").slice(0, 200) },
  preview(text) { return this.filled(text).slice(1).join(" ").slice(0, 200) }
}
let seed = 20261225
const random = () => { seed = (seed + 0x6D2B79F5) | 0; let t = Math.imul(seed ^ (seed >>> 15), 1 | seed); t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t; return ((t ^ (t >>> 14)) >>> 0) / 4294967296 }
const pick = list => list[Math.floor(random() * list.length)]
const pieces = ["\n", "\n", "\n", "\r\n", " ", "  ", "\t", "#", "##", "# ", "## ", "a", "word", "two words", "\u00a0", "\ufeff", "\u2028", "\u2029",
  "\u0085", "\u3000", "\ud83d\ude00", "\ud83d", "\ude00", "日本語", "é", "x".repeat(90), "y".repeat(210), "\r"]
const same = (name, text) => {
  count += 1
  assert.strictEqual(logic.title(text), reference.title(text), name + ": title of " + JSON.stringify(text.slice(0, 80)))
  assert.strictEqual(logic.preview(text), reference.preview(text), name + ": preview of " + JSON.stringify(text.slice(0, 80)))
}
for (let i = 0; i < 20000; i++) {
  let text = ""
  for (let n = Math.floor(random() * 40); n > 0; n--) text += pick(pieces)
  same("random note", text)
}
// The preview stops once it has 200 characters, so test every line length around that edge.
for (let first = 0; first < 3; first++) for (let a = 1; a <= 205; a += (a < 190 || a > 202 ? 7 : 1)) for (const eol of ["\n", "\r\n", "\n\n  \n"]) {
  const head = first === 0 ? "t" : first === 1 ? "# t" : "\n \n  # t"
  same("lines around 200", head + eol + "a".repeat(a) + eol + "b".repeat(Math.max(1, 199 - a)) + eol + "tail" + eol)
  same("two lines around 200", head + eol + "a".repeat(a) + eol + "b" + eol + "c".repeat(205 - a) + eol + "d")
}
for (const [name, text] of [["empty", ""], ["blank only", " \n\t\n\r\n"], ["blank tail", "t\nu" + "\n".repeat(100000)], ["space tail", "t\nu\n" + " ".repeat(100000)],
  ["blank lead", " \n".repeat(50000) + "t\nu"], ["one long line", "w ".repeat(50000)], ["short lines", "x\n".repeat(50000)],
  ["Windows lines", "# t\r\n" + "word word\r\n".repeat(9000)], ["no newline at all", "word"], ["lone newline", "\n"]]) same(name, text)
const lines = "line of a long note\n".repeat(5000)
const reads = { count: 0 }
const originals = { trim: String.prototype.trim, indexOf: String.prototype.indexOf }
for (const method of Object.keys(originals)) String.prototype[method] = function (...args) { reads.count += 1; return originals[method].apply(this, args) }
try { logic.title(lines); logic.preview(lines) } finally { Object.assign(String.prototype, originals) }
assert.ok(reads.count > 0 && reads.count < 100, "a row read " + reads.count + " times from a note of 5000 lines")
count += 1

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
