import QtQuick
import "updates/UpdatesLogic.js" as Logic

// The hover box of the update pill: how many, from where, and the first few
// packages with the version they have and the one they get.
Rectangle {
  id: root
  readonly property int limit: 6
  readonly property int more: UpdatesState.totalCount - root.limit

  implicitWidth: Theme.fs(380) + Theme.fs(28)
  implicitHeight: lines.implicitHeight + Theme.fs(28)
  radius: Theme.fs(14)
  color: Theme.background
  border.width: 1
  border.color: Theme.overlay

  Column {
    id: lines
    x: Theme.fs(14)
    y: Theme.fs(14)
    width: Theme.fs(380)
    spacing: Theme.fs(5)

    MenuHeading {
      width: parent.width
      size: 14
      title: UpdatesState.title
      note: UpdatesState.queuedScope !== ""
        ? "The update starts when the check has finished" : UpdatesState.subtitle
    }

    Item { width: 1; height: Theme.fs(4) }

    Repeater {
      model: UpdatesState.view === "choose" ? UpdatesState.packages.slice(0, root.limit) : []

      Item {
        id: line
        required property var modelData
        width: lines.width
        height: Theme.fs(18)

        MenuText {
          anchors.verticalCenter: parent.verticalCenter
          width: Math.min(implicitWidth, line.width * 0.42)
          elide: Text.ElideRight
          text: line.modelData.name
        }

        MenuText {
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          width: Math.min(implicitWidth, line.width * 0.56)
          elide: Text.ElideMiddle
          size: 11
          color: Theme.menuDim
          text: Logic.versions(line.modelData)
        }
      }
    }

    MenuMeter {
      visible: UpdatesState.running
      width: parent.width
      value: Logic.fraction(UpdatesState.run)
      ahead: UpdatesState.run.total > 0 ? UpdatesState.run.downloaded / UpdatesState.run.total : 0
    }

    MenuText {
      visible: UpdatesState.view === "choose"
      size: 11
      color: Theme.menuDim
      text: root.more > 0 ? "and " + root.more + " more. Click to choose." : "Click to choose."
    }
  }
}
