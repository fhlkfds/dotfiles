import QtQuick

FocusScope {
  id: root

  // A row may leave its section or change position during an edit. Keep the
  // address and draft here and always resolve the device against fresh state.
  property string address: ""
  readonly property var device: address ? BluetoothState.devices.find(d => d.address === address) : null
  readonly property bool busy: !device || !BluetoothState.available || BluetoothState.isPending(address)
  property bool confirming: false
  property bool edited: false
  readonly property alias draft: field.text
  implicitHeight: address ? details.implicitHeight : list.implicitHeight
  focus: true

  function manage(target) {
    address = target
    if (device) {
      edited = false
      field.text = device.name
      field.forceActiveFocus()
      field.selectAll()
    }
  }

  function back() {
    if (confirming)
      confirming = false
    else if (address)
      address = ""
    else
      BluetoothState.panelVisible = false
  }

  onAddressChanged: {
    confirming = false
    if (!address)
      root.forceActiveFocus()
  }
  Connections {
    target: BluetoothState
    function onRenameFinished(target, success) {
      if (root.address !== target)
        return
      if (success)
        root.address = ""
      else
        field.forceActiveFocus()
    }
    function onAdapterChanged() { root.address = "" }
    function onDevicesChanged() {
      if (!BluetoothState.available || !root.address)
        return
      const current = BluetoothState.devices.find(d => d.address === root.address)
      if (!current)
        root.address = ""
      else if (!root.edited && field.text !== current.name) {
        field.text = current.name
        field.selectAll()
      }
    }
  }
  Keys.onEscapePressed: back()

  component Section: Column {
    required property string title
    required property var devices
    width: parent.width
    visible: devices.count > 0
    spacing: Theme.gapXS
    MenuText {
      text: parent.title
      strong: true
      color: Theme.menuDim
    }
    Repeater {
      model: parent.devices
      delegate: BluetoothDeviceRow {
        width: parent.width
        onManage: target => root.manage(target)
      }
    }
  }

  Flickable {
    anchors.fill: parent
    visible: !root.address
    clip: true
    contentWidth: width
    contentHeight: list.implicitHeight
    boundsBehavior: Flickable.StopAtBounds
    interactive: contentHeight > height

    Column {
      id: list
      width: parent.width
      spacing: Theme.gapM

      MenuHeading {
        width: parent.width
        title: "Bluetooth"
        note: !BluetoothState.available ? "No Bluetooth adapter found"
            : BluetoothState.adapterBusy ? "Switching…"
            : !BluetoothState.powered ? "Bluetooth is off" : ""
        MenuSwitch {
          enabled: BluetoothState.available && !BluetoothState.adapterBusy
          on: BluetoothState.powered
          onToggled: BluetoothState.setPower(!BluetoothState.powered)
        }
      }
      MenuText {
        width: parent.width
        visible: text !== ""
        text: BluetoothState.errorAddress === "" ? BluetoothState.lastError : ""
        color: Theme.menuBad
        wrapMode: Text.Wrap
      }
      Column {
        width: parent.width
        visible: BluetoothState.powered
        spacing: Theme.gapM
        Section { title: "Connected"; devices: BluetoothState.connected }
        Section { title: "Paired"; devices: BluetoothState.paired }
        MenuText {
          visible: !BluetoothState.connected.count && !BluetoothState.paired.count
          text: "No paired devices"
          color: Theme.menuDim
        }
        MenuButton {
          width: parent.width
          label: !BluetoothState.discoveryExpanded ? "Scan for devices"
               : BluetoothState.scanActive ? "Stop scanning" : "Scan again"
          onClicked: {
            if (!BluetoothState.discoveryExpanded)
              BluetoothState.setDiscoveryExpanded(true)
            else if (BluetoothState.scanActive)
              BluetoothState.setDiscoveryExpanded(false)
            else
              BluetoothState.startScan()
          }
        }
        Column {
          width: parent.width
          visible: BluetoothState.discoveryExpanded
          Section { title: "Nearby"; devices: BluetoothState.discovered }
          MenuText {
            visible: !BluetoothState.discovered.count
            text: BluetoothState.scanActive ? "Looking for devices…" : "No nearby devices found"
            color: Theme.menuDim
          }
        }
      }
    }
  }

  Column {
    id: details
    width: parent.width
    visible: root.address !== ""
    spacing: Theme.gapM

    MenuButton {
      size: "small"
      label: "‹  Bluetooth"
      onClicked: root.address = ""
    }
    MenuHeading {
      width: parent.width
      title: root.device?.name ?? "Device unavailable"
      note: root.address
      size: 16
    }
    Column {
      width: parent.width
      spacing: Theme.gapS
      visible: !root.confirming
      MenuText { text: "Name on this computer"; strong: true }
      Row {
        width: parent.width
        spacing: Theme.gapS
        MenuField {
          id: field
          objectName: "aliasField"
          width: parent.width - save.width - Theme.gapS
          enabled: !root.busy
          maximumLength: 248
          hint: "Device name"
          onEdited: root.edited = true
          onAccepted: if (save.enabled) save.clicked()
        }
        MenuButton {
          id: save
          label: "Save"
          kind: "main"
          enabled: root.edited && !root.busy && field.text.trim() !== "" && field.text.trim() !== root.device?.name
          onClicked: BluetoothState.renameDevice(root.device, field.text.trim())
        }
      }
      MenuButton {
        label: "Restore original name"
        size: "small"
        enabled: !root.busy
        onClicked: BluetoothState.renameDevice(root.device, "")
      }
    }
    MenuText {
      width: parent.width
      visible: text !== ""
      text: !BluetoothState.available || BluetoothState.errorAddress === root.address ? BluetoothState.lastError : ""
      color: Theme.menuBad
      wrapMode: Text.Wrap
    }
    MenuHeading {
      width: parent.width
      visible: !root.confirming
      title: "Trusted device"
      size: 13
      MenuSwitch {
        enabled: !root.busy
        on: root.device?.trusted ?? false
        onToggled: BluetoothState.toggleTrust(root.device)
      }
    }
    MenuText {
      width: parent.width
      visible: root.confirming
      wrapMode: Text.Wrap
      text: "Forget this device? You’ll need to pair it again."
    }
    Row {
      spacing: Theme.gapS
      MenuButton {
        visible: root.confirming
        label: "Cancel"
        onClicked: root.confirming = false
      }
      MenuButton {
        label: root.confirming ? "Forget" : "Forget device…"
        enabled: !root.busy
        kind: "danger"
        onClicked: {
          if (root.confirming) {
            BluetoothState.forgetDevice(root.device)
            root.address = ""
          } else {
            root.confirming = true
          }
        }
      }
    }
  }
}
