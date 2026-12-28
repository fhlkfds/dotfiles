import QtQuick

// One line of input in a bar menu. `accepted` fires on Enter.
FocusScope {
  id: root
  property alias text: input.text
  property alias validator: input.validator
  property alias maximumLength: input.maximumLength
  property string hint: ""
  property bool secret: false
  signal accepted()
  signal edited()
  function selectAll() { input.selectAll() }

  implicitWidth: Theme.fs(150)
  implicitHeight: Theme.fs(32)
  opacity: root.enabled ? 1 : 0.6

  Rectangle {
    anchors.fill: parent
    radius: Theme.fs(9)
    color: Theme.surfaceColor
    border.width: input.activeFocus ? 2 : 1
    border.color: input.activeFocus ? Theme.menuAccent : Theme.overlay
  }

  MenuText {
    visible: input.text === ""
    anchors.verticalCenter: parent.verticalCenter
    x: Theme.fs(10)
    text: root.hint
    size: 13
    color: Theme.menuDim
  }

  TextInput {
    id: input
    anchors.fill: parent
    anchors.leftMargin: Theme.fs(10)
    anchors.rightMargin: Theme.fs(10)
    verticalAlignment: TextInput.AlignVCenter
    focus: true
    clip: true
    selectByMouse: true
    echoMode: root.secret ? TextInput.Password : TextInput.Normal
    color: Theme.menuInk
    selectionColor: Theme.accent
    selectedTextColor: Theme.accentInk
    font.family: Theme.uiFamily
    font.pixelSize: Theme.fs(13)
    onTextEdited: root.edited()
    onAccepted: root.accepted()
  }
}
