pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "notes/NotesLogic.js" as NotesLogic

// Quick notes (SUPER+Z). One Markdown file per note, in a folder any program
// can read. Private and deleted notes live under a separate state folder, so
// listing the shared folder, or the folder above it, does not turn them up.
//
// Typing is saved by a timer that later letters do not restart, so a crash
// costs under a second. Only a write the disk confirmed counts as saved.
Singleton {
  id: root

  readonly property string home: Quickshell.env("HOME")
  readonly property string sharedDir: Quickshell.env("NOTES_DIR")
    || (Quickshell.env("XDG_DATA_HOME") || home + "/.local/share") + "/notes"
  readonly property string stateDir: Quickshell.env("NOTES_STATE_DIR")
    || (Quickshell.env("XDG_STATE_HOME") || home + "/.local/state") + "/quickshell/notes"
  readonly property string privateDir: stateDir + "/private"
  readonly property string trashDir: stateDir + "/trash"

  property bool panelVisible: false
  property string panelScreen: ""

  // Newest first: { path, mtime, text }.
  property var notes: []
  property string query: ""
  readonly property var shown: NotesLogic.matching(notes, query)
  property var pins: []

  // The note in the editor. `base` is what its file held when last read or
  // written, so a file that differs from it was changed by someone else.
  property string path: ""
  property string text: ""
  property string base: ""
  property bool onDisk: false
  readonly property bool isPrivate: NotesLogic.isInside(path, privateDir)
  readonly property bool blank: text.trim() === ""
  readonly property bool dirty: text !== base && (onDisk || !blank)
  readonly property bool pinned: pins.indexOf(path) !== -1

  property bool writing: false
  property string sent: ""
  property bool failing: false
  property string notice: ""
  readonly property string status: {
    if (failing) return "Could not save to disk. Still trying."
    if (notice !== "") return notice
    if (!onDisk && blank) return isPrivate ? "New private note" : "New note"
    const saved = dirty || writing ? "Saving" : "Saved"
    return isPrivate ? "Private, " + saved.toLowerCase() : saved
  }

  // The editor's text was replaced from here rather than typed.
  signal textReplaced(bool sameNote)

  // ---- panel ----

  function togglePanel(screenName) {
    if (panelVisible) return close()
    if (screenName === "") return
    // Text the disk refused last time is still here, so show that instead.
    if (!dirty) startNote()
    query = ""
    panelScreen = screenName
    panelVisible = true
    Qt.callLater(refresh)
  }

  function close() {
    leave()
    panelVisible = false
    Qt.callLater(blankSearch)
  }

  // The next open clears the search anyway. Doing it here, a turn after the panel
  // is gone, spares that open the list rebuild and lets the search let go of its
  // lower-cased copies, so a late save or listing does not bring them back. The
  // panel is closed already, so the key that closed it is not held up by this.
  function blankSearch() {
    if (!panelVisible) query = ""
  }

  // ---- the note in the editor ----

  function edited(value) {
    if (value === text) return
    text = value
    if (!saver.running) saver.start()
  }

  function newNote() {
    if (!leave()) return
    query = ""
    startNote()
  }

  function open(notePath) {
    if (notePath === path || !leave()) return
    path = notePath
    const found = readDisk()
    if (found === null) {
      startNote()
      tell("That note is no longer there")
      refresh()
      return
    }
    show(found)
  }

  function togglePrivate() {
    if (writing) flush(true)
    const target = isPrivate ? sharedDir : privateDir
    // Nothing saved yet: aim the first save at the other folder, so the text
    // never touches this one.
    if (!onDisk) path = target + "/" + NotesLogic.fileName(path)
    else if (!blank) moveTo(target)
  }

  function remove() {
    if (blank) return newNote()
    flush(true)
    if (dirty || !moveTo(trashDir)) return
    startNote()
    tell("Moved to the trash folder")
  }

  function togglePin() {
    if (blank) return tell("Write something before pinning")
    flush(true)
    if (dirty) return
    if (!pinned && pins.length >= NotesLogic.MAX_PINS)
      return tell("Only " + NotesLogic.MAX_PINS + " notes can be pinned")
    savePins(pinned ? pins.filter(pin => pin !== path) : pins.concat([path]))
  }

  function startNote() {
    path = sharedDir + "/" + NotesLogic.stamp(new Date()) + ".md"
    show(null)
  }

  // Puts what a file holds in the editor, or a clean page for null.
  function show(found) {
    base = found ?? ""
    text = base
    onDisk = found !== null
    failing = false
    notice = ""
    textReplaced(false)
  }

  // Saves before the editor moves on. False means the disk refused, so the
  // text exists only here and must not be replaced.
  function leave() {
    flush(true)
    if (dirty) return false
    // Read again: another program may have just filled a note emptied here.
    const left = onDisk && blank ? readDisk() : null
    if (left?.trim() === "") {
      discard(path, left)
      onDisk = false
    }
    return true
  }

  // Copies first and removes the original only once the copy is on disk.
  function moveTo(dir) {
    flush(true)
    if (dirty) return false
    adoptOutsideEdit(false)
    const from = path
    const wasPinned = pinned
    path = dir + "/" + NotesLogic.fileName(from)
    const there = readDisk()
    if (there !== null && there !== text || removing.some(old => old.path === path))
      path = NotesLogic.variantPath(path, "moved", new Date())
    onDisk = false
    base = ""
    flush(true)
    if (dirty) {
      saver.stop()
      path = from
      base = text
      onDisk = true
      failing = false
      tell("Could not move the note")
      return false
    }
    if (wasPinned && dir !== trashDir) savePins(pins.map(pin => pin === from ? path : pin))
    discard(from, text)
    return true
  }

  // ---- disk ----

  // The current file's text, or null when there is no file.
  function readDisk() {
    disk.reload()
    disk.waitForJob()
    return disk.loaded ? disk.text() : null
  }

  // wait=true returns only once the write has succeeded or failed.
  function flush(wait) {
    saver.stop()
    if (writing) {
      if (!wait) return
      disk.waitForJob()
    }
    if (!dirty) return
    // Always read first. It finds a file someone else wrote, and FileView
    // silently skips a write equal to what it last wrote or read, so text the
    // disk already holds counts as saved.
    const now = readDisk()
    if (now === text) {
      sent = text
      return saved()
    }
    if (now !== null && now !== base) {
      path = NotesLogic.variantPath(path, "mine", new Date())
      readDisk()
      onDisk = false
      tell("Changed elsewhere, so both copies were kept")
      refresh()
    }
    sent = text
    writing = true
    disk.blockWrites = wait
    disk.setText(sent)
  }

  function saved() {
    writing = false
    failing = false
    base = sent
    onDisk = true
    if (!NotesLogic.isInside(path, trashDir)) {
      notes = NotesLogic.withSaved(notes, { path: path, mtime: Date.now(), text: sent })
      ++revision
    }
    if (dirty) saver.start()
  }

  function saveFailed() {
    writing = false
    failing = true
    saver.start()
  }

  // Follows a change another program made to the open note. Some programs empty
  // or remove a file just before writing it, so only a second look, a moment
  // later, believes that the text is gone.
  function adoptOutsideEdit(settled) {
    if (!onDisk || dirty || writing) return
    const now = readDisk()
    if (now === base) return
    if (!settled && (now === null || now.trim() === "")) return settle.restart()
    if (now === null) {
      startNote()
      tell("This note was deleted elsewhere")
    } else {
      base = now
      text = now
      textReplaced(true)
    }
    refresh()
  }
  Timer { id: settle; interval: 300; onTriggered: root.adoptOutsideEdit(true) }

  FileView {
    id: disk
    path: root.path
    blockLoading: true
    blockWrites: true
    atomicWrites: true
    watchChanges: true
    printErrors: false
    onSaved: root.saved()
    onSaveFailed: root.saveFailed()
    onFileChanged: Qt.callLater(root.adoptOutsideEdit, false)
  }
  Timer { id: saver; interval: 400; onTriggered: root.flush(false) }

  function tell(message) {
    notice = message
    noticeTimer.restart()
  }
  Timer { id: noticeTimer; interval: 6000; onTriggered: root.notice = "" }

  // ---- pins ----

  Component.onCompleted: pins = NotesLogic.parsePins(pinsFile.text())

  // Keeps the old pins if the disk refuses. Reads first for the same reason as
  // flush: FileView skips a write equal to its last one, even one that failed.
  function savePins(next) {
    const before = pins
    pinsFile.reload()
    pinsFile.waitForJob()
    pinsFile.refused = false
    pins = next
    pinsFile.setText(JSON.stringify(next) + "\n")
    if (!pinsFile.refused) return
    pins = before
    tell("Could not save the pins")
  }

  FileView {
    id: pinsFile
    property bool refused: false
    path: root.stateDir + "/pins.json"
    blockLoading: true
    blockWrites: true
    atomicWrites: true
    printErrors: false
    onSaveFailed: refused = true
  }

  // ---- the list ----

  // Bumped by every change made here, so a listing read before it is dropped.
  property int revision: 0
  // Files on their way out, and what each held when that was decided:
  // { path, text }.
  property var removing: []
  property bool refreshAgain: false

  function refresh() {
    if (loader.running || removing.length > 0) {
      refreshAgain = true
      return
    }
    refreshAgain = false
    loader.revision = revision
    loader.running = true
  }

  function listed(raw) {
    if (loader.revision !== revision || removing.length > 0) {
      refreshAgain = true
      return
    }
    try { notes = JSON.parse(raw) } catch (error) { return }
    checkPins()
  }

  // Some programs remove a file just before writing it again, so a pin goes
  // only when its note is still missing a second later.
  property var missingSince: ({})
  function checkPins() {
    const now = Date.now()
    const missing = {}
    for (const pin of pins)
      if (!notes.some(note => note.path === pin)) missing[pin] = missingSince[pin] ?? now
    missingSince = missing
    const kept = pins.filter(pin => !(now - missing[pin] >= 1000))
    if (pins.some(pin => missing[pin] === now)) pinCheck.restart()
    if (kept.length !== pins.length) savePins(kept)
  }
  Timer { id: pinCheck; interval: 1100; onTriggered: root.refresh() }

  function discard(oldPath, oldText) {
    notes = NotesLogic.without(notes, oldPath)
    if (pins.indexOf(oldPath) !== -1) savePins(pins.filter(pin => pin !== oldPath))
    ++revision
    removing = removing.concat([{ path: oldPath, text: oldText }])
    removeNext()
  }

  function removeNext() {
    if (remover.running) return
    if (removing.length === 0) {
      if (refreshAgain) refresh()
      return
    }
    remover.command = ["sh", "-c", remover.script, "sh", removing[0].path]
    remover.stdinEnabled = true
    remover.running = true
  }

  Process {
    id: loader
    property int revision: 0
    command: ["python3", Quickshell.shellPath("notes/load.py"), root.sharedDir, root.stateDir]
    stdout: StdioCollector { onStreamFinished: root.listed(text) }
    onExited: if (root.refreshAgain) Qt.callLater(root.refresh)
  }

  Process {
    id: remover
    // Another program can save the file up to the last moment. Renaming it first
    // settles which version this is, and only the expected text is deleted.
    // Anything else goes back (exit 3), unless a newer file took the name.
    readonly property string script: `
      aside="$1.removing"
      if ! mv -T -- "$1" "$aside"; then [ ! -e "$1" ]; exit; fi
      if cmp -s -- "$aside" -; then rm -f -- "$aside"; exit; fi
      mv -nT -- "$aside" "$1"
      exit 3`
    onStarted: {
      write(root.removing[0].text)
      stdinEnabled = false
    }
    onExited: code => {
      if (code !== 0) {
        root.tell(code === 3 ? "Changed elsewhere, so both copies were kept" : "Could not remove the old copy")
        root.refreshAgain = true
      }
      root.removing = root.removing.slice(1)
      Qt.callLater(root.removeNext)
    }
  }
}
