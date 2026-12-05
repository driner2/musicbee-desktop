import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import qs.Commons

// Centre of the desktop: the playing cover as a circle, ringed by gold rays
// whose length follows the music (cava levels, mirrored left/right, bass at
// the top). Drawn under the windows; click-through except the cover, where
// the wheel turns MusicBee's volume (a ring and the percentage show while it
// changes), and a click turns the music frame round the screen on/off.
PanelWindow {
  id: win

  property var desk: null

  readonly property real coverSize: 250
  readonly property int rayCount: 240
  readonly property real rayStart: coverSize / 2 + 12
  readonly property real rayMax: 118
  readonly property real rayRest: 5
  readonly property var levels: desk ? desk.levels : []
  readonly property real bass: {
    var l = win.levels, n = Math.min(4, l.length), s = 0
    for (var i = 0; i < n; i++) s += l[i]
    return n ? s / n : 0
  }

  // set per screen by Desktop.qml
  property bool on: false
  visible: !!desk && on
  color: "transparent"
  WlrLayershell.namespace: "mikhail-musicbee-center"
  WlrLayershell.layer: WlrLayer.Bottom
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  // Centred left to right, and a little above the middle so it clears the
  // record widget in the bottom left corner.
  anchors.top: true
  margins.top: Math.max(0, Math.round((screen ? screen.height : 800) / 2 - 35 - implicitHeight / 2))
  implicitWidth: 2 * (rayStart + rayMax + 24)
  implicitHeight: implicitWidth
  mask: Region { item: coverBox }

  // wheel: 2 % a notch, scrolling down turns it up (touchpads add up to a
  // notch first)
  property real wheelRest: 0
  property bool volumeShown: false
  Timer { id: volumeHide; interval: 1200; onTriggered: win.volumeShown = false }
  function wheelVolume(wheel) {
    if (!desk || desk.volume < 0) return
    win.wheelRest += wheel.angleDelta.y || -wheel.angleDelta.x
    var n = win.wheelRest > 0 ? Math.floor(win.wheelRest / 120) : Math.ceil(win.wheelRest / 120)
    win.wheelRest -= n * 120
    win.volumeShown = true
    volumeHide.restart()
    if (n !== 0) desk.changeVolume(-n * 2)
  }

  Item {
    id: stage
    anchors.fill: parent

    // soft gold halo behind the cover
    Rectangle {
      anchors.centerIn: parent
      width: win.coverSize + 20
      height: width
      radius: width / 2
      color: "transparent"
      border.width: 6
      border.color: desk ? desk.tone(desk.gold, 0.35 + win.bass * 0.4) : "transparent"
      layer.enabled: true
      layer.effect: MultiEffect {
        blurEnabled: true
        blur: 1.0
        blurMax: 48
      }
    }

    // rays
    Item {
      id: rays
      anchors.fill: parent

      // the ring of rays turns while a song plays (a constant spin, so it
      // runs even with animations turned off)
      NumberAnimation on rotation {
        from: 0
        to: 360
        duration: 20000
        loops: Animation.Infinite
        running: true
        paused: !(win.desk && win.desk.playing)
      }
      layer.enabled: true
      layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: desk ? desk.gold : "gold"
        shadowBlur: 0.7
        shadowHorizontalOffset: 0
        shadowVerticalOffset: 0
        shadowOpacity: 0.9
        blurMax: 24
      }

      Repeater {
        model: win.rayCount

        delegate: Item {
          id: ray
          required property int index
          // Mirror: ray i and (count-1-i) share a band; band 0 (bass) at the top.
          readonly property int band: index < win.rayCount / 2 ? index : win.rayCount - 1 - index
          readonly property real level: band < win.levels.length ? win.levels[band] : 0

          x: rays.width / 2
          y: rays.height / 2
          width: 0
          height: 0
          rotation: (index + 0.5) * 360 / win.rayCount

          Rectangle {
            x: -1
            width: 2
            radius: 1
            height: win.rayRest + ray.level * win.rayMax
            y: -win.rayStart - height
            Behavior on height { NumberAnimation { duration: Style.duration(80); easing.type: Easing.OutCubic } }
            gradient: Gradient {
              GradientStop { position: 0.0; color: desk ? desk.tone(desk.goldLight, 0.35) : "transparent" }
              GradientStop { position: 1.0; color: desk ? desk.goldLight : "gold" }
            }
          }
        }
      }
    }

    // cover + rim, breathing a little with the bass
    Item {
      id: coverBox
      anchors.centerIn: parent
      width: win.coverSize
      height: win.coverSize
      scale: 1 + win.bass * 0.035
      Behavior on scale { NumberAnimation { duration: Style.duration(90); easing.type: Easing.OutCubic } }

      RoundCover {
        anchors.fill: parent
        path: desk ? desk.cover : ""
        decodeSize: 512
      }
      Rectangle {
        anchors.fill: parent
        anchors.margins: -3
        radius: width / 2
        color: "transparent"
        border.width: 3
        border.color: desk ? desk.gold : "gold"
      }

      MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton
        cursorShape: Qt.PointingHandCursor
        onClicked: if (desk) desk.setFrame(!desk.frame)
        onWheel: function(wheel) { win.wheelVolume(wheel) }
      }

      // volume, while the wheel turns it
      Item {
        id: volumeView
        anchors.fill: parent
        opacity: win.volumeShown ? 1 : 0
        visible: opacity > 0
        Behavior on opacity { NumberAnimation { duration: 180; easing.type: Easing.OutCubic } }
        readonly property real level: desk && desk.volume >= 0 ? desk.volume / 100 : 0
        property real arc: level
        Behavior on arc { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }

        Rectangle {
          anchors.fill: parent
          radius: width / 2
          color: Qt.rgba(0, 0, 0, 0.5)
        }

        Shape {
          anchors.fill: parent
          anchors.margins: -10
          preferredRendererType: Shape.CurveRenderer
          ShapePath {
            fillColor: "transparent"
            strokeColor: Qt.rgba(1, 1, 1, 0.18)
            strokeWidth: 6
            capStyle: ShapePath.RoundCap
            PathAngleArc {
              centerX: volumeView.width / 2 + 10
              centerY: volumeView.height / 2 + 10
              radiusX: volumeView.width / 2 + 4
              radiusY: radiusX
              startAngle: 0
              sweepAngle: 360
            }
          }
          ShapePath {
            fillColor: "transparent"
            strokeColor: desk ? desk.goldLight : "gold"
            strokeWidth: 6
            capStyle: ShapePath.RoundCap
            PathAngleArc {
              centerX: volumeView.width / 2 + 10
              centerY: volumeView.height / 2 + 10
              radiusX: volumeView.width / 2 + 4
              radiusY: radiusX
              startAngle: -90
              sweepAngle: 360 * volumeView.arc
            }
          }
        }

        Column {
          anchors.centerIn: parent
          spacing: 0
          Text {
            anchors.horizontalCenter: parent.horizontalCenter
            text: (desk && desk.volume >= 0 ? desk.volume : 0) + "%"
            color: "white"
            font.family: Style.font.family
            font.pixelSize: 54
            font.bold: true
          }
        }
      }
    }
  }
}
