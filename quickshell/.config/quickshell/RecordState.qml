pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Screen-recording state for the bar indicator.
//
// The recorder is owned by capture/record.sh, which keeps its pid in
// $XDG_RUNTIME_DIR. This polls that script's `status` subcommand rather than
// reading the pidfile directly, so the liveness check (validating the pid
// against /proc, clearing stale entries) lives in exactly one place.
//
// record.sh pokes the "record" IPC target (Bar.qml) when a recording starts or
// stops, so the pill appears at once; the slow poll only clears it after a
// recorder that died without going through `record stop`.
//
// While idle, the slow poll first checks that the pidfile exists (one async
// file read, no process) and only runs the helper when it does. A missing file
// is the one case that proves nothing is recording; anything else, including
// an unreadable file, still asks the helper. The pid itself is never parsed
// here.
Singleton {
  id: root

  readonly property string script: Quickshell.env("HOME") + "/.config/hypr/scripts/capture/capture.sh"
  // Same directory as CAPTURE_RUNTIME in capture/common.sh.
  readonly property string pidFile: (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/hypr-capture/record.pid"

  property bool recording: false

  // Verified by rasterising against JetBrainsMono Nerd Font: this codepoint is
  // the "REC" badge. The neighbouring MDI names are wrong in this font --
  // 0xf044c, nominally md-record_rec, renders as a recycling symbol.
  readonly property string glyphRecord: String.fromCodePoint(0xf044b)

  function stop() { stopProc.running = true }
  function refresh() { if (!statusProc.running) statusProc.running = true }

  Process {
    id: stopProc
    command: [root.script, "record", "stop"]
    stdout: StdioCollector {}
    stderr: StdioCollector {}
    onExited: statusProc.running = true
  }

  Process {
    id: statusProc
    command: [root.script, "record", "status"]
    stdout: StdioCollector {
      onTextChanged: {
        if (text === "")
          return
        root.recording = text.trim() === "recording"
      }
    }
    stderr: StdioCollector {}
  }

  // `probing` keeps any read the tick did not ask for (such as the load at
  // startup) from firing the helper.
  FileView {
    id: pidProbe
    path: root.pidFile
    printErrors: false
    property bool probing: false

    onLoaded: {
      if (!probing) return
      probing = false
      root.refresh()
    }
    onLoadFailed: function (error) {
      if (!probing) return
      probing = false
      if (error !== FileViewError.FileNotFound)
        root.refresh()
    }
  }

  Component.onCompleted: refresh()

  function poll() {
    if (statusProc.running)
      return
    if (root.recording) {
      statusProc.running = true
      return
    }
    pidProbe.probing = true
    pidProbe.reload()
  }

  Timer {
    interval: 30000
    running: true
    repeat: true
    onTriggered: root.poll()
  }
}
