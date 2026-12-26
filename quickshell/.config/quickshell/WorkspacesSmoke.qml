import QtQuick
import Quickshell

// Headless check that the workspaces module draws one numbered badge per
// occupied or focused workspace from injected stand-in workspaces (no
// Hyprland needed).
FloatingWindow {
  id: window
  implicitWidth: 600
  implicitHeight: 60

  property var fakeWorkspaces: []
  property var fakeFocus: 1
  function fake(id, windows) {
    return { id: id, toplevels: { values: new Array(windows).fill({}) } }
  }

  WorkspacesModule {
    id: module
    workspaceList: window.fakeWorkspaces
    focusedWorkspaceId: window.fakeFocus
  }

  // Starts with nothing to show, then fills up, like a bar that comes up
  // before Hyprland has reported anything.
  WorkspacesModule {
    id: lateModule
    workspaceList: []
    focusedWorkspaceId: null
  }

  Component.onCompleted: {
    let failures = 0
    function check(label, ok) {
      if (ok) console.log("ok   " + label)
      else { failures++; console.log("FAIL " + label) }
    }
    // What is actually drawn: the text of every cell, left to right.
    function badgesOf(mod) {
      const out = []
      for (let i = 0; i < mod.cellRepeater.count; i++) {
        const cell = mod.cellRepeater.itemAt(i)
        for (let c = 0; c < cell.children.length; c++)
          if (cell.children[c].font !== undefined) out.push(cell.children[c].text)
      }
      return out.join(",")
    }
    function badges() { return badgesOf(module) }
    // The badge items themselves, left to right, to tell kept from rebuilt.
    function cellsOf(mod) {
      const out = []
      for (let i = 0; i < mod.cellRepeater.count; i++) out.push(mod.cellRepeater.itemAt(i))
      return out
    }
    function leftToRight(cells) {
      for (let i = 1; i < cells.length; i++) if (!(cells[i - 1].x < cells[i].x)) return false
      return true
    }

    window.fakeWorkspaces = [1, 2, 3, 4, 6, 7, 9, 11, 17].map(id => fake(id, 1))
    check("every occupied workspace shows its number: " + badges(), badges() === "1,2,3,4,6,7,9,11,17")
    check("two-digit ids render in full", badges().indexOf("11") >= 0 && badges().indexOf("17") >= 0)
    check("focused cell is the accent pill", module.cellRepeater.itemAt(0).color.toString() === Theme.accent.toString())
    check("unfocused cell paints no background", module.cellRepeater.itemAt(1).color.a === 0)

    window.fakeFocus = 17
    check("focus moves the pill", module.cellRepeater.itemAt(8).color.toString() === Theme.accent.toString()
          && module.cellRepeater.itemAt(0).color.a === 0)

    window.fakeFocus = 5
    check("focused empty workspace gets a badge", badges() === "1,2,3,4,5,6,7,9,11,17")

    window.fakeFocus = 1
    window.fakeWorkspaces = [fake(1, 1), fake(2, 0), fake(11, 0)]
    check("closing the last window removes the badge", badges() === "1")

    window.fakeWorkspaces = [fake(1, 1), fake(14, 1)]
    check("moving a window adds its destination", badges() === "1,14")

    window.fakeWorkspaces = [fake(1, 1), fake(-98, 1)]
    check("special workspace gets no badge", badges() === "1")

    window.fakeFocus = null
    window.fakeWorkspaces = [fake(11, 1)]
    check("no known focus shows occupied only", badges() === "11")

    // A badge entering or leaving the bar adds or drops only that badge. The
    // others stay the same items, in order, with the right pill.
    window.fakeFocus = 1
    window.fakeWorkspaces = [1, 3, 5, 8].map(id => fake(id, 1))
    const kept = cellsOf(module)
    window.fakeFocus = 4
    module.forceLayout()
    const grown = cellsOf(module)
    check("a badge entering the middle keeps the others: " + badges(),
          badges() === "1,3,4,5,8" && grown[0] === kept[0] && grown[1] === kept[1]
          && grown[3] === kept[2] && grown[4] === kept[3])
    check("the new badge sits in order and holds the pill", leftToRight(grown)
          && grown[2].color.toString() === Theme.accent.toString() && grown[0].color.a === 0)
    window.fakeFocus = 3
    module.forceLayout()
    const shrunk = cellsOf(module)
    check("a badge leaving keeps the others: " + badges(),
          badges() === "1,3,5,8" && shrunk[0] === kept[0] && shrunk[1] === kept[1]
          && shrunk[2] === kept[2] && shrunk[3] === kept[3] && leftToRight(shrunk)
          && shrunk[1].color.toString() === Theme.accent.toString())
    window.fakeWorkspaces = [fake(5, 1), fake(2, 1)]
    window.fakeFocus = 5
    check("a reordered list still draws ascending: " + badges(), badges() === "2,5")

    check("a bar that starts empty draws nothing", badgesOf(lateModule) === "")
    lateModule.focusedWorkspaceId = 7
    lateModule.workspaceList = [fake(2000000000, 1)]
    check("an empty bar fills up, large ids in full: " + badgesOf(lateModule),
          badgesOf(lateModule) === "7,2000000000")
    lateModule.workspaceList = []
    lateModule.focusedWorkspaceId = null
    check("and empties again", badgesOf(lateModule) === "")

    if (failures === 0) console.log("ok: workspaces smoke")
    else console.log("workspaces smoke: " + failures + " failed")
    exitTimer.start()
  }

  // Quitting from onCompleted has no receivers yet; defer past start-up.
  Timer { id: exitTimer; interval: 50; onTriggered: Qt.quit() }
}
