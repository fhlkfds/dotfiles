import Quickshell
import Quickshell.Io
import QtQuick
import QtTest

// Headless harness for quick notes: the real NotesState, NotesPanelContent and
// NotesPinnedCards on real files, driven with real key events. The folders are
// wherever NOTES_DIR and NOTES_STATE_DIR point; tests/notes.test.sh sets both,
// and the smoke stops if either is missing, so it cannot touch real notes.
//
// NOTES_SMOKE_TYPE=1 types one letter every 30 ms and logs each instead, until
// the test kills it.
Scope {
  id: smoke
  property int failures: 0
  property string first: ""
  property string second: ""

  FloatingWindow {
    implicitWidth: 820
    implicitHeight: 460
    visible: true
    color: "transparent"
    NotesPanelContent {
      id: content
      anchors.fill: parent
      shown: NotesState.panelVisible
      onCloseRequested: NotesState.close()
    }
    NotesPinnedCards { id: cards }
  }
  TestEvent { id: input }

  function check(name, condition) {
    if (condition) console.log("ok   " + name)
    else { console.log("FAIL " + name); ++smoke.failures }
  }

  // A fresh FileView per call, so nothing comes from NotesState's own.
  function withFile(path, use) {
    const file = Qt.createQmlObject('import Quickshell.Io; FileView { blockLoading: true; blockWrites: true; printErrors: false }', smoke)
    file.path = path
    const result = use(file)
    file.destroy()
    return result
  }
  function onDisk(path) { return withFile(path, file => { const text = file.text(); return file.loaded ? text : null }) }
  function writeElsewhere(path, text) { withFile(path, file => file.setText(text)) }

  function key(code, modifiers) { input.keyClick(code, modifiers || Qt.NoModifier, -1) }
  function ctrl(code) { key(code, Qt.ControlModifier) }
  // keyClick reads a numeric string as a key code, so letters and spaces only.
  function type(text) {
    for (const letter of text) key(letter === " " ? Qt.Key_Space : Qt.Key_A + letter.charCodeAt(0) - 97)
  }
  function paths() { return NotesState.notes.map(note => note.path) }
  function cardTexts() {
    return cards.children.filter(card => card.modelData !== undefined && card.text !== "").map(card => card.text)
  }

  // Runs `next` once `ready` holds. A wait that never ends is a failure.
  Timer {
    id: poll
    property string what: ""
    property var ready: null
    property var next: null
    property int tries: 0
    interval: 10
    repeat: true
    onTriggered: {
      const done = ready()
      if (!done && ++tries < 300) return
      stop()
      smoke.check(what, done)
      next()
    }
  }
  function until(what, ready, next) {
    poll.what = what
    poll.ready = ready
    poll.next = next
    poll.tries = 0
    poll.start()
  }

  // Qt.quit() is lost if it fires before the shell finishes loading.
  Timer { interval: 100; running: true; onTriggered: smoke.main() }

  function main() {
    if (!Quickshell.env("NOTES_DIR") || !Quickshell.env("NOTES_STATE_DIR")) {
      console.log("FAIL NOTES_DIR and NOTES_STATE_DIR must be set")
      return Qt.quit()
    }
    if (Quickshell.env("NOTES_SMOKE_TYPE") === "1") {
      NotesState.togglePanel("smoke")
      typist.start()
      return
    }
    let index = 0
    const next = () => index < steps.length ? steps[index++](next) : finish()
    next()
  }

  Timer {
    id: typist
    interval: 30
    repeat: true
    onTriggered: {
      smoke.key(Qt.Key_A)
      console.log("typed " + NotesState.text.length + " " + Date.now())
    }
  }

  readonly property var steps: [
    next => {
      check("nothing is read before the first open", !NotesState.panelVisible && NotesState.path === "" && NotesState.notes.length === 0)
      NotesState.togglePanel("smoke")
      check("the key opens an empty note", NotesState.panelVisible && NotesState.text === "" && NotesState.status === "New note")
      NotesState.close()
      check("an empty note leaves no file", onDisk(NotesState.path) === null)
      NotesState.togglePanel("smoke")
      type("first thought")
      smoke.first = NotesState.path
      check("typing goes straight to the note", NotesState.text === "first thought" && NotesState.status === "Saving")
      until("the timer saves it", () => onDisk(smoke.first) === "first thought" && NotesState.status === "Saved", next)
    },
    next => {
      type(" more")
      key(Qt.Key_Escape)
      check("Escape closes and keeps the last letters", !NotesState.panelVisible && onDisk(smoke.first) === "first thought more")
      NotesState.togglePanel("smoke")
      check("opening again starts a new note", NotesState.path !== smoke.first && NotesState.text === "")
      type("second idea")
      smoke.second = NotesState.path
      NotesState.togglePanel("another")
      check("the key closes it from any monitor", !NotesState.panelVisible && onDisk(smoke.second) === "second idea")
      NotesState.togglePanel("smoke")
      until("the list shows both notes, newest first",
        () => JSON.stringify(paths()) === JSON.stringify([smoke.second, smoke.first]) && content.rowCount === 2, next)
    },

    // Search and moving around.
    next => {
      ctrl(Qt.Key_F)
      type("thought first")
      check("search finds words in any order", content.searching && content.rowCount === 1)
      ctrl(Qt.Key_N)
      check("Ctrl+N ends the search, so the new note will be listed", NotesState.query === "" && content.rowCount === 2 && !content.searching)
      ctrl(Qt.Key_F)
      type("thought first")
      key(Qt.Key_Return)
      check("Enter opens the hit with the cursor in the text", NotesState.path === smoke.first && !content.searching)
      type("s")
      check("and typing carries on at the end", NotesState.text === "first thought mores")
      ctrl(Qt.Key_F)
      key(Qt.Key_Escape)
      check("Escape clears a search before it closes", NotesState.query === "" && NotesState.panelVisible)
      ctrl(Qt.Key_Down)
      check("Ctrl+Down opens the next note", NotesState.path === smoke.second)
      check("leaving a note saves it", onDisk(smoke.first) === "first thought mores")
      ctrl(Qt.Key_Down)
      check("and stops at the end", NotesState.path === smoke.second)
      key(Qt.Key_Return)
      NotesState.open(smoke.first)
      next()
    },

    // Other programs writing the same file.
    next => {
      writeElsewhere(smoke.first, "changed by an editor")
      until("an outside edit shows up in the open note", () => NotesState.text === "changed by an editor", next)
    },
    next => {
      Quickshell.execDetached(["truncate", "-s", "0", smoke.first])
      until("a note emptied elsewhere is empty here too", () => NotesState.text === "" && NotesState.path === smoke.first, next)
    },
    next => {
      writeElsewhere(smoke.first, "changed by an editor")
      until("and fills again with it", () => NotesState.text === "changed by an editor", next)
    },
    next => {
      let blanks = 0
      const count = () => { if (NotesState.blank) ++blanks }
      NotesState.textChanged.connect(count)
      Quickshell.execDetached(["sh", "-c", 'rm -- "$1"; sleep 0.05; printf "saved in two steps" >"$1"', "sh", smoke.first])
      until("an editor that removes the file before writing it is followed", () => NotesState.text === "saved in two steps", () => {
        NotesState.textChanged.disconnect(count)
        check("without the note going blank in between", blanks === 0 && NotesState.path === smoke.first)
        next()
      })
    },
    next => {
      NotesState.newNote()
      type("doomed")
      NotesState.flush(true)
      const doomed = NotesState.path
      Quickshell.execDetached(["rm", "--", doomed])
      until("a note deleted elsewhere closes", () => NotesState.text === "" && NotesState.status === "This note was deleted elsewhere", () => {
        type("next")
        NotesState.flush(true)
        check("and typing does not bring it back", NotesState.path !== doomed && onDisk(doomed) === null && onDisk(NotesState.path) === "next")
        NotesState.remove()
        NotesState.open(smoke.first)
        next()
      })
    },
    next => {
      NotesState.edited("")
      NotesState.flush(true)
      writeElsewhere(smoke.first, "filled by an editor")
      NotesState.newNote()
      check("a note filled elsewhere is not removed as empty", !NotesState.removing.some(old => old.path === smoke.first) && onDisk(smoke.first) === "filled by an editor")
      NotesState.open(smoke.first)
      next()
    },
    next => {
      type("x")
      writeElsewhere(smoke.first, "changed again")
      NotesState.flush(true)
      check("a clash keeps the other version", onDisk(smoke.first) === "changed again")
      check("and saves mine beside it", NotesState.path !== smoke.first && onDisk(NotesState.path) === NotesState.text)
      check("and says so", NotesState.status === "Changed elsewhere, so both copies were kept")
      NotesState.remove()
      writeElsewhere(NotesState.sharedDir + "/crlf.md", "one\r\ntwo\u00a0three")
      NotesState.open(NotesState.sharedDir + "/crlf.md")
      NotesState.close()
      check("reading a note never rewrites it", onDisk(NotesState.sharedDir + "/crlf.md") === "one\r\ntwo\u00a0three")
      NotesState.togglePanel("smoke")
      NotesState.open(NotesState.sharedDir + "/gone.md")
      check("a note that vanished says so", NotesState.status === "That note is no longer there" && NotesState.text === "")
      next()
    },

    next => {
      NotesState.newNote()
      type("milk")
      const one = NotesState.path
      ctrl(Qt.Key_N)
      type("milk")
      const two = NotesState.path
      NotesState.flush(true)
      check("two notes in a row can hold the same text", one !== two && onDisk(one) === "milk" && onDisk(two) === "milk")
      NotesState.remove()
      NotesState.open(one)
      NotesState.remove()
      next()
    },

    // Private notes.
    next => {
      NotesState.newNote()
      ctrl(Qt.Key_L)
      check("a new note can start private", NotesState.status === "New private note")
      const shared = NotesState.sharedDir + "/" + NotesState.path.split("/").pop()
      type("quiet")
      NotesState.flush(true)
      check("its text goes to the private folder", onDisk(NotesState.privateDir + "/" + NotesState.path.split("/").pop()) === "quiet")
      check("and never to the shared one", onDisk(shared) === null)
      NotesState.open(smoke.second)
      ctrl(Qt.Key_L)
      check("a saved note can turn private", NotesState.isPrivate && onDisk(NotesState.path) === "second idea")
      until("and its shared copy is removed", () => onDisk(smoke.second) === null && NotesState.removing.length === 0, next)
    },
    next => {
      ctrl(Qt.Key_L)
      check("and turn back", NotesState.path === smoke.second && onDisk(smoke.second) === "second idea")
      ctrl(Qt.Key_L)
      ctrl(Qt.Key_L)
      const last = NotesState.path
      until("quick toggling keeps exactly one copy", () => NotesState.removing.length === 0
        && onDisk(last) === "second idea" && paths().filter(path => path.indexOf(smoke.second.split("/").pop().slice(0, 21)) !== -1).length === 1, next)
    },

    // The test's mv waits while this file says "wait", so these writes always land
    // before the removal.
    next => {
      NotesState.newNote()
      type("ours")
      NotesState.flush(true)
      const raced = NotesState.path
      const hold = NotesState.stateDir + "/hold"
      writeElsewhere(hold, "wait")
      ctrl(Qt.Key_L)
      writeElsewhere(raced, "newer")
      writeElsewhere(hold, "go")
      until("moving a note keeps a save made meanwhile", () => NotesState.removing.length === 0, () => {
        check("with its text", onDisk(raced) === "newer" && onDisk(NotesState.path) === "ours")
        check("and says it kept both", NotesState.status === "Changed elsewhere, so both copies were kept")
        NotesState.remove()
        NotesState.open(raced)
        NotesState.edited("")
        writeElsewhere(hold, "wait")
        NotesState.newNote()
        writeElsewhere(raced, "newest")
        writeElsewhere(hold, "go")
        until("removing an empty note does too", () => NotesState.removing.length === 0, () => {
          check("with its text", onDisk(raced) === "newest")
          NotesState.open(raced)
          NotesState.remove()
          next()
        })
      })
    },

    // Another program can write the very text that is waiting to be saved.
    next => {
      NotesState.newNote()
      type("same")
      const file = NotesState.path
      writeElsewhere(file, "same")
      NotesState.flush(false)
      type(" more")
      until("saving goes on when the disk already holds the text", () => onDisk(file) === "same more", () => {
        writeElsewhere(NotesState.privateDir + "/" + file.split("/").pop(), "same more")
        ctrl(Qt.Key_L)
        check("so does moving onto an equal copy", NotesState.isPrivate && NotesState.status === "Private, saved")
        type(" x")
        until("and typing after it", () => onDisk(NotesState.path) === "same more x", () => {
          NotesState.remove()
          next()
        })
      })
    },

    // Pins.
    next => {
      NotesState.open(smoke.first)
      ctrl(Qt.Key_P)
      check("Ctrl+P pins the note", NotesState.pinned && onDisk(NotesState.stateDir + "/pins.json") === JSON.stringify([smoke.first]) + "\n")
      until("its card is on the desktop", () => cardTexts().join() === "changed again", next)
    },
    next => {
      type(" y")
      NotesState.flush(true)
      until("the card follows the note", () => cardTexts().join() === "changed again y", next)
    },
    next => {
      ctrl(Qt.Key_L)
      check("a pin follows the note to private", NotesState.pinned && NotesState.pins.length === 1)
      ctrl(Qt.Key_L)
      NotesState.newNote()
      ctrl(Qt.Key_P)
      check("an empty note cannot be pinned", NotesState.pins.length === 1 && NotesState.status === "Write something before pinning")
      for (const word of ["one", "two", "three"]) { NotesState.newNote(); type(word); ctrl(Qt.Key_P) }
      check("three pins at most", NotesState.pins.length === 3 && NotesState.status === "Only 3 notes can be pinned")
      next()
    },

    next => {
      const file = NotesState.stateDir + "/pins.json"
      const before = NotesState.pins
      Quickshell.execDetached(["sh", "-c", 'mv -- "$1" "$1.aside" && mkdir -- "$1" && touch -- "$1.ready"', "sh", file])
      until("pins.json cannot be written", () => onDisk(file + ".ready") !== null, () => {
        NotesState.open(before[1])
        ctrl(Qt.Key_P)
        ctrl(Qt.Key_P)
        check("a pin the disk refused is put back", JSON.stringify(NotesState.pins) === JSON.stringify(before))
        check("and says the pins were not saved", NotesState.status === "Could not save the pins")
        Quickshell.execDetached(["sh", "-c", 'rmdir -- "$1" && mv -- "$1.aside" "$1"', "sh", file])
        until("pins.json is back", () => onDisk(file + ".aside") === null && onDisk(file) !== null, () => {
          ctrl(Qt.Key_P)
          check("the same pin change works once the disk does", onDisk(file) === JSON.stringify([before[0], before[2]]) + "\n")
          ctrl(Qt.Key_P)
          next()
        })
      })
    },

    // Some programs remove a file just before writing it again.
    next => {
      NotesState.newNote()
      const before = NotesState.pins
      const file = before[2]
      const words = onDisk(file)
      Quickshell.execDetached(["rm", "--", file])
      until("a pinned file is gone for a moment", () => onDisk(file) === null, () => {
        NotesState.refresh()
        until("and leaves the list", () => paths().indexOf(file) === -1, () => {
          check("but keeps its pin", NotesState.pins.join() === before.join())
          writeElsewhere(file, words)
          until("and comes back by itself", () => paths().indexOf(file) !== -1 && cardTexts().indexOf(words) !== -1, () => {
            check("still pinned", NotesState.pins.join() === before.join())
            next()
          })
        })
      })
    },
    next => {
      const file = NotesState.pins[2]
      const words = onDisk(file)
      Quickshell.execDetached(["rm", "--", file])
      until("a pinned file is gone for good", () => onDisk(file) === null, () => {
        NotesState.refresh()
        until("and loses its pin", () => NotesState.pins.length === 2 && NotesState.pins.indexOf(file) === -1, () => {
          writeElsewhere(file, words)
          NotesState.open(file)
          ctrl(Qt.Key_P)
          next()
        })
      })
    },

    // Delete, and a disk that refuses.
    next => {
      NotesState.open(NotesState.pins.find(pin => onDisk(pin) === "one"))
      const old = NotesState.path
      const name = old.split("/").pop()
      ctrl(Qt.Key_Delete)
      check("Ctrl+Delete moves the note to the trash", onDisk(NotesState.trashDir + "/" + name) === "one")
      check("and starts a new one", NotesState.text === "" && NotesState.status === "Moved to the trash folder")
      check("and unpins it", NotesState.pins.length === 2 && NotesState.pins.indexOf(old) === -1)
      until("and out of the notes folder", () => onDisk(old) === null && paths().indexOf(old) === -1, next)
    },
    next => {
      NotesState.newNote()
      NotesState.path = "/proc/no-such-folder/note.md"
      type("held")
      NotesState.close()
      check("a refused save says so", NotesState.status === "Could not save to disk. Still trying.")
      NotesState.togglePanel("smoke")
      ctrl(Qt.Key_N)
      check("and the text stays until it is saved", NotesState.text === "held")
      let retries = 0
      const count = () => { if (NotesState.failing && !NotesState.writing) ++retries }
      NotesState.writingChanged.connect(count)
      until("it keeps trying without more typing", () => retries >= 2, () => {
        NotesState.writingChanged.disconnect(count)
        next()
      })
    },
    next => {
      NotesState.path = NotesState.sharedDir + "/held.md"
      until("it is saved once the disk works", () => onDisk(NotesState.sharedDir + "/held.md") === "held" && NotesState.status === "Saved", next)
    },
    next => {
      for (let i = 0; i < 4; ++i) key(Qt.Key_Backspace)
      NotesState.close()
      until("a note emptied by hand is removed", () => onDisk(NotesState.sharedDir + "/held.md") === null, next)
    }
  ]

  function finish() {
    console.log(smoke.failures === 0 ? "ok: notes smoke" : "FAIL: " + smoke.failures + " notes smoke check(s) failed")
    Qt.quit()
  }
}
