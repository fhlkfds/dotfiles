//@ pragma UseQApplication
//@ pragma Env QSG_RHI_DISABLE_DISK_CACHE = 1
// UseQApplication: tray menus (SystemTrayWidget) are platform menus, which
// Quickshell can only open when it runs as a QApplication.
// Env: Qt otherwise saves its drawing cache every time a menu closes and waits
// for the disk, which freezes the whole shell when the disk is busy.
// Pragmas must come first in the file.
import Quickshell
import Quickshell.Hyprland
import QtQuick
import "notifications" as Notifications

Scope {
  // Instantiate battery monitoring even when no bar battery widget is present.
  readonly property var batteryState: BatteryState
  // Likewise for Bluetooth device low-battery alerts.
  readonly property var bluetoothState: BluetoothState
  readonly property var osdState: OsdState
  // Restores a running timer and ticks it even when no bar pill is on screen.
  readonly property var timerState: TimerState
  // The dictation pill: the singleton owns the caption daemon's socket.
  readonly property var voiceCaptionState: VoiceCaptionState

  // Wallpaper transitions. Declared first: its Bottom-layer windows must be
  // created before the desktop widgets so the widgets stack above it.
  WallpaperFx {}
  Bar {}
  // Desktop widgets hide under a visible scratchpad (DesktopCover.js), which
  // Hyprland reports only in the monitor IPC object. Refresh it on the event.
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      if (event.name === "activespecial") Hyprland.refreshMonitors()
    }
  }
  Variants {
    model: Quickshell.screens

    DesktopClock {
      required property var modelData
      output: modelData
    }
  }
  // Notes pinned to the desktop.
  Variants {
    model: Quickshell.screens

    NotesPinned {
      required property var modelData
      output: modelData
    }
  }
  // Spotify-only now-playing card on every monitor's desktop, hidden while
  // Spotify is closed or has nothing loaded.
  Variants {
    model: Quickshell.screens

    DesktopNowPlaying {
      required property var modelData
      output: modelData
    }
  }
  // Volume and brightness pill. OsdState only shows it on the focused screen.
  Variants {
    model: Quickshell.screens

    OsdPopup {
      required property var modelData
      output: modelData
    }
  }
  // The dictation pill, above the OSD slot. Shown only on the focused screen.
  Variants {
    model: Quickshell.screens

    VoiceCaptionPopup {
      required property var modelData
      output: modelData
    }
  }
  Notifications.NotificationRoot {}
  VideoDownloadRoot {}
  // Screen-centred Wi-Fi QR share window: one instance per monitor, only the
  // one whose ownerScreen matches NetworkState.overlayScreen is visible.
  Variants {
    model: Quickshell.screens

    WifiQrOverlay {
      required property var modelData
      screen: modelData
      ownerScreen: modelData.name
    }
  }
  // The clipboard QR share window, same shape: one instance per monitor, only
  // the one whose ownerScreen matches ClipboardQrState.overlayScreen visible.
  Variants {
    model: Quickshell.screens

    ClipboardQrOverlay {
      required property var modelData
      screen: modelData
      ownerScreen: modelData.name
    }
  }
}
