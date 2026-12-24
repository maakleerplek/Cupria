# Design

## Context

The macOS interface (`app/Sources/Cupria`, about 5,600 lines) relies on SwiftUI views, an AppKit board canvas (`BoardCanvas.swift`, `NSViewRepresentable`), a SceneKit machine view (`MachineSceneView.swift`), AppKit file panels, and a Combine view model (`Workspace.swift`, 40 `@Published` properties). None of these exist on Linux. Swift's Observation framework does, and both candidate toolkits can work with it. The engine API used by the app is the same one the command-line tool uses.

The feasibility study (20 December 2026) estimated option B at 6–10 weeks and option C at 8–12 weeks after the engine port, and rejected a non-Swift rewrite.

## Goals / Non-Goals

**Goals:**
- Pick B or C on evidence, with the reasons written down.
- Learn early where each route is hard: canvas drawing speed, file dialogs, drag-and-drop, packaging, serial access.

**Non-Goals:**
- Production-quality code; the prototypes are thrown away.
- Replacing the macOS interface. It stays SwiftUI in both options.

## Decisions

### D1. Same prototype slice for both options
Open a KiCad folder or zip (file dialog and drag-and-drop), list layers with their roles and visibility toggles, draw copper, outline, holes and planned toolpaths on a pan-and-zoom canvas, plan the job with default options, export the job folder. This slice touches every hard part except the 3D view.

### D2. Evaluation criteria
Each scored 1–5, with notes:

| Criterion | What is measured |
| --- | --- |
| Canvas performance | Frame rate panning the LED badge and a 300-island test board with toolpaths shown |
| Code shared with macOS | Share of prototype code that could also serve the macOS app, or that lives in `CopperCore` |
| Build and packaging | Steps to produce something a Fedora or Ubuntu user can install (Flatpak, AppImage, or a served page) |
| Platform fit | File dialogs, drag-and-drop, HiDPI, dark mode, keyboard shortcuts |
| Serial and network access | Whether the controller monitor can run as it does on macOS |
| Maintenance | Languages, dependencies and toolkit maturity a single maintainer must keep up with |
| Reach | Whether it also serves Windows or remote use without extra work |

### D3. Decision record
After both prototypes, fill in the table with scores, add a "Decision" section naming the option and the deciding reasons, and list what the follow-up change must cover (3D view approach, controller window, Fabrication pages).

## Decision

**Option C, the browser interface**, chosen by the user of the Linux port on 23 December 2026, without building the prototypes. Deciding reasons: one interface can serve Linux and macOS, and it needs no young GTK binding. The scores in D2 were therefore not filled in. The follow-up change is `add-browser-interface`. The repository owner still has to confirm.

## Risks / Trade-offs

- [Swift GTK bindings are young and may lack widgets] → The prototype exposes gaps early; note any workaround needed.
- [A browser UI splits the codebase into two languages] → Measure how much TypeScript the slice needed; weigh it under Maintenance.
- [Prototype effort overruns] → Time-box each to 3 days; an unfinished part is itself a result to record.
