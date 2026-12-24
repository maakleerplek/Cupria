"use strict";
{
const $ = (id) => document.getElementById(id);
/** Text always goes in as text: names come from files. */
function el(tag, props = {}, ...children) {
  const node = Object.assign(document.createElement(tag), props);
  node.append(...children);
  return node;
}
const mm = (v, digits = 2) => Number(v).toFixed(digits).replace(/\.?0+$/, "");
const clock = (minutes) => {
  const s = Math.round(minutes * 60);
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
};
// Told apart on copper and on the dark ground, also by people who do not see red and green apart.
/** The engine names the command-line flag; here it is a checkbox. */
const plain = (text) => text.replace(/(without )?--flip/, (_, w) => `${w || ""}“Mirror for the bottom side”`);
const COLOURS = ["#4cc9f0", "#ffe066", "#b388ff", "#63e6be", "#ff9ecd", "#ffffff", "#74a9ff", "#c5e478", "#ffb3a7", "#8be9fd", "#d0bfff", "#ffd8a8"];

let board = null;      // what the server imported
let setup = null;      // FabricationSetup, edited in place
let job = null;        // last finished plan
let program = null;    // its G-code as moves
let chunks = [];       // cached paths of those moves
let artwork = [];      // cached paths of the layers
let hidden = new Set();// steps switched off in the preview
let stale = false, polling = 0, gapIndex = -1, clockNow = 0;
let view = "paths", scale = 5, panX = 0, panY = 0;

// MARK: Server

async function api(path, options = {}) {
  let response;
  try {
    response = await fetch(path, { ...options, headers: { "X-Cupria": "1", "Content-Type": "application/json" } });
  } catch { throw new Error("Cupria is not running any more. Start cupria-cli serve again."); }
  if (!response.ok) {
    const body = await response.json().catch(() => ({}));
    throw Object.assign(new Error(body.error || `The server answered ${response.status}.`), { issues: body.issues });
  }
  return response;
}
const json = async (path, options) => (await api(path, options)).json();
let noticeTimer;
function notice(text, bad = false) {
  clearTimeout(noticeTimer);
  $("notice").textContent = text;
  $("notice").className = bad ? "bad" : "";
  $("notice").hidden = !text;
  if (text && !bad) noticeTimer = setTimeout(() => notice(""), 4000);
}

// MARK: Opening a board

// Files next to a KiCad project that are never fabrication output.
const SKIP = /\.(kicad_\w+|step|stp|wrl|pdf|png|jpe?g|svg|dxf|bak|lck|py|csv|html|zip~?|DS_Store)$/i;
async function readFolder(entry, out) {
  if (entry.isFile) {
    out.push(await new Promise((ok, no) => entry.file(ok, no)));
  } else if (entry.isDirectory && !entry.name.startsWith(".")) {
    const reader = entry.createReader();
    for (;;) { // a reader returns at most 100 entries at a time
      const part = await new Promise((ok, no) => reader.readEntries(ok, no));
      if (!part.length) break;
      for (const child of part) await readFolder(child, out);
    }
  }
}
async function openFiles(files, fromFolder) {
  let chosen = [...files].filter((f) => !f.name.startsWith("."));
  if (chosen.length === 1 && /\.kicad_pcb$/i.test(chosen[0].name)) {
    notice("This is the KiCad design itself. Export its Gerber and drill files first, then open those.", true);
    return;
  }
  if (fromFolder) chosen = chosen.filter((f) => !SKIP.test(f.name));
  if (!chosen.length) { notice("There are no fabrication files in this selection.", true); return; }
  notice("Reading the board…");
  try {
    const list = await Promise.all(chosen.map(async (f) => ({ name: f.name, data: await base64(f) })));
    await accept(await json("/api/board", { method: "POST", body: JSON.stringify({ files: list }) }));
  } catch (error) { notice(error.message, true); }
}
const base64 = (file) => new Promise((ok, no) => {
  const reader = new FileReader();
  reader.onload = () => ok(reader.result.slice(reader.result.indexOf(",") + 1));
  reader.onerror = () => no(new Error(`${file.name} could not be read.`));
  reader.readAsDataURL(file);
});
async function accept(received, keepSide = false) {
  board = received;
  clearJob();
  notice("");
  const s = board.summary;
  $("board-name").textContent = s.name;
  document.title = `${s.name} – Cupria`;
  const facts = [
    ["Size", s.width ? `${mm(s.width)} × ${mm(s.height)} mm` : "unknown"],
    ["Thickness", s.thickness ? `${mm(s.thickness)} mm` : "not in the files"],
    ...s.holes.map((h) => [
      `Ø${mm(h.diameter, 3)} mm${h.plated === false ? ", unplated" : ""}`,
      [h.count && `${h.count} holes`, h.slots && `${h.slots} slots`].filter(Boolean).join(", "),
    ]),
  ];
  $("facts").replaceChildren(...facts.flatMap(([k, v]) => [el("dt", { textContent: k }), el("dd", { textContent: v })]));
  $("layers").replaceChildren(...s.layers.map((l) =>
    el("li", {}, el("span", { textContent: l.file || l.name }), el("span", { textContent: l.role }))));
  $("ignored").hidden = !s.ignoredFiles.length;
  $("ignored").firstChild.textContent = `${s.ignoredFiles.length} files not used`;
  $("ignored").lastChild.replaceChildren(...s.ignoredFiles.map((f) => el("li", { textContent: f })));
  $("board-info").hidden = false;
  $("empty").hidden = true;
  $("plan").disabled = false;
  if (!keepSide) { $("side").value = ""; $("flip").checked = false; }
  if (s.thickness) $("thickness").value = mm(s.thickness, 3);
  if (s.copperSide === "bottom" && !keepSide) $("flip").checked = true;
  artwork = board.artwork.map(cache);
  readForm();
  fit();
}

// MARK: Settings

async function chooseMachine(id) {
  const fresh = await json(`/api/setup?machine=${encodeURIComponent(id)}`);
  if (setup) { // keep what belongs to the user, not to the machine
    fresh.setup.tools = setup.tools;
    fresh.setup.stockWidth = setup.stockWidth;
    fresh.setup.stockHeight = setup.stockHeight;
    fresh.setup.thickness = setup.thickness;
  }
  useSetup(fresh.setup, fresh.retractHeight);
}
function useSetup(value, retract) {
  setup = value;
  $("machine").value = setup.machine.id;
  $("stock-width").value = mm(setup.stockWidth, 3);
  $("stock-height").value = mm(setup.stockHeight, 3);
  $("thickness").value = mm(setup.thickness, 3);
  if (retract) $("retract").value = mm(retract, 3);
  $("leveling").checked = setup.controllerLeveling;
  $("leveling").disabled = !setup.machine.controllerLeveling;
  $("output").value = setup.output || "";
  showTools();
}
const KINDS = { endMill: "End mill", vBit: "V-bit", drill: "Drill", maskRemover: "Mask remover" };
function showTools() {
  $("tools").replaceChildren(...setup.tools.map((tool, index) => {
    const field = (label, key, className = "", step = "any") => {
      const number = typeof tool[key] === "number";
      const input = el("input", { type: number ? "number" : "text", step, min: number ? "0" : "", value: tool[key], required: true });
      input.addEventListener("input", () => { tool[key] = number ? input.valueAsNumber : input.value; });
      return el("label", { className }, label, input);
    };
    const kind = el("select", {}, ...Object.entries(KINDS).map(([value, text]) => el("option", { value, textContent: text })));
    kind.value = tool.kind;
    kind.addEventListener("change", () => { tool.kind = kind.value; showTools(); });
    const remove = el("button", { type: "button", textContent: "Remove", className: "all" });
    remove.addEventListener("click", () => { setup.tools.splice(index, 1); showTools(); changed(); });
    return el("fieldset", {},
      field("Number", "number", "", "1"), field("Name", "name", "wide"),
      el("label", { className: tool.kind === "vBit" ? "" : "wide" }, "Kind", kind),
      field(tool.kind === "vBit" ? "Tip, mm" : "Diameter, mm", "diameter"),
      ...(tool.kind === "vBit" ? [field("Angle, °", "angle")] : []),
      field("Feed, mm/min", "feed"), field("Plunge, mm/min", "plunge"), field("Speed, rpm", "rpm", "", "1"),
      field("Depth per pass, mm", "stepDown", "all"), remove);
  }));
}
function readForm() {
  if (!setup) return;
  setup.stockWidth = $("stock-width").valueAsNumber;
  setup.stockHeight = $("stock-height").valueAsNumber;
  setup.thickness = $("thickness").valueAsNumber;
  setup.controllerLeveling = $("leveling").checked;
  if ($("output").value) setup.output = $("output").value; else delete setup.output;
  draw();
}
const OPTIONS = ["side", "holes", "tabs", "mask", "clearing", "retract"];
const valueOf = (id) => ($(id).type === "checkbox" ? $(id).checked : $(id).value);
function remember() {
  try {
    const options = Object.fromEntries(OPTIONS.filter((id) => id !== "side").map((id) => [id, valueOf(id)]));
    localStorage.setItem("cupria", JSON.stringify({ setup, options }));
  } catch { /* private window: settings are not kept */ }
}
/** Any change after planning: the job on screen no longer matches the settings. */
function changed() {
  readForm();
  remember();
  if (job && !stale) { stale = true; showStale(); }
}
function showStale() {
  $("stale").hidden = !stale;
  for (const button of $("links").children) button.disabled = stale;
}

// MARK: Planning

async function startPlan() {
  if (!$("settings").reportValidity()) return;
  readForm();
  remember();
  clearJob();
  const mask = $("mask").value;
  busy(true);
  try {
    const body = {
      setup, retractHeight: $("retract").valueAsNumber, flip: $("flip").checked, clearing: $("clearing").checked,
      holes: $("holes").value, tabs: $("tabs").valueAsNumber,
      ...($("side").value && { side: $("side").value }), ...(mask && { mask: mask === "yes" }),
    };
    await json("/api/plan", { method: "POST", body: JSON.stringify(body) });
    await follow();
  } catch (error) { busy(false); showProblem(error.message, error.issues); }
}
async function follow() {
  const mine = ++polling;
  busy(true);
  for (let wait = 150; ; wait = Math.min(wait * 1.5, 1000)) {
    const state = await json("/api/plan");
    if (mine !== polling) return;
    if (state.state === "running") {
      $("plan").textContent = `Planning… ${clock(state.seconds / 60)}`;
      await new Promise((ok) => setTimeout(ok, wait));
      if (mine !== polling) return;
      continue;
    }
    if (state.state === "failed") showProblem(state.error, state.issues);
    if (state.state === "done") await showJob(state);
    busy(false);
    return;
  }
}
function busy(on) {
  $("plan").disabled = on || !board;
  if (!on) $("plan").textContent = "Plan job";
  else $("plan").textContent = "Planning…";
  $("cancel").hidden = !on;
}
function clearJob() {
  polling++;
  job = program = null;
  chunks = [];
  stale = false;
  gapIndex = -1;
  hidden = new Set();
  stop();
  if (board) artwork = board.artwork.map(cache);
  for (const id of ["problem", "warnings", "steps", "downloads", "simulation"]) $(id).hidden = true;
  $("job-empty").hidden = false;
  draw();
}
function showProblem(message, issues = []) {
  $("job-empty").hidden = true;
  $("problem").hidden = false;
  $("problem").querySelector("p").textContent = plain(message);
  $("problem").querySelector("ul").replaceChildren(...(issues || []).map((i) => el("li", { textContent: i.message })));
  if (/add a Ø|cutter|end mill|drill/i.test(message)) $("cutters").open = true;
}
async function showJob(state) {
  const texts = await Promise.all(state.report.files.map(async (_, i) => (await api(`/api/job/program/${i}`)).text()));
  job = state;
  program = parsePrograms(texts, state.maxFeed);
  artwork = state.artwork.map(cache);
  job.gapPaths = state.gaps.map((g) => shape([g], true));
  buildChunks();
  const r = state.report;
  const warnings = [...r.warnings];
  if (program.unknown.length) {
    warnings.unshift(`The preview is INCOMPLETE. It cannot draw: ${program.unknown.slice(0, 5).join(", ")}`);
  }
  $("job-empty").hidden = true;
  $("warnings").hidden = !warnings.length;
  $("warnings").querySelector("ul").replaceChildren(...warnings.map((w) =>
    el("li", { textContent: plain(w) })));
  $("next-gap").hidden = !state.gaps.length;
  $("next-gap").textContent = `Show gap 1 of ${state.gaps.length}`;
  $("total").textContent = `About ${Math.round(r.cuttingMinutes)} min of cutting on ${r.machine}, ${r.side} copper. Tools: ${r.toolSequence.map((t) => "T" + t).join(" → ")}.`;
  $("steps").querySelector("ol").replaceChildren(...r.steps.map((s, i) => {
    const box = el("input", { type: "checkbox", checked: !s.skipped, disabled: s.skipped });
    box.addEventListener("change", () => { if (box.checked) hidden.delete(i); else hidden.add(i); draw(); });
    const swatch = el("i");
    swatch.style.background = COLOURS[i % COLOURS.length];
    const note = s.skipped ? "Skipped" : `T${s.toolNumber} ${s.tool}`;
    return el("li", {}, el("label", {}, box, swatch,
      el("span", {}, s.name, el("small", { textContent: [note, ...s.notes].join(". ") })),
      el("time", { textContent: `${mm(s.minutes, 1)} min` })));
  }));
  $("steps").hidden = false;
  const link = (text, path, name, primary) => {
    const button = el("button", { textContent: text, className: primary ? "primary" : "" });
    button.addEventListener("click", () => download(path, name));
    return button;
  };
  const base = board.summary.name.replace(/[^\w-]+/g, "-");
  $("links").replaceChildren(
    link("Download job folder (zip)", "/api/job/zip", `${base}-job.zip`, true),
    ...r.files.map((f, i) => link(`Download ${f}`, `/api/job/program/${i}`, `${base}-${f}`)),
    link("Download setup sheet", "/api/job/setup-sheet", `${base}-SETUP.txt`));
  $("downloads").hidden = false;
  showStale();
  $("simulation").hidden = !program.count;
  setTime(program.minutes);
  fit();
}
async function download(path, name) {
  try {
    const url = URL.createObjectURL(await (await api(path)).blob());
    el("a", { href: url, download: name }).click();
    setTimeout(() => URL.revokeObjectURL(url), 60000);
  } catch (error) { notice(error.message, true); }
}

// MARK: Geometry as cached paths, in millimetres

function shape(list, closed) {
  const path = new Path2D();
  for (const c of list) {
    for (let i = 0; i < c.length; i += 2) i ? path.lineTo(c[i], c[i + 1]) : path.moveTo(c[0], c[1]);
    if (closed) path.closePath();
  }
  return path;
}
function cache(layer) {
  const fill = shape(layer.closed, true);
  const lines = shape(layer.open, false);
  const holes = layer.holes.map((h) => {
    const path = new Path2D();
    path.moveTo(h.x, h.y);
    path.lineTo((h.ex ?? h.x) + 1e-4, h.ey ?? h.y);
    return { path, width: h.d };
  });
  return { role: layer.role, fill, lines, holes };
}
const operationOf = (step) => job.report.steps[step]?.operation;
/** Moves grouped by step and depth, small enough to draw one partly during the simulation. */
function buildChunks() {
  chunks = [];
  const d = program.data, through = 1e-6 - job.report.thickness;
  let now = null;
  for (let i = 0; i < program.count; i++) {
    const o = i * MOVE.size;
    const cuts = d[o + MOVE.feed] === 1 && Math.min(d[o + MOVE.z0], d[o + MOVE.z1]) < 0;
    const deep = cuts && Math.min(d[o + MOVE.z0], d[o + MOVE.z1]) <= through;
    const step = d[o + MOVE.step];
    if (!now || now.step !== step || now.cuts !== cuts || now.deep !== deep || i - now.from >= 1500) {
      now = { step, cuts, deep, from: i, to: i, path: null };
      chunks.push(now);
    }
    now.to = i + 1;
  }
  for (const c of chunks) c.path = trace(c.from, c.to);
}
function trace(from, to, endX, endY) {
  const path = new Path2D(), d = program.data;
  let x = NaN, y = NaN;
  for (let i = from; i < to; i++) {
    const o = i * MOVE.size;
    if (d[o] !== x || d[o + 1] !== y) path.moveTo(d[o], d[o + 1]);
    x = d[o + MOVE.x1]; y = d[o + MOVE.y1];
    const last = i === to - 1 && endX !== undefined;
    // A plunge has no length; a hair of it makes the round line end draw the cutter.
    path.lineTo((last ? endX : x) + (x === d[o] && y === d[o + 1] ? 1e-4 : 0), last ? endY : y);
  }
  return path;
}

// MARK: Drawing

const canvas = $("canvas"), ctx = canvas.getContext("2d");
let queued = false;
function draw() {
  if (!queued) { queued = true; requestAnimationFrame(() => { queued = false; paint(); }); }
}
function paint() {
  const ratio = devicePixelRatio || 1, w = canvas.clientWidth, h = canvas.clientHeight;
  if (canvas.width !== Math.round(w * ratio) || canvas.height !== Math.round(h * ratio)) {
    canvas.width = Math.round(w * ratio);
    canvas.height = Math.round(h * ratio);
  }
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, canvas.width, canvas.height);
  if (!board) return;
  ctx.setTransform(scale * ratio, 0, 0, -scale * ratio, panX * ratio, panY * ratio);
  ctx.lineCap = ctx.lineJoin = "round";
  const px = 1 / scale, result = view === "result" && program;
  const width = job ? job.report.stockWidth : setup?.stockWidth || 100;
  const height = job ? job.report.stockHeight : setup?.stockHeight || 100;
  ctx.fillStyle = result ? "#b8703a" : "#39423f";
  ctx.fillRect(0, 0, width, height);
  ctx.strokeStyle = "#8a9691";
  ctx.lineWidth = px;
  ctx.strokeRect(0, 0, width, height);
  const layers = (role) => artwork.filter((l) => l.role === role);
  if (!result) {
    if ($("show-copper").checked) {
      const wanted = (job ? job.report.side : $("side").value || board.summary.copperSide) === "bottom" ? "Bottom copper" : "Top copper";
      ctx.fillStyle = "#b8703a";
      for (const l of layers(wanted)) ctx.fill(l.fill);
    }
    for (const l of layers("Holes and slots")) for (const hole of l.holes) {
      ctx.strokeStyle = "#14181a";
      ctx.lineWidth = hole.width;
      ctx.stroke(hole.path);
    }
    for (const l of layers("Board outline")) {
      ctx.strokeStyle = "#9aa5a1";
      ctx.lineWidth = 1.5 * px;
      ctx.stroke(l.fill);
      ctx.stroke(l.lines);
    }
  }
  if (program) paintProgram(px, result);
  if ($("show-mask").checked) {
    const wanted = (job ? job.report.side : board.summary.copperSide) === "bottom" ? "Bottom solder mask" : "Top solder mask";
    ctx.strokeStyle = "#63e6be";
    ctx.lineWidth = px;
    for (const l of layers(wanted)) ctx.stroke(l.fill);
  }
  if (job) paintGaps(px);
  if (program && clockNow < program.minutes) paintCutter(px);
}
function paintProgram(px, result) {
  const current = moveAt(program, clockNow), rapids = $("show-rapids").checked;
  const cut = (c, path) => {
    const width = job.cuts[c.step]?.diameter || 0;
    if (!c.cuts) {
      if (!rapids || result) return;
      ctx.strokeStyle = "#ffffff55";
      ctx.lineWidth = 0.7 * px;
    } else if (result) {
      // Laminate where copper went, the ground where the cut goes through, bright where mask went.
      ctx.strokeStyle = operationOf(c.step) === "maskOpening" ? "#ffd9ac" : c.deep ? "#23292b" : "#d8cda4";
      ctx.lineWidth = width;
    } else {
      ctx.strokeStyle = COLOURS[c.step % COLOURS.length];
      ctx.lineWidth = 1.3 * px;
    }
    ctx.stroke(path);
  };
  const end = clockNow >= program.minutes ? program.count : current;
  // Through cuts last: they remove whatever else is there.
  for (const deep of result ? [false, true] : [null]) {
    for (const c of chunks) {
      if (c.from > end) break;
      if (hidden.has(c.step) || (deep !== null && c.deep !== deep)) continue;
      if (c.to <= end) cut(c, c.path);
      else if (end < program.count) { const p = positionNow(); cut(c, trace(c.from, end + 1, p.x, p.y)); }
    }
  }
}
function positionNow() {
  const d = program.data, i = Math.min(moveAt(program, clockNow), program.count - 1), o = i * MOVE.size;
  const start = i ? d[o - MOVE.size + MOVE.end] : 0, length = d[o + MOVE.end] - start;
  const f = length > 0 ? Math.min(1, Math.max(0, (clockNow - start) / length)) : 1;
  return {
    x: d[o] + (d[o + 3] - d[o]) * f, y: d[o + 1] + (d[o + 4] - d[o + 1]) * f, z: d[o + 2] + (d[o + 5] - d[o + 2]) * f,
    step: d[o + MOVE.step], tool: d[o + MOVE.tool], rapid: d[o + MOVE.feed] === 0,
  };
}
function paintCutter(px) {
  const p = positionNow(), radius = Math.max((job.cuts[p.step]?.diameter || 0.2) / 2, 4 * px);
  ctx.beginPath();
  ctx.arc(p.x, p.y, radius, 0, 7);
  ctx.fillStyle = p.z < 0 ? "#ff4d4dcc" : "#ffffff66";
  ctx.fill();
  ctx.strokeStyle = "#fff";
  ctx.lineWidth = 1.5 * px;
  ctx.stroke();
}
function paintGaps(px) {
  ctx.fillStyle = "#ff3b30";
  ctx.strokeStyle = "#ff3b30";
  for (const [i, gap] of job.gapPaths.entries()) {
    ctx.fill(gap);
    const [x, y] = middle(job.gaps[i]);
    ctx.lineWidth = (i === gapIndex ? 3 : 1.5) * px;
    ctx.beginPath();
    ctx.arc(x, y, (i === gapIndex ? 16 : 7) * px, 0, 7);
    ctx.stroke();
  }
}
function middle(flat) {
  let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity;
  for (let i = 0; i < flat.length; i += 2) {
    x0 = Math.min(x0, flat[i]); x1 = Math.max(x1, flat[i]); y0 = Math.min(y0, flat[i + 1]); y1 = Math.max(y1, flat[i + 1]);
  }
  return [(x0 + x1) / 2, (y0 + y1) / 2];
}

