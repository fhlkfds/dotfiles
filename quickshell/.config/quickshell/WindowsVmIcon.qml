import QtQuick

// The Windows VM: warning colour while it starts, accent once it is ready.
// It only tells; there is nothing to click.
BarButton {
  visible: WindowsVmState.phase !== "off"
  glyph: String.fromCodePoint(0xe70f) // dev-windows
  tint: WindowsVmState.phase === "ready" ? Theme.barAccent : Theme.barWarn
  acceptedButtons: Qt.NoButton
}
