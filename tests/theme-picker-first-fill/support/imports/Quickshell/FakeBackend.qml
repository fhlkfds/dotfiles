pragma Singleton
import QtQuick

// Fake process backend for the real ThemeState / WallpaperState.
// Spawns are answered from config: `reply(command)` -> {out, err, code, delay}.
QtObject {
  id: fb
  property var themeIndex: ({themes: [], active: "", errors: []})
  property var wallIndex: ({items: []})
  property int indexDelay: 0
  property var spawnLog: []
  function reply(cmd) {
    const last = cmd.length > 0 ? String(cmd[cmd.length - 1]) : ""
    const verb = cmd.length > 2 ? String(cmd[2]) : (cmd.length > 1 ? String(cmd[1]) : "")
    fb.spawnLog.push(cmd.join(" "))
    if (cmd.length >= 3 && String(cmd[2]) === "index" && String(cmd[3]) === "--json")
      return {out: JSON.stringify(fb.themeIndex), err: "", code: 0, delay: fb.indexDelay}
    if (cmd.length === 3 && String(cmd[1]) === "index" && last === "--paths")
      return {out: JSON.stringify(fb.wallIndex.items.map(row => row.path)), err: "", code: 0, delay: fb.indexDelay}
    if (cmd.length === 2 && String(cmd[1]) === "index")
      return {out: JSON.stringify(fb.wallIndex), err: "", code: 0, delay: fb.indexDelay}
    return {out: "", err: "", code: 0, delay: 1}
  }
}
