import QtQuick

BarButton {
  id: root
  property var batteryState: BatteryState
  // Off on a narrow bar. A critical battery shows its number everywhere.
  property bool showLevel: true
  readonly property bool critical: batteryState.hasBattery
                                   && (batteryState.percent
                                       <= batteryState.criticalThreshold
                                       || batteryState.state === "empty")
  readonly property string percentText: batteryState.percent + "%"

  function glyphFor(percent, state, charging) {
    if (charging)
      return String.fromCodePoint(0xf0084) // md-battery_charging
    if (state === "full")
      return String.fromCodePoint(0xf0079) // md-battery
    if (percent <= batteryState.criticalThreshold)
      return String.fromCodePoint(0xf0083) // md-battery_alert
    if (percent <= 35)
      return String.fromCodePoint(0xf007b) // md-battery_20
    if (percent <= 65)
      return String.fromCodePoint(0xf007f) // md-battery_60
    return String.fromCodePoint(0xf0082)   // md-battery_90
  }

  visible: batteryState.hasBattery
  glyph: glyphFor(batteryState.percent, batteryState.state, batteryState.charging)
  label: root.showLevel || root.critical ? root.percentText : ""
  tint: root.critical ? Theme.barBad
      : batteryState.charging ? Theme.barAccent : Theme.barInk
  open: panel.visible
  // No hover tooltip: BatteryPanel says everything a tooltip would, and the
  // two would fight for the same space under the icon.
  onClicked: panel.visible = !panel.visible

  BatteryPanel {
    id: panel
    anchorItem: root
  }
}
