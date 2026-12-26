import QtQuick
import Quickshell

// Headless render of the bar's island chrome. Bar.qml itself cannot be loaded
// in a fixture -- its IpcHandlers would collide with the running daemon's --
// so this mounts the same modules inside the same BarIsland capsules over a
// stand-in wallpaper, which is what the real bar draws them on.
FloatingWindow {
  id: window
  implicitWidth: 900
  implicitHeight: Theme.barHeight
  color: "#6a4a7a"

  BarIsland {
    id: leftIsland
    anchors.left: parent.left
    anchors.leftMargin: Theme.barSideMargin
    anchors.verticalCenter: parent.verticalCenter

    // No Hyprland in the fixture, so stand in a few occupied workspaces for
    // the badges the island is sized around.
    WorkspacesModule {
      workspaceList: [1, 2, 11].map(id => ({ id: id, toplevels: { values: [{}] } }))
      focusedWorkspaceId: 1
    }
  }

  Row {
    anchors.right: parent.right
    anchors.rightMargin: Theme.barSideMargin
    anchors.verticalCenter: parent.verticalCenter
    spacing: Theme.barIslandGap

    BarIsland {
      id: trayIsland
      anchors.verticalCenter: parent.verticalCenter

      AppLauncher {}
      WindowsVmIcon {}
    }

    BarIsland {
      id: controlsIsland
      anchors.verticalCenter: parent.verticalCenter

      ModeIndicators { screenName: "fixture" }
      NightIcon { screenName: "fixture" }
      BluetoothIcon { screenName: "fixture" }
      NetworkIcon { screenName: "fixture" }
      AudioIcon { screenName: "fixture" }
      BatteryIcon {}
      BarButton {
        id: powerButton
        glyph: String.fromCodePoint(0xf0425)
      }
    }
  }

  // The pinned apps come from a file, so their island starts empty and has to
  // grow into place once they load.
  property bool trayStartedEmpty: false
  property int waited: 0
  Component.onCompleted: trayStartedEmpty = trayIsland.width === 0

  Timer {
    interval: 50
    repeat: true
    running: true
    onTriggered: {
      window.waited++
      if (trayIsland.width === 0 && window.waited < 40) return
      stop()
      window.runChecks()
    }
  }

  function runChecks() {
    let failures = 0
    let checks = 0
    function check(label, ok) {
      checks++
      if (!ok) { failures++; console.log("FAIL: " + label) }
    }

    check("island is a stadium, not a slab",
          leftIsland.radius === leftIsland.height / 2)
    check("island height matches the theme metric",
          leftIsland.height === Theme.barIslandHeight)
    check("island is sized to its modules",
          leftIsland.width > Theme.barIslandPadding * 2)
    check("an island with no modules yet takes no room", window.trayStartedEmpty)
    check("tray island is sized to its modules once they load",
          trayIsland.width > Theme.barIslandPadding * 2)
    check("controls island is sized to its modules",
          controlsIsland.width > Theme.barIslandPadding * 2)
    // The top row of the screen must click, so modules fill the bar's height
    // and not just the capsule's.
    check("a module is as tall as the bar",
          powerButton.height === Theme.barHeight)
    check("reserved strip clears the island on both sides",
          Theme.barHeight === Theme.barIslandHeight + Theme.barGap * 2)

    // A rotated 1920x1080 output gives a 1080px bar, which has no room for
    // every word.
    check("a wide bar shows every word", !Theme.barTight(1920))
    check("a rotated monitor's 1080px bar drops words", Theme.barTight(1080))

    console.log("assertions: " + checks)
    if (failures === 0) console.log("omakub bar smoke: ok")
    else console.log("omakub bar smoke: " + failures + " failed")
  }
}
