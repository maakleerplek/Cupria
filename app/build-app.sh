#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release --product Cupria
# Stage outside iCloud: File Provider can add FinderInfo to .app bundles in Documents.
build_arch=$(uname -m)
stage_dir=$(mktemp -d /private/tmp/cupria-build.XXXXXX)
trap 'rm -rf "$stage_dir"' EXIT
app_dir="$stage_dir/Cupria.app"
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp .build/release/Cupria "$app_dir/Contents/MacOS/Cupria"
cp Info.plist "$app_dir/Contents/Info.plist"
cp CLIPPER2-LICENSE.txt "$app_dir/Contents/Resources/CLIPPER2-LICENSE.txt"
cp ../licenses/FLATCAM-LICENSE.txt "$app_dir/Contents/Resources/FLATCAM-LICENSE.txt"
cp ../licenses/QRCODEGEN-LICENSE.txt "$app_dir/Contents/Resources/QRCODEGEN-LICENSE.txt"
cp ../licenses/STB-IMAGE-LICENSE.txt "$app_dir/Contents/Resources/STB-IMAGE-LICENSE.txt"
cp ../CREDITS.md "$app_dir/Contents/Resources/CREDITS.md"
cp ../LICENSE "$app_dir/Contents/Resources/LICENSE"
cp Resources/AppIcon.icns "$app_dir/Contents/Resources/"
xattr -cr "$app_dir"
codesign --force --deep --sign - "$app_dir"
codesign --verify --deep --strict "$app_dir"
ditto --norsrc --noextattr --keepParent -c -k "$app_dir" "../Cupria-macOS-${build_arch}.zip"
ditto --norsrc --noextattr "$app_dir" "../Cupria.app"
echo "Built app and verified distribution archive in $(cd .. && pwd)"
