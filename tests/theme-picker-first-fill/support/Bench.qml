pragma Singleton
import QtQuick

QtObject {
  id: b
  property int seq: 0
  property var buf: []
  property var imgs: []
  property bool visibleOnly: true
  signal imgEvent()

  function bn(p) { const s = String(p); const i = s.lastIndexOf("/"); return i < 0 ? s : s.substring(i + 1) }
  function out(o) { o.t = Date.now(); o.q = b.seq++; b.buf.push(o) }
  // Where the events go. With `eventFile` set (the test sets it, and QML_XHR_ALLOW_FILE_WRITE=1, only for its own
  // qml process) they are written there by one local XMLHttpRequest PUT, so no logging rule, stream redirect or
  // journald routing can lose them; `done` runs when the write has finished. (Qt 6.8 truncates the file and writes
  // nothing for a synchronous PUT, so it must be asynchronous.) Without it they go to console.log, one object per line.
  property string eventFile: ""
  function flush(done) {
    let text = ""
    for (let i = 0; i < b.buf.length; i++) text += JSON.stringify(b.buf[i]) + "\n"
    b.buf = []
    if (b.eventFile === "") { if (text !== "") console.log(text.slice(0, -1)); done(); return }
    const x = new XMLHttpRequest()
    x.open("PUT", "file://" + b.eventFile)
    x.onreadystatechange = function () { if (x.readyState === XMLHttpRequest.DONE) done() }
    x.send(text)
  }
  property var cache: ({})
  function info(im) {
    const k = String(im)
    if (b.cache[k]) return b.cache[k]
    let o = im, own = "?"
    while (o) { if (o.ownerScreen !== undefined) { own = o.ownerScreen + ":" + (o.layerNamespace.indexOf("wallpaper") >= 0 ? "w" : "t"); break } o = o.parent }
    const r = {own: own, pv: im.parent}
    b.cache[k] = r
    return r
  }
  function reg(im) { b.imgs.push(im); b.out({ev: "reg", id: String(im).slice(-6), p: b.bn(im.source), st: im.status}) }
  function unreg(im) { const i = b.imgs.indexOf(im); if (i >= 0) b.imgs.splice(i, 1); delete b.cache[String(im)]; b.out({ev: "unreg", id: String(im).slice(-6)}) }
  function src(im) { const f = b.info(im); b.out({ev: "src", id: String(im).slice(-6), own: f.own, p: b.bn(im.source), st: im.status, sel: f.pv.selected}) }
  function img(im, prev) {
    const f = b.info(im)
    b.out({ev: "img", id: String(im).slice(-6), own: f.own, p: b.bn(im.source), from: prev, to: im.status, sel: f.pv.selected})
    b.imgEvent()
  }
  function opaque(im) { const f = b.info(im); b.out({ev: "opaque", id: String(im).slice(-6), own: f.own, p: b.bn(im.source), sel: f.pv.selected}) }
  function frame() { b.out({ev: "frame"}) }
  function readFile(path) {
    const x = new XMLHttpRequest(); x.open("GET", "file://" + path, false); x.send()
    return x.responseText
  }
  function proc() {
    const st = readFile("/proc/self/stat"); const rp = st.lastIndexOf(")")
    const f = st.substring(rp + 2).split(" ")
    const ss = readFile("/proc/self/status")
    const g = k => { const m = ss.match(new RegExp(k + ":\\s+(\\d+)")); return m ? parseInt(m[1]) : -1 }
    return {utime: parseInt(f[11]), stime: parseInt(f[12]), rss_kb: g("VmRSS"), hwm_kb: g("VmHWM"), threads: g("Threads")}
  }
  // statuses of every registered Image owned by `own`
  function snapshot(own) {
    const rows = []
    for (let i = 0; i < b.imgs.length; i++) {
      const m = b.imgs[i], f = b.info(m)
      if (own && f.own !== own) continue
      if (String(m.source) === "") continue
      rows.push({p: b.bn(m.source), st: m.status, sel: f.pv.selected, w: m.implicitWidth, h: m.implicitHeight, sw: m.sourceSize.width, cache: m.cache, own: f.own})
    }
    return rows
  }
}
