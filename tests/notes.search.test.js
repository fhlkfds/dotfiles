"use strict"
// Quick notes search. Run by tests/notes.test.sh with the path to NotesLogic.js.
//
// `matching` keeps what it lower-cased between keys, so every check compares it with
// a plain scan: the code this module had before it cached anything.
const assert = require("node:assert")
const path = require("node:path")
const v8 = require("node:v8")
const vm = require("node:vm")
const logic = require(path.resolve(process.argv[2]))

let count = 0
const check = (name, actual, expected) => {
  assert.deepStrictEqual(actual, expected, name)
  count += 1
}
const ok = (name, condition) => check(name, Boolean(condition), true)

// The straightforward scan: lower-case the whole note for every key.
function plain(notes, query) {
  const words = query.toLowerCase().split(/\s+/).filter(word => word !== "")
  if (words.length === 0) return notes
  return notes.filter(note => {
    const text = note.text.toLowerCase()
    return words.every(word => text.indexOf(word) !== -1)
  })
}

// Same notes, same order, the very same objects.
function same(notes, query, label) {
  const got = logic.matching(notes, query)
  const want = plain(notes, query)
  assert.strictEqual(got.length, want.length, `${label}: ${JSON.stringify(query)} found ${got.length}, a plain scan ${want.length}`)
  got.forEach((note, at) => assert.strictEqual(note, want[at], `${label}: ${JSON.stringify(query)} result ${at}`))
  if (want === notes) assert.strictEqual(got, notes, `${label}: a blank search returns the list itself`)
  count += 1
  return got
}

// Every key of typing the query and rubbing it out again, as the search box sends them.
function prefixes(query) {
  const letters = Array.from(query)
  const up = letters.map((_, at) => letters.slice(0, at + 1).join(""))
  const down = letters.map((_, at) => letters.slice(0, letters.length - at - 1).join(""))
  return up.concat(down)
}
function typed(notes, query, label) {
  prefixes(query).forEach(key => same(notes, key, label))
}
const typeUp = (notes, query) => prefixes(query).slice(0, Array.from(query).length).forEach(key => logic.matching(notes, key))

// ---- made-up notes: mixed case, other alphabets, odd line ends, empty ones ----
let seed = 20261226
const random = () => {
  seed = (seed + 0x6d2b79f5) | 0
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296
}
const pick = list => list[Math.floor(random() * list.length)]
const WORDS = ["Meeting", "agenda", "BUDGET", "trip", "Python", "error", "file", "the", "and", "Router", "password", "shelf",
  "Café", "STRASSE", "Straße", "İstanbul", "istanbul", "ΟΔΟΣ", "οδος", "Σίσυφος", "日本語", "メモ", "naïve", "e\u0301clair", "éclair",
  "KELVIN", "\u212Aelvin", "ǅungla", "ﬁnal", "🎨", "x", "a", "# Heading", "- [x]", "```sh", "(50 mm)", "[link](https://example.org)"]
const note = (at, size) => {
  const parts = []
  while (parts.join(" ").length < size) parts.push(pick(WORDS))
  const sep = random() < 0.15 ? "\r\n" : random() < 0.5 ? "\n" : " "
  return { path: `/n/note-${String(at).padStart(4, "0")}.md`, mtime: 1000 - at, text: parts.join(sep) }
}
const list = (n, size) => Array.from({ length: n }, (_, at) => note(at, Math.floor(random() * size)))

const QUERIES = ["meeting", "MEETING agenda", "agenda   meeting", "  trip\tbudget\n", "python error file", "the and", "xyzzy", "meeting xyzzy",
  "café", "CAFÉ", "straße", "strasse", "istanbul", "İstanbul", "i\u0307stanbul", "οδοσ", "οδος", "ΟΔΟΣ", "σίσυφος", "日本", "メモ",
  "éclair", "e\u0301clair", "kelvin", "\u212Aelvin", "ǆungla", "final", "ﬁnal", "🎨", "# heading", "- [x]", "```", "(50", "](https", "x a", "", "   ", "\n"]

for (const [label, notes] of [["small", list(40, 200)], ["ordinary", list(60, 1500)], ["long", list(4, 30000)], ["one", list(1, 400)], ["none", []]]) {
  for (const query of QUERIES) typed(notes, query, label)
  // The same list again, with every copy already made: still the same answers.
  for (const query of QUERIES) typed(notes, query, label + " warm")
  // Searches that alternate, so a cache for the last query cannot be what answers.
  for (let round = 0; round < 2; round += 1) QUERIES.forEach(query => same(notes, query, label + " mixed"))
}
check("empty notes and an empty search", logic.matching([], ""), [])
const blank = list(3, 50)
ok("a blank search is the list itself", logic.matching(blank, "") === blank && logic.matching(blank, " \t") === blank)
const empties = [{ path: "/n/e.md", mtime: 1, text: "" }, { path: "/n/f.md", mtime: 0, text: "x" }]
check("a note with no text matches only a blank search", logic.matching(empties, "x").map(n => n.path), ["/n/f.md"])

