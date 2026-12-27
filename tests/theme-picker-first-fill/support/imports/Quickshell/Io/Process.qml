import QtQuick
import Quickshell

Item {
  id: p
  property var command: []
  property bool running: false
  property QtObject stdout: null
  property QtObject stderr: null
  property var _r: null
  signal exited(int exitCode)
  onRunningChanged: if (running) { p._r = FakeBackend.reply(p.command); t.interval = Math.max(0, p._r.delay); t.restart() }
  Timer {
    id: t
    onTriggered: {
      if (p.stdout) p.stdout.text = p._r.out
      if (p.stderr) p.stderr.text = p._r.err
      p.running = false
      p.exited(p._r.code)
    }
  }
}