// MARK: Zoom and pan

function show(x0, y0, x1, y1) {
  const w = canvas.clientWidth, h = canvas.clientHeight;
  scale = Math.min(20000, Math.max(0.2, 0.92 * Math.min(w / (x1 - x0), h / (y1 - y0))));
  panX = w / 2 - ((x0 + x1) / 2) * scale;
  panY = h / 2 + ((y0 + y1) / 2) * scale;
  draw();
}
function fit() {
  if (!board) return;
  if (job) { const b = job.report.cuttingBounds; show(b.minX - 1, b.minY - 1, b.maxX + 1, b.maxY + 1); return; }
  show(0, 0, (board.summary.width || 100) + 6, (board.summary.height || 80) + 6);
}
function zoom(factor, x = canvas.clientWidth / 2, y = canvas.clientHeight / 2) {
  const next = Math.min(20000, Math.max(0.2, scale * factor));
  panX = x - ((x - panX) * next) / scale;
  panY = y - ((y - panY) * next) / scale;
  scale = next;
  draw();
}
canvas.addEventListener("wheel", (e) => {
  e.preventDefault();
  zoom(Math.exp(-e.deltaY * (e.deltaMode ? 0.05 : 0.0015)), e.offsetX, e.offsetY);
}, { passive: false });
canvas.addEventListener("pointerdown", (e) => canvas.setPointerCapture(e.pointerId));
canvas.addEventListener("pointermove", (e) => {
  if (e.buttons) { panX += e.movementX; panY += e.movementY; draw(); }
  if (board) $("cursor").textContent = `X ${((e.offsetX - panX) / scale).toFixed(2)}  Y ${((panY - e.offsetY) / scale).toFixed(2)} mm`;
});
canvas.addEventListener("pointerleave", () => { $("cursor").textContent = ""; });
canvas.addEventListener("keydown", (e) => {
  const step = { ArrowLeft: [60, 0], ArrowRight: [-60, 0], ArrowUp: [0, 60], ArrowDown: [0, -60] }[e.key];
  if (step) { panX += step[0]; panY += step[1]; draw(); }
  else if (e.key === "+" || e.key === "=") zoom(1.3);
  else if (e.key === "-") zoom(1 / 1.3);
  else if (e.key === "0") fit();
  else return;
  e.preventDefault();
});
const sizeWatcher = new ResizeObserver(draw);
sizeWatcher.observe(canvas);

