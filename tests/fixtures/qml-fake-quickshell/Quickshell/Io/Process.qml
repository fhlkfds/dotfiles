import QtQml

// Stand-in for Quickshell.Io Process. Setting running while it is already true
// changes nothing, so it starts once, as the real one does.
QtObject {
  id: proc
  property var command: []
  property var stdout: null
  property var stderr: null
  property bool running: false
  signal exited(int code)

  onRunningChanged: if (running) FakeIo.record(proc)

  function finish(code, out, err) {
    if (stdout) stdout.text = out
    if (stderr) stderr.text = err
    running = false
    exited(code)
  }
}
