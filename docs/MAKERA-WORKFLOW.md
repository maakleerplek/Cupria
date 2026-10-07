# Makera PCB workflow and Cupria integration

Research date: 5 October 2026; official feeds/example rechecked 6 October 2026. Primary references are linked below. No machine was connected, jogged, probed or started during development.

## Carvera Air versus Carvera

The Air uses operator-assisted quick tool changes. The original Carvera uses an automatic magazine. Both get an ordered job with `M6 Tn`, but the human setup instructions differ. The active profile and change mode are visible and editable. Air must never be presented as unattended ATC.

Carvera programs use their own dialect. The firmware refuses `M6` while the spindle runs, ignores `M6 Tn` for the active tool and probes the new tool's length after the operator confirms; `T0` is the wireless probe. A Carvera program therefore has one preamble naming the machine, and each tool change is `G0 Z<safe>`, `M5`, a `(TOOL CHANGE: Tn …)` comment, `M6 Tn`, `M3 S…` and a two-second `G4 S2` spin-up (`G4 S` is seconds in Smoothieware; `G4 P` depends on `grbl_mode`). The program ends with `M5` and `M30` once. Cupria blocks a job when two cutters share a T-number or when a Carvera cutter is T0.

Cupria's Makera library starts with the example's 30° / 0.2 mm engraving tool, 0.8 mm corn bit, a matching drill, and an optional mask remover. Tool numbers are editable assignments, not a claim that every machine's magazine is loaded identically. A V-bit's cutting width is computed from its tip, angle and operation depth; it is not assumed to remain 0.2 mm below the tip.

| Tool family | Spindle | XY feed | Plunge | Preset interpretation |
|---|---:|---:|---:|---|
| 0.2 mm / 30° engraving | 12,000 RPM | 500 mm/min | 200 mm/min | Makera PCB table; 0.1 mm stepdown |
| 0.8 mm corn bit | 12,000 RPM | 500 mm/min | 300 mm/min | Makera PCB table; 0.3 mm stepdown |
| PCB drill | 10,000 RPM | 1,000 mm/min | 200 mm/min | Tool diameter must match the drill layer; 0.5 mm stepdown is Cupria’s conservative default (the cited 0.8 mm drill table lists 1 mm); editable |
| Mask remover | 6,000 RPM | 400 mm/min | 200 mm/min | Optional tool, verify cured mask and actual depth |

These are source-based starting presets, not measured Cupria cutting results. The stock thickness and breakthrough depth must be verified. The profile's 12,000 RPM / 2,000 mm/min limits are conservative configurable job limits, not full machine specifications.

See the current [Air quickstart](CARVERA-AIR-QUICKSTART-NL.md) for the one-click recipe, complete planner and verifiable export package.

## Guided sequence

1. Import the board: a KiCad output folder or zip (recognised as one board: F.Cu, Edge.Cuts, PTH and NPTH drills, F.Mask, thickness from the `.gbrjob`; `examples/kicad-led-badge/` is a sample set), or loose copper, drill and outline files. Verify dimensions and inspect the selected side. **Plan all toolpaths** then builds the whole job, in two stages.
2. Enter stock width, height and measured thickness. Set the exported board offset; optionally place artwork 3 mm from the stock edges. Cupria never invents an anchor-coordinate offset.
3. Select the machine and populate tools. Check cutter identity, physical diameter, collars, number/slot and feeds.
4. Build isolation/clearing/drilling/outline steps. Mixed drill diameters must first be split, and slots use a smaller end mill. Cutout is last so the workpiece remains held.
5. Inspect geometric findings, witness positions and residual material. These checks are not netlist/electrical DRC.
6. For Makera, normally choose controller leveling. Fit the proper probe, establish XY/Z and map the complete machining area in Carvera Controller. Alternatively import a measured complete CSV map into Cupria. Using both compensation methods is rejected.
7. Export a fresh job folder containing either one program with M6 tool changes (`00_complete_job.nc`, the default on M6 machines) or one numbered file per step, plus `SETUP.txt`, tools, ordered steps and the project snapshot. Only enabled steps are exported, and only the chosen output is written.

   A job can have two stages (before and after the solder mask; a step's stage defaults from its operation). The mask openings come from the board's F.Mask layer (its pad openings); without one they follow the copper pads. Applying and curing the mask is done by the operator at the pause, without moving the board. One program still covers the whole job: at the stage boundary it writes a `PAUSE FOR SOLDER MASK` comment followed by the mandatory M6 of the next tool, and the controller waits for your confirmation there. That only pauses when stage 2 starts with a different tool than stage 1 ends with; otherwise Cupria refuses the combined output. "One program per stage" writes `01_machining.nc` and `02_after-mask.nc`, one file per step writes `S1_01_T2.nc`, `S2_01_T5.nc`, and so on. `SETUP.txt` and `manifest.json` list every stage and the work between them. The pause behaviour has not been tried on a real machine.

   Steps also know about each other (`ProcessContext`). Copper clearing leaves alone the area that an enabled, through-cutting hole, slot or inner cut-out step removes anyway, and a drill hit lying completely inside a larger milled hole or slot is skipped. Each step reports what that saved ("Skips 4 holes · −0.5 min" on the LED badge). Switch it off per step with the "skip through-cuts" option (`JobOptions.skipThroughCuts`).
8. In Carvera Controller, upload and inspect the NC, configure work zero and detection, verify workholding/dust collection, and follow the machine's tool-change and calibration prompts. Only the operator starts execution.

A baked map is in work coordinates, so changing placement may move the paths outside its measured area; generation then stops. Safe Z must exceed the highest mapped surface. Compensation subdivides XY cuts and interpolates Z, rather than only correcting endpoints.

## Other machines and Makera models

Generic/GRBL exports separate tool files without M6. LinuxCNC supports a configured M6 path. The profile system allows editable travel/feed/RPM limits and manual/automatic change modes; it does not assume all controllers accept one dialect.

Other Makera models (including Z1) require model/firmware-specific validation before receiving a named preset. Selecting a similar capability profile is not hardware certification. Direct network/USB control, tool-setter state and machine-side probing remain in the manufacturer controller.

## Sources

- [Air LED PCB example](https://wiki.makera.com/en/Air/Manual/Air-LED-Light): workholding, anchor setup, example cutters, leveling and process order.
- [Air controller manual](https://wiki.makera.com/en/Air/Manual/Air-software): upload, task settings and operator tool changes.
- [Carvera controller manual](https://wiki.makera.com/en/carvera/manual/software): automatic tool and calibration workflow.
- [Makera speeds and feeds](https://wiki.makera.com/en/speeds-and-feeds): PCB column, per-tool starting feeds and depth increments.
- [Supported codes](https://wiki.makera.com/en/supported-codes): M6 Tn and supported motion/spindle commands.
- [Air toolkit](https://wiki.makera.com/Air/Manual/toolkit): wired probe, collars and spindle collets.

Open acceptance: actual Air manual changes, Carvera magazine/ATC behavior, controller file interpretation, tool-length calibration, both leveling methods and physical PCB results need controlled hardware tests. No firmware compatibility beyond the cited documentation is asserted.