// MARK: Simulation

let playing = 0, before = 0;
function setTime(minutes) {
  clockNow = Math.min(program.minutes, Math.max(0, minutes));
  $("time").value = program.minutes ? (clockNow / program.minutes) * 10000 : 0;
  const p = positionNow(), step = job.report.steps[p.step];
  const finished = clockNow >= program.minutes;
  $("readout").textContent = finished
    ? `Finished. ${clock(program.minutes)} of motion, without tool changes and probing.`
    : `${clock(clockNow)} of ${clock(program.minutes)}   ${step ? step.name : ""}   T${p.tool}   X ${p.x.toFixed(2)}  Y ${p.y.toFixed(2)}  Z ${p.z.toFixed(2)}${p.rapid ? "   rapid" : ""}`;
  [...$("steps").querySelectorAll("li")].forEach((li, i) => li.classList.toggle("now", !finished && i === p.step));
  draw();
}
function tick(now) {
  if (!playing) return;
  setTime(clockNow + ((now - before) / 60000) * +$("speed").value);
  before = now;
  if (clockNow >= program.minutes) stop(); else playing = requestAnimationFrame(tick);
}
function stop() {
  cancelAnimationFrame(playing);
  playing = 0;
  $("play").textContent = "Play";
}
$("play").addEventListener("click", () => {
  if (playing) { stop(); return; }
  if (clockNow >= program.minutes) setTime(0);
  $("play").textContent = "Pause";
  before = performance.now();
  playing = requestAnimationFrame(tick);
});
$("time").addEventListener("input", () => { stop(); setTime(($("time").value / 10000) * program.minutes); });

