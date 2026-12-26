import Quickshell
import QtQuick

// Headless check that backing out of a Wallhaven search stops it before
// cleanup, ignores its late error, and runs the next search right after.
// tests/wallpaper-state.test.sh supplies a fake backend and checks its log.
Scope {
  id: smoke
  property int failures: 0
  property bool staleErrorSeen: false
  function check(name, condition) {
    if (condition) console.log("ok   " + name)
    else { console.log("FAIL " + name); failures += 1 }
  }

  Connections {
    target: WallpaperState
    function onLastErrorChanged() {
      if (WallpaperState.lastError.indexOf("slow") !== -1)
        smoke.staleErrorSeen = true
    }
  }

  function startSearch(text) {
    WallpaperState.enterSearch()
    WallpaperState.setQuery(text)
    WallpaperState.activate()
  }
  function showsResultsFor(text) {
    return WallpaperState.mode === "results" && WallpaperState.wallhavenQuery === text
      && WallpaperState.resultItems.some(item => item.slug === "result-" + text)
  }

  // Each step runs after the one before; the fake search answers at once, and
  // the slow search and cleanup each take 0.3 s to exit.
  property var steps: [
    () => { WallpaperState.togglePanel("test") },
    () => { startSearch("slow-a") },
    () => { WallpaperState.clearQuery(); WallpaperState.close() },
    () => {
      startSearch("fast-a")
      check("Back: a new search is accepted at once", WallpaperState.loading
            && WallpaperState.statusText === "Searching Wallhaven…")
    },
    () => {
      check("Back: the new search shows its results", showsResultsFor("fast-a"))
      startSearch("slow-b")
    },
    () => {
      WallpaperState.togglePanel("test")
      WallpaperState.togglePanel("test")
      check("Toggle: the panel reopens at once", WallpaperState.panelVisible
            && WallpaperState.mode === "local")
    },
    () => {
      startSearch("fast-b")
      check("Toggle: a new search is accepted at once", WallpaperState.loading)
    },
    () => {
      check("Toggle: the new search shows its results", showsResultsFor("fast-b"))
      check("a stopped search never shows its error", !smoke.staleErrorSeen)
      console.log(smoke.failures === 0 ? "ok: wallpaper state smoke" : "FAIL: wallpaper state smoke")
      Qt.quit()
    }
  ]
  property int step: 0

  Timer {
    interval: 400
    repeat: true
    running: true
    triggeredOnStart: true
    onTriggered: {
      smoke.steps[smoke.step]()
      smoke.step += 1
    }
  }
}
