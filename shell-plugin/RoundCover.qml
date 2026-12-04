import QtQuick
import QtQuick.Effects

// A cover image cut to a circle, with a note glyph while there is none.
Item {
  id: rc

  property string path: ""
  property int decodeSize: 256
  property color tint: "#f5c451"

  Rectangle {
    anchors.fill: parent
    radius: width / 2
    color: "#1a1b23"
    border.width: 1
    border.color: Qt.rgba(1, 1, 1, 0.10)
    visible: img.status !== Image.Ready
    Text {
      textFormat: Text.PlainText
      anchors.centerIn: parent
      text: "󰝚"
      color: rc.tint
      opacity: 0.75
      font.pixelSize: Math.round(parent.width * 0.42)
    }
  }

  Image {
    id: img
    anchors.fill: parent
    source: rc.path ? "file://" + rc.path : ""
    sourceSize.width: rc.decodeSize
    sourceSize.height: rc.decodeSize
    fillMode: Image.PreserveAspectCrop
    asynchronous: true
    smooth: true
    mipmap: true
    visible: false
  }

  Rectangle {
    id: mask
    anchors.fill: parent
    radius: width / 2
    antialiasing: true
    visible: false
    layer.enabled: true
    layer.smooth: true
  }

  MultiEffect {
    anchors.fill: parent
    source: img
    maskEnabled: true
    maskSource: mask
    maskThresholdMin: 0.5
    maskSpreadAtMin: 1.0
    visible: img.status === Image.Ready
  }
}
