#!/bin/bash
# Local validation only. Does not invoke GitHub, upload artifacts or start runners.
# Runs on macOS and Linux; on Linux the desktop app is not built (it is macOS-only).
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
report_path="${1:-$repo_root/local-test-results.json}"
python3 "$repo_root/app/generate-checks.py"
swift run --package-path "$repo_root/app" CopperChecks "$report_path"

if [[ "$(uname -s)" == "Darwin" ]]; then
  swift build --package-path "$repo_root/app" --product Cupria
  # Command Line Tools do not contain XCTest. With full Xcode, run it locally too.
  developer_dir="$(xcode-select -p)"
  if [[ "$developer_dir" == */Xcode*.app/Contents/Developer ]]; then
    swift test --package-path "$repo_root/app"
  else
    echo "XCTest skipped: full Xcode is not selected. Standalone core checks passed."
  fi
else
  echo "Desktop app build skipped: the Cupria app is macOS-only."
  # The Linux Swift toolchain ships XCTest.
  swift test --package-path "$repo_root/app"
fi
echo "Local checks passed. Report: $report_path"
