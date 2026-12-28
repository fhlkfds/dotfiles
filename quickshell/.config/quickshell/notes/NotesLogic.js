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

// Calls take(line) with each line that has text, trimmed, until it returns true.
// A row only needs the start of a note, so this stops early instead of
// splitting all 100000 characters.
function eachFilledLine(text, take) {
  for (var start = 0; start <= text.length;) {
    var end = text.indexOf("\n", start)
    if (end === -1) end = text.length
    var line = text.slice(start, end).trim()
    start = end + 1
    if (line !== "" && take(line)) return
  }
}

function title(text) {
  var first = ""
  eachFilledLine(text, function (line) { first = line; return true })
  return first === "" ? "Empty note" : first.replace(/^#+\s+/, "").slice(0, 200)
}

function preview(text) {
  var rest = [], size = 0, skipped = false
  eachFilledLine(text, function (line) {
    if (!skipped) { skipped = true; return false }
    rest.push(line)
    size += line.length + 1
    return size > 200
  })
  return rest.join(" ").slice(0, 200)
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
// it for every note on every key. The copy for row `at` is good while that row
// still holds the same text, which is checked on every use, so an edit, a file
// another program rewrote, a note that moved or a list reordered in place can
// never be answered from an old copy. A blank search keeps nothing, and a new
// list takes over only the copies of notes that kept their path and text, so
// removed and replaced notes are not retained.
var lowered = null

function lowerCopies(notes) {
  if (lowered !== null && lowered.notes === notes) return lowered
  var texts = new Array(notes.length)
  var lows = new Array(notes.length)
  if (lowered !== null) {
    var earlier = new Map()
    lowered.notes.forEach(function (note, at) {
      if (lowered.lows[at] !== undefined && lowered.texts[at] === note.text) earlier.set(note.path, at)
    })
    notes.forEach(function (note, at) {
      var was = earlier.get(note.path)
      if (was !== undefined && lowered.texts[was] === note.text) {
        texts[at] = note.text
        lows[at] = lowered.lows[was]
      }
    })
  }
  lowered = { notes: notes, texts: texts, lows: lows }
  return lowered
}

// Every word has to appear somewhere in the note, in any order.
function matching(notes, query) {
  var words = query.toLowerCase().split(/\s+/).filter(function (word) { return word !== "" })
  if (words.length === 0) {
    lowered = null
    return notes
  }
  var copies = lowerCopies(notes)
  var found = []
  for (var at = 0; at < notes.length; at++) {
    var note = notes[at]
    var text = copies.lows[at]
    if (text === undefined || copies.texts[at] !== note.text) {
      text = note.text.toLowerCase()
      copies.texts[at] = note.text
      copies.lows[at] = text
    }
    var hit = true
    for (var w = 0; w < words.length; w++) {
      if (text.indexOf(words[w]) === -1) {
        hit = false
        break
      }
    }
    if (hit) found.push(note)
  }
  return found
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
