#!/bin/bash
# Off-screen renders of the main screens (example board, Carvera Air job) for visual review.
# Not a GUI interaction test: nothing is clicked or typed.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
output_dir="${1:-/tmp/cupria-gui}"
swift build --package-path "$repo_root/app" --product Cupria
"$repo_root/app/.build/debug/Cupria" --snapshot "$output_dir"
