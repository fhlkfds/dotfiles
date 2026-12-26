import QtQuick

// Night light on the bar: accent while the screen is warm. Its menu hangs off
// this button, so it stays when night light is off.
BarButton {
  id: root
  required property string screenName

  glyph: String.fromCodePoint(0xf0594)
  tint: NightLightState.light ? Theme.barAccent : Theme.barInk
  open: NightLightState.panelVisible && NightLightState.panelScreen === root.screenName
  onClicked: NightLightState.togglePanel(root.screenName)
}
