import QtQuick

// Network on the bar. The glyph says how: a wired plug, or Wi-Fi bars. With no
// connection it turns to the warning colour.
BarButton {
  id: root
  required property string screenName
  readonly property bool online: NetworkState.connType === "ethernet"
                                 || NetworkState.connType === "wifi"

  glyph: {
    if (NetworkState.connType === "ethernet") return String.fromCodePoint(0xf0200)
    if (NetworkState.connType === "wifi") {
      const strength = NetworkState.signalPct
      if (strength >= 75) return String.fromCodePoint(0xf0928)
      if (strength >= 50) return String.fromCodePoint(0xf0925)
      if (strength >= 25) return String.fromCodePoint(0xf0922)
      return String.fromCodePoint(0xf091f)
    }
    return String.fromCodePoint(0xf092e)
  }
  tint: root.online ? Theme.barInk : Theme.barWarn
  open: NetworkState.panelVisible && NetworkState.panelScreen === root.screenName
  onClicked: NetworkState.togglePanel(root.screenName)

  NetworkPanel { anchorItem: root; ownerScreen: root.screenName }
}
