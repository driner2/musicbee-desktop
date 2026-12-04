#!/usr/bin/env bash
# Removes what install.sh added (the shell plugin, its shell.json entry, the
# Super+Alt+M binding, the MusicBee menu plugin, the state and cache).
set -euo pipefail

ID=mikhail.musicbee-desktop
CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}"
SHELL_JSON="$CONFIG/omarchy/shell.json"
BINDINGS="$CONFIG/hypr/bindings.lua"

if [[ -f $SHELL_JSON ]] && command -v jq >/dev/null; then
  tmp=$(mktemp)
  jq --arg id "$ID" 'if .plugins then .plugins |= map(select(.id != $id)) else . end' "$SHELL_JSON" > "$tmp" && mv "$tmp" "$SHELL_JSON"
fi
rm -rf "$CONFIG/omarchy/plugins/$ID"

if [[ -f $BINDINGS ]]; then
  sed -i '/^-- Super+Alt+M turns the MusicBee desktop mode on\/off/d;/'"$ID"' toggle/d' "$BINDINGS"
fi

for p in "${MUSICBEE_PREFIX:-}" ~/.local/share/wineprefixes/musicbee ~/.wine; do
  [[ -n $p ]] || continue
  rm -f "$p/drive_c/Program Files (x86)/MusicBee/Plugins/mb_DesktopMode.dll" \
        "$p/drive_c/Program Files/MusicBee/Plugins/mb_DesktopMode.dll"
done

rm -rf "${XDG_STATE_HOME:-$HOME/.local/state}/$ID" "${XDG_CACHE_HOME:-$HOME/.cache}/$ID"
echo "Removed. Restart MusicBee to drop its menu item."