// ---- the cases a cache gets wrong: the same note, with different text ----
const base = () => [
  { path: "/n/b.md", mtime: 2, text: "Router password is on the shelf" },
  { path: "/n/a.md", mtime: 1, text: "Shelf brackets (50 mm)" }
]
const names = (notes, query) => logic.matching(notes, query).map(n => n.path)
{
  let notes = base()
  check("before the edit", names(notes, "router"), ["/n/b.md"])
  // Typing in the editor: the saved note replaces its old self, same path.
  notes = logic.withSaved(notes, { path: "/n/b.md", mtime: 3, text: "Router password is on the table" })
  check("an edited note is searched by its new text", names(notes, "shelf"), ["/n/a.md"])
  check("an edited note still matches its new words", names(notes, "table"), ["/n/b.md"])
  // Same path, same length, different letters: a length or mtime check would miss it.
  const before = names(notes, "table")
  notes = [{ path: "/n/b.md", mtime: 3, text: "Router password is on the sofa!" }, notes[1]]
  check("same path and same length, other text", [before, names(notes, "table"), names(notes, "sofa")], [["/n/b.md"], [], ["/n/b.md"]])
  // Another program rewrote the file with the same length and the same mtime.
  notes = [{ path: "/n/b.md", mtime: 3, text: "Router password is on the SHELF!" }, notes[1]]
  check("same path, length and time, other text", [names(notes, "sofa"), names(notes, "shelf")], [[], ["/n/b.md", "/n/a.md"]])
  // The list is read again: new objects, as load.py makes them.
  notes = JSON.parse(JSON.stringify(notes))
  notes[0].text = "Router password is on the sofa!"
  check("a list read again is not the list before", [names(notes, "sofa"), names(notes, "shelf")], [["/n/b.md"], ["/n/a.md"]])
  // Nothing replaces the object, but its text changes.
  notes[1].text = "Brackets 50 mm and a sofa"
  check("text changed in place", [names(notes, "sofa"), names(notes, "shelf")], [["/n/b.md", "/n/a.md"], []])
  // A deleted note, a moved note (same text, new path), a trashed one.
  notes = logic.without(notes, "/n/b.md")
  check("a deleted note is gone", names(notes, "sofa"), ["/n/a.md"])
  const moved = [{ path: "/n/private/a.md", mtime: 9, text: notes[0].text }]
  check("a moved note is found where it is now", [names(moved, "sofa"), names(moved, "brackets")], [["/n/private/a.md"], ["/n/private/a.md"]])
  check("and nothing is found where it was", names(notes.filter(n => n.path === "/n/gone.md"), "sofa"), [])
  // Pinning changes no note, so the same list gives the same answers.
  check("pinning leaves the answers alone", [names(moved, "sofa"), names(moved, "sofa")], [["/n/private/a.md"], ["/n/private/a.md"]])
  // Close and open again: a blank search, then new text.
  check("search, close, reopen, search", [names(moved, "sofa"), logic.matching(moved, "").length, names(moved, "sofa")], [["/n/private/a.md"], 1, ["/n/private/a.md"]])
  moved[0] = { path: "/n/private/a.md", mtime: 10, text: "nothing like it" }
  check("reopened after the note changed", names(moved, "sofa"), [])
}
{
  // The long note is cut as the list keeps it, and the cut text is what is searched.
  const long = logic.withSaved([], { path: "/n/c.md", mtime: 1, text: "x".repeat(logic.MAX_TEXT - 3) + "tail beyond the cut" })
  check("text past the cut is not searched", [names(long, "x"), names(long, "beyond")], [["/n/c.md"], []])
}
{
  // A long typing session on one open note with the search still on: every save makes a new list.
  let notes = list(30, 800)
  let text = notes[0].text
  for (let at = 0; at < 40; at += 1) {
    text = text + (at % 7 === 0 ? " kzqfresh" : " ok")
    notes = logic.withSaved(notes, { path: notes[0].path, mtime: 100 + at, text })
    same(notes, "kzqfresh", "saving")
    same(notes, "ok", "saving")
    same(notes, "meeting python", "saving")
  }
}

