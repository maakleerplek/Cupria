# Tasks

## 1. Preparation

- [ ] 1.1 Confirm `port-engine-to-linux` is applied and the engine builds on Fedora
- [ ] 1.2 Create a 300-island test board for the canvas performance check, next to the LED badge example

## 2. Prototype B: Swift GTK desktop app (time-box 3 days)

- [ ] 2.1 Pick the binding (Adwaita for Swift or SwiftCrossUI) after a half-day trial of each, and note why
- [ ] 2.2 Build the slice from design D1: open/drop a board set, layer list, Cairo canvas with pan and zoom, plan, export
- [ ] 2.3 Measure canvas frame rate on both test boards and try a Flatpak build
- [ ] 2.4 Score option B against the criteria in design D2

## 3. Prototype C: browser interface (time-box 3 days)

- [ ] 3.1 Serve the engine over local HTTP (Hummingbird or Vapor) with endpoints for import, plan and export
- [ ] 3.2 Build the same slice in the browser with an SVG or canvas renderer, including file upload and drag-and-drop
- [ ] 3.3 Measure canvas frame rate on both test boards and note how serial access to the controller would work
- [ ] 3.4 Score option C against the criteria in design D2

## 4. Decision

- [ ] 4.1 Fill in the scores and a "Decision" section in `design.md`, with the deciding reasons
- [ ] 4.2 Share the decision with the repository owner and record their answer
- [ ] 4.3 Propose the follow-up change that builds the chosen interface, with spec deltas for the new capability
- [ ] 4.4 Delete the prototype code
