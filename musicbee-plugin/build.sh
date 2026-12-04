#!/usr/bin/env bash
# Builds mb_DesktopMode.dll (the "View > Desktop Mode" menu item for MusicBee)
# with the .NET 4 C# compiler that ships inside a Wine prefix.
#
#   ./build.sh                 uses $MUSICBEE_PREFIX, ~/.local/share/wineprefixes/musicbee or ~/.wine
#
# MusicBee's plugin API file (MusicBeeInterface.cs) isn't kept in this repo; it
# is downloaded from the MusicBee Remote plugin's repository the first time.
set -euo pipefail
cd "$(dirname "$0")"

prefix="${MUSICBEE_PREFIX:-}"
if [[ -z $prefix ]]; then
  for p in ~/.local/share/wineprefixes/musicbee ~/.wine; do
    [[ -d $p/drive_c ]] && { prefix=$p; break; }
  done
fi
[[ -n $prefix ]] || { echo "No Wine prefix found; set MUSICBEE_PREFIX" >&2; exit 1; }

csc="$prefix/drive_c/windows/Microsoft.NET/Framework/v4.0.30319/csc.exe"
[[ -f $csc ]] || { echo "No .NET 4 compiler in $prefix (install .NET 4.x there, e.g. winetricks dotnet48)" >&2; exit 1; }

if [[ ! -f MusicBeeInterface.cs ]]; then
  echo "Downloading MusicBeeInterface.cs"
  curl -fsSL -o MusicBeeInterface.cs \
    https://raw.githubusercontent.com/musicbeeremote/mbrc-plugin/main/packages/plugin/MusicBeeInterface.cs
fi

WINEPREFIX="$prefix" WINEDEBUG=-all wine 'C:\windows\Microsoft.NET\Framework\v4.0.30319\csc.exe' \
  /nologo /target:library /platform:anycpu /optimize+ /nowarn:1692 \
  /out:mb_DesktopMode.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll \
  Plugin.cs MusicBeeInterface.cs
echo "Built mb_DesktopMode.dll"
