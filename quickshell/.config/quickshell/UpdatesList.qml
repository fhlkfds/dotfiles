pragma ComponentBehavior: Bound
import QtQuick

// Every package with the version it has, the one it gets, and how far it is.
ListView {
  id: root
  readonly property var looks: ({
    done: { glyph: "󰄬", tint: Theme.menuGood },
    working: { glyph: "󰁔", tint: Theme.menuAccent },
    removed: { glyph: "󰅖", tint: Theme.menuDim },
    waiting: { glyph: "󰍴", tint: Theme.menuDim }
  })
  readonly property bool scrollable: contentHeight > height

  model: UpdatesState.rows
  clip: true
  boundsBehavior: Flickable.StopAtBounds

  Connections {
    target: UpdatesState
    function onWorkingRowChanged() {
      if (UpdatesState.workingRow >= 0 && !root.moving)
        root.positionViewAtIndex(UpdatesState.workingRow, ListView.Center)
    }
  }

  delegate: Item {
    id: row
    required property string name
    required property string versions
    required property string state
    required property string verb
    readonly property bool working: state === "working"
    readonly property var look: root.looks[state] || root.looks.waiting
    readonly property bool twoLines: nameText.x + nameText.implicitWidth
      + versionText.implicitWidth + verbText.width + Theme.fs(12) > width

    width: root.width - (root.scrollable ? Theme.fs(10) : 0)
    height: nameText.implicitHeight + (twoLines ? versionText.implicitHeight : 0) + Theme.fs(6)

    Rectangle {
      visible: row.working
      anchors.fill: parent
      radius: Theme.radiusRow
      color: Theme.surfaceColor
    }

    Text {
      x: 3
      width: Theme.fs(22)
      anchors.verticalCenter: nameText.verticalCenter
      text: row.look.glyph
      color: row.look.tint
      font.family: Theme.glyphFamily
      font.pixelSize: Theme.fs(13)
    }

    MenuText {
      id: nameText
      x: Theme.fs(22) + 3
      y: Theme.fs(3)
      width: Math.min(implicitWidth, row.width - x - verbText.width)
      elide: Text.ElideRight
      text: row.name
      strong: row.working
    }

    MenuText {
      id: versionText
      readonly property real room: row.width - (row.twoLines ? nameText.x : 0) - verbText.width - Theme.fs(8)
      x: row.twoLines ? nameText.x : row.width - width - verbText.width - Theme.fs(8)
      y: row.twoLines ? nameText.y + nameText.height
                      : nameText.y + nameText.baselineOffset - baselineOffset
      width: Math.min(implicitWidth, room)
      elide: Text.ElideMiddle
      text: row.versions
      color: Theme.menuDim
    }

    MenuText {
      id: verbText
      anchors.right: parent.right
      anchors.rightMargin: 4
      y: nameText.y
      width: row.verb === "" ? 0 : Theme.fs(82)
      horizontalAlignment: Text.AlignRight
      text: row.verb
      color: row.state === "waiting" ? Theme.menuDim : row.look.tint
    }
  }

  Rectangle {
    parent: root
    visible: root.scrollable
    anchors.right: parent.right
    y: root.visibleArea.yPosition * root.height
    width: Theme.fs(4)
    height: Math.max(24, root.height * root.visibleArea.heightRatio)
    radius: width / 2
    color: Theme.menuDim
  }
}
