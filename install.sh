#!/bin/bash
# Install the latest ThemeGrade development build from GitHub Releases.
#
#   curl -fsSL https://raw.githubusercontent.com/TiggieF/ColourGrade2/main/install.sh | bash
#
# Optional settings:
#   THEMEGRADE_INSTALL_DIR  folder to install into (default /Applications, else ~/Applications)
#   THEMEGRADE_NO_OPEN=1    do not open the app after installing
set -euo pipefail

repo="TiggieF/ColourGrade2"
asset="ThemeGrade-macos-arm64.zip"
base="${THEMEGRADE_DOWNLOAD_URL:-https://github.com/$repo/releases/latest/download}"

fail() { echo "ThemeGrade install: $*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || fail "ThemeGrade runs on macOS only."
[ "$(uname -m)" = arm64 ] || fail "ThemeGrade needs an Apple Silicon Mac."
major="$(sw_vers -productVersion | cut -d. -f1)"
[ "$major" -ge 14 ] || fail "ThemeGrade needs macOS 14 or later (found $(sw_vers -productVersion))."
if pgrep -x ThemeGrade >/dev/null; then fail "Quit ThemeGrade, then run the installer again."; fi

dest="${THEMEGRADE_INSTALL_DIR:-/Applications}"
if [ ! -w "$dest" ]; then dest="$HOME/Applications"; fi
mkdir -p "$dest"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

echo "Downloading $asset"
curl -fL --progress-bar "$base/$asset" -o "$tmp/$asset" || fail "download failed."
curl -fsSL "$base/$asset.sha256" -o "$tmp/$asset.sha256" || fail "checksum download failed."
(cd "$tmp" && shasum -a 256 -c "$asset.sha256" >/dev/null) || fail "checksum mismatch; nothing was installed."

ditto -x -k "$tmp/$asset" "$tmp/unpacked"
[ -d "$tmp/unpacked/ThemeGrade.app" ] || fail "the archive does not contain ThemeGrade.app."

if [ -d "$dest/ThemeGrade.app" ]; then
  old="$HOME/.Trash/ThemeGrade-$(date +%Y%m%d-%H%M%S).app"
  mv "$dest/ThemeGrade.app" "$old"
  echo "Moved the previous version to the Trash."
fi
ditto "$tmp/unpacked/ThemeGrade.app" "$dest/ThemeGrade.app"
echo "Installed $dest/ThemeGrade.app"

if [ "${THEMEGRADE_NO_OPEN:-0}" != 1 ]; then open "$dest/ThemeGrade.app"; fi
