import QtQuick

// Find another city for the weather card. Nothing is looked up until two
// letters are typed; the matches come from WeatherState, biggest city first.
Column {
  id: root
  required property var weather
  readonly property string typed: field.text.trim()
  signal closed()

  function start() {
    field.text = ""
    field.forceActiveFocus()
  }

  function pick(city) {
    if (root.weather.canPickCity(field.text) && root.weather.selectCity(city)) root.closed()
  }

  spacing: Theme.gapS
  onVisibleChanged: if (!root.visible) field.text = ""

  MenuField {
    id: field
    objectName: "city-field"
    width: root.width
    maximumLength: 128
    hint: "City name"
    onTextChanged: {
      root.weather.updateCityQuery(field.text)
      pause.restart()
    }
    onAccepted: root.pick(root.weather.cityResults[0])
    Keys.onEscapePressed: root.closed()
  }

  Timer {
    id: pause
    interval: 250
    onTriggered: root.weather.searchCities(field.text)
  }

  MenuText {
    visible: root.weather.cityResults.length === 0
    width: root.width
    wrapMode: Text.WordWrap
    text: root.typed.length < 2 ? "Type at least two letters"
      : root.weather.citySearchStatus === "error" ? "The search failed. Change the name to try again."
      : root.weather.citySearchStatus === "ok" ? "No city starts with that"
      : "Searching"
    color: Theme.menuDim
  }

  Column {
    width: root.width

    Repeater {
      model: root.weather.cityResults

      Rectangle {
        id: city
        required property var modelData
        required property int index
        objectName: "city-" + city.index
        width: root.width
        height: Theme.fs(27)
        radius: Theme.fs(7)
        color: mouse.containsMouse ? Theme.overlay : "transparent"

        MenuText {
          anchors.left: parent.left
          anchors.leftMargin: Theme.fs(10)
          anchors.right: region.left
          anchors.rightMargin: Theme.gapS
          anchors.verticalCenter: parent.verticalCenter
          elide: Text.ElideRight
          text: city.modelData.name
          size: 13
          strong: true
        }
        MenuText {
          id: region
          anchors.right: parent.right
          anchors.rightMargin: Theme.fs(10)
          anchors.verticalCenter: parent.verticalCenter
          width: Math.min(implicitWidth, parent.width * 0.55)
          elide: Text.ElideRight
          text: city.modelData.detail
          color: Theme.menuDim
        }
        MouseArea {
          id: mouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.pick(city.modelData)
        }
      }
    }
  }
}
