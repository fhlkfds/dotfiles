import QtQuick
import "dashboard/DashboardLogic.js" as Logic

// The city, its weather now, the next hours, and six days whose bars share one
// scale. "Change" swaps the forecast for a city search.
// `weather` is WeatherState, or a fake in the smoke.
MenuBox {
  id: root
  required property var weather
  readonly property var current: root.weather.current
  property bool searching: false

  implicitWidth: Theme.fs(370)

  Item {
    width: root.innerWidth
    implicitHeight: controls.implicitHeight

    MenuText {
      id: city
      objectName: "city"
      anchors.verticalCenter: parent.verticalCenter
      width: Math.min(implicitWidth, controls.x - saved.width - Theme.gapS * 2)
      elide: Text.ElideRight
      text: root.weather.locationName
      size: 13
      strong: true
    }
    MenuText {
      id: saved
      objectName: "city-saved"
      anchors.left: city.right
      anchors.leftMargin: Theme.gapS
      anchors.baseline: city.baseline
      text: root.weather.defaultError !== "" ? "Not saved" : root.weather.isDefault ? "Default" : ""
      color: root.weather.defaultError !== "" ? Theme.menuBad : Theme.menuDim
    }
    Row {
      id: controls
      anchors.right: parent.right
      spacing: Theme.gapS
      // A picked city lasts until the shell restarts, unless it is saved.
      MenuButton {
        objectName: "city-default"
        visible: !root.weather.isDefault && (root.weather.userChoice || root.searching)
        label: root.weather.savingDefault ? "Saving"
          : root.weather.defaultError !== "" ? "Try again" : "Set as default"
        size: "small"
        enabled: !root.weather.savingDefault
        onClicked: root.weather.saveDefault()
      }
      MenuButton {
        objectName: "city-change"
        label: root.searching ? "Cancel" : "Change"
        size: "small"
        onClicked: {
          root.searching = !root.searching
          if (root.searching) search.start()
        }
      }
    }
  }

  // The forecast keeps its room while the search covers it and while another
  // city loads, so the dashboard does not change size.
  Item {
    width: root.innerWidth
    implicitHeight: Math.max(forecast.implicitHeight, forecast.lastHeight, search.visible ? search.implicitHeight : 0)

    DashboardCitySearch {
      id: search
      visible: root.searching
      width: parent.width
      weather: root.weather
      onClosed: root.searching = false
    }

    Column {
      id: forecast
      property real lastHeight: 0
      onImplicitHeightChanged: if (root.weather.hasData) forecast.lastHeight = forecast.implicitHeight
      opacity: root.searching ? 0 : 1
      spacing: Theme.gapS

      MenuText {
        visible: !root.weather.hasData
        width: root.innerWidth
        wrapMode: Text.WordWrap
        text: root.weather.status === "error" ? "Weather could not be loaded" : "Loading the weather"
        color: Theme.menuDim
      }

      Item {
        visible: root.weather.hasData
        width: root.innerWidth
        implicitHeight: temperature.implicitHeight

        MenuText {
          id: icon
          anchors.verticalCenter: parent.verticalCenter
          font.family: Theme.glyphFamily
          text: root.current ? root.weather.codeGlyph(root.current.code, root.current.isDay) : ""
          size: 34
          color: Theme.menuWarn
        }
        MenuText {
          id: temperature
          objectName: "temperature"
          anchors.left: icon.right
          anchors.leftMargin: Theme.gapM
          text: Logic.degrees(root.current?.temp)
          size: 34
          strong: true
        }
        Column {
          anchors.left: temperature.right
          anchors.leftMargin: Theme.gapM
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          spacing: Theme.fs(2)

          Item {
            width: parent.width
            implicitHeight: sky.implicitHeight
            MenuText {
              id: sky
              anchors.right: feels.left
              anchors.left: parent.left
              anchors.rightMargin: Theme.gapS
              elide: Text.ElideRight
              text: root.current ? root.weather.codeLabel(root.current.code) : ""
              size: 13
              strong: true
            }
            MenuText {
              id: feels
              anchors.right: parent.right
              anchors.baseline: sky.baseline
              text: "Feels " + Logic.degrees(root.current?.feels)
              color: Theme.menuDim
            }
          }
          MenuText {
            width: parent.width
            elide: Text.ElideRight
            text: root.current
              ? Math.round(root.current.humidity) + "% humid · " + Math.round(root.current.wind) + " mph" : ""
            color: Theme.menuDim
          }
        }
      }

      Row {
        id: hours
        visible: root.weather.hasData
        topPadding: Theme.gapXS
        Repeater {
          model: Logic.hourSteps(root.weather.upcomingHours, 6)

          Column {
            id: hour
            required property var modelData
            width: root.innerWidth / 6
            spacing: Theme.gapXS

            MenuText {
              anchors.horizontalCenter: parent.horizontalCenter
              text: root.weather.fmtHour(hour.modelData.time)
              size: 11
              color: Theme.menuDim
            }
            MenuText {
              anchors.horizontalCenter: parent.horizontalCenter
              font.family: Theme.glyphFamily
              text: root.weather.codeGlyph(hour.modelData.code, root.weather.isDayAt(hour.modelData.time))
              size: 18
            }
            MenuText {
              anchors.horizontalCenter: parent.horizontalCenter
              text: Logic.degrees(hour.modelData.temp)
              strong: true
            }
          }
        }
      }

      Rectangle {
        visible: root.weather.hasData
        width: root.innerWidth
        height: 1
        color: Theme.overlay
      }

      Column {
        visible: root.weather.hasData
        spacing: Theme.fs(5)

        Repeater {
          model: Logic.dayRanges(root.weather.upcomingDays, 6)

          Item {
            id: day
            required property var modelData
            width: root.innerWidth
            height: Theme.fs(22)

            MenuText {
              anchors.verticalCenter: parent.verticalCenter
              text: root.weather.fmtDay(day.modelData.date)
            }
            MenuText {
              x: Theme.fs(56)
              anchors.verticalCenter: parent.verticalCenter
              font.family: Theme.glyphFamily
              text: root.weather.codeGlyph(day.modelData.code, true)
              size: 16
            }
            MenuText {
              anchors.right: track.left
              anchors.rightMargin: Theme.gapS
              anchors.verticalCenter: parent.verticalCenter
              text: Logic.degrees(day.modelData.low)
              color: Theme.menuDim
            }
            Rectangle {
              id: track
              x: Theme.fs(126)
              width: parent.width - x - Theme.fs(44)
              height: Theme.fs(4)
              radius: height / 2
              anchors.verticalCenter: parent.verticalCenter
              color: Theme.overlay
              Rectangle {
                x: parent.width * day.modelData.start
                width: Math.max(height, parent.width * (day.modelData.end - day.modelData.start))
                height: parent.height
                radius: height / 2
                color: Theme.menuWarn
              }
            }
            MenuText {
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              text: Logic.degrees(day.modelData.high)
              strong: true
            }
          }
        }
      }
    }
  }
}
