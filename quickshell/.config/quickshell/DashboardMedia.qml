import QtQuick

// What is playing, with the three buttons used most. The media panel has the
// rest. `media` is MediaState, or a fake in the smoke.
MenuBox {
  id: root
  required property var media

  Row {
    width: root.innerWidth
    spacing: Theme.gapM

    Rectangle {
      id: cover
      width: Theme.fs(56)
      height: width
      radius: Theme.radiusRow
      color: Theme.background
      border.width: 1
      border.color: Theme.overlay

      MenuText {
        anchors.centerIn: parent
        visible: art.status !== Image.Ready
        font.family: Theme.glyphFamily
        text: "󰝚"
        size: 22
        color: Theme.menuDim
      }
      Image {
        id: art
        anchors.fill: parent
        anchors.margins: 1
        source: root.media.hasTrack ? root.media.trackArtUrl : ""
        sourceSize: Qt.size(Math.ceil(width * 2), Math.ceil(height * 2))
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
      }
    }

    Column {
      width: parent.width - cover.width - parent.spacing
      anchors.verticalCenter: parent.verticalCenter
      spacing: Theme.fs(2)

      MenuText {
        width: parent.width
        text: root.media.hasTrack ? root.media.trackTitle : "Nothing playing"
        size: 14
        strong: true
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
      }
      MenuText {
        width: parent.width
        text: root.media.hasTrack ? root.media.trackArtist : "Play something and it shows here"
        color: Theme.menuDim
        wrapMode: Text.Wrap
        maximumLineCount: root.media.hasTrack ? 1 : 2
        elide: Text.ElideRight
      }
    }
  }

  Row {
    visible: root.media.hasTrack
    spacing: Theme.gapS
    MenuButton {
      objectName: "previous"
      size: "small"; label: root.media.glyphPrevious
      enabled: root.media.canPrevious
      onClicked: root.media.previous()
    }
    MenuButton {
      objectName: "play"
      size: "small"; label: root.media.playGlyph
      onClicked: root.media.togglePlaying()
    }
    MenuButton {
      objectName: "next"
      size: "small"; label: root.media.glyphNext
      enabled: root.media.canNext
      onClicked: root.media.next()
    }
  }
}
