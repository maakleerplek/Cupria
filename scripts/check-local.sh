#!/bin/bash
# Local validation only. Does not invoke GitHub, upload artifacts or start runners.
# Runs on macOS and Linux; on Linux the desktop app is not built (it is macOS-only).
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
report_path="${1:-$repo_root/local-test-results.json}"
python3 "$repo_root/app/generate-checks.py"
swift build --package-path "$repo_root/app" --product cupria-cli
# The checks of the command-line tool run this build; without it they are skipped.
export CUPRIA_CLI="$(swift build --package-path "$repo_root/app" --show-bin-path)/cupria-cli"
# The browser's G-code reader. Node is not needed to build or use Cupria.
if command -v node > /dev/null; then
  node "$repo_root/app/Tests/gcode.test.js"
else
  echo "Preview G-code reader check skipped: node is not installed."
fi

if [[ "$(uname -s)" == "Darwin" ]]; then
  swift run --package-path "$repo_root/app" CopperChecks "$report_path"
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
  # The Linux Swift toolchain ships XCTest. Build once, then run both suites side by side; each gets
  # its own temporary folder, because some checks look for files left behind there.
  swift build --package-path "$repo_root/app" --product CopperChecks
  swift build --package-path "$repo_root/app" --build-tests
  work="$(mktemp -d)"
  trap 'rm -rf "$work"' EXIT
  mkdir "$work/checks" "$work/xctest"
  TMPDIR="$work/checks" "$(dirname "$CUPRIA_CLI")/CopperChecks" "$report_path" > "$work/checks.log" 2>&1 &
  checks=$!
  tests=0
  TMPDIR="$work/xctest" swift test --skip-build --package-path "$repo_root/app" || tests=$?
  standalone=0
  wait "$checks" || standalone=$?
  cat "$work/checks.log"
  [[ $tests -eq 0 && $standalone -eq 0 ]] || { echo "Local checks FAILED."; exit 1; }
fi
echo "Local checks passed. Report: $report_path"
