import QtQuick
import QtQuick.Window
import Quickshell

// Step driver for the carousel harness. All events go into Bench.buf (memory) and are
// printed once at the end, so the timed part performs no I/O. Every event carries a
// sequence number `q`: equal millisecond stamps are ordered by q, never by t.
Window {
  id: win
  width: 1920; height: 1080; visible: true; color: "black"
  property var cfg: ({})
  property var steps: []
  property int si: 0
  property var wait: null
  property var pre: ({})
  property var pickerList: []

  onFrameSwapped: Bench.frame()

  Repeater {
    id: pickerRep
    model: win.pickerList
    ThemePicker {
      required property var modelData
      ownerScreen: modelData.screen
      controller: modelData.ctl === "wall" ? WallpaperState : ThemeState
      layerNamespace: modelData.ctl === "wall" ? "quickshell-wallpaper-picker" : "quickshell-theme-picker"
    }
  }

  function ctl(s) { return (s && s.ctl === "wall") ? WallpaperState : ThemeState }
  function own(s) { return (s && s.screen ? s.screen : "S0") + ":" + ((s && s.ctl === "wall") ? "w" : "t") }

  // paths of the window the visible picker wants on screen right now
  function windowPaths(c) {
    const f = c.filtered, n = f.length
    if (n === 0) return []
    const built = Math.min(n, 2 * Theme.coverVisibleRadius + 1), half = Math.floor(built / 2)
    const cur = c.selectedIndex, ps = []
    for (let i = 0; i < built; i++) {
      const m = ((cur + i - half) % n + n) % n
      const w = f[m].wallpaper
      if (w && w !== "") ps.push(w)
    }
    return ps
  }
  function findImg(own, path, wantSel) {
    const u = "file://" + path
    for (let i = 0; i < Bench.imgs.length; i++) {
      const m = Bench.imgs[i]
      if (String(m.source) !== u) continue
      const f = Bench.info(m)
      if (f.own !== own) continue
      if (wantSel !== undefined && f.pv.selected !== wantSel) continue
      return m
    }
    return null
  }
  function settled(c, own, needN) {
    if (c.filtered.length < needN) return false
    const ps = windowPaths(c)
    for (const p of ps) {
      const m = findImg(own, p)
      if (!m || !(m.status === Image.Ready || m.status === Image.Error)) return false
    }
    return true
  }
  function selPath(c) { return c.selected ? c.selected.wallpaper : "" }
  function readyNow(c, own, path) {
    if (!path) return false
    const m = findImg(own, path, true)
    return !!m && m.status === Image.Ready
  }

  property string shotPending: ""
  Timer { id: stepTimer; onTriggered: {
    if (win.shotPending !== "") {
      const nm = win.shotPending; win.shotPending = ""
      const item = picIdx(win.cur)
      item.grabToImage(function (r) { r.saveToFile(win.cfg.shotDir + "/" + win.cfg.variant + "-" + win.cfg.tag + "-" + nm + ".png"); Bench.out({ev: "shot", name: nm}); win.next() })
    } else win.next() } }
  Timer { id: pollTimer; interval: 4; repeat: true; running: win.wait !== null; onTriggered: win.check() }
  Timer { id: dlTimer; onTriggered: { Bench.out({ev: "settle", ok: false, timeout: true}); win.wait = null; win.next() } }
  Connections { target: Bench; function onImgEvent() { if (win.wait) win.check() } }

  property var cur: ({})
  function picIdx(s) {
    for (let i = 0; i < pickerList.length; i++)
      if (pickerList[i].screen === (s.screen || "S0") && pickerList[i].ctl === (s.ctl || "theme")) return pickerRep.itemAt(i)
    return pickerRep.itemAt(0)
  }

  function check() {
    if (!win.wait) return
    const s = win.wait
    if (settled(ctl(s), own(s), s.n || 0)) {
      dlTimer.stop(); win.wait = null
      Bench.out(Object.assign({ev: "settle", ok: true}, Bench.proc()))
      win.next()
    }
  }

  function begin(name, s, extra) {
    const c = ctl(s)
    win.pre = Bench.proc()
    Bench.out(Object.assign({ev: "act", name: name, own: own(s), cpu0: win.pre.utime + win.pre.stime}, extra || {}))
  }
  function done(s, target) {
    const c = ctl(s)
    const tp = target !== undefined ? target : selPath(c)
    Bench.out({ev: "act_done", own: own(s), target: Bench.bn(tp), readyNow: readyNow(c, own(s), tp), n: c.filtered.length, sel: c.selectedIndex})
  }

  function next() {
    if (win.si >= win.steps.length) { Bench.out(Object.assign({ev: "end"}, Bench.proc())); flushGuard.start(); Bench.flush(function () { Qt.quit() }); return }
    const s = win.steps[win.si++]
    win.cur = s
    const c = ctl(s)
    switch (s.op) {
    case "open": {
      const rows = (s.ctl === "wall") ? win.cfg.wall : win.cfg.themes
      const tgt = (s.sel !== undefined && s.sel !== null && rows[s.sel]) ? rows[s.sel] : null
      win.begin("open", s)
      if (s.ctl === "wall") { if (tgt) WallpaperState.activeSlug = tgt.slug }
      else FakeBackend.themeIndex = {themes: rows, active: tgt ? tgt.slug : "", errors: []}
      if (s.ctl === "wall" && rows.some(r => r.wallpaper === "")) {
        // The path index rejects empty paths. Give the carousel its blank cards directly.
        c.panelScreen = s.screen || "S0"
        c.panelVisible = true
        c.localItems = rows.map(r => c.entry("local", r.slug, r.name, r.wallpaper, {path: r.path}))
        c.reselect(c.activeSlug)
      } else {
        c.togglePanel(s.screen || "S0")
      }
      win.done(s, tgt ? tgt.wallpaper : "")
      win.next(); return
    }
    case "close": win.begin("close", s); c.close(); win.done(s); win.next(); return
    case "sleep": stepTimer.interval = s.ms; stepTimer.start(); return
    case "settle": {
      win.wait = s; dlTimer.interval = s.timeout || 8000; dlTimer.start()
      if (settled(c, own(s), s.n || 0)) { Bench.out({ev: "settle", ok: true, already: true}); dlTimer.stop(); win.wait = null; win.next() }
      return
    }
    case "move": doMove(s, 0); return
    case "jump": win.begin("jump", s, {delta: s.delta}); c.moveSelection(s.delta); win.done(s); win.next(); return
    case "home": win.begin("home", s); c.selectFirst(); win.done(s); win.next(); return
    case "end": win.begin("end", s); c.selectLast(); win.done(s); win.next(); return
    case "key": win.begin("filter", s, {text: s.text}); picIdx(s).controller.appendToQuery(s.text); win.done(s); win.next(); return
    case "clearq": win.begin("clearq", s); c.clearQuery(); win.done(s); win.next(); return
    case "shot": { win.shotPending = s.name; stepTimer.interval = s.after || 500; stepTimer.start(); return }
    case "state": Bench.out({ev: "state", name: s.name, rows: Bench.snapshot(s.owner || null).map(r => JSON.stringify(r)).sort(), n: c.filtered.length, sel: c.selectedIndex, q: c.query}); win.next(); return
    case "snap": Bench.out(Object.assign({ev: "snap", name: s.name}, Bench.proc())); win.next(); return
    }
  }
  function doMove(s, i) {
    win.begin(i === s.count - 1 ? "move-last" : "move", s, {delta: s.delta, i: i})
    ctl(s).moveSelection(s.delta)
    win.done(s)
    if (i + 1 >= s.count) { win.next(); return }
    moveTimer.s = s; moveTimer.i = i + 1; moveTimer.interval = s.interval; moveTimer.start()
  }
  Timer { id: flushGuard; interval: 5000; onTriggered: Qt.quit() }   // the event write never finishing must not hang the run
  Timer { id: moveTimer; property var s; property int i; onTriggered: win.doMove(s, i) }

  Component.onCompleted: {
    const cfgPath = Qt.application.arguments[Qt.application.arguments.length - 1]
    win.cfg = JSON.parse(Bench.readFile(cfgPath))
    Bench.eventFile = win.cfg.eventFile || ""
    FakeBackend.indexDelay = win.cfg.indexDelay || 0
    FakeBackend.wallIndex = {items: win.cfg.wall || []}
    win.pickerList = win.cfg.pickers
    win.steps = win.cfg.steps
    Bench.out(Object.assign({ev: "start", variant: win.cfg.variant, render: win.cfg.render}, Bench.proc()))
    win.visible = win.cfg.render
    Qt.callLater(win.next)
  }
}
