import QtQuick
import "timer/TimerLogic.js" as TimerLogic

// Countdown on the bar, right of the clock. Accent while running, "Done" in
// the critical colour once it rings. Hidden when no timer is set.
BarButton {
  id: root
  required property string screenName
  property var timerState: TimerState

  readonly property string phase: timerState.current.phase
  readonly property bool finished: phase === "done"

  visible: phase !== "idle"
  glyph: String.fromCodePoint(0xf051b) // md-timer_outline
  label: finished ? "Done"
    : (phase === "running" ? TimerLogic.formatRemaining(timerState.remainingMs) : "")
  strong: finished
  tint: finished ? Theme.barBad : Theme.barAccent
  onClicked: root.finished ? root.timerState.dismiss()
                           : root.timerState.togglePanel(root.screenName)
}
