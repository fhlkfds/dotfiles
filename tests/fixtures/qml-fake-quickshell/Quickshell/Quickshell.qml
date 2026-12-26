pragma Singleton
import QtQml

// Stand-in for the Quickshell singleton: only what KeybindsState reads.
QtObject {
  function env(name) { return "/fake-home" }
}
