import QtQuick

// The bar's centre: the weather and clock pinned to the screen centre, with
// indicators on both sides and one capsule drawn behind it all. An indicator
// that appears grows the capsule outward and never moves the time. Bar.qml
// passes the indicators and the neighbouring islands' edges, which is what
// lets BarCenterSmoke load this headless.
Item {
  id: centerGroup

  // Short date on a narrow bar.
  property bool tight: false
  // True while the dashboard is open on this screen.
  property bool clockOpen: false
  // Right edge of the left island and left edge of the right island group.
  property real leftEdge: 0
  property real rightEdge: width
  // Left of the clock, and right of it.
  default property alias indicators: leadingRow.data
  property alias trailing: trailingRow.data
  readonly property alias clock: clockLabel
  readonly property alias capsule: centerIsland
  signal clockClicked()

  // Dropping words on a narrow bar keeps the islands apart; this shift is the
  // backstop when that is not enough.
  //
  // Every term is a width or the x of something the offset does not
  // move. Deriving any of it from leadingRow.x or clockLabel.x would
  // feed the offset back into itself and cycle the binding.
  readonly property real clockBase: (width - clockLabel.width) / 2
  readonly property real minShift:
    leftEdge + Theme.barIslandGap - clockBase + leadingRow.width + Theme.barIslandPadding
  readonly property real maxShift:
    rightEdge - Theme.barIslandGap - clockBase - clockLabel.width
    - trailingRow.width - Theme.barIslandPadding
  // When even the clamp cannot satisfy both sides there is genuinely no
  // room, so split the shortfall rather than dumping all of it on one
  // neighbour.
  readonly property real collisionShift:
    minShift > maxShift ? (minShift + maxShift) / 2
                        : Math.min(Math.max(0, minShift), maxShift)

  // Drawn behind the rows rather than wrapping them in a BarIsland, because a
  // content-sized capsule would centre itself, and the time would drift
  // sideways every time an indicator appeared.
  Rectangle {
    id: centerIsland
    anchors.verticalCenter: parent.verticalCenter
    x: leadingRow.x - Theme.barIslandPadding
    width: leadingRow.width + clockLabel.width + trailingRow.width
           + Theme.barIslandPadding * 2
    height: Theme.barIslandHeight
    radius: height / 2
    color: Theme.bgDeep
  }

  Row {
    id: leadingRow
    anchors.right: clockLabel.left
    anchors.verticalCenter: parent.verticalCenter
  }

  // Weather, time and date are one target that opens the dashboard.
  BarButton {
    id: clockLabel
    anchors.centerIn: parent
    // Zero whenever the bar is wide enough, which is every landscape
    // monitor. The clock only leaves true centre to avoid a collision.
    anchors.horizontalCenterOffset: centerGroup.collisionShift
    open: centerGroup.clockOpen
    onClicked: centerGroup.clockClicked()

    // Hidden until the first fetch lands, so the clock never shows a
    // placeholder temperature.
    Row {
      anchors.verticalCenter: parent.verticalCenter
      visible: WeatherState.hasData
      spacing: Theme.fs(5)
      rightPadding: Theme.fs(13)

      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: WeatherState.hasData
              ? WeatherState.codeGlyph(WeatherState.current.code,
                                       WeatherState.current.isDay) : ""
        color: Theme.barInk
        font.family: Theme.glyphFamily
        font.pixelSize: Theme.fs(16)
      }
      MenuText {
        anchors.verticalCenter: parent.verticalCenter
        text: WeatherState.hasData ? Math.round(WeatherState.current.temp) + "°" : ""
        color: Theme.barInk
      }
    }

    MenuText {
      anchors.verticalCenter: parent.verticalCenter
      text: Qt.formatDateTime(ClockState.zonedDate(), "h:mm AP")
      size: 14
      strong: true
      color: Theme.barInk
    }
    MenuText {
      anchors.verticalCenter: parent.verticalCenter
      leftPadding: Theme.fs(5)
      text: Qt.formatDateTime(ClockState.zonedDate(),
                              centerGroup.tight ? "ddd, MMM d" : "dddd, MMMM d")
      size: 13
      color: Theme.barDim
    }
  }

  Row {
    id: trailingRow
    anchors.left: clockLabel.right
    anchors.verticalCenter: parent.verticalCenter
  }
}
