#!/bin/bash
# Render the production SceneKit model off-screen; this is not a GUI interaction test.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
output_dir="${1:-/tmp/cupria-machine-preview}"
project_file="${2:-$repo_root/examples/carvera-air-sensor/project.cupria}"
swift build --package-path "$repo_root/app" --product Cupria
stage_dir=$(mktemp -d /private/tmp/cupria-scene.XXXXXX)
trap 'rm -rf "$stage_dir"' EXIT
swiftc "$repo_root/scripts/machine-preview/main.swift" \
  "$repo_root/app/Sources/Cupria/MachineSceneView.swift" \
  -I "$repo_root/app/.build/debug/Modules" -I "$repo_root/app/Sources/CClipper/include" \
  -Xcc "-fmodule-map-file=$repo_root/app/.build/debug/CClipper.build/module.modulemap" \
  "$repo_root"/app/.build/debug/CopperCore.build/*.o \
  "$repo_root"/app/.build/debug/CClipper.build/*.o -lc++ -o "$stage_dir/render"
"$stage_dir/render" "$project_file" "$output_dir"
