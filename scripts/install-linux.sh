#!/bin/bash
# Installs Cupria for the current user: the program, a menu entry and an icon. No root needed.
#   ./scripts/install-linux.sh              build and install, or update
#   ./scripts/install-linux.sh --uninstall  remove it again
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" == "Linux" ]] || { echo "This script is for Linux. On a Mac, use scripts/install-macos.sh."; exit 1; }

data="${XDG_DATA_HOME:-$HOME/.local/share}"
program="$HOME/.local/bin/cupria-cli"
entry="$data/applications/cupria.desktop"
icon="$data/icons/hicolor/256x256/apps/cupria.png"

refresh_menu() {
  command -v update-desktop-database > /dev/null && update-desktop-database -q "$data/applications" || true
  command -v gtk-update-icon-cache > /dev/null && gtk-update-icon-cache -qtf "$data/icons/hicolor" 2> /dev/null || true
  command -v kbuildsycoca6 > /dev/null && kbuildsycoca6 > /dev/null 2>&1 || true
}

case "${1:-}" in
  "") ;;
  --uninstall)
    rm -f "$program" "$entry" "$icon"
    refresh_menu
    echo "Cupria is removed. Your job folders are untouched."
    exit 0 ;;
  *) echo "Usage: $0 [--uninstall]"; exit 2 ;;
esac

# swiftly installs here without always being on the PATH of a script.
PATH="$PATH:$data/swiftly/bin"
missing=()
command -v swift > /dev/null || missing+=("the Swift 6 toolchain: https://www.swift.org/install/linux/")
command -v unzip > /dev/null || missing+=("unzip, to open zipped boards")
command -v zip > /dev/null || missing+=("zip, to download job folders")
if (( ${#missing[@]} )); then
  echo "Install these first, then run this script again:"
  printf '  - %s\n' "${missing[@]}"
  exit 1
fi

echo "Building Cupria. The first time takes a few minutes."
# With the Swift libraries inside, the program keeps working when the toolchain is updated or removed.
build=(swift build --package-path "$repo_root/app" --scratch-path "$repo_root/app/.build/install"
  -c release --static-swift-stdlib --product cupria-cli)
"${build[@]}"
built="$("${build[@]}" --show-bin-path)/cupria-cli"

mkdir -p "$(dirname "$program")" "$(dirname "$entry")" "$(dirname "$icon")"
# Through a rename, so that a running Cupria is not disturbed.
install -m 755 "$built" "$program.new"
command -v strip > /dev/null && strip "$program.new" # debug symbols are half of its size
"$program.new" --help > /dev/null
mv -f "$program.new" "$program"
install -m 644 "$repo_root/app/Sources/CupriaCLI/web/icon.png" "$icon"
cat > "$entry" <<DESKTOP
[Desktop Entry]
Type=Application
Name=Cupria
GenericName=PCB milling
Comment=Turn a PCB design into a CNC milling job
Exec="$program" serve --app
Icon=cupria
Terminal=false
Categories=Science;Electronics;Engineering;
Keywords=PCB;CNC;CAM;Gerber;KiCad;Carvera;
DESKTOP
refresh_menu
echo "Cupria is installed. Start it from your applications menu; it opens in your default browser."
[[ ":$PATH:" == *":$HOME/.local/bin:"* ]] || echo "For the cupria-cli command, add ~/.local/bin to your PATH."
echo "If Cupria is open now, close its page and start it again to use this version."
