# Remaining acceptance work

The preview is useful for evaluation, but the original request for complete FlatCAM coverage remains unfinished. The detailed feature-by-feature status lives in `audit/Verslag.html` and `audit/features-user-stories.csv`.

## Interoperability and correctness

- A diverse real-world Gerber/Excellon corpus with independently verified output.
- Aperture macros, blocks, transforms, single-quadrant arcs and full supported-format specifications.
- Arbitrary board outlines, multi-layer panelization, minimum-distance and DRC checks.
- Multi-tool/rest machining, trace optimization and controller-specific postprocessors.
- Reference comparisons across more than the current small fixture board.

## Workflow completion

- Interactive alignment and double-sided registration.
- Probing/height maps and auto-leveling.
- Gerber/geometry/drill editors, film workflow, QR/raster/PDF import and solder paste.
- Tool database, full calculators, reports and scripting.

## Usability and release validation

- Large-file responsiveness, cancellation and memory profiling.
- Complete keyboard/VoiceOver, light-mode, trackpad and multi-file drag/drop checks.
- Systematic testing of every UI parameter, failure path and file format.
- Real operator evaluation and physical milling with explicit machine/job approval.
- Developer ID signing/notarization and verified Intel support if required.

A feature is complete only when implemented, covered by meaningful core checks, exercised through its GUI and documented with limitations. Passing current smoke tests does not close these items.
