#!/usr/bin/env bash
# Installs MusicBee Desktop on Omarchy:
#   1. the shell plugin  -> ~/.config/omarchy/plugins/mikhail.musicbee-desktop
#   2. turns it on in    ~/.config/omarchy/shell.json
#   3. Super+Alt+M       in ~/.config/hypr/bindings.lua      (skip: --no-keybind)
#   4. the MusicBee menu plugin (View > Desktop Mode) into MusicBee's Plugins folder
#
# Run it again to update. Set MUSICBEE_PREFIX if MusicBee's Wine prefix isn't
# ~/.local/share/wineprefixes/musicbee or ~/.wine.
set -euo pipefail
cd "$(dirname "$0")"

ID=mikhail.musicbee-desktop
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
PLUGIN_DIR="$CONFIG/omarchy/plugins/$ID"
SHELL_JSON="$CONFIG/omarchy/shell.json"
BINDINGS="$CONFIG/hypr/bindings.lua"
keybind=1
[[ ${1:-} == --no-keybind ]] && keybind=0

say() { printf '\033[1m%s\033[0m\n' "$*"; }

# ------------------------------------------------------------- requirements
missing=()
for cmd in python3 ffmpeg cava jq; do command -v "$cmd" >/dev/null || missing+=("$cmd"); done
if ((${#missing[@]})); then
  say "Missing: ${missing[*]}"
  echo "Install them with:  omarchy pkg add ${missing[*]}"
  echo "(cava only drives the music-reactive rays; ffmpeg reads the covers of the next songs)"
  [[ " ${missing[*]} " == *" jq "* || " ${missing[*]} " == *" python3 "* ]] && exit 1
fi

# ------------------------------------------------------------- shell plugin
say "Installing the shell plugin to $PLUGIN_DIR"
mkdir -p "$PLUGIN_DIR"
cp shell-plugin/* "$PLUGIN_DIR/"

if [[ -f $SHELL_JSON ]]; then
  if jq -e --arg id "$ID" '.plugins // [] | any(.id == $id)' "$SHELL_JSON" >/dev/null; then
    echo "Already on in shell.json"
  else
    cp "$SHELL_JSON" "$SHELL_JSON.bak.$(date +%s)"
    tmp=$(mktemp)
    jq --arg id "$ID" '.plugins = ((.plugins // []) + [{"id": $id}])' "$SHELL_JSON" > "$tmp" && mv "$tmp" "$SHELL_JSON"
    echo "Turned it on in shell.json (backup saved next to it)"
  fi
else
  echo "No $SHELL_JSON: add {\"id\": \"$ID\"} to \"plugins\" in your shell config yourself"
fi

# ------------------------------------------------------------------ keybind
if ((keybind)) && [[ -f $BINDINGS ]]; then
  if grep -q "$ID toggle" "$BINDINGS"; then
    echo "Super+Alt+M is already bound"
  else
    cat >> "$BINDINGS" <<EOF

-- Super+Alt+M turns the MusicBee desktop mode on/off.
o.bind("SUPER + ALT + M", "MusicBee desktop mode", "omarchy-shell $ID toggle")
EOF
    echo "Bound Super+Alt+M in $BINDINGS"
  fi
fi

# ---------------------------------------------------- MusicBee menu plugin
prefix="${MUSICBEE_PREFIX:-}"
if [[ -z $prefix ]]; then
  for p in ~/.local/share/wineprefixes/musicbee ~/.wine; do
    [[ -d $p/drive_c ]] && { prefix=$p; break; }
  done
fi
plugins=""
if [[ -n $prefix ]]; then
  for d in "$prefix/drive_c/Program Files (x86)/MusicBee/Plugins" "$prefix/drive_c/Program Files/MusicBee/Plugins"; do
    [[ -d $d ]] && { plugins=$d; break; }
  done
fi
if [[ -n $plugins ]]; then
  cp musicbee-plugin/mb_DesktopMode.dll "$plugins/"
  say "Installed the MusicBee plugin to $plugins"
  echo "Restart MusicBee, then use View > Desktop Mode (enable it under Preferences > Plugins if needed)"
  if [[ ! -f $plugins/mb_remote.dll ]]; then
    say "MusicBee Remote (mb_remote.dll) isn't in that folder"
    echo "The widgets read MusicBee through it: get it from https://mbrc.kelsos.net and keep its port at 3000"
  fi
else
  say "MusicBee's Plugins folder wasn't found"
  echo "Copy musicbee-plugin/mb_DesktopMode.dll there yourself, or set MUSICBEE_PREFIX and run this again"
fi

# --------------------------------------------------------------------- done
mkdir -p "${XDG_STATE_HOME:-$HOME/.local/state}/$ID"
say "Done"
echo "The shell picks the plugin up by itself (or run: omarchy restart shell)."
echo "Turn the mode on with Super+Alt+M, MusicBee's View > Desktop Mode, or:  omarchy-shell $ID toggle"
