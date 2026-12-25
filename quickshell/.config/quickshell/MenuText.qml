import QtQuick

// Text inside a bar menu. Digits all have the same width, so a number that
// counts up does not push its neighbours around.
Text {
  property int size: 12
  property bool strong: false

  textFormat: Text.PlainText
  renderType: Text.NativeRendering
  color: Theme.menuInk
  font.family: Theme.uiFamily
  font.pixelSize: Theme.fs(size)
  font.weight: strong ? 600 : 400
  font.features: ({ "tnum": 1 })
}
