import QtQuick
import "updates/UpdatesLogic.js" as Logic

// Progress of a run: a row of ticks, short while packages wait and full height
// once they are in, with the names of the steps underneath.
Column {
  id: root
  spacing: Theme.gapS
  readonly property int step: Logic.stepNumber(UpdatesState.view, UpdatesState.run)

  // Whole pixels only: 258 ticks at 2.01 px each smear into grey blocks.
  Item {
    id: ticks
    width: parent.width
    height: Theme.fs(26)
    readonly property int count: Math.max(1, Math.min(UpdatesState.run.total || 1, Math.floor(width / 5)))
    readonly property int slot: Math.floor(width / count)

    Repeater {
      model: ticks.count

      Rectangle {
        required property int index
        readonly property string state: Logic.tick(index, ticks.count, UpdatesState.run)
        x: index * ticks.slot
        y: ticks.height - height
        width: Math.max(2, Math.floor(ticks.slot * 0.6))
        height: state === "done" || state === "working" ? ticks.height : Math.round(ticks.height * 0.45)
        color: state === "done" ? Theme.menuAccent
          : state === "working" ? Theme.menuInk
          : state === "downloaded" ? Theme.menuDim : Theme.overlay
      }
    }
  }

  Row {
    spacing: Theme.fs(14)
    Repeater {
      model: Logic.steps(UpdatesState.run)
      MenuText {
        required property var modelData
        required property int index
        text: modelData.label
        size: 11
        strong: index === root.step
        color: strong ? Theme.menuInk : Theme.menuDim
      }
    }
  }
}
