import QtQuick

// The text box of the notes panel: scrolls with the cursor and hands every
// change to NotesState.
Flickable {
  id: editor
  property Item shortcuts: null
  readonly property alias input: input
  property bool adopting: false

  clip: true
  contentWidth: width
  contentHeight: input.height
  boundsBehavior: Flickable.StopAtBounds

  function focusText() { input.forceActiveFocus() }

  // TextEdit rewrites line endings and hard spaces in what it is given. That
  // is not an edit, and saving it would change a file nobody typed in.
  function adopt(sameNote) {
    const cursor = input.cursorPosition
    adopting = true
    input.text = NotesState.text
    adopting = false
    input.cursorPosition = sameNote ? Math.min(cursor, input.length) : input.length
  }

  function follow(rectangle) {
    if (rectangle.y < contentY) contentY = rectangle.y
    else if (rectangle.y + rectangle.height > contentY + height) contentY = rectangle.y + rectangle.height - height
  }

  TextEdit {
    id: input
    focus: true
    width: editor.width
    height: Math.max(editor.height, implicitHeight)
    wrapMode: TextEdit.Wrap
    textFormat: TextEdit.PlainText
    selectByMouse: true
    color: Theme.text
    selectionColor: Theme.selection
    selectedTextColor: Theme.text
    font.family: Theme.uiFamily
    font.pixelSize: Theme.fs(15)
    Keys.forwardTo: editor.shortcuts ? [editor.shortcuts] : []
    onTextChanged: if (!editor.adopting) NotesState.edited(text)
    onCursorRectangleChanged: editor.follow(cursorRectangle)
  }

  Text {
    visible: input.text === ""
    text: "Type a note. It saves as you go."
    color: Theme.textDim
    font: input.font
  }

  Connections {
    target: NotesState
    function onTextReplaced(sameNote) { editor.adopt(sameNote) }
  }
}
