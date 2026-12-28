import QtQuick
import Quickshell.Hyprland
import "workspaces/WorkspacesLogic.js" as WorkspacesLogic

Row {
  id: root

  // Width of one badge's click area. The badge itself is a little smaller.
  property real cellWidth: Theme.fs(28)

  property var workspaceList: Hyprland.workspaces ? Hyprland.workspaces.values : []
  property var focusedWorkspaceId: Hyprland.focusedWorkspace ? Hyprland.focusedWorkspace.id : null
  readonly property var ids: WorkspacesLogic.visibleIds(root.workspaceList, root.focusedWorkspaceId)
  property alias cellRepeater: cells

  // The badges as a list model, kept in step with `ids` by insert and remove
  // only, so a workspace entering or leaving the bar adds or drops one badge
  // and leaves every other badge alone. A plain array model rebuilt them all.
  ListModel { id: idModel }

  // The ids the model holds now. Only syncModel writes it or the model.
  property var shownIds: []

  // Both lists are ascending, so one merge pass finds the difference. A focus
  // change between badges leaves `ids` equal and returns after the compare.
  function syncModel() {
    const want = root.ids
    const have = root.shownIds
    let same = want.length === have.length
    for (let k = 0; same && k < want.length; k++) same = want[k] === have[k]
    if (same) return
    let i = 0
    let j = 0
    let row = 0
    while (i < have.length || j < want.length) {
      const old = i < have.length ? have[i] : Infinity
      const wanted = j < want.length ? want[j] : Infinity
      if (old === wanted) { i++; j++; row++ }
      else if (old < wanted) { idModel.remove(row); i++ }
      else { idModel.insert(row, { wsId: wanted }); j++; row++ }
    }
    root.shownIds = want
  }
  onIdsChanged: syncModel()
  Component.onCompleted: syncModel()

  Repeater {
    id: cells
    model: idModel

    // As tall as the bar, so the very top row of the screen still clicks.
    Item {
      id: cell
      required property real wsId
      readonly property bool isFocused: root.focusedWorkspaceId === wsId
      readonly property color color: badge.color
      implicitWidth: root.cellWidth
      implicitHeight: Theme.barHeight

      Rectangle {
        id: badge
        anchors.centerIn: parent
        width: root.cellWidth - Theme.fs(4)
        height: width
        radius: width / 2
        color: cell.isFocused ? Theme.accent : "transparent"
      }

      // The workspace number. Ids above 9 are two digits and still fit the cell.
      Text {
        anchors.centerIn: parent
        text: String(cell.wsId)
        font.family: Theme.uiFamily
        font.pixelSize: Theme.fs(12)
        font.bold: cell.isFocused
        color: cell.isFocused ? Theme.accentInk : Theme.barDim
      }

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        // Hyprland 0.55+ evaluates dispatches as Lua expressions. Quickshell
        // wraps this in hl.dispatch(...), so the expression must be an
        // hl.dsp dispatcher rather than the old "workspace N" text command.
        onClicked: Hyprland.dispatch("hl.dsp.focus({ workspace = \"" + cell.wsId + "\" })")
      }
    }
  }
}
