import Quickshell.Hyprland

// Layer-shell menus are not Hyprland windows: close the menu before dispatching
// a window close, so Super+Q cannot reach the application underneath it.
// Hyprland 0.55+ evaluates dispatches as Lua, so the old "killactive" text
// command is ignored; send the hl.dsp dispatcher instead.
GlobalShortcut {
  id: root
  property var modesState: ModesState
  property var timerState: TimerState
  property var notesState: NotesState
  property var hyprland: Hyprland

  // Notes opens on top of the other two, so close them. Otherwise Super+Q would
  // close the one underneath first.
  readonly property bool notesVisible: notesState.panelVisible
  onNotesVisibleChanged: {
    if (!notesVisible) return
    modesState.close()
    timerState.close()
  }

  name: "close-window"
  description: "close window"
  onPressed: closeWindow()

  function closeWindow() {
    if (root.modesState.panelVisible)
      root.modesState.close()
    else if (root.timerState.panelVisible)
      root.timerState.close()
    else if (root.notesState.panelVisible)
      root.notesState.close()
    else
      root.hyprland.dispatch("hl.dsp.window.close()")
  }
}
