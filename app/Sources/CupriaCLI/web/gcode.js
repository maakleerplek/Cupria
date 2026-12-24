"use strict";
// Reads the exported programs into moves. The preview draws only what is found here, so a command
// that is not understood must be reported, never skipped silently.

/** texts: programs in run order. rapid: mm/min assumed for G0. */
function parsePrograms(texts, rapid) {
  const data = []; // x0 y0 z0 x1 y1 z1 feed? step tool end-time, per move
  const unknown = new Set();
  let step = -1, tool = 0, time = 0;
  const harmlessG = new Set([4, 17, 21, 40, 43, 49, 54, 80, 90, 94]);
  const harmlessM = new Set([0, 1, 2, 3, 5, 6, 7, 8, 9, 30]);
  for (const text of texts) {
    let x = 0, y = 0, z = 0, known = false, motion = null, feed = 0;
    for (const raw of text.split("\n")) {
      const named = /^\(Step (\d+):/.exec(raw);
      if (named) step = +named[1] - 1;
      const line = raw.replace(/\([^)]*\)/g, "").replace(/;.*/, "").trim();
      if (!line || line === "%") continue;
      const words = [...line.matchAll(/([A-Z])\s*(-?\d*\.?\d+)/gi)];
      if (words.map((w) => w[0]).join("").replace(/\s/g, "") !== line.replace(/\s/g, "")) {
        unknown.add(line);
        continue;
      }
      let nx = x, ny = y, nz = z, moves = false, dwell = false;
      for (const [, letter, digits] of words) {
        const value = +digits;
        switch (letter.toUpperCase()) {
          case "G":
            if (value === 0 || value === 1) motion = value;
            else if (!harmlessG.has(value)) unknown.add("G" + digits);
            if (value === 4) dwell = true;
            break;
          case "M":
            if (!harmlessM.has(value)) unknown.add("M" + digits);
            break;
          case "T": tool = value; break;
          case "X": nx = value; moves = true; break;
          case "Y": ny = value; moves = true; break;
          case "Z": nz = value; moves = true; break;
          case "F": feed = value; break;
          case "S": case "H": case "P": case "N": break;
          default: unknown.add(letter + digits);
        }
      }
      if (!moves || dwell) continue;
      if (motion === null) { unknown.add(line); continue; }
      const speed = motion === 1 ? feed : rapid;
      if (!(speed > 0)) { unknown.add(line + " (no feed)"); continue; }
      // The machine's position before the first move is not known; do not draw a line from zero.
      if (!known) { if (nx !== x || ny !== y) known = true; if (motion === 0) { x = nx; y = ny; z = nz; continue; } }
      time += Math.hypot(nx - x, ny - y, nz - z) / speed;
      data.push(x, y, z, nx, ny, nz, motion, step, tool, time);
      x = nx; y = ny; z = nz;
    }
  }
  return { data: Float64Array.from(data), count: data.length / 10, minutes: time, unknown: [...unknown] };
}
const MOVE = { x0: 0, y0: 1, z0: 2, x1: 3, y1: 4, z1: 5, feed: 6, step: 7, tool: 8, end: 9, size: 10 };

/** Index of the move that is running at `minutes`. */
function moveAt(program, minutes) {
  let low = 0, high = program.count;
  while (low < high) {
    const mid = (low + high) >> 1;
    if (program.data[mid * MOVE.size + MOVE.end] <= minutes) low = mid + 1; else high = mid;
  }
  return low;
}
if (typeof module !== "undefined") module.exports = { parsePrograms, moveAt, MOVE };
