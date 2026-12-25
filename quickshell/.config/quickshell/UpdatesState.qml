pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick
import "updates/UpdatesLogic.js" as Logic

// Pending updates, and the update run itself.
//
// A run is a separate process (`arch-update-run`) that outlives the shell. It
// keeps its progress in a state file, which is watched here, and takes the
// password and "stop" over a private socket. So a shell that is restarted
// halfway picks the run up again from the file.
Singleton {
  id: root

  readonly property string scripts: Quickshell.env("HOME") + "/.config/hypr/scripts"
  readonly property string script: root.scripts + "/arch-updates"
  readonly property string runDir: Quickshell.env("ARCH_UPDATE_RUN_DIR")
    || (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/arch-update-run"
  readonly property int refreshInterval: 90 * 60 * 1000
  // Hard floor between two checks, independent of the poll cadence. refresh()
  // is reachable from the timer, from startup and from an update run, so the
  // interval on its own has never been what bounds the AUR request rate.
  readonly property int minRefreshGap: 10 * 60 * 1000
  readonly property bool checking: countProc.running

  // --- pending updates --------------------------------------------------------
  property var packages: []   // [{name, old, new, source: "repo" | "aur"}]
  property int repoCount: 0
  property int aurCount: 0
  property int totalCount: 0
  // True while the terminal fallback runs; see startFallback().
  property bool updating: false
  // The scope of a click that arrived while the periodic check was still
  // running. It used to be dropped with no feedback at all, which looks exactly
  // like a broken widget.
  property string queuedScope: ""
  // True while the displayed counts come from an earlier successful check
  // because the most recent one could not reach the mirrors.
  property bool stale: false
  // Epoch ms of the last check that actually started; 0 before the first one.
  property double lastAttempt: 0
  property double lastSuccess: 0

  // --- the run ------------------------------------------------------------------
  property bool runLoaded: false
  property var run: ({})      // state.json of arch-update-run, {} when there is none
  readonly property string view: Logic.view(root.run, root.totalCount)
  readonly property bool running: Logic.isRunning(root.view)
  readonly property bool ended: Logic.isEnded(root.view)
  // Exactly what pacman and yay printed. Read only while something shows it.
  property bool logWanted: false
  readonly property string log: logFile.loaded ? logFile.text() : ""

  // --- text for the pill, the hover box and the panel -----------------------------
  readonly property string checkedAt: root.lastSuccess > 0
    ? Qt.formatTime(new Date(root.lastSuccess), "h:mm AP") : ""
  readonly property string title: Logic.title(root.view, root.run, root.totalCount)
  readonly property string subtitle: Logic.subtitle(root.view, root.run,
    { repo: root.repoCount, aur: root.aurCount, stale: root.stale }, root.checkedAt)
  readonly property string pill: Logic.pill(root.view, root.run,
    { total: root.totalCount, updating: root.updating, queued: root.queuedScope !== "" })
  readonly property string tone: Logic.tone(root.view, root.stale)
  readonly property bool shown: root.totalCount > 0 || root.updating || root.stale
    || root.queuedScope !== "" || root.running || root.ended

  // One row per package, kept as a model that changes in place: a run rewrites
  // the state file several times a second, and a new list each time would
  // rebuild every row and lose the scroll position.
  readonly property ListModel rows: ListModel {}
  property int workingRow: -1

  // --- panel ----------------------------------------------------------------------
  property bool panelVisible: false
  property string panelScreen: ""

  function togglePanel(screenName) {
    if (root.panelVisible && root.panelScreen === screenName) {
      root.closePanel()
      return
    }
    root.panelScreen = screenName
    root.panelVisible = true
  }

  // A finished update has nothing left to say once it has been seen. One that
  // failed or was stopped stays on the bar until its Close button is used.
  function closePanel() {
    root.panelVisible = false
    if (root.view === "ok")
      root.dismiss()
  }

  function refresh() {
    if (countProc.running || updateProc.running || root.running)
      return
    if (root.lastAttempt > 0 && Date.now() - root.lastAttempt < root.minRefreshGap)
      return
    root.lastAttempt = Date.now()
    countProc.running = true
  }

  function start(scope) {
    if (startProc.running || updateProc.running || root.running)
      return
    if (countProc.running) {
      root.queuedScope = scope
      return
    }
    startProc.command = ["python3", root.scripts + "/arch-update-run", "start", "--scope", scope]
    startProc.running = true
  }

  function handleStart(code, error) {
    if (code === 0 || code === 4) { // started, or already running
      // The first state file may have been written into a folder that did not
      // exist when the watch was set up.
      stateFile.reload()
      return
    }
    if (code === 3) {
      root.startFallback()
      return
    }
    console.warn("UpdatesState: update did not start (exit", code + "):", error.trim())
    root.notify("The update could not start (exit " + code + ")")
  }

  // No sudo, or no package manager the runner knows. The terminal copes with
  // more than the runner does, and says what is missing when it does not.
  function startFallback() {
    root.panelVisible = false
    root.updating = true
    updateProc.running = true
  }

  function password(text) { root.send({ cmd: "password", password: text }) }
  function cancel() { root.send({ cmd: "cancel" }) }

  // Over a private socket and never as an argument: command lines are readable
  // by every program on the machine.
  function send(message) {
    socket.pending = JSON.stringify(message) + "\n"
    socket.connected = false
    socket.connected = true
  }

  function dismiss() {
    if (root.running)
      return
    root.run = ({})
    stateFile.setText("{}\n")
  }

  function handleRun(text) {
    let next = {}
    try {
      next = JSON.parse(text) || {}
    } catch (error) {
      return // being replaced; the watch fires again
    }
    const wasRunning = root.running
    const first = !root.runLoaded
    root.runLoaded = true
    root.run = next
    // A run that this shell did not see start: make sure it is still there.
    if (first && root.running)
      root.send({ cmd: "hello" })
    if (wasRunning && root.ended)
      root.settle()
  }

  function settle() {
    root.setPackages(Logic.settle(root.packages, root.run))
    if (root.run.result === "ok" && root.run.scope === "both")
      root.stale = false
    // yay has already queried the AUR during the update. Do not immediately
    // start another request; the regular poll also gives 429 responses time
    // to clear.
    root.lastAttempt = Date.now()
    pollTimer.restart()
  }

  // The runner is gone but its file still says it is working: it was killed.
  // Nothing else will ever finish that file. Read it once more first, because
  // the run may have ended in the moment before we called.
  function handleNoAnswer() {
    stateFile.reload()
    lostTimer.restart()
  }

  function handleLostRun() {
    if (!root.running)
      return
    root.run = Object.assign({}, root.run, {
      phase: "done", result: "fail", auth: { needed: false, error: "" },
      why: "The update process stopped without saying why."
    })
    stateFile.setText(JSON.stringify(root.run) + "\n")
    root.settle()
  }

  function setPackages(list) {
    root.packages = list
    root.repoCount = Logic.countOf(list, "repo")
    root.aurCount = Logic.countOf(list, "aur")
    root.totalCount = root.repoCount + root.aurCount
  }

  function syncRows() {
    const next = Logic.rows(root.packages, root.run, root.view)
    if (root.rows.count > next.length)
      root.rows.remove(next.length, root.rows.count - next.length)
    for (let i = 0; i < next.length; i++) {
      if (i >= root.rows.count) {
        root.rows.append(next[i])
        continue
      }
      const row = root.rows.get(i)
      if (["name", "versions", "state", "verb"].some(key => row[key] !== next[i][key]))
        root.rows.set(i, next[i])
    }
    root.workingRow = Logic.workingRow(next, root.run)
  }

  // `run`, `packages` and the counts change together; one pass covers them all.
  onRunChanged: Qt.callLater(root.syncRows)
  onPackagesChanged: Qt.callLater(root.syncRows)

  function notify(message) {
    if (notifyProc.running)
      return
    notifyProc.command = ["notify-send", "System Update", message]
    notifyProc.running = true
  }

  Process {
    id: countProc
    // Launch the interpreter so a missing/undeployed script exits with an
    // error; Process otherwise emits no exited signal when it cannot start.
    command: ["bash", root.script, "count"]
    stdout: StdioCollector { id: countOutput }
    stderr: StdioCollector { id: countError }
    onExited: function(code) {
      root.handleCount(code)
      if (root.queuedScope !== "") {
        const scope = root.queuedScope
        root.queuedScope = ""
        root.start(scope)
      }
    }
  }

  function handleCount(code) {
    if (code !== 0) {
      if (countError.text.trim().length > 0)
        console.warn("UpdatesState: check failed:", countError.text.trim())
      // Keep the last good numbers rather than dropping to zero. A regular
      // poll is safer than immediately repeating a possibly rate-limited
      // AUR request.
      root.stale = true
      pollTimer.restart()
      return
    }
    try {
      const result = JSON.parse(countOutput.text.trim())
      root.setPackages(Logic.cleanPackages(result.packages))
      root.stale = false
      root.lastSuccess = Date.now()
      // Measure the next poll from this check, so a refresh triggered by an
      // update run does not leave a stale count sitting for a full cycle.
      pollTimer.restart()
    } catch (error) {
      console.warn("UpdatesState: invalid count output:", error)
      root.stale = true
      pollTimer.restart()
    }
  }

  Process { id: notifyProc }

  Process {
    id: startProc
    stderr: StdioCollector { id: startError }
    onExited: function(code) { root.handleStart(code, startError.text) }
  }

  Process {
    id: updateProc
    command: ["bash", root.script, "update"]
    stdout: StdioCollector { id: updateOutput }
    stderr: StdioCollector { id: updateError }
    onExited: function(code) {
      root.handleUpdate(code, updateOutput.text, updateError.text)
    }
  }

  function handleUpdate(code, output, error) {
    root.updating = false
    const scope = output.trim()
    if (code === 0 && (scope === "all" || scope === "repo" || scope === "aur")) {
      // The script prints the side that was upgraded (all, repo or aur). A
      // pacman-only run leaves the AUR count standing, and the reverse.
      root.setPackages(scope === "all" ? []
        : root.packages.filter(pkg => pkg.source !== scope))
      // A partial upgrade cannot establish whether the untouched side is
      // current after a failed check.
      if (scope === "all")
        root.stale = false
    } else {
      root.stale = true
      // Without this a failed or never-launched update is indistinguishable
      // from a click that did nothing.
      const detail = error.trim()
      console.warn("UpdatesState: update failed (exit", code + "):", detail)
      root.notify(code === 0 ? "Update failed (missing completion result)"
                            : "Update failed (exit " + code + ")")
    }
    // yay has already queried AUR during the update. Do not immediately
    // start another request; the regular poll also gives 429 responses time
    // to clear.
    root.lastAttempt = Date.now()
    pollTimer.restart()
  }

  FileView {
    id: stateFile
    path: ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.handleRun(stateFile.text())
  }

  FileView {
    id: logFile
    path: root.logWanted ? root.runDir + "/output.txt" : ""
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
  }

  // A watch on a file in a folder that does not exist never fires, and the
  // folder is on a tmpfs that starts empty at every login.
  Process {
    command: ["mkdir", "-p", "-m", "700", root.runDir]
    running: true
    onExited: stateFile.path = root.runDir + "/state.json"
  }

  Socket {
    id: socket
    property string pending: ""
    path: root.runDir + "/socket"
    onConnectedChanged: {
      if (!connected || pending === "")
        return
      write(pending)
      flush()
      pending = ""
      hangUp.restart()
    }
    onError: {
      if (pending === "")
        return
      pending = ""
      root.handleNoAnswer()
    }
  }

  Timer {
    id: lostTimer
    interval: 400
    onTriggered: root.handleLostRun()
  }

  Timer {
    id: hangUp
    interval: 300
    onTriggered: socket.connected = false
  }

  Timer {
    id: pollTimer
    interval: root.refreshInterval
    running: true
    repeat: true
    // Must stay false. restart() is called from both onExited handlers, and a
    // triggeredOnStart timer fires the moment it is started, which turned every
    // finished check into the start of the next one and hammered the AUR.
    triggeredOnStart: false
    onTriggered: root.refresh()
  }

  // triggeredOnStart used to cover the check at shell startup; do it directly
  // now that restarting the timer must not fire it.
  Component.onCompleted: root.refresh()
}
