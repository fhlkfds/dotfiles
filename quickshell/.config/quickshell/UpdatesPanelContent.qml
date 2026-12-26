pragma ComponentBehavior: Bound
import QtQuick
import "updates/UpdatesLogic.js" as Logic

// The whole update in one place that never changes size: choose what to
// update, type the password, follow the packages, read the result. It is drawn
// from UpdatesState alone, so it can be closed and opened at any moment.
Item {
  id: root
  property bool shown: true
  property bool showLog: false
  readonly property string view: UpdatesState.view
  readonly property var run: UpdatesState.run
  signal closeRequested()

  onViewChanged: root.showLog = false
  onShownChanged: if (!root.shown) password.text = ""

  function submitPassword() {
    if (password.text === "")
      return
    UpdatesState.password(password.text)
    password.text = ""
  }

  Binding {
    target: UpdatesState
    property: "logWanted"
    value: root.shown && root.showLog
  }

  Column {
    id: head
    width: parent.width
    spacing: Theme.gapM

    MenuHeading {
      width: parent.width
      size: 20
      title: UpdatesState.title
      note: UpdatesState.subtitle
      tint: ({ ok: Theme.menuGood, cancel: Theme.menuWarn, fail: Theme.menuBad })[root.view]
        || Theme.menuInk
    }

    // --- choose ---
    Row {
      visible: root.view === "choose"
      spacing: Theme.gapS
      enabled: UpdatesState.queuedScope === "" && !UpdatesState.updating

      MenuButton {
        kind: "main"
        size: "large"
        label: "Both"
        visible: UpdatesState.repoCount > 0 && UpdatesState.aurCount > 0
        onClicked: UpdatesState.start("both")
      }
      MenuButton {
        kind: UpdatesState.aurCount > 0 ? "plain" : "main"
        size: "large"
        label: "Only pacman"
        visible: UpdatesState.repoCount > 0
        onClicked: UpdatesState.start("repo")
      }
      MenuButton {
        kind: UpdatesState.repoCount > 0 ? "plain" : "main"
        size: "large"
        label: "Only AUR"
        visible: UpdatesState.aurCount > 0
        onClicked: UpdatesState.start("aur")
      }
    }

    MenuText {
      visible: UpdatesState.queuedScope !== ""
      text: "A check is running. The update starts when it has finished."
      color: Theme.menuDim
    }

    // --- password ---
    Column {
      visible: root.view === "auth"
      width: parent.width
      spacing: Theme.gapS

      MenuText {
        readonly property string problem: root.run.auth ? root.run.auth.error || "" : ""
        width: parent.width
        wrapMode: Text.WordWrap
        text: problem || "Nothing has changed yet."
        strong: problem !== ""
        color: problem !== "" ? Theme.menuBad : Theme.menuInk
      }

      Row {
        spacing: Theme.gapS
        MenuField {
          id: password
          width: Theme.fs(260)
          secret: true
          hint: "Your password"
          focus: root.view === "auth"
          onAccepted: root.submitPassword()
        }
        MenuButton {
          kind: "main"
          label: "Continue"
          onClicked: root.submitPassword()
        }
      }
    }

    // --- result ---
    Column {
      visible: UpdatesState.ended
      width: parent.width
      spacing: Theme.fs(8)

      MenuText {
        width: parent.width
        wrapMode: Text.WordWrap
        text: UpdatesState.ended ? Logic.summary(root.run) : ""
      }

      MenuText {
        visible: text !== ""
        width: parent.width
        wrapMode: Text.WordWrap
        maximumLineCount: 9
        elide: Text.ElideRight
        text: (root.run.errors || []).join("\n")
        size: 11
        color: Theme.menuDim
      }

      Row {
        spacing: Theme.gapS
        MenuButton {
          kind: "main"
          label: "Close"
          onClicked: root.closeRequested()
        }
        MenuButton {
          visible: root.view !== "ok"
          label: "Try again"
          onClicked: UpdatesState.start(root.run.scope || "both")
        }
        MenuButton {
          label: root.showLog ? "Show packages" : "Show log"
          onClicked: root.showLog = !root.showLog
        }
      }
    }

    // --- progress ---
    UpdatesTicks {
      visible: root.view === "run"
      width: parent.width
    }

    MenuButton {
      visible: UpdatesState.running
      kind: "danger"
      label: Logic.stopLabel(root.run)
      enabled: !root.run.cancelling
      onClicked: UpdatesState.cancel()
    }
  }

  UpdatesList {
    visible: !root.showLog
    y: head.height + Theme.fs(14)
    width: parent.width
    height: parent.height - y
  }

  MenuText {
    visible: root.showLog
    y: head.height + Theme.fs(14)
    width: parent.width
    height: parent.height - y
    clip: true
    size: 11
    wrapMode: Text.WrapAnywhere
    verticalAlignment: Text.AlignBottom
    text: UpdatesState.log
  }
}
