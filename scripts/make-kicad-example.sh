#!/bin/bash
# Regenerates examples/kicad-led-badge/ from the built-in example (ExampleBoard.files()).
# The files are never edited by hand: change ExampleBoard.swift, run this and commit the result.
# Local only. Builds CopperChecks, which writes the files when CUPRIA_KICAD_EXAMPLE_DIR is set.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
target="${1:-$repo_root/examples/kicad-led-badge}"
python3 "$repo_root/app/generate-checks.py"
report="$(mktemp -t cupria-kicad-example).json"
CUPRIA_KICAD_EXAMPLE_DIR="$target" swift run --package-path "$repo_root/app" CopperChecks "$report" \
  | tail -n 1
ls -l "$target"
