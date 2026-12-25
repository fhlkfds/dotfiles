import Quickshell
import QtQuick

// SysState against the real /proc: nothing is sampled while the dashboard is
// closed, and opening it gives readings within a second.
Scope {
  id: root
  property int failures: 0

  function check(name, ok) {
    if (!ok) root.failures++
    console.log((ok ? "ok   " : "FAIL ") + name)
  }

  Timer {
    interval: 500
    running: true
    onTriggered: {
      root.check("nothing is sampled while closed", !SysState.active && !SysState.cpuSamplingSeeded)
      DashboardState.togglePanel("fixture")
      opened.start()
    }
  }

  Timer {
    id: opened
    interval: 900
    onTriggered: {
      root.check("CPU has a reading", SysState.cpuSamplingSeeded && SysState.cpuPercent >= 0 && SysState.cpuPercent <= 100)
      root.check("memory has a reading", SysState.memFraction > 0 && SysState.memFraction < 1)
      root.check("uptime has a reading", SysState.uptimeSeconds > 0)
      DashboardState.togglePanel("fixture")
      root.check("closing drops the CPU baseline", SysState.lastStat === null)
      if (root.failures === 0) console.log("ok: system readings")
      Qt.quit()
    }
  }
}
