import QtQuick

// Everything in the clock dashboard at once: time and calendar, weather, and
// media over system readings. It is built once with the bar and stays alive,
// so opening it only maps a window.
//
// The state objects are properties so the smoke can pass fakes.
Flickable {
  id: root
  property bool shown: false
  property var clock: ClockState
  property var weather: WeatherState
  property var media: MediaState
  property var system: SysState
  signal dismissed()

  implicitWidth: boxes.implicitWidth
  implicitHeight: boxes.implicitHeight
  contentWidth: boxes.implicitWidth
  contentHeight: boxes.implicitHeight
  boundsBehavior: Flickable.StopAtBounds
  clip: contentWidth > width || contentHeight > height
  focus: true

  Keys.onEscapePressed: root.dismissed()
  onShownChanged: {
    if (root.shown) clockBox.showToday()
    else weatherBox.searching = false
  }

  Row {
    id: boxes
    spacing: Theme.gapM
    readonly property real tallest: Math.max(clockBox.implicitHeight, weatherBox.implicitHeight,
      mediaBox.implicitHeight + Theme.gapM + systemBox.implicitHeight)

    DashboardClock {
      id: clockBox
      height: boxes.tallest
      // Holds still while closed: a hidden window has no reason to follow
      // every second.
      Binding on now {
        when: root.shown
        value: root.clock.zonedDate()
        restoreMode: Binding.RestoreNone
      }
    }

    DashboardWeather {
      id: weatherBox
      height: boxes.tallest
      weather: root.weather
      // The keys go back to the dashboard, so Escape closes it.
      onSearchingChanged: if (!weatherBox.searching) root.forceActiveFocus()
    }

    Column {
      spacing: Theme.gapM
      DashboardMedia {
        id: mediaBox
        width: Theme.fs(270)
        media: root.media
      }
      DashboardSystem {
        id: systemBox
        width: Theme.fs(270)
        height: boxes.tallest - mediaBox.height - Theme.gapM
        system: root.system
      }
    }
  }
}
