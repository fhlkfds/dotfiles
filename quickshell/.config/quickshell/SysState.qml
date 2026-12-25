pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The computer readings the clock dashboard shows: CPU, memory, disk, uptime
// and network speed.
//
// Opening the dashboard starts no program: everything it samples is a /proc
// read. Disk use needs `df`, so that runs on its own slow timer instead.
Singleton {
  id: root

  // The /proc reads run only while the dashboard is on screen. Readings are
  // kept across closes, so reopening shows the last values at once and
  // refreshes them within a second.
  readonly property bool active: DashboardState.panelVisible

  // --- readings --------------------------------------------------------------

  property real cpuPercent: 0
  property bool cpuSamplingSeeded: false
  property real memUsedBytes: 0
  property real memTotalBytes: 0
  property real diskUsedBytes: 0
  property real diskTotalBytes: 0
  property real uptimeSeconds: 0

  // Network, from /proc/net/dev. The interface is NetworkState's when it has
  // one, otherwise the busiest non-loopback device.
  property string netIface: ""
  property real rxRate: 0           // bytes/s
  property real txRate: 0

  readonly property real memFraction: memTotalBytes > 0 ? memUsedBytes / memTotalBytes : 0
  readonly property real diskFraction: diskTotalBytes > 0 ? diskUsedBytes / diskTotalBytes : 0

  // --- files -----------------------------------------------------------------

  // FileView reloads asynchronously. Parse only completed reads so the UI
  // thread never blocks.
  FileView { id: statFile; path: "/proc/stat"; onLoaded: root.parseCpu(text()) }
  FileView { id: memFile; path: "/proc/meminfo"; onLoaded: root.parseMem(text()) }
  FileView {
    id: upFile; path: "/proc/uptime"
    onLoaded: { const v = parseFloat(text()); if (isFinite(v)) root.uptimeSeconds = v }
  }
  FileView { id: netFile; path: "/proc/net/dev"; onLoaded: root.parseNet(text()) }

  // Previous total and idle counters from /proc/stat, or null for no sample.
  property var lastStat: null

  function parseCpu(text) {
    if (!root.active) return
    const f = text.split("\n")[0].trim().split(/\s+/).slice(1).map(Number)
    if (f.length < 5 || !f.slice(0, 8).every(isFinite)) return
    // guest and guest_nice are already included in user and nice.
    const total = f.slice(0, 8).reduce((sum, v) => sum + v, 0)
    const idle = f[3] + f[4]   // idle + iowait
    const dt = root.lastStat ? total - root.lastStat.total : 0
    if (dt > 0) {
      root.cpuPercent = 100 * Math.max(0, Math.min(1, 1 - (idle - root.lastStat.idle) / dt))
      root.cpuSamplingSeeded = true
    }
    root.lastStat = { total: total, idle: idle }
  }

  property real lastNetRx: -1
  property real lastNetTx: -1
  property real lastNetMs: 0

  function parseNet(text) {
    if (!root.active) return
    const rows = text.split("\n").slice(2)
    const wanted = NetworkState.iface
    var pick = null
    for (var i = 0; i < rows.length; i++) {
      const m = rows[i].match(/^\s*([^:\s]+):\s*(.*)$/)
      if (!m || m[1] === "lo")
        continue
      const f = m[2].trim().split(/\s+/).map(Number)
      const row = { name: m[1], rx: f[0], tx: f[8] }
      if (f.length < 9 || !isFinite(row.rx) || !isFinite(row.tx))
        continue
      if (m[1] === wanted) { pick = row; break }
      if (!pick || row.rx + row.tx > pick.rx + pick.tx)
        pick = row
    }
    if (!pick || pick.name !== root.netIface) {
      root.rxRate = 0; root.txRate = 0
      root.lastNetRx = -1
    }
    if (!pick) {
      root.netIface = ""
      return
    }
    const now = Date.now()
    if (pick.name === root.netIface && root.lastNetRx >= 0 && now > root.lastNetMs) {
      const secs = (now - root.lastNetMs) / 1000
      root.rxRate = Math.max(0, (pick.rx - root.lastNetRx) / secs)
      root.txRate = Math.max(0, (pick.tx - root.lastNetTx) / secs)
    }
    root.netIface = pick.name
    root.lastNetRx = pick.rx
    root.lastNetTx = pick.tx
    root.lastNetMs = now
  }

  function parseMem(t) {
    const total = t.match(/MemTotal:\s+(\d+)/)
    const avail = t.match(/MemAvailable:\s+(\d+)/)
    if (total && avail) {
      root.memTotalBytes = parseFloat(total[1]) * 1024
      root.memUsedBytes = root.memTotalBytes - parseFloat(avail[1]) * 1024
    }
  }

  // The first CPU reading needs two samples, so the second comes quickly.
  Timer {
    interval: root.cpuSamplingSeeded ? 1000 : 250
    running: root.active
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      statFile.reload()
      memFile.reload()
      upFile.reload()
      netFile.reload()
    }
  }

  // Disk use changes slowly and needs a program, so it never waits for the
  // dashboard to open.
  Timer {
    interval: 300000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: dfProc.running = true
  }

  Process {
    id: dfProc
    command: ["df", "-B1", "--output=used,size", "/"]
    stdout: StdioCollector {
      onTextChanged: {
        if (text.trim() === "")
          return
        const rows = text.trim().split("\n")
        if (rows.length < 2)
          return
        const p = rows[rows.length - 1].trim().split(/\s+/)
        const used = parseFloat(p[0])
        const size = parseFloat(p[1])
        if (!isNaN(used) && !isNaN(size) && size > 0) {
          root.diskUsedBytes = used
          root.diskTotalBytes = size
        }
      }
    }
    stderr: StdioCollector {}
  }

  // Reset the delta baselines when the panel closes, so the first reading
  // after reopening is not computed against a stale sample.
  onActiveChanged: {
    if (!active) {
      root.lastStat = null
      root.cpuSamplingSeeded = false
      root.lastNetRx = -1
    }
  }

  // --- formatting ------------------------------------------------------------

  function fmtBytes(b) {
    if (!isFinite(b) || b <= 0)
      return "0 B"
    const u = ["B", "KB", "MB", "GB", "TB"]
    var i = 0
    var v = b
    while (v >= 1024 && i < u.length - 1) { v /= 1024; i++ }
    return (v >= 10 ? Math.round(v) : v.toFixed(1)) + " " + u[i]
  }

  function fmtRate(b) {
    return fmtBytes(b) + "/s"
  }

  function fmtUptime(s) {
    const d = Math.floor(s / 86400)
    const h = Math.floor((s % 86400) / 3600)
    const m = Math.floor((s % 3600) / 60)
    if (d > 0) return d + "d " + h + "h"
    if (h > 0) return h + "h " + m + "m"
    return m + "m"
  }
}
