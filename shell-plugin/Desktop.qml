import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons

// MusicBee desktop mode (service). When turned on, two layer windows per
// screen, on the desktop under the windows:
//   - MiniWindow:   bottom left, the playing cover spinning like a record
//                   (click: play/pause), the 3 previous and 3 next songs on
//                   gold rays to its right (cover, name, artist)
//   - CenterWindow: centre, the playing cover with gold rays that follow the
//                   music (levels from cava)
// Turn on/off:  omarchy-shell mikhail.musicbee-desktop toggle   (Super+Alt+M)
// The choice is kept in ~/.local/state/mikhail.musicbee-desktop/enabled.
// While off, nothing runs. While on, the widgets hide if MusicBee is closed.
Item {
  id: root

  property var shell: null
  property var manifest: null

  function localPath(name) {
    return decodeURIComponent(String(Qt.resolvedUrl(name)).replace(/^file:\/\//, ""))
  }

  // The accent follows the playing cover's main colour (from bridge.py);
  // "gold" is kept as the name everything uses. It fades on song change.
  property color accent: "#f5c451"
  property color gold: accent
  Behavior on gold { ColorAnimation { duration: 700; easing.type: Easing.InOutQuad } }
  readonly property color goldLight: Qt.tint(gold, Qt.rgba(1, 1, 1, 0.45))
  // the colour as r, g, b with any alpha, for gradients and rings
  function tone(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  // ------------------------------------------------------------------ mode
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/mikhail.musicbee-desktop"
  property bool enabled: false

  function setEnabled(on) {
    root.enabled = on
    saveState.command = ["sh", "-c", "mkdir -p \"$1\" && printf '%s\\n' \"$2\" > \"$1/enabled\"", "sh", root.stateDir, on ? "1" : "0"]
    saveState.running = true
  }

  Process { id: saveState }

  FileView {
    path: root.stateDir + "/enabled"
    printErrors: false
    // MusicBee's View > Desktop Mode (mb_DesktopMode.dll) writes this file
    // too, so follow its changes.
    watchChanges: true
    onFileChanged: reload()
    onLoaded: root.enabled = text().trim() === "1"
  }

  ShellIpc {
    target: "mikhail.musicbee-desktop"

    function toggle(): void { root.setEnabled(!root.enabled) }
    function show(): void { root.setEnabled(true) }
    function hide(): void { root.setEnabled(false) }
    function status(): string { return root.enabled ? "on" : "off" }
  }

  // ------------------------------------------------------------------ data
  property bool connected: false
  property bool playing: false
  property string title: ""
  property string artist: ""
  property string cover: ""
  property real pos: 0
  property real total: 0
  property string shuffle: "off"
  property string repeat: "None"
  property var prev: []
  property var next: []
  // the 6 songs the list beside the record shows, top to bottom (it can be
  // scrolled away from the playing song: browsing)
  property var rows: []
  property bool browsing: false
  // When the rows move (scrolling, a new song) the list slides: slide is how
  // many rows they are still drawn away from their place, eased back to 0.
  property real slide: 0
  NumberAnimation { id: slideAnim; target: root; property: "slide"; to: 0; duration: 320; easing.type: Easing.OutCubic }

  // How many rows the songs moved from list a to list b (+ = they moved up).
  function rowsMoved(a, b) {
    for (var j = 0; j < b.length; j++) {
      if (!b[j]) continue
      for (var i = 0; i < a.length; i++)
        if (a[i] && a[i].position === b[j].position) return i - j
    }
    // no song in common (a far jump): slide in from the side it came from
    var fa = a.find(function(x) { return !!x }), fb = b.find(function(x) { return !!x })
    if (!fa || !fb || fa.position === fb.position) return 0
    return fb.position > fa.position ? 3 : -3
  }
  // Audio levels 0..1 (120 bands, low to high), empty while not playing.
  property var levels: []

  readonly property bool shown: root.enabled && root.connected
  // The mini panel appears a moment after the centre widget: layers on the
  // same level stack in the order they appear, and where the two meet the
  // panel has to be on top.
  property bool miniShown: false
  onShownChanged: {
    if (root.shown) miniDelay.restart()
    else { miniDelay.stop(); root.miniShown = false }
  }
  Timer { id: miniDelay; interval: 250; onTriggered: root.miniShown = root.shown }

  function apply(line) {
    var d
    try { d = JSON.parse(line) } catch (e) { return }
    if (!d || typeof d !== "object") return
    root.connected = d.connected === true
    if (!root.connected) { root.playing = false; return }
    root.playing = d.playing === true
    root.title = String(d.title || "")
    root.artist = String(d.artist || "")
    root.cover = String(d.cover || "")
    if (/^#[0-9a-fA-F]{6}$/.test(String(d.accent || ""))) root.accent = d.accent
    root.pos = Number(d.pos) || 0
    root.total = Number(d.total) || 0
    root.shuffle = String(d.shuffle || "off")
    root.repeat = String(d.repeat || "None")
    root.prev = Array.isArray(d.prev) ? d.prev.slice(0, 3) : []
    root.next = Array.isArray(d.next) ? d.next.slice(0, 3) : []
    var rows = Array.isArray(d.rows) ? d.rows.slice(0, 8) : []
    var moved = root.rowsMoved(root.rows, rows)
    root.rows = rows
    if (moved !== 0) {
      slideAnim.stop()
      root.slide = Math.max(-4, Math.min(4, root.slide + moved))
      slideAnim.start()
    }
    root.browsing = d.browsing === true
  }

  function applyLevels(line) {
    var parts = line.split(";")
    var out = []
    for (var i = 0; i < parts.length && out.length < 128; i++) {
      if (parts[i] === "") continue
      var v = Number(parts[i]) / 1000
      out.push(isFinite(v) ? Math.max(0, Math.min(1, v)) : 0)
    }
    root.levels = out
  }

  // Jump to ms in the playing song (shown right away, confirmed by the bridge).
  function seek(ms) {
    if (root.total <= 0) return
    var t = Math.round(Math.max(0, Math.min(root.total - 500, ms)))
    root.pos = t
    root.send("seek " + t)
  }

  function send(cmd) {
    if (bridge.running) bridge.write(cmd + "\n")
  }

  Process {
    id: bridge
    command: ["python3", "-I", root.localPath("bridge.py")]
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(line) { root.apply(line) }
    }
    onRunningChanged: if (!running) root.connected = false
  }

  Process {
    id: cava
    command: ["cava", "-p", root.localPath("cava.conf")]
    stdout: SplitParser {
      onRead: function(line) { root.applyLevels(line) }
    }
    onRunningChanged: if (!running) root.levels = []
  }

  // Starts and stops the helpers to match the mode, and restarts one that
  // died (or cava installed after the mode was turned on).
  function sync() {
    if (bridge.running !== root.enabled) bridge.running = root.enabled
    var wantCava = root.enabled && root.connected && root.playing
    if (cava.running !== wantCava) cava.running = wantCava
  }
  onEnabledChanged: sync()
  onConnectedChanged: sync()
  onPlayingChanged: sync()
  Timer { interval: 3000; repeat: true; running: root.enabled; onTriggered: root.sync() }

  Variants {
    model: Quickshell.screens

    delegate: Component {
      Scope {
        id: perScreen
        required property var modelData

        CenterWindow { screen: perScreen.modelData; desk: root }
        MiniWindow { screen: perScreen.modelData; desk: root }
      }
    }
  }
}
