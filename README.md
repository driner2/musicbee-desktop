# MusicBee Desktop

Desktop widgets for [MusicBee](https://getmusicbee.com) running under Wine on
[Omarchy](https://omarchy.org). It's a mode that you switch on and off. While
it's on, two widgets sit on the desktop, under your windows, and an optional
music frame glows round the screen:

![The two widgets on an Omarchy desktop](docs/screenshot.png)

- **In the centre:** the playing album cover as a circle, ringed by 240 rays.
  They react to the music (via [cava](https://github.com/karlstav/cava)) and
  turn slowly while a song plays.
- **Round the screen (optional):** a soft fog of colour along the screen edges.
  It swells with the bass and rolls in waves to the beat, strong at the edge
  and fading to clear inwards. It sits above the windows but lets every click
  through. Click the centre cover to turn it on or off.
- **Bottom left:** the cover spinning like a record. A quarter of it hangs off
  the screen edge. Rays lead from it to the 3 previous and 3 next songs, each
  with its cover, title and artist.

The rays, rings, glow and fog take their colour from the playing album's cover, and
each song in the list uses its own cover's colour. The colour fades when the
song changes.

## Using it

| What | How |
| --- | --- |
| Turn the mode on/off | <kbd>Super</kbd>+<kbd>Alt</kbd>+<kbd>M</kbd>, MusicBee's **View → Desktop Mode**, or `omarchy-shell mikhail.musicbee-desktop toggle` |
| Play / pause | Click the record |
| Move through the song | Scroll on the record (5 s a notch), or grab it and turn it (one turn = 30 s) |
| Change MusicBee's volume | Scroll on the centre cover (2 % a notch); a ring and the percentage show while it changes |
| Music frame round the screen on/off | Click the centre cover, or `omarchy-shell mikhail.musicbee-desktop frame on\|off\|toggle` |
| Hide the widgets while a workspace has windows | On by default; `omarchy-shell mikhail.musicbee-desktop hideOnWindows on\|off\|toggle` |
| Look through the queue | Scroll over the song list; it slides back to the playing song when the pointer leaves it |
| Jump to an artist | Point at the song list and type a letter: it scrolls to the first song by an artist starting with it (<kbd>R</kbd> → R.E.M.); the same letter again goes on to the next one. <kbd>Esc</kbd> goes back to the playing song |
| Play a song from the list | Click it |

The widgets hide while MusicBee is closed. While the mode is off, nothing runs.

The song list re-reads MusicBee's queue every 20 seconds, so songs added to
it show up even when MusicBee doesn't announce them. A cover is read again
when the song's file is newer than the cached copy, so new artwork shows
after you edit the tags.

## Requirements

- Omarchy, with its Quickshell-based shell.
- MusicBee under Wine, with the [MusicBee Remote](https://mbrc.kelsos.net)
  plugin (`mb_remote.dll`) listening on its default port, 3000.
- `python3`, `ffmpeg`, `cava` and `jq`: `omarchy pkg add ffmpeg cava jq`
- `qt6-5compat` for the music frame's fade (installed with Omarchy).

## Install

```sh
git clone https://github.com/driner2/musicbee-desktop
cd musicbee-desktop
./install.sh            # add --no-keybind to skip Super+Alt+M
```

The installer does four things:

1. It copies the shell plugin to `~/.config/omarchy/plugins/mikhail.musicbee-desktop`.
2. It turns the plugin on in `~/.config/omarchy/shell.json`, backing the file up first.
3. It binds <kbd>Super</kbd>+<kbd>Alt</kbd>+<kbd>M</kbd>.
4. It puts the MusicBee menu plugin into MusicBee's `Plugins` folder.

Restart MusicBee to get **View → Desktop Mode**. If it doesn't show up, enable
the plugin under Preferences → Plugins.

The installer looks for MusicBee in `~/.local/share/wineprefixes/musicbee`,
then in `~/.wine`. For any other Wine prefix, set it first:
`MUSICBEE_PREFIX=/path/to/prefix ./install.sh`. The shell plugin reads the same
variable.

To remove everything, run `./uninstall.sh`.

## How it works

```
MusicBee (Wine) ── MusicBee Remote, TCP :3000 ──▶ bridge.py ──JSON lines──▶ Desktop.qml
PipeWire ─────────────────────────────────────▶ cava ──levels──────────────▶ CenterWindow.qml, FrameWindow.qml
MusicBee "View → Desktop Mode" ─▶ ~/.local/state/mikhail.musicbee-desktop/enabled ◀── Super+Alt+M
```

- **`shell-plugin/`** is an Omarchy shell *service* plugin.
  - `bridge.py` talks to MusicBee Remote, which provides the track, play
    state, position, cover and play queue.
  - It pulls the neighbouring songs' covers out of their files with ffmpeg,
    and picks each cover's main colour.
  - `Desktop.qml` runs the bridge and cava only while the mode is on.
  - `MiniWindow.qml` and `CenterWindow.qml` are the two layer-shell windows on
    the desktop layer. `FrameWindow.qml` is the music frame, on the overlay
    layer with an empty input region so clicks pass through.
- **`musicbee-plugin/`** is a small MusicBee plugin (C#, .NET 4) that adds the
  **View → Desktop Mode** item. It writes the same state file the shell
  watches, reaching the Linux home through Wine's `Z:` drive. A built
  `mb_DesktopMode.dll` is included. To rebuild it with the compiler inside your
  Wine prefix, run `musicbee-plugin/build.sh`. It downloads MusicBee's plugin
  API file (`MusicBeeInterface.cs`) the first time.

## Tweaking

- **Ray count, length and spin speed:** `rayCount`, `rayMax` and the `duration`
  of the rotation in `shell-plugin/CenterWindow.qml`.
- **Record size, seek steps and list geometry:** `discSize`, `msPerNotch`,
  `msPerTurn` and `fanRadius` at the top of `shell-plugin/MiniWindow.qml`.
- **How the rays react:** `shell-plugin/cava.conf`.
- **The music frame:** `maxLen` (how far it reaches), `bassSwell` (how much
  the bass swells it), the wave height (`amp`) in `contour()`, the blur and
  the fade (`fadeMask`) in `shell-plugin/FrameWindow.qml`.

Reinstall with `./install.sh` after changing the copy in the repo, or edit the
installed copy directly. The shell reloads it.

## License

MIT, see [LICENSE](LICENSE). MusicBee and MusicBee Remote belong to their
authors. `MusicBeeInterface.cs` is downloaded at build time and isn't part of
this repository.
