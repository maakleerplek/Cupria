# PCB CAM workflow analysis and implementation plan

The 0.1 audit showed a capable geometry workspace but too much manual coordination between layers, tools and output files. A PCB operator needs a reproducible job, a visible material/setup model, tool assignments, actionable errors and a controller handoff. The existing 34-module FlatCAM matrix remains the complete gap register; these ten high-impact improvements do not imply every FlatCAM option is complete.

| Priority / PR | Improvement | User outcome | Acceptance |
|---|---|---|---|
| 1 | Machine profiles and persistent tool library | Select CNC, stock and real cutter once | Version-compatible project decode; V-bit effective diameter; validated tool IDs |
| 2 | Ordered multi-tool job and controller posts | Export a complete job with explicit tool changes | Air manual M6 / Carvera ATC; GRBL separate programs; no raw-copper cutting |
| 3 | Height-map compensation | Consistent engraving depth on bowed stock | Bilinear interpolation, segmented cuts, coverage checks, no double leveling |
| 4 | Manufacturability checks | Find clearance/edge/drill problems before cutting | Geometric witnesses and actionable findings, bounded complexity |
| 5 | Multi-layer panels and two-point registration | Keep both sides and holes aligned | Shared spacing/origin; rigid transform; bottom-side flip and registration holes |
| 6 | Arbitrary board cutouts with tabs | Cut the actual board shape | Stitched outlines, cutter compensation, full-height holding bridges |
| 7 | Multi-tool rest clearing | Large cutter first, small cutter only on remaining areas | Swept-area subtraction and explicit residual material |
| 8 | Gerber macro/transform and G74 import | Open more real fabrication outputs | Independent fixtures; unknown/malformed primitives fail explicitly |
| 9 | Artwork utilities | Copper thieving, markers, pad extraction and mask geometry | Clearances and dimensions checked; originals retained |
| 10 | Guided fabrication workspace and export package | Files → Setup → Tools → Job → Check → Export | All new modules reachable; saved setup; setup sheet; Makera handoff |

Implement one branch/PR per row. Later branches depend on earlier ones, with their immediate predecessor as PR base. Each PR has focused core checks; the integrated UI requires GUI acceptance after row 10 (currently blocked by the native automation connection). Hardware execution requires separate machine validation.

## Research and design decisions

- [Makera Air example](https://wiki.makera.com/en/Air/Manual/Air-LED-Light): secure PCB and wasteboard near anchor 1, prepare the probe and assigned bits, configure controller probing/leveling, then isolation/clearing/drilling/outline. Air changes are operator-assisted; the original Carvera has ATC. Do not describe Air as automatic ATC.
- [Makera controller workflow](https://wiki.makera.com/en/Air/Manual/Air-software): upload NC in Carvera Controller and configure work zero and detection before running. Cupria exports a handoff package; it does not silently start or jog hardware.
- [Official feeds table](https://wiki.makera.com/en/speeds-and-feeds): tool/material-specific starting values, not a universal recipe. Preserve provenance and allow edits. A 30° V-bit's effective diameter depends on depth. Configured profile RPM/feed limits are editable conservative job limits, not a claim of the machine's full specification.
- [Supported codes](https://wiki.makera.com/en/supported-codes): M6 Tn, spindle and standard motion. Probe T0 is managed by the controller's setup; no fabricated probe commands are embedded in cutting jobs.
- [makera-pcb](https://github.com/sthamann/makera-pcb), an independent comparison: staged workflow, per-tool settings and bundled output reduce coordination work. Its machine-control and AI claims are not treated as Cupria validation. No source code is copied.
- [Bantam PCB workflow](https://support.bantamtools.com/hc/en-us/articles/115001829134-Installing-and-Using-the-PCB-Probing-System): surface probing is a distinct setup step; do not mix nominal CAM geometry with physical machine state.

Other Makera models remain custom profiles until their exact controller behavior and tooling are verified. The generic strategy is capability-based (separate files/manual M6/ATC), not a claim that one G-code dialect works on every CNC.

Gerber work follows [Ucamco's specification](https://www.ucamco.com/en/gerber), including macro primitive definitions and transform order. Macro flashes support circle, vector line, center/lower-left line, outline, polygon, moiré and thermal primitives. Blocks and macro-aperture strokes remain explicitly unsupported; this is not full Gerber conformance.