// MARK: Controls

$("open-files").addEventListener("click", () => $("files").click());
$("empty-open").addEventListener("click", () => $("files").click());
$("open-folder").addEventListener("click", () => $("folder").click());
for (const id of ["files", "folder"]) {
  $(id).addEventListener("change", () => { openFiles($(id).files, id === "folder"); $(id).value = ""; });
}
$("example").addEventListener("click", async () => {
  try { await accept(await json("/api/board/example", { method: "POST" })); } catch (error) { notice(error.message, true); }
});
addEventListener("dragover", (e) => { e.preventDefault(); document.body.classList.add("dropping"); });
addEventListener("dragleave", (e) => { if (!e.relatedTarget) document.body.classList.remove("dropping"); });
addEventListener("drop", async (e) => {
  e.preventDefault();
  document.body.classList.remove("dropping");
  // Entries are only valid during the event: collect them before waiting.
  const entries = [...e.dataTransfer.items].map((i) => i.webkitGetAsEntry?.()).filter(Boolean);
  const files = [...e.dataTransfer.files];
  if (!entries.length) { openFiles(files, false); return; }
  const found = [];
  try { for (const entry of entries) await readFolder(entry, found); } catch { notice("The folder could not be read.", true); return; }
  openFiles(found, entries.some((x) => x.isDirectory));
});
$("settings").addEventListener("submit", (e) => { e.preventDefault(); startPlan(); });
$("settings").addEventListener("input", (e) => { if (e.target.id !== "machine") changed(); });
$("machine").addEventListener("change", async () => {
  try { await chooseMachine($("machine").value); changed(); } catch (error) { notice(error.message, true); }
});
$("side").addEventListener("change", () => {
  const side = $("side").value || board?.summary.copperSide;
  $("flip").checked = side === "bottom";
  changed();
});
$("cancel").addEventListener("click", async () => {
  polling++;
  busy(false);
  try { await json("/api/plan", { method: "DELETE" }); notice("Planning cancelled."); } catch (error) { notice(error.message, true); }
});
$("add-tool").addEventListener("click", () => {
  const used = new Set(setup.tools.map((t) => t.number));
  let number = 1;
  while (used.has(number)) number++;
  if (number > setup.machine.slots) { notice(`This machine has ${setup.machine.slots} tool numbers, all in use. Remove a cutter first.`, true); return; }
  setup.tools.push({ id: crypto.randomUUID().toUpperCase(), name: "New end mill", number, kind: "endMill", diameter: 0.5, angle: 30, feed: 180, plunge: 60, rpm: 12000, stepDown: 0.2, source: "User settings — verify on your material" });
  showTools();
  changed();
});
$("save-setup").addEventListener("click", () => {
  readForm();
  const url = URL.createObjectURL(new Blob([JSON.stringify(setup, null, 2)], { type: "application/json" }));
  el("a", { href: url, download: "machine-and-tools.json" }).click();
  setTimeout(() => URL.revokeObjectURL(url), 60000);
});
$("load-setup").addEventListener("click", () => $("setup-file").click());
$("setup-file").addEventListener("change", async () => {
  const [file] = $("setup-file").files;
  $("setup-file").value = "";
  try {
    const value = JSON.parse(await file.text());
    if (!value.machine?.id || !Array.isArray(value.tools)) throw 0;
    useSetup(value);
    changed();
    notice(`Loaded ${file.name}.`);
  } catch { notice("This is not a machine-and-tools.json from a Cupria job.", true); }
});
for (const name of ["paths", "result"]) {
  $("view-" + name).addEventListener("click", () => {
    if (name === "result" && !program) { notice("Plan the job first; the result is drawn from its program."); return; }
    view = name;
    for (const other of ["paths", "result"]) $("view-" + other).setAttribute("aria-pressed", other === view);
    draw();
  });
}
for (const id of ["show-copper", "show-mask", "show-rapids"]) $(id).addEventListener("change", draw);
$("fit").addEventListener("click", fit);
$("next-gap").addEventListener("click", () => {
  gapIndex = (gapIndex + 1) % job.gaps.length;
  const [x, y] = middle(job.gaps[gapIndex]);
  show(x - 2, y - 2, x + 2, y + 2);
  $("next-gap").textContent = `Gap ${gapIndex + 1} of ${job.gaps.length}. Show next`;
});

/** Holds a request open: the desktop application stops when its last page is gone. */
async function stay() {
  try {
    const response = await fetch("/api/alive");
    if (response.status !== 200) return; // started from a terminal, which stops it
    const reader = response.body.getReader();
    while (!(await reader.read()).done);
  } catch { /* told below */ }
  notice("Cupria has stopped. Start it again from your applications.", true);
}
stay();

(async () => {
  let saved = null;
  try { saved = JSON.parse(localStorage.getItem("cupria")); } catch { /* start with defaults */ }
  try {
    await chooseMachine(saved?.setup?.machine?.id || "carvera-air");
    if (saved?.setup?.tools) useSetup(saved.setup);
    for (const id of OPTIONS) {
      if (saved?.options?.[id] === undefined) continue;
      if ($(id).type === "checkbox") $(id).checked = saved.options[id]; else $(id).value = saved.options[id];
    }
    const open = await json("/api/board");
    if (open) {
      await accept(open);
      const state = await json("/api/plan");
      // The settings behind a job planned before a reload are not known here: plan again.
      if (state.state === "running") await json("/api/plan", { method: "DELETE" });
    }
  } catch (error) { notice(error.message, true); }
})();
}
