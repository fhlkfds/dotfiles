pragma Singleton
import QtQuick
QtObject {
  function env(n) { return n === "USER" ? "user" : "/home/fake" }
}
