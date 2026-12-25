import QtQuick
import Quickshell
import Quickshell.Wayland

// The window every bar menu lives in: a card that hangs under the bar item it
// belongs to. Escape, a click beside the card, and a press elsewhere on the
// bar all ask to close it (`dismissed`); whoever owns `open` decides.
//
// It covers the screen below the bar, not the bar itself, so the bar keeps
// working while a menu is open.
PanelWindow {
  id: root
  required property Item anchorItem
  property bool open: false
  default property alias content: body.data
  // The largest content that fits this screen.
  readonly property real maxContentWidth: width - (Theme.gapS + root.padding) * 2
  readonly property real maxContentHeight: height - (Theme.gapS + root.padding) * 2
  readonly property int padding: Theme.fs(18)
  readonly property alias card: card
  signal dismissed()

  // Where the item was when the menu opened. The item may grow or move while
  // the menu is up (a counter ticking); the menu holds still.
  property real centre: 0

  // Without this the compositor picks the screen, which need not be the one
  // whose bar was clicked.
  screen: root.anchorItem.QsWindow.window?.screen ?? null
  visible: root.open
  anchors { top: true; bottom: true; left: true; right: true }
  margins.top: Theme.barHeight
  exclusionMode: ExclusionMode.Ignore
  color: "transparent"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive

  function placed() {
    if (root.open) {
      root.centre = root.anchorItem.mapToItem(null, root.anchorItem.width / 2, 0).x
      BarMenus.opened(root)
      body.forceActiveFocus()
    } else {
      BarMenus.closed(root)
    }
  }
  onOpenChanged: root.placed()
  Component.onCompleted: if (root.open) root.placed()
  Component.onDestruction: BarMenus.closed(root)

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.AllButtons
    onPressed: root.dismissed()
  }

  Rectangle {
    id: card
    x: Math.round(Math.max(Theme.gapS,
      Math.min(root.centre - width / 2, root.width - width - Theme.gapS)))
    y: Theme.fs(6)
    width: body.childrenRect.width + root.padding * 2
    height: body.childrenRect.height + root.padding * 2
    radius: Theme.fs(18)
    color: Theme.background
    border.width: 1
    border.color: Theme.overlay

    MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons }

    FocusScope {
      id: body
      x: root.padding
      y: root.padding
      width: childrenRect.width
      height: childrenRect.height
      focus: true
      Keys.onEscapePressed: root.dismissed()
    }
  }
}
