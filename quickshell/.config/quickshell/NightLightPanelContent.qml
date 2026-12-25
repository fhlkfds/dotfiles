pragma ComponentBehavior: Bound

import QtQuick

// The Night light menu: the switch, when it turns itself on and off, and the
// place sunset is worked out for. night-light-schedule.py decides everything;
// this shows its status and passes on what you change.
FocusScope {
  id: root

  readonly property string mode: NightLightState.mode
  readonly property bool fixed: root.mode === "fixed"
  readonly property var today: NightLightState.today
  readonly property bool polar: root.today.kind === "polar-day" || root.today.kind === "polar-night"
  readonly property var place: NightLightState.location
  property bool editing: false

  function reset() { root.editing = false }

  function editPlace() {
    latitude.text = root.place ? String(root.place.latitude) : ""
    longitude.text = root.place ? String(root.place.longitude) : ""
    root.editing = true
    latitude.forceActiveFocus()
  }

  function savePlace() {
    NightLightState.saveLocation(latitude.text, longitude.text)
  }

  // Save and Detect both end in a new location, which closes the boxes.
  onPlaceChanged: root.editing = false

  implicitWidth: Theme.fs(430)
  implicitHeight: column.implicitHeight

  // One switch time with buttons that move it. `coarse` adds whole hours.
  component TimeRow: Item {
    id: time
    property string title: ""
    property string note: ""
    property string value: ""
    property int fine: 5
    property bool coarse: false
    signal moved(int minutes)

    width: parent.width
    implicitHeight: Math.max(labels.implicitHeight, steps.implicitHeight)

    Column {
      id: labels
      anchors.verticalCenter: parent.verticalCenter
      anchors.left: parent.left
      anchors.right: steps.left
      anchors.rightMargin: Theme.gapS
      MenuText { text: time.title; size: 13; strong: true }
      MenuText {
        visible: text !== ""
        width: parent.width
        wrapMode: Text.WordWrap
        text: time.note
        color: Theme.menuDim
      }
    }

    Row {
      id: steps
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      spacing: Theme.fs(5)
      MenuButton { visible: time.coarse; label: "−1h"; size: "small"; onClicked: time.moved(-60) }
      MenuButton { label: "−" + time.fine + "m"; size: "small"; onClicked: time.moved(-time.fine) }
      MenuText {
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(implicitWidth, Theme.fs(92))
        horizontalAlignment: Text.AlignHCenter
        text: time.value
        size: 20
        strong: true
      }
      MenuButton { label: "+" + time.fine + "m"; size: "small"; onClicked: time.moved(time.fine) }
      MenuButton { visible: time.coarse; label: "+1h"; size: "small"; onClicked: time.moved(60) }
    }
  }

  Column {
    id: column
    width: parent.width
    spacing: Theme.gapM

    MenuHeading {
      width: parent.width
      title: "Night light"
      note: {
        const now = NightLightState.light ? "On now" : "Off now"
        const next = NightLightState.next
        if (root.mode === "off" || !next) return now
        return now + " · Turns " + (next.light ? "on" : "off") + " at " + NightLightState.formatIso(next.at)
      }
      MenuSwitch {
        objectName: "light-switch"
        on: NightLightState.light
        onToggled: NightLightState.toggleLight()
      }
    }

    MenuText {
      objectName: "problem"
      visible: NightLightState.lastError !== ""
      width: parent.width
      wrapMode: Text.WordWrap
      text: NightLightState.lastError
      color: Theme.menuWarn
    }

    MenuBox {
      id: schedule
      width: parent.width

      MenuText { text: "Schedule"; strong: true; size: 13 }

      Row {
        Repeater {
          model: [
            { mode: "off", label: "No schedule" },
            { mode: "fixed", label: "Set times" },
            { mode: "sunset", label: "Follow the sun" }
          ]
          Rectangle {
            id: choice
            required property var modelData
            readonly property bool chosen: root.mode === choice.modelData.mode
            objectName: "schedule-" + choice.modelData.mode
            width: schedule.innerWidth / 3
            height: Theme.fs(30)
            color: choice.chosen ? Theme.accent : Theme.surfaceAlt
            MenuText {
              anchors.centerIn: parent
              text: choice.modelData.label
              strong: choice.chosen
              color: choice.chosen ? Theme.accentInk : Theme.menuInk
            }
            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: if (!choice.chosen) NightLightState.setMode(choice.modelData.mode)
            }
          }
        }
      }

      TimeRow {
        visible: root.mode !== "off" && !(root.polar && !root.fixed)
        title: "Turn on"
        coarse: root.fixed
        fine: root.fixed ? 5 : NightLightState.offsetStep
        note: root.fixed ? "" : NightLightState.describeOffset(NightLightState.sunsetOffset, "sunset")
        value: root.fixed ? NightLightState.formatClock(NightLightState.onTime)
          : NightLightState.offsetTime(root.today.sunset, NightLightState.sunsetOffset)
        onMoved: minutes => root.fixed ? NightLightState.shiftClock("on", minutes)
                                       : NightLightState.shiftOffset("sunset", minutes)
      }

      TimeRow {
        visible: root.mode !== "off" && !(root.polar && !root.fixed)
        title: "Turn off"
        coarse: root.fixed
        fine: root.fixed ? 5 : NightLightState.offsetStep
        note: root.fixed ? "" : NightLightState.describeOffset(NightLightState.sunriseOffset, "sunrise")
        value: root.fixed ? NightLightState.formatClock(NightLightState.offTime)
          : NightLightState.offsetTime(root.today.sunrise, NightLightState.sunriseOffset)
        onMoved: minutes => root.fixed ? NightLightState.shiftClock("off", minutes)
                                       : NightLightState.shiftOffset("sunrise", minutes)
      }

      MenuText {
        objectName: "schedule-note"
        width: parent.width
        wrapMode: Text.WordWrap
        color: Theme.menuDim
        text: {
          if (root.mode === "off") return "The light only changes when you switch it."
          if (root.fixed) return "Same times every day."
          if (root.today.kind === "polar-day") return "The sun does not set here today, so the light stays off."
          if (root.today.kind === "polar-night") return "The sun does not rise here today, so the light stays on."
          return "Sunset " + NightLightState.formatIso(root.today.sunset)
            + ", sunrise " + NightLightState.formatIso(root.today.sunrise)
            + ". Worked out again every day for your location."
        }
      }
    }

    MenuBox {
      width: parent.width

      MenuHeading {
        width: parent.width
        size: 13
        title: root.place ? (root.place.place || "Location") : "No location set"
        note: {
          if (!root.place) return "Needed to follow the sun."
          const at = root.place.latitude.toFixed(2) + ", " + root.place.longitude.toFixed(2)
          return root.place.source === "saved" ? at : at + " (default, not detected)"
        }
        MenuButton {
          visible: !root.editing
          label: NightLightState.detecting ? "Detecting…" : "Detect"
          size: "small"
          enabled: !NightLightState.detecting
          onClicked: NightLightState.detectLocation()
        }
        MenuButton { visible: !root.editing; label: "Edit"; size: "small"; onClicked: root.editPlace() }
      }

      Row {
        visible: root.editing
        spacing: Theme.fs(5)
        MenuField {
          id: latitude
          width: Theme.fs(110)
          hint: "Latitude"
          onAccepted: root.savePlace()
          KeyNavigation.tab: longitude
        }
        MenuField {
          id: longitude
          width: Theme.fs(110)
          hint: "Longitude"
          onAccepted: root.savePlace()
          KeyNavigation.tab: latitude
        }
        MenuButton { label: "Save"; kind: "main"; onClicked: root.savePlace() }
        MenuButton { label: "Back"; onClicked: { root.editing = false; root.forceActiveFocus() } }
      }

      MenuText {
        width: parent.width
        wrapMode: Text.WordWrap
        text: "Detect looks up a rough location from your IP address (ipinfo.io), once. The weather uses the same place."
        color: Theme.menuDim
      }
    }
  }
}
