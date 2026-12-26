import QtQuick

// Desktop modes on the bar. Always there, because the Modes menu hangs off it.
// With nothing switched on it is one plain glyph; each mode that is on shows
// its own glyph in the accent colour. Night light has a button of its own, so
// it only shows here when it fails.
BarButton {
  id: root
  required property string screenName

  // The automatic screensaver is normally on, so it is news when it is off.
  readonly property var activeModes: ModesState.modes.filter(mode =>
    mode.error
    || (mode.name === "screensaver-auto" ? !mode.observed
        : mode.name !== "night-light" && mode.observed))
  readonly property bool broken: ModesState.lastError !== ""

  glyph: root.activeModes.length === 0 ? String.fromCodePoint(0xf0f2e) : ""
  tint: root.broken ? Theme.barWarn : Theme.barInk
  open: ModesState.panelVisible && ModesState.panelScreen === root.screenName
  onClicked: ModesState.togglePanel(root.screenName)

  Repeater {
    model: root.activeModes
    Row {
      id: mode
      required property var modelData
      readonly property var meta: ModesState.metadata[modelData.name]
      readonly property color tint: modelData.error ? Theme.barWarn : Theme.barAccent
      anchors.verticalCenter: parent.verticalCenter
      spacing: Theme.fs(4)

      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: mode.meta.glyph
        color: mode.tint
        font.family: Theme.glyphFamily
        font.pixelSize: Theme.fs(16)
      }
      MenuText {
        anchors.verticalCenter: parent.verticalCenter
        visible: text !== ""
        text: mode.meta.badge || ""
        strong: true
        color: mode.tint
      }
    }
  }

  MenuText {
    anchors.verticalCenter: parent.verticalCenter
    visible: root.broken
    text: "!"
    strong: true
    color: Theme.barWarn
  }
}
