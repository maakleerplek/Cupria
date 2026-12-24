#!/bin/bash
# Prints a fingerprint of the engine's generated output. Run it on macOS and on Linux and diff the
# two outputs: they must be identical (see openspec platform-support, "Cross-platform output parity").
#
# Programs, setup sheets and generated Gerber/Excellon files are hashed as they are. JSON files
# (project, steps, tools, manifest) carry random layer, tool and step UUIDs, so every UUID is
# replaced by a placeholder numbered in order of appearance, and every SHA-256 value (which depends
# on those files) by "<sha256>", before hashing.
set -euo pipefail
repo_root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
python3 "$repo_root/app/generate-checks.py"
CUPRIA_AIR_SAMPLE_DIR="$out/air-sensor-job" CUPRIA_KICAD_EXAMPLE_DIR="$out/kicad-led-badge" \
  swift run --package-path "$repo_root/app" CopperChecks "$out/report.json" > "$out/checks.log" 2>&1
tail -n 1 "$out/checks.log"
swift build --package-path "$repo_root/app" --product cupria-cli >> "$out/checks.log" 2>&1
"$(swift build --package-path "$repo_root/app" --show-bin-path)/cupria-cli" plan \
  "$repo_root/examples/kicad-led-badge" --machine carvera-air --out "$out/cli-job" > /dev/null
python3 -I - "$out" <<'PY'
import hashlib, pathlib, re, sys
root = pathlib.Path(sys.argv[1])
uuid = re.compile(r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}")
sha = re.compile(r"\b[0-9a-f]{64}\b")
for path in sorted(p for d in ("air-sensor-job", "kicad-led-badge", "cli-job") for p in (root / d).rglob("*") if p.is_file()):
    data = path.read_bytes()
    note = ""
    if path.suffix in (".json", ".cupria"):
        seen = {}
        text = uuid.sub(lambda m: "<uuid-%d>" % seen.setdefault(m.group(0).upper(), len(seen)), data.decode("utf-8"))
        data = sha.sub("<sha256>", text).encode("utf-8")
        note = "  (UUIDs and hashes normalised)"
    print(hashlib.sha256(data).hexdigest(), path.relative_to(root).as_posix() + note)
PY
