"use strict";
// Checks the preview's G-code reader. Run by scripts/check-local.sh when node is installed.
const assert = require("node:assert"), fs = require("node:fs"), path = require("node:path");
const { parsePrograms, moveAt, MOVE } = require("../Sources/CupriaCLI/web/gcode.js");
const at = (p, i, key) => p.data[i * MOVE.size + MOVE[key]];

const p = parsePrograms(["G21\n(Step 2: Drill)\nM6 T4\nM3 S1000\nG4 S2\nG0 X10 Y0\nG0 Z1\nG1 Z-1 F60\nG1 X40\nX40 Y60 F120\nG0 Z5\nM30\n"], 600);
assert.deepEqual(p.unknown, []);
assert.equal(p.count, 5); // the approach from an unknown position is not drawn
assert.equal(at(p, 1, "step"), 1);
assert.equal(at(p, 1, "tool"), 4);
assert.equal(at(p, 2, "x1"), 40);
assert.equal(at(p, 3, "y1"), 60); // modal G1
assert.ok(Math.abs(at(p, 3, "end") - (1 / 600 + 2 / 60 + 30 / 60 + 60 / 120)) < 1e-9);
assert.equal(moveAt(p, 0), 0);
assert.equal(moveAt(p, p.minutes), p.count);
// Anything it cannot draw is named.
for (const [code, name] of [["G2 X1 Y1 I1 J0", "G2"], ["G20", "G20"], ["G91", "G91"], ["M98 P1", "M98"], ["G1 X1 #5", "G1 X1 #5"]]) {
  assert.ok(parsePrograms(["G0 X0 Y1\n" + code], 600).unknown.some((u) => u.startsWith(name)), code);
}
// A job the engine exported: everything is understood, and the cuts lie where the setup sheet says.
const folder = path.join(__dirname, "../../examples/carvera-air-sensor");
const job = parsePrograms([fs.readFileSync(path.join(folder, "00_complete_job.nc"), "utf8")], 2000);
assert.deepEqual(job.unknown, []);
assert.ok(job.count > 1000);
const sheet = fs.readFileSync(path.join(folder, "SETUP.txt"), "utf8");
const [, minX, maxX] = /X([\d.]+)…([\d.]+)/.exec(sheet).map(Number);
let low = Infinity, high = -Infinity;
for (let i = 0; i < job.count; i++) if (at(job, i, "feed")) { low = Math.min(low, at(job, i, "x1")); high = Math.max(high, at(job, i, "x1")); }
assert.ok(low >= minX && high <= maxX && low - minX < 1 && maxX - high < 1, `${low}…${high} against ${minX}…${maxX}`);
console.log("Preview G-code reader checks passed.");
