import Quickshell
import Quickshell.Hyprland

// The notification keys from keybindings.lua's shell() helper. Hyprland sends
// each press to the resident shell, so a key calls the same service function
// the `notifications` IPC handler calls, with no helper process to start. The
// IPC targets and notificationctl stay for scripts, lmenu and fixtures.
Scope {
  id: root
  property var service: NotificationService

  GlobalShortcut {
    name: "notification-dismiss-one"
    description: "dismiss newest notification"
    onPressed: root.service.dismissOne()
  }
  GlobalShortcut {
    name: "notification-dismiss-all"
    description: "dismiss all notifications"
    onPressed: root.service.dismissAll()
  }
  GlobalShortcut {
    name: "notification-invoke-latest"
    description: "invoke newest notification"
    onPressed: root.service.invokeLatest()
  }
  GlobalShortcut {
    name: "notification-history"
    description: "notification history"
    onPressed: root.service.showHistory()
  }
}
