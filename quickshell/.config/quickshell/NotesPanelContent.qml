import QtQuick
import "notes/NotesLogic.js" as NotesLogic

// The inside of the notes panel: search and the list on the left, the editor
// on the right. Separate from NotesPanel so a test can load it without a
// layer-shell window.
FocusScope {
  id: content
  property bool shown: false
  signal closeRequested()

  property alias searchText: search.text
  readonly property bool searching: search.activeFocus
  readonly property int rowCount: list.count
  focus: true

  onShownChanged: {
    if (!shown) return
    ages.now = Date.now()
    editor.focusText()
  }

  // Up and Down stop at the ends. With the open note filtered out by the
  // search, any step lands on the first hit.
  function step(offset) {
    // A save moves the note to the top, so save before reading the order.
    NotesState.flush(true)
    const rows = NotesState.shown
    if (rows.length === 0) return
    const at = rows.findIndex(note => note.path === NotesState.path)
    const next = at < 0 ? 0 : Math.max(0, Math.min(rows.length - 1, at + offset))
    NotesState.open(rows[next].path)
  }

  function leaveSearch() {
    if (!NotesState.shown.some(note => note.path === NotesState.path)) step(0)
    editor.focusText()
  }

  // Both text fields forward here first, so the keys work wherever you type.
  Item {
    id: shortcuts
    Keys.onPressed: event => {
      const ctrl = event.modifiers & Qt.ControlModifier
      const steps = ctrl || content.searching
      event.accepted = true
      if (event.key === Qt.Key_Escape) {
        if (content.searching && search.text !== "") search.text = ""
        else content.closeRequested()
      }
      else if (ctrl && event.key === Qt.Key_F) search.forceActiveFocus()
      else if (ctrl && event.key === Qt.Key_N) { NotesState.newNote(); editor.focusText() }
      else if (ctrl && event.key === Qt.Key_P) NotesState.togglePin()
      else if (ctrl && event.key === Qt.Key_L) NotesState.togglePrivate()
      else if (ctrl && event.key === Qt.Key_Delete) { NotesState.remove(); editor.focusText() }
      else if (steps && event.key === Qt.Key_Down) content.step(1)
      else if (steps && event.key === Qt.Key_Up) content.step(-1)
      else if (content.searching && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) content.leaveSearch()
      else event.accepted = false
    }
  }

  Timer {
    id: ages
    property real now: Date.now()
    interval: 30000
    repeat: true
    running: content.shown
    onTriggered: now = Date.now()
  }

  Item {
    id: side
    width: Theme.fs(270)
    anchors { left: parent.left; top: parent.top; bottom: parent.bottom; margins: Theme.gapL }

    Rectangle {
      id: searchBox
      width: parent.width
      height: Theme.fs(34)
      radius: Theme.radiusRow
      color: Theme.surface
      border.width: 1
      border.color: search.activeFocus ? Theme.accent : Theme.surface

      TextInput {
        id: search
        anchors.fill: parent
        anchors.leftMargin: Theme.gapM
        anchors.rightMargin: Theme.gapM
        verticalAlignment: TextInput.AlignVCenter
        clip: true
        selectByMouse: true
        color: Theme.text
        selectionColor: Theme.selection
        selectedTextColor: Theme.text
        font.family: Theme.uiFamily
        font.pixelSize: Theme.fs(13)
        Keys.forwardTo: [shortcuts]
        onTextChanged: NotesState.query = text
        Connections {
          target: NotesState
          function onQueryChanged() { if (search.text !== NotesState.query) search.text = NotesState.query }
        }
      }
      Text {
        visible: search.text === ""
        x: Theme.gapM
        anchors.verticalCenter: parent.verticalCenter
        text: "Search  (Ctrl+F)"
        color: Theme.textDim
        font: search.font
      }
    }

    ListView {
      id: list
      anchors { top: searchBox.bottom; topMargin: Theme.gapS; left: parent.left; right: parent.right; bottom: parent.bottom }
      clip: true
      spacing: Theme.fs(2)
      boundsBehavior: Flickable.StopAtBounds
      highlightFollowsCurrentItem: false
      model: NotesState.shown
      currentIndex: NotesState.shown.findIndex(note => note.path === NotesState.path)
      onCurrentIndexChanged: Qt.callLater(list.showCurrent)
      function showCurrent() { if (currentIndex >= 0) positionViewAtIndex(currentIndex, ListView.Contain) }

      delegate: Rectangle {
        id: row
        required property var modelData
        readonly property bool current: modelData.path === NotesState.path
        readonly property bool pinned: NotesState.pins.indexOf(modelData.path) !== -1
        width: list.width
        height: Theme.fs(44)
        radius: Theme.radiusRow
        color: current ? Theme.selection : rowMouse.containsMouse ? Theme.surface : "transparent"

        Text {
          id: rowTitle
          x: Theme.gapS
          y: Theme.fs(5)
          width: rowAge.x - x - Theme.gapS
          elide: Text.ElideRight
          textFormat: Text.PlainText
          text: NotesLogic.title(row.modelData.text)
          color: Theme.text
          font.family: Theme.uiFamily
          font.pixelSize: Theme.fs(13)
        }
        Text {
          id: rowAge
          anchors.right: parent.right
          anchors.rightMargin: Theme.gapS
          anchors.baseline: rowTitle.baseline
          text: (row.pinned ? String.fromCodePoint(0xf0403) + " " : "") + NotesLogic.age(row.modelData.mtime, ages.now)
          color: Theme.textDim
          font.family: Theme.uiFamily
          font.pixelSize: Theme.fs(11)
        }
        Text {
          x: Theme.gapS
          y: Theme.fs(24)
          width: parent.width - 2 * Theme.gapS
          elide: Text.ElideRight
          textFormat: Text.PlainText
          text: NotesLogic.isInside(row.modelData.path, NotesState.privateDir)
            ? "Private: hidden from agents" : NotesLogic.preview(row.modelData.text)
          color: Theme.textDim
          font.family: Theme.uiFamily
          font.pixelSize: Theme.fs(11)
        }
        MouseArea {
          id: rowMouse
          anchors.fill: parent
          hoverEnabled: true
          onClicked: {
            NotesState.open(row.modelData.path)
            editor.focusText()
          }
        }
      }

      Text {
        visible: list.count === 0
        x: Theme.gapS
        y: Theme.gapS
        text: NotesState.query === "" ? "No notes yet." : "No notes match."
        color: Theme.textDim
        font.family: Theme.uiFamily
        font.pixelSize: Theme.fs(13)
      }
    }
  }

  Rectangle {
    id: divider
    width: 1
    color: Theme.surface
    anchors { left: side.right; leftMargin: Theme.gapL; top: parent.top; bottom: parent.bottom }
  }

  NotesEditor {
    id: editor
    focus: true
    shortcuts: shortcuts
    anchors { left: divider.right; right: parent.right; top: parent.top; bottom: footer.top; margins: Theme.gapL }
  }

  Item {
    id: footer
    height: Theme.fs(20)
    anchors { left: divider.right; right: parent.right; bottom: parent.bottom; margins: Theme.gapL }

    Text {
      id: statusText
      anchors.left: parent.left
      anchors.verticalCenter: parent.verticalCenter
      text: NotesState.status
      color: NotesState.failing || NotesState.notice !== "" ? Theme.warning : Theme.textDim
      font.family: Theme.uiFamily
      font.pixelSize: Theme.fs(12)
    }

    // A message needs the room, so it takes the place of the hints.
    Row {
      visible: !NotesState.failing && NotesState.notice === ""
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Theme.gapM

      Hint { text: "Ctrl+N new"; onClicked: NotesState.newNote() }
      Hint { text: NotesState.pinned ? "Ctrl+P unpin" : "Ctrl+P pin"; onClicked: NotesState.togglePin() }
      Hint { text: NotesState.isPrivate ? "Ctrl+L share" : "Ctrl+L private"; onClicked: NotesState.togglePrivate() }
      Hint { text: "Ctrl+Del delete"; onClicked: NotesState.remove() }
    }
  }

  component Hint: Text {
    id: hint
    signal clicked()
    color: hintMouse.containsMouse ? Theme.text : Theme.textDim
    font.family: Theme.uiFamily
    font.pixelSize: Theme.fs(11)
    MouseArea {
      id: hintMouse
      anchors.fill: parent
      hoverEnabled: true
      onClicked: {
        hint.clicked()
        editor.focusText()
      }
    }
  }
}
