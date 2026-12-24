#!/bin/bash
# Builds the native Cupria app and installs it for the current user, with the cupria-cli command.
#   ./scripts/install-macos.sh              build and install, or update
#   ./scripts/install-macos.sh --uninstall  remove it again
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" == "Darwin" ]] || { echo "This script is for macOS. On Linux, use scripts/install-linux.sh."; exit 1; }

app="$HOME/Applications/Cupria.app"
program="$HOME/.local/bin/cupria-cli"
bundle_id="io.github.tom-michiels.cupria"

# Never remove something else that happens to have this name.
remove_app() {
  [[ -e "$app" ]] || return 0
  if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2> /dev/null)" != "$bundle_id" ]]; then
    echo "$app is not this Cupria; move it away first."
    exit 1
  fi
  rm -rf "$app"
}

case "${1:-}" in
  "") ;;
  --uninstall)
    remove_app
    rm -f "$program"
    echo "Cupria is removed. Your projects and job folders are untouched."
    exit 0 ;;
  *) echo "Usage: $0 [--uninstall]"; exit 2 ;;
esac

if (( $(sw_vers -productVersion | cut -d. -f1) < 14 )); then
  echo "Cupria needs macOS 14 or newer."
  exit 1
fi
if ! xcode-select -p > /dev/null 2>&1 || ! command -v swift > /dev/null; then
  echo "Install Apple's Command Line Tools first (xcode-select --install), then run this script again."
  exit 1
fi

echo "Building Cupria. The first time takes a few minutes."
"$repo_root/app/build-app.sh"
swift build --package-path "$repo_root/app" -c release --product cupria-cli
built="$(swift build --package-path "$repo_root/app" -c release --show-bin-path)/cupria-cli"

remove_app
mkdir -p "$(dirname "$app")" "$(dirname "$program")"
ditto --norsrc --noextattr "$repo_root/Cupria.app" "$app"
install -m 755 "$built" "$program"
echo "Cupria is installed in $app. Start it from Launchpad or Spotlight."
echo "For the browser interface, run: $program serve"
