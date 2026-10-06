# Workflow and usability review — 5 October 2026

## Problem and implemented flow

The original workspace required operators to coordinate geometry, cutter settings and exported files manually. Fabrication now gives the job a persistent setup and ordered operations, with machine limits, per-tool feeds, editable layer/tool/depth assignments, manufacturing findings and an export snapshot. Each step can be renamed, reordered, disabled or removed. Raw enum names have been replaced by task-oriented operation labels.

The ten improvements and their acceptance criteria are listed in [IMPLEMENTATION-PLAN.md](IMPLEMENTATION-PLAN.md). They are separate stacked PRs, each based on the previous improvement. The native UI integrates their modules in PR 10. This is an implementation review, not a completed usability study.

| Stage | Implemented behavior | Remaining usability acceptance |
|---|---|---|
| Import | Existing Gerber/Excellon/SVG/DXF plus macro flashes, transforms, G74 and bounded image/PDF artwork | Real customer corpus; complex formats; role detection |
| Setup | Stock, placement, machine limits, controller or offline leveling | Fixture/clamp visualization; actual work-origin evaluation |
| Tools | Persistent editable cutters with provenance, V-bit width and per-tool feeds | Operator evaluation of preset loading, assignments and units |
| Job | Layer/tool/depth per step, suggestions, reordering, disable/delete | Full GUI exercise and discoverability; staged simulation |
| Checks | Clearance, edge, drill/annular findings with witness coordinates | Independent reference cases; not electrical/netlist DRC |
| Artwork | Panel/flip, numeric alignment, registration holes, actual cutout, rest clearing, thieving, masks, markers, QR and film | Interactive placement; clearer grouping on small screens |
| Export | NC plus setup sheet, project, machine/tools and steps in a new folder | Controller interpretation and operator/hardware acceptance |

## Code-review fixes

- Job exports are invalidated after project/setup changes. Asynchronous builds reject a result if its source project changed.
- Manufacturing results also reject stale rule or layer selections, not only stale project geometry.
- Saved job steps expose layer, tool, depth and enabled state so correcting an assignment does not require rebuilding the list.
- Export refuses an existing directory and saves the project snapshot with the NC files.
- Double leveling, unmatched drill sizes, out-of-bounds paths, missing assignments and premature board cutout stop generation with an explanation.

- Follow-up PR 12 carries the configured retract height into every NC file, including the combined header, and exposes it in Setup and the setup sheet. Regression cases reject invalid tool/operation pairs and a drill applied to lateral geometry.

## Local validation

`audit/workflow-core-tests.json`: 92 passing test functions, including one optional reference-export function. The complete-job regression builds isolation → drilling → tabbed outline with a height map, checks tool order T2/T4/T3, spindle stop and retract before M6, one final M2, Carvera instructions and GRBL files without M6. Export round-trip and overwrite protection are checked separately. QR film is decoded by Vision from its generated PDF.

The native SwiftUI/AppKit application builds locally. XCTest requires full Xcode and was not rerun on this Command Line Tools-only host; the generated assertion runner executes the same test functions. GitHub Actions is disabled and no hosted CI is used for this final integration.

## GUI and hardware evidence limits

The earlier baseline audit exercised 24 native operations and selected FlatCAM workflows. The new Fabrication workspace has **not** passed GUI acceptance: selecting the test app through native automation returns `Sky Computer Use native pipe closed before response`. Retrying did not restore it. Compilation and core tests are not substitutes for interaction/visual review. No machine has been connected or cut a PCB.

Pending GUI checks: all six pages at small/large window sizes; keyboard/VoiceOver; tool edits; existing step edits; invalid inputs; document undo/save/reopen; CSV import; findings visualization; artwork utilities; preview refresh; exported-folder contents; error recovery. Pending hardware checks are in [MAKERA-WORKFLOW.md](MAKERA-WORKFLOW.md).

## Expected PCB CAM capabilities still open

Full Gerber conformance, lossless vector import, complete editing tools, net-aware verification, fixture-aware simulation, interactive two-sided setup, optimized travel, calibrated film, solder paste, scripting, and broader controller/device validation remain on [the roadmap](../ROADMAP.md). The current evidence does not justify claiming complete FlatCAM parity or superior usability across all workflows.
