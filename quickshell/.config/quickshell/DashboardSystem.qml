import QtQuick

// How busy the computer is. `system` is SysState, or a fake in the smoke.
MenuBox {
  id: root
  required property var system

  component Reading: Column {
    id: reading
    property string label: ""
    property real value: 0
    width: root.innerWidth
    spacing: Theme.gapXS
    bottomPadding: Theme.gapXS

    Item {
      width: parent.width
      implicitHeight: name.implicitHeight
      MenuText { id: name; text: reading.label }
      MenuText {
        anchors.right: parent.right
        text: Math.round(reading.value * 100) + "%"
        strong: true
      }
    }
    MenuMeter {
      width: parent.width
      value: reading.value
      tint: reading.value >= 0.9 ? Theme.menuWarn : Theme.menuAccent
    }
  }

  Reading { label: "CPU"; value: root.system.cpuPercent / 100 }
  Reading { label: "Memory"; value: root.system.memFraction }
  Reading { label: "Disk"; value: root.system.diskFraction }

  MenuText {
    text: "Up " + root.system.fmtUptime(root.system.uptimeSeconds)
    color: Theme.menuDim
  }
  MenuText {
    width: root.innerWidth
    elide: Text.ElideRight
    text: "Down " + root.system.fmtRate(root.system.rxRate) + " · up " + root.system.fmtRate(root.system.txRate)
    color: Theme.menuDim
  }
}
