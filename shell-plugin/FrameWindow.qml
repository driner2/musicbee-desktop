import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Qt5Compat.GraphicalEffects as GE
import Quickshell
import Quickshell.Wayland

// Screen frame: a liquid wave along each of the four edges of the screen,
// swelling inwards with the music (cava levels, bass in the middle of each
// edge, treble towards the corners). Coloured with the playing cover's
// palette, flowing round the screen: top c0→c1, right c1→c2, bottom c2→c3,
// left c3→c0. Above the windows but click-through.
// Turned on and off by clicking the cover in the centre widget.
PanelWindow {
  id: win

  property var desk: null
  property bool on: false

  visible: !!desk && on
  color: "transparent"
  WlrLayershell.namespace: "mikhail-musicbee-frame"
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  exclusionMode: ExclusionMode.Ignore
  anchors { top: true; bottom: true; left: true; right: true }
  mask: Region {}

  readonly property var levels: desk ? desk.levels : []
  readonly property int across: 96          // wave points on the top and bottom edges
  readonly property int down: 60            // wave points on the left and right edges
  readonly property real rest: 2
  readonly property real maxLen: Math.max(40, Math.min(width, height) * 0.09)
  // the bass (the lowest bands), swelling the whole wave on every beat
  readonly property real bass: {
    var l = win.levels, n = Math.min(6, l.length), t = 0
    for (var i = 0; i < n; i++) t += l[i]
    return n ? t / n : 0
  }
  readonly property real bassSwell: win.bass * win.maxLen * 1.3
  // the same colour as the rays and the record round the cover (the cover's
  // main colour); it fades along with them on a song change
  readonly property var cols: desk ? [desk.gold, desk.gold, desk.gold, desk.gold] : ["gold", "gold", "gold", "gold"]

  function mix(a, b, t) {
    return Qt.rgba(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t, 1)
  }
  // smoothed level profile along an edge (count points, bass in the middle)
  function profile(count) {
    var raw = [], out = []
    for (var i = 0; i < count; i++) raw.push(win.levelAt(i / (count - 1)))
    for (var j = 0; j < count; j++) {
      var s = 0, w = 0
      for (var d = -3; d <= 3; d++) {
        var k = j + d
        if (k < 0 || k >= count) continue
        var c = 4 - Math.abs(d)
        s += raw[k] * c
        w += c
      }
      out.push(s / w)
    }
    return out
  }
  // level for a spot along an edge (t 0..1): bass in the middle
  function levelAt(t) {
    var n = win.levels.length
    if (!n) return 0
    var f = Math.abs(t - 0.5) * 2 * (n - 1) * 0.7
    var a = Math.floor(f), b = Math.min(n - 1, a + 1)
    return win.levels[a] * (1 - (f - a)) + win.levels[b] * (f - a)
  }

  // wave shapes and their echoes (peaks that sink slowly), per edge length
  property var waveAcross: []
  property var waveDown: []
  property var echoAcross: []
  property var echoDown: []
  function decay(now, old) {
    var out = []
    for (var i = 0; i < now.length; i++)
      out.push(Math.max(now[i], (old.length === now.length ? old[i] : 0) * 0.965))
    return out
  }
  onLevelsChanged: {
    if (!win.levels.length) {
      win.waveAcross = []; win.waveDown = []; win.echoAcross = []; win.echoDown = []
      return
    }
    win.waveAcross = win.profile(win.across)
    win.waveDown = win.profile(win.down)
    win.echoAcross = win.decay(win.waveAcross, win.echoAcross)
    win.echoDown = win.decay(win.waveDown, win.echoDown)
  }

  // a spot t (0..1, clockwise) along an edge, d pixels in from it
  function at(side, t, d) {
    var W = win.width, H = win.height
    return side === 0 ? Qt.point(t * W, d)
         : side === 1 ? Qt.point(W - d, t * H)
         : side === 2 ? Qt.point(W - t * W, H - d)
         : Qt.point(d, H - t * H)
  }
  // the ripple running round the screen: it rolls slowly on its own and
  // surges forward with the bass, so the waves in the fog move to the beat
  property real phase: 0
  property real energy: 0
  FrameAnimation {
    running: win.visible && !!win.desk && win.desk.playing
    onTriggered: {
      // energy jumps up with the bass and settles back smoothly
      var target = win.bass
      win.energy += (target - win.energy) * (target > win.energy ? 0.5 : 0.08)
      win.phase = (win.phase + frameTime * (0.5 + win.energy * 7)) % (2 * Math.PI * 1000)
    }
  }

  // how far the rounded corners reach in from the screen corner
  readonly property real corner: Math.round(win.maxLen * 0.9)
  readonly property int arcPoints: 14

  // The inner edge of the frame as one closed, smooth line round the screen:
  // straight runs along the four edges pushed in by the music, joined by
  // rounded corners. gain scales the music, layer shifts the ripple.
  function contour(acrossVals, downVals, base, gain, layer) {
    var W = win.width, H = win.height, C = win.corner, pts = []
    var cx = W / 2, cy = H / 2
    function depth(v, x, y) {
      var ang = Math.atan2(y - cy, x - cx)
      // two rolling waves, crossing each other, taller when the music is loud
      var amp = 3 + v * 14 + win.energy * 42
      var ripple = amp * (0.65 * Math.sin(ang * 14 + win.phase) + 0.35 * Math.sin(ang * 23 - win.phase * 1.6 + 1.3))
      return Math.max(0, base + (v * win.maxLen + ripple + win.bassSwell) * gain)
    }
    function vals(side) { return side % 2 === 0 ? acrossVals : downVals }
    function n(side) { return side % 2 === 0 ? win.across : win.down }
    function val(side, i) { var a = vals(side); return a.length === n(side) ? a[i] : 0 }
    // corner centres, clockwise from the top left, and the angle each arc starts at
    var centres = [[C, C], [W - C, C], [W - C, H - C], [C, H - C]]
    var starts = [Math.PI, -Math.PI / 2, 0, Math.PI / 2]
    for (var side = 0; side < 4; side++) {
      // the corner before this edge: from the last point of the edge before
      // to the first of this one
      var prev = (side + 3) % 4
      var v0 = val(prev, n(prev) - 1), v1 = val(side, 0)
      var cc = centres[side]
      for (var k = 0; k <= win.arcPoints; k++) {
        var f = k / win.arcPoints
        var ang = starts[side] + f * Math.PI / 2
        var v = v0 + (v1 - v0) * f
        var px = cc[0] + C * Math.cos(ang), py = cc[1] + C * Math.sin(ang)
        var d = Math.min(C - 2, depth(v, px, py))
        pts.push(Qt.point(cc[0] + (C - d) * Math.cos(ang), cc[1] + (C - d) * Math.sin(ang)))
      }
      // the straight run, between the two corners
      var cnt = n(side)
      for (var i = 1; i < cnt - 1; i++) {
        var t = i / (cnt - 1)
        var vv = val(side, i)
        var len = side % 2 === 0 ? W - 2 * C : H - 2 * C
        var e = win.at(side, 0, 0), dir
        var x = side === 0 ? C + t * len : side === 1 ? W : side === 2 ? W - C - t * len : 0
        var y = side === 0 ? 0 : side === 1 ? C + t * len : side === 2 ? H : H - C - t * len
        var dd = depth(vv, x, y)
        pts.push(side === 0 ? Qt.point(x, dd) : side === 1 ? Qt.point(W - dd, y)
               : side === 2 ? Qt.point(x, H - dd) : Qt.point(dd, y))
      }
    }
    pts.push(pts[0])
    return pts
  }

  // the screen's outline, run the other way round, so the fill is the band
  // between it and the contour
  readonly property var screenRect: [Qt.point(-2, -2), Qt.point(-2, height + 2), Qt.point(width + 2, height + 2), Qt.point(width + 2, -2), Qt.point(-2, -2)]

  // the wave: how far it reaches and how see-through it is
  readonly property var layers: [
    { gain: 1.0, alpha: 1.0, base: 14 }
  ]

  // the cover's colours placed at the four screen corners (top left c0, top
  // right c1, bottom right c2, bottom left c3) and blended round the screen
  readonly property real diag: Math.atan2(height, width) * 180 / Math.PI
  function cstop(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  // a fog round the whole screen: a single wave, blurred soft, its colour
  // strong at the screen edge and thinning to clear inwards
  Item {
    id: frame
    anchors.fill: parent
    readonly property color glow: Qt.rgba((win.cols[0].r + win.cols[1].r + win.cols[2].r + win.cols[3].r) / 4,
                                          (win.cols[0].g + win.cols[1].g + win.cols[2].g + win.cols[3].g) / 4,
                                          (win.cols[0].b + win.cols[1].b + win.cols[2].b + win.cols[3].b) / 4, 1)

    layer.enabled: true
    layer.effect: MultiEffect {
      shadowEnabled: true
      shadowColor: frame.glow
      shadowBlur: 1.0
      shadowHorizontalOffset: 0
      shadowVerticalOffset: 0
      shadowOpacity: 0.55
      blurMax: 48
    }

    // colours round the screen; angles run counter-clockwise from 3 o'clock,
    // starting at the top right corner
    component RoundGradient: ConicalGradient {
      property real alpha: 1
      centerX: win.width / 2
      centerY: win.height / 2
      angle: win.diag
      GradientStop { position: 0.0; color: win.cstop(win.cols[1], alpha) }
      GradientStop { position: (180 - 2 * win.diag) / 360; color: win.cstop(win.cols[0], alpha) }
      GradientStop { position: 0.5; color: win.cstop(win.cols[3], alpha) }
      GradientStop { position: (360 - 2 * win.diag) / 360; color: win.cstop(win.cols[2], alpha) }
      GradientStop { position: 1.0; color: win.cstop(win.cols[1], alpha) }
    }

    component Layer: ShapePath {
      property int li: 0
      readonly property var spec: win.layers[li]
      strokeColor: "transparent"
      fillRule: ShapePath.OddEvenFill
      fillGradient: RoundGradient { alpha: spec.alpha }
      PathMultiline { paths: [win.screenRect, win.contour(win.waveAcross, win.waveDown, spec.base, spec.gain, li)] }
    }

    // the wave's body, strong colour at the screen edge fading to clear
    // inwards (masked by fadeMask below)
    Item {
      anchors.fill: parent
      layer.enabled: true
      layer.effect: GE.OpacityMask { maskSource: fadeMask }

      // blurred heavily so the wave has no hard line: a soft mist
      Item {
        anchors.fill: parent
        layer.enabled: true
        layer.effect: MultiEffect {
          blurEnabled: true
          blur: 0.7
          blurMax: 40
          blurMultiplier: 0.3
          autoPaddingEnabled: false
        }
        Shape {
          anchors.fill: parent
          preferredRendererType: Shape.CurveRenderer
          Layer { li: 0 }
        }
      }
    }

    // opaque at the screen edges, clear further in
    Item {
      id: fadeMask
      anchors.fill: parent
      visible: false
      layer.enabled: true
      readonly property real reach: win.maxLen * 0.95 + win.bassSwell

      component Fade: Rectangle {
        property bool vertical: true
        property bool flip: false
        gradient: Gradient {
          orientation: vertical ? Gradient.Vertical : Gradient.Horizontal
          GradientStop { position: flip ? 1.0 : 0.0; color: Qt.rgba(0, 0, 0, 1) }
          GradientStop { position: flip ? 0.9 : 0.1; color: Qt.rgba(0, 0, 0, 0.6) }
          GradientStop { position: flip ? 0.7 : 0.3; color: Qt.rgba(0, 0, 0, 0.22) }
          GradientStop { position: flip ? 0.45 : 0.55; color: Qt.rgba(0, 0, 0, 0.07) }
          GradientStop { position: flip ? 0.0 : 1.0; color: Qt.rgba(0, 0, 0, 0) }
        }
      }
      Fade { x: 0; y: 0; width: parent.width; height: fadeMask.reach }
      Fade { x: 0; y: parent.height - height; width: parent.width; height: fadeMask.reach; flip: true }
      Fade { x: 0; y: 0; width: fadeMask.reach; height: parent.height; vertical: false }
      Fade { x: parent.width - width; y: 0; width: fadeMask.reach; height: parent.height; vertical: false; flip: true }
    }
  }
}
