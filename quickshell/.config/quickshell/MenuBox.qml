import QtQuick

// A group of related controls in a bar menu.
Rectangle {
  id: root
  default property alias content: column.data
  readonly property real innerWidth: width - 2 * Theme.fs(14)

  implicitHeight: column.implicitHeight + 2 * Theme.fs(14)
  radius: Theme.fs(10)
  color: Theme.surfaceColor

  Column {
    id: column
    x: Theme.fs(14)
    y: Theme.fs(14)
    width: root.innerWidth
    spacing: Theme.gapS
  }
}
