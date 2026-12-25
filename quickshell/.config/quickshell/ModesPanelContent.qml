pragma ComponentBehavior: Bound

import QtQuick

// The Desktop modes menu: a switch and lengths of time for each mode.
FocusScope {
  id: root
  signal dismissed()
  signal scheduleRequested()

  // The mode whose "Other" box is open, and the mode whose typed length is
  // being applied. The box closes only when that very command succeeds.
  property string customMode: ""
  property string customPending: ""

  readonly property string problem: {
    if (ModesState.actionError !== "") return ModesState.actionError
    if (ModesState.lastError !== "") return ModesState.lastError
    return ModesState.daemonRunning ? ""
      : "Expiry daemon is not running; untimed controls still work."
  }

  function reset() {
    root.customMode = ""
    root.customPending = ""
    ModesState.actionError = ""
  }

  implicitWidth: Theme.fs(480)
  implicitHeight: column.implicitHeight

  Connections {
    target: ModesState
    function onActionFinished(ok) {
      const submitted = root.customPending
      root.customPending = ""
      if (ok && submitted !== "" && root.customMode === submitted) {
        root.customMode = ""
        root.forceActiveFocus()
      }
    }
  }

  Column {
    id: column
    width: parent.width
    spacing: Theme.gapS

    MenuHeading {
      width: parent.width
      title: "Modes"
      note: "On until you switch it off, or for a set time."
      MenuButton { label: "Night schedule"; onClicked: root.scheduleRequested() }
    }

    MenuText {
      objectName: "problem"
      visible: root.problem !== ""
      width: parent.width
      wrapMode: Text.WordWrap
      text: root.problem
      color: Theme.menuWarn
    }

    Repeater {
      model: ["night-light", "do-not-disturb", "stay-awake", "screensaver-auto"]
      MenuBox {
        id: row
        required property string modelData
        readonly property var status: ModesState.mode(row.modelData)
        readonly property var meta: ModesState.metadata[row.modelData]
        readonly property bool available: row.status.available !== false
        readonly property bool on: row.status.observed === true
        readonly property bool timed: row.modelData !== "screensaver-auto"
        readonly property bool customOpen: root.customMode === row.modelData

        objectName: "mode-" + row.modelData
        width: column.width

        Item {
          width: parent.width
          height: Math.max(words.implicitHeight, toggle.implicitHeight)

          Text {
            id: glyph
            anchors.verticalCenter: parent.verticalCenter
            width: Theme.fs(20)
            horizontalAlignment: Text.AlignHCenter
            text: row.meta.glyph
            color: row.on ? Theme.menuAccent : Theme.menuDim
            font.family: Theme.glyphFamily
            font.pixelSize: Theme.fs(20)
          }

          Column {
            id: words
            anchors.left: glyph.right
            anchors.leftMargin: Theme.gapM
            anchors.right: toggle.left
            anchors.rightMargin: Theme.gapM
            anchors.verticalCenter: parent.verticalCenter
            spacing: Theme.fs(2)
            MenuText { text: row.meta.label; size: 14; strong: true }
            MenuText {
              width: parent.width
              wrapMode: Text.WordWrap
              text: row.status.error
                || (row.status.expires_at ? "Until " + ModesState.clockTime(row.status.expires_at)
                                          : row.meta.detail)
              color: row.status.error ? Theme.menuWarn : Theme.menuDim
            }
          }

          MenuSwitch {
            id: toggle
            objectName: "switch-" + row.modelData
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            enabled: row.available
            on: row.on
            onToggled: ModesState.toggle(row.modelData)
          }
        }

        Row {
          visible: row.timed
          enabled: row.available
          x: glyph.width + Theme.gapM
          spacing: Theme.fs(5)

          Repeater {
            model: row.customOpen ? [] : ModesState.durationPresets
            MenuButton {
              required property string modelData
              label: modelData
              size: "small"
              onClicked: ModesState.timed(row.modelData, modelData)
            }
          }
          MenuButton {
            visible: !row.customOpen
            label: "Other"
            size: "small"
            onClicked: {
              root.customMode = row.modelData
              custom.text = ""
              custom.forceActiveFocus()
            }
          }
          MenuField {
            id: custom
            visible: row.customOpen
            enabled: root.customPending === ""
            width: Theme.fs(170)
            height: Theme.fs(26)
            hint: "45m, 2h, 1h30m"
            validator: RegularExpressionValidator { regularExpression: /[0-9hmsHMS ]{0,12}/ }
            onTextChanged: ModesState.actionError = ""
            onAccepted: row.applyCustom()
            Keys.onEscapePressed: {
              root.customMode = ""
              root.forceActiveFocus()
            }
          }
          MenuButton {
            visible: row.customOpen
            enabled: root.customPending === "" && custom.text.trim() !== ""
            label: "Set"
            kind: "main"
            size: "small"
            onClicked: row.applyCustom()
          }
        }

        function applyCustom() {
          const length = custom.text.trim()
          if (length === "" || root.customPending !== "") return
          if (ModesState.timed(row.modelData, length)) root.customPending = row.modelData
        }
      }
    }

    MenuButton {
      label: "Start screensaver now"
      onClicked: {
        root.dismissed()
        ModesState.screensaver()
      }
    }
  }
}
