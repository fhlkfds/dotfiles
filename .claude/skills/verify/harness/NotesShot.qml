import Quickshell
import Quickshell.Io
import QtQuick
import QtTest

// The quick notes journey, offscreen: the real NotesPanelContent and
// NotesPinnedCards over real files in the sandbox, with made-up notes. Keys and
// clicks come from TestEvent.
Scope {
  id: shot
  property int failures: 0
  property string todo: ""
  readonly property string outDir: Quickshell.env("VERIFY_SHOT_DIR")

  function check(name, condition) {
    if (condition) console.log("ok   " + name)
    else { console.log("FAIL " + name); ++shot.failures }
  }

  FloatingWindow {
    implicitWidth: 1280
    implicitHeight: 560
    visible: true
    color: "transparent"

    Rectangle {
      id: scene
      anchors.fill: parent
      color: Theme.surfaceAlt

      Rectangle {
        id: card
        x: Theme.gapL
        y: Theme.fs(40)
        width: Theme.fs(820)
        height: Theme.fs(460)
        radius: Theme.menuRadius
        color: Theme.bg
        border.width: Theme.menuBorderWidth
        border.color: Theme.borderActive1
        visible: NotesState.panelVisible

        NotesPanelContent {
          id: content
          anchors.fill: parent
          shown: NotesState.panelVisible
          onCloseRequested: NotesState.close()
        }
      }

      NotesPinnedCards {
        anchors { right: parent.right; top: parent.top; margins: Theme.gapL; topMargin: Theme.fs(40) }
      }
    }
  }

  TestEvent { id: input }
  // keyClick reads a numeric string as a key code, so letters and spaces only.
  function type(text) {
    for (const letter of text) input.keyClick(letter === " " ? Qt.Key_Space : Qt.Key_A + letter.charCodeAt(0) - 97, Qt.NoModifier, -1)
  }
  function press(key, modifiers) { input.keyClick(key, modifiers || Qt.NoModifier, -1) }

  FileView { id: seed; blockWrites: true; blockLoading: true; printErrors: false }
  function plant(path, text) { seed.path = path; seed.setText(text) }

  Timer { id: later; property var run: null; onTriggered: run() }
  function after(ms, run) { later.run = run; later.interval = ms; later.restart() }
  function grab(name, done) {
    shot.after(250, () => scene.grabToImage(result => {
      shot.check("saved " + name + ".png", result.saveToFile(shot.outDir + "/" + name + ".png"))
      done()
    }))
  }

  readonly property var steps: [
    done => {
      NotesState.togglePanel("shot")
      check("the key opens an empty note", card.visible && NotesState.status === "New note")
      grab("notes-empty", done)
    },
    done => {
      NotesState.close()
      plant(NotesState.sharedDir + "/2026-01-12-091500-000.md", "Router login moved to the new address\nThe old one stops working on Friday")
      plant(NotesState.sharedDir + "/2026-01-13-101500-000.md", "Shopping\n- coffee filters\n- AA batteries")
      plant(NotesState.privateDir + "/2026-01-14-111500-000.md", "Gift ideas\nKeep this one quiet")
      NotesState.togglePanel("shot")
      type("order the projector lamp")
      check("typing goes straight to the note", NotesState.text === "order the projector lamp")
      shot.todo = NotesState.path
      after(700, () => {
        check("it saves on its own", NotesState.status === "Saved")
        check("the list holds all four notes", content.rowCount === 4)
        grab("notes-typed", done)
      })
    },
    done => {
      press(Qt.Key_F, Qt.ControlModifier)
      type("friday router")
      check("search finds the note", content.rowCount === 1)
      grab("notes-search", done)
    },
    done => {
      press(Qt.Key_Return)
      check("Enter opens it", NotesState.text.indexOf("Router") === 0)
      NotesState.query = ""
      NotesState.open(NotesState.notes.find(note => note.path.indexOf(NotesState.privateDir) === 0).path)
      check("a private note says so", NotesState.status === "Private, saved")
      grab("notes-private", done)
    },
    done => {
      for (const note of NotesState.notes.filter(note => note.path === shot.todo || note.text.indexOf("Shopping") === 0)) {
        NotesState.open(note.path)
        press(Qt.Key_P, Qt.ControlModifier)
      }
      check("two notes are pinned", NotesState.pins.length === 2)
      press(Qt.Key_Escape)
      check("Escape closes the panel", !card.visible)
      grab("notes-pinned", done)
    }
  ]

  function next() {
    if (steps.length > at) return steps[at++](next)
    console.log(shot.failures === 0 ? "ok: notes shots" : "FAIL: " + shot.failures + " shot check(s) failed")
    Qt.quit()
  }
  property int at: 0

  Component.onCompleted: after(300, next)
  Timer { interval: 40000; running: true; onTriggered: { console.log("FAIL notes shot timed out"); Qt.quit() } }
}
