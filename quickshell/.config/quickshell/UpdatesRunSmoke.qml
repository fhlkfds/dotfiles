import Quickshell
import QtQuick

// Follows a real arch-update-run and types the password when it is asked for.
// tests/arch-update-run.test.py starts the runner and reads the views printed.
Scope {
  id: root
  readonly property string view: UpdatesState.view

  function report() {
    console.log("view: " + root.view + " " + (UpdatesState.run.why || ""))
    if (root.view === "auth")
      UpdatesState.password("right password")
  }
  onViewChanged: Qt.callLater(root.report)
}
