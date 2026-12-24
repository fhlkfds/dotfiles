import QtQuick
import Quickshell
import Quickshell.Wayland

// Pinned notes, above the wallpaper and below application windows. The empty
// mask lets clicks through, as in DesktopClock.
PanelWindow {
  id: panel
  required property var output
  screen: output
  visible: NotesState.pins.length > 0

  anchors { top: true; right: true }
  margins { top: Theme.barHeight + Theme.gapXL; right: Theme.fs(56) }
  implicitWidth: cards.width
  // A layer surface of height 0 is a protocol error.
  implicitHeight: Math.max(1, cards.height)
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  mask: Region {}
  WlrLayershell.namespace: "quickshell-notes-pinned"
  WlrLayershell.layer: WlrLayer.Bottom
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

  NotesPinnedCards { id: cards }
}
