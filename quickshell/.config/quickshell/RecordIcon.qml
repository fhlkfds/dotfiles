import QtQuick

// Appears only while a screen recording is running. Clicking it stops the
// recording, which is the only thing anyone wants from it mid-capture.
BarButton {
  id: root
  // A Row skips invisible children, so the bar closes up when idle.
  visible: RecordState.recording
  glyph: RecordState.glyphRecord
  tint: Theme.barBad
  onClicked: RecordState.stop()

  // A two-state blink, not an eased pulse: a running animation re-renders
  // every bar at the display refresh rate for the whole recording, competing
  // with the encoder; this repaints twice per cycle.
  property bool dim: false
  opacity: dim ? 0.55 : 1.0
  Timer {
    interval: 900
    repeat: true
    running: root.visible
    onTriggered: root.dim = !root.dim
    onRunningChanged: if (!running) root.dim = false
  }
}
