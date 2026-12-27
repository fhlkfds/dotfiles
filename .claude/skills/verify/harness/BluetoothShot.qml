import QtQuick
import QtTest
import Quickshell

// Click the real bar icon and popup. Only the Bluetooth service is a fixture.
Scope {
  id: shot
  readonly property string second: "AA:BB:CC:DD:77:88"
  readonly property string first: "11:22:33:44:55:66"
  property var panel
  property var scene
  property int failures: 0
  FloatingWindow {
    implicitWidth: 240
    implicitHeight: 48
    visible: true
    BluetoothIcon { id: icon; screenName: "shot"; anchors.centerIn: parent }
  }
  TestEvent { id: input }
  Timer { id: timer; property var callback; onTriggered: callback() }
  function after(ms, callback) {
    timer.interval = ms
    timer.callback = callback
    timer.restart()
  }
  function check(text, ok) {
    console.log((ok ? "ok   " : "FAIL ") + text)
    if (!ok) ++failures
  }
  function find(item, test) {
    if (test(item)) return item
    for (const child of item.children || []) {
      const found = find(child, test)
      if (found) return found
    }
    return null
  }
  function click(item, button) {
    input.mouseClick(item, item.width / 2, item.height / 2, button || Qt.LeftButton, Qt.NoModifier, -1)
  }
  function grab(name, next) {
    after(200, () => scene.grabToImage(image => {
      check("saved " + name, image.saveToFile(Quickshell.env("VERIFY_SHOT_DIR") + "/" + name + ".png"))
      next()
    }))
  }
  function mouseName(address) { return BluetoothState.devices.find(d => d.address === address)?.name }
  function openPanel() {
    for (const child of icon.content)
      if (child.ownerScreen === "shot") panel = child
    check("popup starts closed", panel && !panel.visible)
    const start = Date.now()
    click(icon)
    after(100, () => {
      check("click opens popup with both mice", panel.visible && BluetoothState.connected.count === 2)
      scene = find(panel.contentItem, item => item.objectName === "bluetoothPanel")
      grab("devices", openDevice)
    })
    console.log("text click dispatch " + (Date.now() - start) + " ms")
  }
  function openDevice() {
    const row = find(scene, item => item.address === second && item.manage !== undefined)
    click(row, Qt.RightButton)
    after(100, () => {
      const field = find(scene, item => item.objectName === "aliasField")
      check("right-click focuses the name", field.visible && field.activeFocus)
      for (const key of [Qt.Key_D, Qt.Key_E, Qt.Key_S, Qt.Key_K])
        input.keyClick(key, Qt.NoModifier, -1)
      check("typing replaces selected name", field.text === "desk")
      grab("rename", () => input.keyClick(Qt.Key_Return, Qt.NoModifier, -1))
    })
  }
  // Wait for the backend readback. Process startup can vary under load.
  property string expected: ""
  property var continuation
  Connections {
    target: BluetoothState
    function onRenameFinished(address, success) {
      if (!success && address === shot.second && !shot.expected)
        shot.after(100, () => {
          const field = shot.find(shot.scene, item => item.objectName === "aliasField")
          shot.check("failed rename keeps draft and focus for retry",
                     field.visible && field.activeFocus && field.text === "desk" &&
                     BluetoothState.lastError === "Could not save name")
          shot.save()
        })
    }
    function onDevicesChanged() {
      if (shot.expected && shot.mouseName(shot.second) === shot.expected) {
        shot.expected = ""
        shot.after(100, shot.continuation)
      }
    }
  }
  function save() {
    expected = "desk"
    continuation = () => {
      check("Enter renamed only the second mouse", mouseName(second) === "desk" && mouseName(first) === "MX Master 3S")
      grab("renamed", restore)
    }
    input.keyClick(Qt.Key_Return, Qt.NoModifier, -1)
  }
  function restore() {
    click(find(scene, item => item.objectName === "more-" + second))
    after(120, () => {
      const button = find(scene, item => item.label === "Restore original name")
      check("more button opens settings after reorder", button.visible)
      expected = "MX Master 3S"
      continuation = () => {
        check("restore keeps two mice", BluetoothState.connected.count === 2 &&
              mouseName(second) === "MX Master 3S" && mouseName(first) === "MX Master 3S")
        input.keyClick(Qt.Key_Escape, Qt.NoModifier, -1)
        after(100, () => {
          check("Escape closes popup", !panel.visible)
          if (!failures) console.log("ok: bluetooth shots")
          Qt.quit()
        })
      }
      click(button)
    })
  }
  Component.onCompleted: after(500, openPanel)
  Timer { running: true; interval: 10000; onTriggered: { console.log("FAIL shot timed out"); Qt.quit() } }
}