// ---- the same list object changed in place: moved rows, swapped texts, removed rows ----
{
  const notes = list(30, 600)
  const keys = ["meeting", "python error", "kzqswap", "x"]
  keys.forEach(key => same(notes, key, "in place before"))
  notes.reverse()
  keys.forEach(key => same(notes, key, "in place reversed"))
  notes.sort((a, b) => a.text.length - b.text.length)
  keys.forEach(key => same(notes, key, "in place sorted"))
  const swap = notes[2].text
  notes[2].text = notes[5].text + " kzqswap"
  notes[5].text = swap
  keys.forEach(key => same(notes, key, "in place swapped texts"))
  notes.splice(3, 4)
  keys.forEach(key => same(notes, key, "in place rows removed"))
  notes.unshift({ path: "/n/inserted.md", mtime: 9, text: "kzqswap inserted" })
  notes.push({ path: notes[1].path, mtime: 9, text: "same path again, kzqswap" })
  keys.forEach(key => same(notes, key, "in place rows added, one path twice"))
  logic.matching(notes, "")
}

// ---- searching in order, with the lists made as NotesState makes them ----
{
  let notes = list(60, 900)
  const rounds = [
    notes => logic.withSaved(notes, { path: "/n/new.md", mtime: 5000, text: "kzqnew Meeting" }),
    notes => logic.without(notes, notes[3].path),
    notes => notes.map(n => ({ path: n.path, mtime: n.mtime, text: n.text })),
    notes => notes.map(n => ({ path: n.path, mtime: n.mtime, text: n.text.toUpperCase() })),
    notes => notes.slice().reverse(),
    notes => notes.map((n, at) => at % 5 === 0 ? { path: n.path, mtime: n.mtime + 1, text: "kzqnew edited " + n.text.slice(0, 20) } : n)
  ]
  for (const step of rounds) {
    for (const query of ["meeting", "kzqnew", "kzqnew meeting", "x", "kzqnew edited", "zzzz"]) typed(notes, query, "after a change")
    notes = step(notes)
  }
}

// ---- the work: each note is lower-cased once for a whole search, not once per key ----
const lowered = []
const original = String.prototype.toLowerCase
String.prototype.toLowerCase = function () { // eslint-disable-line no-extend-native
  if (this.length > 100) lowered.push(this.length)
  return original.call(this)
}
const lowers = fn => { lowered.length = 0; fn(); return lowered.length }
try {
  const notes = list(50, 3000).map((n, at) => ({ ...n, text: n.text.padEnd(400, ".") + at }))
  check("one search lower-cases each note once, not once per key",
    lowers(() => typeUp(notes, "meeting python")), notes.length)
  check("more keys, no more lower-casing", lowers(() => typeUp(notes, "agenda budget")), 0)
  // The list read again from disk: new objects, but most text is as it was.
  const again = notes.map((n, at) => at === 7 ? { ...n, text: n.text + " changed" } : { ...n })
  check("a list read again lower-cases only the notes that changed",
    lowers(() => typeUp(again, "meeting")), 1)
  const saved = logic.withSaved(again, { path: again[0].path, mtime: 9, text: again[0].text + " saved" })
  check("a save lower-cases only the saved note", lowers(() => logic.matching(saved, "meeting")), 1)
  const fewer = logic.without(saved, saved[4].path)
  check("a deleted note costs nothing", lowers(() => logic.matching(fewer, "meeting")), 0)
  logic.matching(fewer, "")
  check("a blank search lets go of the copies, so the next search makes them again",
    lowers(() => logic.matching(fewer, "meeting")), fewer.length)
  // Closing blanks the query. A save or a listing that arrives after that searches nothing.
  typeUp(fewer, "meeting")
  logic.matching(fewer, "")
  const after = logic.withSaved(fewer, { path: fewer[0].path, mtime: 11, text: fewer[0].text + " late" })
  check("a late save or listing in a closed panel lower-cases nothing",
    lowers(() => { logic.matching(after, ""); logic.matching(after.map(n => ({ ...n })), "") }), 0)
  check("and the next search starts from nothing", lowers(() => logic.matching(after, "meeting")), after.length)
} finally {
  String.prototype.toLowerCase = original // eslint-disable-line no-extend-native
}

// ---- memory: what a search keeps does not hold old notes ----
v8.setFlagsFromString("--expose-gc")
const collect = vm.runInNewContext("gc")
const weak = []
const track = notes => { weak.push(new WeakRef(notes[0])); return notes }
let live = track(list(5, 500))
logic.matching(live, "meeting")
live = track(list(5, 500)) // the list is replaced and searched again
logic.matching(live, "meeting")
live = track(list(5, 500))
logic.matching(live, "meeting python")
logic.matching(live, "")
live = null
// A WeakRef keeps its target until the end of the turn, so collect on the next one.
setImmediate(() => {
  collect()
  check("lists that were replaced, and one searched blank, are not kept", weak.filter(ref => ref.deref() !== undefined).length, 0)
  console.log(`ok: notes search (${count} assertions)`)
})
