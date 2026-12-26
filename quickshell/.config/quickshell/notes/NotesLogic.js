// Pure helpers for quick notes. NotesState.qml owns the state and the files.
//
// A note is { path, mtime, text }: where it lives says whether it is private,
// and its file name is when it was started.
var MAX_PINS = 3
// How much of a note the list keeps, as in load.py.
var MAX_TEXT = 100000
var MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

function pad(value, width) {
  var text = String(value)
  while (text.length < width) text = "0" + text
  return text
}

function clockStamp(date) {
  return pad(date.getHours(), 2) + pad(date.getMinutes(), 2) + pad(date.getSeconds(), 2)
    + "-" + pad(date.getMilliseconds(), 3)
}

function stamp(date) {
  return date.getFullYear() + "-" + pad(date.getMonth() + 1, 2) + "-" + pad(date.getDate(), 2)
    + "-" + clockStamp(date)
}

function fileName(path) {
  return path.slice(path.lastIndexOf("/") + 1)
}

function isInside(path, dir) {
  return dir !== "" && path.indexOf(dir + "/") === 0
}

// The name for a second copy, when the first name holds different text.
function variantPath(path, tag, date) {
  return path.replace(/\.md$/, "") + "-" + tag + "-" + clockStamp(date) + ".md"
}

function filledLines(text) {
  return text.split("\n").map(function (line) { return line.trim() })
    .filter(function (line) { return line !== "" })
}

function title(text) {
  var lines = filledLines(text)
  return lines.length === 0 ? "Empty note" : lines[0].replace(/^#+\s+/, "").slice(0, 200)
}

function preview(text) {
  return filledLines(text).slice(1).join(" ").slice(0, 200)
}

function age(mtime, now) {
  var minutes = Math.floor((now - mtime) / 60000)
  if (minutes < 1) return "now"
  if (minutes < 60) return minutes + " min"
  if (minutes < 24 * 60) return Math.floor(minutes / 60) + " h"
  var then = new Date(mtime)
  var day = MONTHS[then.getMonth()] + " " + then.getDate()
  return then.getFullYear() === new Date(now).getFullYear() ? day : day + ", " + then.getFullYear()
}

// What the search in progress has lower-cased, so the next key does not do it
// again. Lower-casing a note costs as much as scanning it, and the old code did
// it for every note on every key. A copy is good while its note keeps the same
// path and the same text, which is checked on every use, so an edit, a file
// another program rewrote, or a note that moved can never be answered from an
// old copy. Nothing is kept for a blank search, and a new list keeps copies only
// for the notes it still holds, so removed and replaced notes are not retained.
var lowered = null

function lowerCopies(notes) {
  if (lowered !== null && lowered.notes === notes) return lowered.copies
  var copies = new Map()
  if (lowered !== null) notes.forEach(function (note) {
    var old = lowered.copies.get(note.path)
    if (old !== undefined) copies.set(note.path, old)
  })
  lowered = { notes: notes, copies: copies }
  return copies
}

function lowerText(copies, note) {
  var copy = copies.get(note.path)
  if (copy !== undefined && copy.text === note.text) {
    copy.text = note.text
    return copy.lower
  }
  var lower = note.text.toLowerCase()
  copies.set(note.path, { text: note.text, lower: lower })
  return lower
}

// Every word has to appear somewhere in the note, in any order.
function matching(notes, query) {
  var words = query.toLowerCase().split(/\s+/).filter(function (word) { return word !== "" })
  if (words.length === 0) {
    lowered = null
    return notes
  }
  var copies = lowerCopies(notes)
  return notes.filter(function (note) {
    var text = lowerText(copies, note)
    return words.every(function (word) { return text.indexOf(word) !== -1 })
  })
}

function without(notes, path) {
  return notes.filter(function (note) { return note.path !== path })
}

function withSaved(notes, saved) {
  var entry = { path: saved.path, mtime: saved.mtime, text: saved.text.slice(0, MAX_TEXT) }
  return [entry].concat(without(notes, saved.path))
}

function parsePins(raw) {
  try {
    var value = JSON.parse(raw)
    if (!Array.isArray(value)) return []
    return value.filter(function (path) { return typeof path === "string" && path !== "" }).slice(0, MAX_PINS)
  } catch (error) {
    return []
  }
}

if (typeof module !== "undefined") {
  module.exports = {
    MAX_PINS: MAX_PINS, MAX_TEXT: MAX_TEXT, stamp: stamp, fileName: fileName, isInside: isInside,
    variantPath: variantPath, title: title, preview: preview, age: age,
    matching: matching, without: without, withSaved: withSaved, parsePins: parsePins
  }
}
