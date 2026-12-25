pragma Singleton
import QtQuick
import Quickshell

// At most one bar menu is open. Opening one closes the one before it.
Singleton {
  id: root
  property var current: null

  function opened(menu) {
    const before = root.current
    root.current = menu
    if (before && before !== menu)
      before.dismissed()
  }

  function closed(menu) {
    if (root.current === menu)
      root.current = null
  }

  // A press somewhere on the bar closes the menu, unless it is on the item the
  // menu hangs from: that item toggles it itself.
  function pressedAt(item, point) {
    const menu = root.current
    if (!menu)
      return
    const local = menu.anchorItem.mapFromItem(item, point.x, point.y)
    if (item.Window.window === menu.anchorItem.Window.window && menu.anchorItem.contains(local))
      return
    menu.dismissed()
  }
}
