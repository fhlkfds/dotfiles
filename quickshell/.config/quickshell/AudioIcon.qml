import QtQuick

// Volume on the bar. Left or middle click opens the panel, right click mutes,
// the wheel changes the volume.
BarButton {
  id: root
  required property string screenName
  // Off on a narrow bar, where the glyph alone has to do.
  property bool showLevel: true

  glyph: AudioState.glyph
  label: !root.showLevel ? "" : AudioState.muted ? "Mute" : AudioState.volumePct + "%"
  tint: AudioState.muted ? Theme.barDim : Theme.barInk
  open: AudioState.panelVisible && AudioState.panelScreen === root.screenName
  acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
  onClicked: button => {
    if (button === Qt.RightButton)
      AudioState.toggleMute()
    else
      AudioState.togglePanel(root.screenName)
  }
  onScrolled: delta => AudioState.stepVolume(delta > 0 ? 0.03 : -0.03)

  AudioPanel {
    anchorItem: root
    ownerScreen: root.screenName
  }
}
