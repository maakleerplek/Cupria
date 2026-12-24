# Proposal

## Why

With the engine and command-line tool on Linux, the remaining gap is an interactive interface: checking toolpaths visually before milling, editing the job and watching the controller. The macOS interface cannot be ported (SwiftUI, AppKit, SceneKit and Combine do not exist on Linux), and the two realistic routes differ a lot in effort, maintenance and reach. That choice should rest on working prototypes, not on estimates, before a 6–12 week build starts.

## What Changes

- Build two throwaway prototypes of the same slice: open a board set, show layers and planned toolpaths on a zoomable 2D canvas, and export the job.
  - **Option B, Swift GTK desktop app:** GTK4/libadwaita through a Swift binding (Adwaita for Swift or SwiftCrossUI), drawing the canvas with Cairo.
  - **Option C, browser interface:** the engine as a local HTTP server, the canvas in HTML (SVG or canvas) in the browser.
- Score both against fixed criteria (below) and record the decision with its reasons in this change's `design.md`.
- Afterwards, propose a separate change that builds the chosen interface, with its own spec deltas.

No product behaviour changes in this change; prototypes are not merged into the app.

Out of scope: the 3D machine view, the controller window and full Fabrication workflow parity (those belong in the follow-up change); option D (a cross-platform rewrite outside Swift), already rejected in the feasibility study.

## Capabilities

### New Capabilities

None. This change records a decision; the follow-up change will add the Linux interface capability.

### Modified Capabilities

None.

## Impact

- Code: prototypes live outside `app/` in a throwaway folder or branch and are deleted afterwards.
- Depends on `port-engine-to-linux`; benefits from `add-command-line-tool` (shared setup logic in `CopperCore`).
- Effort: about 3 days per prototype plus 1 day to compare and decide.
