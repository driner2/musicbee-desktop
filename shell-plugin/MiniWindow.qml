import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.Commons

// Bottom left of the desktop, with no panel behind it: the playing cover
// spinning like a record (click it to play/pause), and on gold rays to its
// right the 3 previous songs (above, dimmer) and the 3 next songs (below),
// each with cover, name and artist (click one to play it). Under the record,
// the playing song. Super+Alt+M turns the desktop mode off.
PanelWindow {
  id: win

  property var desk: null

  readonly property color gold: desk ? desk.gold : "gold"
  readonly property color ink: "#f4f4f7"
  readonly property color dim: "#b4b7c4"
  function tone(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  // ------------------------------------------------- moving through the song
  // Like a turntable: scroll on the record (5 s a notch, up = forward) or grab
  // it and turn it (clockwise = forward, one turn = 30 s).
  readonly property real msPerTurn: 30000
  readonly property real msPerNotch: 5000
  property real scrubTurn: 0       // extra turn of the record from scrubbing
  property real seekTarget: -1     // where we're seeking to (ms), -1 = not seeking
  readonly property bool seeking: seekTarget >= 0

  function fmt(ms) {
    var t = Math.max(0, Math.floor(ms / 1000))
    var sec = t % 60
    return Math.floor(t / 60) + ":" + (sec < 10 ? "0" : "") + sec
  }
  function scrub(deltaMs, turnDeg) {
    if (!desk || desk.total <= 0) return
    var base = win.seeking ? win.seekTarget : desk.pos
    win.seekTarget = Math.max(0, Math.min(desk.total - 500, base + deltaMs))
    win.scrubTurn = (win.scrubTurn + turnDeg) % 360
    if (!seekSend.running) seekSend.start()   // at most ~8 seeks a second
    seekHold.restart()
  }
  // Scrolling over the song list moves it through the queue, one song a notch
  // (down = later songs). It stays scrolled while the pointer is on the
  // list and goes back to the playing song once the pointer leaves it.
  property real wheelRest: 0
  property int hoveredRows: 0
  readonly property bool listHovered: listArea.containsMouse || hoveredRows > 0
  // a short wait, so moving between rows (or across a gap) doesn't count
  onListHoveredChanged: {
    if (listHovered) { browseBack.stop(); typeAhead.forceActiveFocus() }
    else browseBack.restart()
  }
  Timer {
    id: browseBack
    interval: 500
    onTriggered: if (!win.listHovered && desk && desk.browsing) desk.send("browse 0")
  }
  function scrollSongs(wheel) {
    win.wheelRest += wheel.angleDelta.y || -wheel.angleDelta.x
    var n = win.wheelRest > 0 ? Math.floor(win.wheelRest / 120) : Math.ceil(win.wheelRest / 120)
    if (n === 0) return
    win.wheelRest -= n * 120
    desk.send("browse " + (-n))
  }

  Timer { id: seekSend; interval: 120; onTriggered: if (win.seeking) desk.seek(win.seekTarget) }
  // the time stays on the record a moment after the last move
  Timer { id: seekHold; interval: 1200; onTriggered: if (!discArea.dragging) win.seekTarget = -1 }

  // record and song column geometry
  readonly property real discSize: 200
  // a quarter of the record's width hangs off the left edge of the screen
  readonly property real cx: discSize / 4
  readonly property real cy: 130
  readonly property real fanRadius: 190
  readonly property real rowGap: 42
  readonly property real labelWidth: 160

  // Mapped just after the centre widget, so it stacks above it where they meet.
  // set per screen by Desktop.qml
  property bool on: false
  visible: !!desk && on
  color: "transparent"
  WlrLayershell.namespace: "mikhail-musicbee-mini"
  WlrLayershell.layer: WlrLayer.Bottom
  // The keyboard comes here only while the pointer is on the song list, so a
  // typed letter can find an artist (see typeAhead below)
  WlrLayershell.keyboardFocus: win.listHovered && win.visible ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Normal
  anchors { left: true; bottom: true }
  margins { left: 0; bottom: 16 }
  implicitWidth: content.width
  implicitHeight: content.height
  mask: Region { item: win.yielding ? nothing : content }

  // ------------------------------------- stepping aside for quick settings
  // The quick-settings widget (mikhail.bluetooth-desktop) opens its card on
  // the same left edge and the same layer, and this window can end up above
  // it: then it hides the bottom of the card and takes the pointer, which
  // closes the card. While an open card reaches down to here, this fades out
  // and lets the pointer through. That widget writes where its card is.
  property var quickCard: null
  FileView {
    path: Quickshell.env("XDG_RUNTIME_DIR") + "/mikhail-quick-settings-card.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: {
      try { win.quickCard = JSON.parse(text())[win.screen ? win.screen.name : ""] || null }
      catch (e) { win.quickCard = null }
    }
    onLoadFailed: win.quickCard = null
  }
  readonly property bool yielding: !!win.quickCard
    && win.quickCard.left < content.width
    && win.quickCard.bottomGap < win.margins.bottom + content.height
  Item { id: nothing; width: 0; height: 0 }

  component Glyph: Text {
    textFormat: Text.PlainText
    font.family: Style.font.family
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
  }

  // Type a letter while pointing at the list: it scrolls to the first song
  // by an artist starting with it (r -> R.E.M.); the same letter again goes
  // on to the next such artist. Esc goes back to the playing song.
  Item {
    id: typeAhead
    focus: true
    Keys.onPressed: function(event) {
      if (!desk || !win.listHovered) return
      if (event.key === Qt.Key_Escape) { desk.send("browse 0"); event.accepted = true; return }
      if (event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) return
      var ch = String(event.text || "")
      if (ch.length === 1 && /[0-9A-Za-z\u00C0-\u024F\u0400-\u04FF]/.test(ch)) {
        desk.send("find " + ch.toLowerCase())
        event.accepted = true
      }
    }
  }
  Item {
    id: content
    width: win.cx + win.fanRadius + 20 + win.labelWidth + 12
    height: win.cy + win.discSize / 2 + 70
    opacity: win.yielding ? 0 : 1
    Behavior on opacity { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }

    // a soft shadow under everything keeps it readable on any wallpaper
    layer.enabled: true
    layer.effect: MultiEffect {
      shadowEnabled: true
      shadowColor: "black"
      shadowOpacity: 0.85
      shadowBlur: 0.6
      shadowHorizontalOffset: 0
      shadowVerticalOffset: 2
      blurMax: 24
    }

    // ------------------------------------------------- previous + next songs
    // Scrolling anywhere over the list (between rows too) moves it.
    MouseArea {
      id: listArea
      hoverEnabled: true
      x: win.cx + win.discSize / 2 + 8
      width: content.width - x
      height: content.height
      acceptedButtons: Qt.NoButton
      onWheel: function(wheel) { win.scrollSongs(wheel) }
    }

    // rows top to bottom: normally previous 3, 2, 1, then next 1, 2, 3; plus
    // 3 hidden ones above and below that slide in when the list moves
    Repeater {
      model: 12

      delegate: Item {
        id: slot
        required property int index
        readonly property var song: desk && index < desk.rows.length ? desk.rows[index] : null
        readonly property bool isNext: !!song && !song.before
        // where the row is drawn: 0..5 are the visible places, sliding between
        readonly property real place: index - 3 + (desk ? desk.slide : 0)
        // rows fade out past the top and bottom place
        readonly property real fade: Math.max(0, Math.min(1, 1 - Math.max(-place, place - 5)))
        // the two rows nearest the record are a little bigger
        readonly property real size: 30 + 4 * Math.max(0, Math.min(1, 1.5 - Math.abs(place - 2.5)))
        // each song's ring has its own cover's colour; its ray fades into it
        readonly property color tint: song && /^#[0-9a-fA-F]{6}$/.test(String(song.accent || "")) ? song.accent : win.gold
        // a gentle arc: rows further from the middle sit a little to the left
        readonly property real dy: (place - 2.5) * win.rowGap
        readonly property real dx: Math.sqrt(Math.max(0, win.fanRadius * win.fanRadius - dy * dy))
        readonly property real centerX: win.cx + dx
        readonly property real centerY: win.cy + dy
        readonly property bool isHovered: hover.containsMouse
        readonly property real restOpacity: isNext ? 1.0 : 0.62
        // hover animations (fixed times, so they run with animations off):
        // hot fades 0 -> 1, pop overshoots a little for a bouncy grow
        property real hot: isHovered ? 1 : 0
        property real pop: isHovered ? 1 : 0
        Behavior on hot { NumberAnimation { duration: 260; easing.type: Easing.OutCubic } }
        Behavior on pop { NumberAnimation { duration: 380; easing.type: Easing.OutBack; easing.overshoot: 2.2 } }
        readonly property real rayFrom: win.discSize / 2 + 12
        readonly property real rayLength: win.fanRadius - size / 2 - 5 - rayFrom
        anchors.fill: parent
        visible: !!song && fade > 0
        opacity: fade
        // on pointing at a song a ring ripples out of its cover (not while
        // the list slides under the pointer)
        onIsHoveredChanged: {
          win.hoveredRows = Math.max(0, win.hoveredRows + (isHovered ? 1 : -1))
          if (isHovered && desk && Math.abs(desk.slide) < 0.05) arrive.restart()
          // the cover spins while pointed at, and turns back upright after
          if (isHovered) {
            spinBack.stop()
            spin.from = spinner.rotation % 360
            spin.to = spin.from + 360
            spin.restart()
          } else {
            spin.stop()
            spinner.rotation = spinner.rotation % 360
            spinBack.restart()
          }
        }
        NumberAnimation { id: spin; target: spinner; property: "rotation"; duration: 5000; loops: Animation.Infinite }
        RotationAnimation { id: spinBack; target: spinner; property: "rotation"; to: 0; duration: 450; direction: RotationAnimation.Shortest; easing.type: Easing.OutCubic }

        ParallelAnimation {
          id: arrive
          NumberAnimation { target: ripple; property: "scale"; from: 1; to: 2.1; duration: 620; easing.type: Easing.OutCubic }
          NumberAnimation { target: ripple; property: "opacity"; from: 0.9; to: 0; duration: 620; easing.type: Easing.OutQuad }
        }

        // the ray from the record to this song
        Item {
          x: win.cx
          y: win.cy
          rotation: Math.atan2(slot.dy, slot.dx) * 180 / Math.PI
          Rectangle {
            x: slot.rayFrom
            height: 2 + slot.hot * 1.5
            y: -height / 2
            width: slot.rayLength
            radius: height / 2
            opacity: slot.restOpacity + (1 - slot.restOpacity) * slot.hot
            gradient: Gradient {
              orientation: Gradient.Horizontal
              GradientStop { position: 0.0; color: win.tone(win.gold, 0.95) }
              GradientStop { position: 1.0; color: win.tone(slot.tint, 0.55 + 0.45 * slot.hot) }
            }
          }
        }

        // the ripple ring behind the cover
        Rectangle {
          id: ripple
          width: slot.size + 4
          height: width
          radius: width / 2
          x: slot.centerX - width / 2
          y: slot.centerY - height / 2
          color: "transparent"
          border.width: 2
          border.color: slot.tint
          opacity: 0
        }

        Item {
          id: coverBox
          width: slot.size
          height: slot.size
          x: slot.centerX - width / 2
          y: slot.centerY - height / 2
          opacity: slot.restOpacity + (1 - slot.restOpacity) * slot.hot
          scale: 1 + 0.24 * slot.pop - (hover.pressed ? 0.08 : 0)

          // a soft glow of the cover's colour
          Rectangle {
            anchors.centerIn: parent
            width: parent.width + 14
            height: width
            radius: width / 2
            color: win.tone(slot.tint, 0.28 * slot.hot)
          }
          // the cover turns slowly, like a little record, while pointed at
          Item {
            id: spinner
            anchors.fill: parent
            RoundCover {
              anchors.fill: parent
              path: slot.song ? String(slot.song.cover || "") : ""
              decodeSize: 128
            }
          }
          Rectangle {
            anchors.fill: parent
            anchors.margins: -2
            radius: width / 2
            color: "transparent"
            border.width: 1.5 + 0.8 * slot.hot
            border.color: win.tone(slot.tint, 0.85 + 0.15 * slot.hot)
          }
        }

        // name and artist beside the cover; they slide out a little
        Column {
          x: slot.centerX + slot.size / 2 + 10 + 7 * slot.hot
          anchors.verticalCenter: coverBox.verticalCenter
          width: win.labelWidth
          spacing: 0
          opacity: slot.restOpacity + (1 - slot.restOpacity) * slot.hot

          Text {
            width: parent.width
            textFormat: Text.PlainText
            elide: Text.ElideRight
            text: slot.song ? String(slot.song.title || "") : ""
            color: Qt.tint(win.ink, win.tone(slot.tint, slot.hot))
            font.family: Style.font.family
            font.pixelSize: 13
            font.bold: true
          }
          Text {
            width: parent.width
            textFormat: Text.PlainText
            elide: Text.ElideRight
            text: slot.song ? String(slot.song.artist || "") : ""
            color: Qt.tint(win.dim, win.tone(win.ink, 0.6 * slot.hot))
            font.family: Style.font.family
            font.pixelSize: 11
          }
        }

        // the cover and its text are one click target
        MouseArea {
          id: hover
          x: coverBox.x - 4
          y: coverBox.y - 4
          width: slot.size + 8 + 10 + 7 + win.labelWidth
          height: slot.size + 8
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: if (slot.song) desk.send("play " + Math.floor(Number(slot.song.position) || 0))
          onWheel: function(wheel) { win.scrollSongs(wheel) }
        }
      }
    }

    // ------------------------------------------------------------ the record
    // progress around the record
    Canvas {
      id: progress
      readonly property real frac: desk && desk.total > 0 ? Math.max(0, Math.min(1, (win.seeking ? win.seekTarget : desk.pos) / desk.total)) : 0
      x: win.cx - width / 2
      y: win.cy - height / 2
      width: win.discSize + 16
      height: width
      readonly property color tint: win.gold
      onFracChanged: requestPaint()
      onTintChanged: requestPaint()
      onPaint: {
        var ctx = getContext("2d")
        ctx.reset()
        var r = width / 2 - 2
        ctx.lineWidth = 3
        ctx.lineCap = "round"
        ctx.strokeStyle = "rgba(255,255,255,0.18)"
        ctx.beginPath()
        ctx.arc(width / 2, height / 2, r, 0, 2 * Math.PI)
        ctx.stroke()
        if (frac > 0) {
          ctx.strokeStyle = String(tint)
          ctx.beginPath()
          ctx.arc(width / 2, height / 2, r, -Math.PI / 2, -Math.PI / 2 + frac * 2 * Math.PI)
          ctx.stroke()
        }
      }
    }

    // the playing cover, spinning while a song plays. A constant spin, so it
    // runs even with animations turned off.
    Item {
      id: disc
      x: win.cx - width / 2
      y: win.cy - height / 2
      width: win.discSize
      height: width

      NumberAnimation on rotation {
        from: 0
        to: 360
        duration: 6000
        loops: Animation.Infinite
        running: true
        paused: !(desk && desk.playing)
      }

      Item {
        id: spinner
        anchors.fill: parent
        rotation: win.scrubTurn

        RoundCover {
          anchors.fill: parent
          path: desk ? desk.cover : ""
          decodeSize: 400
        }
        // grooves
        Repeater {
          model: 3
          delegate: Rectangle {
            required property int index
            anchors.centerIn: parent
            width: disc.width * (0.86 - index * 0.16)
            height: width
            radius: width / 2
            color: "transparent"
            border.width: 1
            border.color: Qt.rgba(0, 0, 0, 0.22)
          }
        }
        // centre hole
        Rectangle {
          anchors.centerIn: parent
          width: 22
          height: 22
          radius: 11
          color: "#0b0c11"
          border.width: 2
          border.color: win.gold
        }
      }
    }

    // play/pause hint over the record while the pointer is on it
    Rectangle {
      x: disc.x
      y: disc.y
      width: disc.width
      height: disc.height
      radius: width / 2
      color: Qt.rgba(0, 0, 0, 0.45)
      opacity: discArea.containsMouse || win.seeking ? 1 : 0
      scale: discArea.pressed && !discArea.dragging ? 0.97 : 1
      Behavior on opacity { NumberAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }
      Glyph {
        anchors.centerIn: parent
        visible: !win.seeking
        text: desk && desk.playing ? "󰏤" : "󰐊"
        color: win.gold
        font.pixelSize: 54
      }
      // while seeking: where you are, and the song's length
      Column {
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: win.discSize / 8   // clear of the screen edge
        visible: win.seeking
        spacing: 0
        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          text: win.fmt(win.seekTarget)
          color: win.gold
          font.family: Style.font.family
          font.pixelSize: 30
          font.bold: true
        }
        Text {
          anchors.horizontalCenter: parent.horizontalCenter
          text: desk ? "/ " + win.fmt(desk.total) : ""
          color: win.dim
          font.family: Style.font.family
          font.pixelSize: 13
        }
      }
    }

    MouseArea {
      id: discArea
      x: disc.x
      y: disc.y
      width: disc.width
      height: disc.height
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      // only the round record, not the square around it
      containmentMask: QtObject {
        function contains(point: point): bool {
          var dx = point.x - discArea.width / 2, dy = point.y - discArea.height / 2
          return dx * dx + dy * dy <= (discArea.width / 2) * (discArea.width / 2)
        }
      }
      // click: play/pause. Drag round the centre: scrub. Wheel: step.
      property bool dragging: false
      property real lastAngle: 0
      property real travel: 0
      function angleAt(m) { return Math.atan2(m.y - height / 2, m.x - width / 2) * 180 / Math.PI }
      onPressed: function(mouse) {
        dragging = false
        travel = 0
        lastAngle = angleAt(mouse)
      }
      onPositionChanged: function(mouse) {
        if (!pressed) return
        var a = angleAt(mouse)
        var d = a - lastAngle
        if (d > 180) d -= 360
        if (d < -180) d += 360
        lastAngle = a
        travel += Math.abs(d)
        if (!dragging && travel > 8) dragging = true
        if (dragging) win.scrub(d / 360 * win.msPerTurn, d)
      }
      onReleased: {
        if (dragging) {
          dragging = false
          seekSend.stop()
          desk.seek(win.seekTarget)
          seekHold.restart()
        } else if (containsMouse) {
          desk.send("playpause")
        }
      }
      onCanceled: dragging = false
      onWheel: function(wheel) {
        var notches = (wheel.angleDelta.y || -wheel.angleDelta.x) / 120
        if (notches !== 0) win.scrub(notches * win.msPerNotch, notches * 60)
      }
    }

    // ------------------------------------------------------ the playing song
    Column {
      x: 18
      y: win.cy + win.discSize / 2 + 14
      width: win.cx + win.fanRadius - 18
      spacing: 1

      Text {
        width: parent.width
        textFormat: Text.PlainText
        elide: Text.ElideRight
        text: desk ? desk.title : ""
        color: win.ink
        font.family: Style.font.family
        font.pixelSize: 18
        font.bold: true
      }
      Text {
        width: parent.width
        textFormat: Text.PlainText
        elide: Text.ElideRight
        text: desk ? desk.artist : ""
        color: win.dim
        font.family: Style.font.family
        font.pixelSize: 13
      }
    }
  }
}
