import QtQuick

// The clock dashboard, hung from the bar clock. Opened by clicking the clock
// or the weather beside it, or `quickshell ipc call dashboard toggle`.
//
// Built for speed: the view is created once with the bar and stays alive, so
// opening only maps the window. It starts no program and nothing animates.
BarMenu {
  id: root
  required property string ownerScreen

  open: DashboardState.panelVisible && DashboardState.panelScreen === root.ownerScreen
  onDismissed: DashboardState.panelVisible = false
  onOpenChanged: if (root.open) view.forceActiveFocus()

  DashboardView {
    id: view
    // Never larger than the screen under the bar; the view scrolls instead.
    width: Math.min(implicitWidth, root.maxContentWidth)
    height: Math.min(implicitHeight, root.maxContentHeight)
    shown: root.open
    onDismissed: DashboardState.panelVisible = false
  }

  Component.onDestruction: {
    if (DashboardState.panelScreen === root.ownerScreen)
      DashboardState.panelVisible = false
  }
}
