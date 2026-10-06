# Remaining acceptance work

The development preview is not yet a complete FlatCAM replacement. The historical inventory is in `audit/features-user-stories.csv`; the current implementation delta is in `docs/WORKFLOW-REVIEW.md` and `docs/IMPLEMENTATION-PLAN.md`.

## Implemented in the ten-PR workflow series

Persistent machine/tool setup; multi-tool jobs; offline height maps; geometric manufacturing checks; shared board panels and numeric registration; actual-outline cutouts with bridges; rest machining; Gerber macro flashes/LM/LR/LS/G74; artwork helpers; and the integrated Fabrication workspace. These have focused local core coverage. The new native screens still need GUI acceptance; implementation is not the same as completion.

The next twenty improvements are implemented in PRs #13–32; see `docs/USABILITY-20-NL.md` for per-feature evidence and remaining GUI/hardware acceptance. The Air recipe and complete sensor-board export have a local end-to-end test.

## Interoperability and correctness

- A diverse real-world Gerber/Excellon corpus with independently verified output.
- Gerber aperture blocks, macro-aperture strokes, legacy transforms and broader specification conformance.
- Advanced SVG/DXF entities and lossless vector PDF import.
- Net-aware/electrical DRC, independent annular-ring verification and complex nested-outline cases.
- More controller postprocessors, optimization and reference comparisons beyond synthetic fixtures.

## Workflow completion

- Interactive canvas alignment; fixture/clamp and tab placement controls.
- Full Gerber/geometry/drill editing parity, solder paste, calculators and scripting/Tcl compatibility.
- Negative/mirrored/calibrated film controls; large high-resolution raster workflows.
- Extend cooperative cancellation to all native geometry calls; profile memory and large imported boards.
- Generic CNC profiles require validation against each controller; other Makera models need verified presets.

## Usability and release validation

- Restore native GUI automation; exercise all six Fabrication pages, invalid inputs, undo, persistence and export.
- Keyboard/VoiceOver, light mode, small displays, trackpad and multi-file drag/drop checks.
- Real operator evaluation, Air manual changes, Carvera ATC, leveling and physical PCB results.
- Developer ID signing/notarization and Intel validation if required.

A feature is complete only when implemented, covered by meaningful core checks, exercised through its GUI and documented with limitations. All tests/builds run locally; GitHub Actions remains disabled.
