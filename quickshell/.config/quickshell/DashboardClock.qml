import QtQuick
import "Holidays.js" as Holidays
import "dashboard/DashboardLogic.js" as Logic

// The time, the date and a month to look through. Arrows step the month;
// `showToday()` returns to the current one.
MenuBox {
  id: root
  property date now: new Date()

  // The calendar follows the day, not the clock, so it is only rebuilt at
  // midnight instead of every second.
  readonly property string dayKey: Qt.formatDate(root.now, "yyyy-MM-dd")
  readonly property date today: {
    const p = root.dayKey.split("-")
    return new Date(+p[0], +p[1] - 1, +p[2])
  }
  property int monthOffset: 0
  readonly property date month: new Date(root.today.getFullYear(), root.today.getMonth() + root.monthOffset, 1)
  readonly property var holiday: Holidays.next(root.today)
  readonly property real cell: Theme.fs(30)

  function showToday() { root.monthOffset = 0 }

  implicitWidth: root.cell * 7 + 2 * Theme.fs(14)

  Item {
    width: root.innerWidth
    implicitHeight: time.implicitHeight

    MenuText {
      id: time
      objectName: "time"
      text: Qt.formatTime(root.now, "h:mm AP").split(" ")[0]
      size: 40
      strong: true
    }

    Column {
      anchors.left: time.right
      anchors.leftMargin: Theme.fs(5)
      anchors.verticalCenter: time.verticalCenter
      MenuText { text: Qt.formatTime(root.now, "ss"); size: 11; color: Theme.menuDim }
      MenuText { text: Qt.formatTime(root.now, "AP"); size: 11; strong: true }
    }

    MenuText {
      anchors.right: parent.right
      anchors.verticalCenter: time.verticalCenter
      text: "Week " + Logic.isoWeek(root.today)
      size: 11
      color: Theme.menuDim
    }
  }

  MenuText {
    width: root.innerWidth
    elide: Text.ElideRight
    text: Qt.formatDate(root.today, "dddd, MMMM d")
    size: 13
    strong: true
  }

  Item { width: 1; height: Theme.gapXS }

  Item {
    width: root.innerWidth
    implicitHeight: steps.implicitHeight
    MenuText {
      objectName: "month"
      anchors.verticalCenter: parent.verticalCenter
      text: Qt.formatDate(root.month, "MMMM yyyy")
      size: 13
      strong: true
    }
    Row {
      id: steps
      anchors.right: parent.right
      spacing: Theme.gapXS
      MenuButton { size: "small"; label: "‹"; onClicked: root.monthOffset-- }
      MenuButton { size: "small"; label: "›"; onClicked: root.monthOffset++ }
    }
  }

  Column {
    Row {
      Repeater {
        model: ["S", "M", "T", "W", "T", "F", "S"]
        MenuText {
          required property string modelData
          width: root.cell
          horizontalAlignment: Text.AlignHCenter
          text: modelData
          size: 11
          color: Theme.menuDim
        }
      }
    }

    Grid {
      columns: 7
      Repeater {
        model: Logic.monthCells(root.month.getFullYear(), root.month.getMonth())

        Item {
          id: dayCell
          required property var modelData
          readonly property bool isToday: modelData !== null && modelData.getTime() === root.today.getTime()
          width: root.cell
          height: Theme.fs(26)

          Rectangle {
            objectName: dayCell.isToday ? "today" : ""
            visible: dayCell.isToday
            anchors.centerIn: parent
            width: Theme.fs(25)
            height: width
            radius: width / 2
            color: Theme.accent
          }
          MenuText {
            anchors.centerIn: parent
            text: dayCell.modelData ? dayCell.modelData.getDate() : ""
            strong: dayCell.isToday
            color: dayCell.isToday ? Theme.accentInk : Theme.menuInk
          }
          Rectangle {
            visible: dayCell.modelData !== null && Holidays.nameOn(dayCell.modelData) !== ""
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: Theme.fs(2)
            width: Theme.fs(4)
            height: width
            radius: width / 2
            color: dayCell.isToday ? Theme.accentInk : Theme.menuWarn
          }
        }
      }
    }
  }

  MenuText {
    objectName: "holiday"
    visible: root.holiday !== null
    width: root.innerWidth
    elide: Text.ElideRight
    text: root.holiday ? root.holiday.name + " " + Logic.countdown(root.holiday.days) : ""
    size: 11
    color: Theme.menuDim
  }
}
