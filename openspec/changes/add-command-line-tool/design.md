# Design

## Context

Everything the tool needs already exists in `CopperCore` and is used end to end by the check suite (`Checks/main.swift`, the Air sample test): `BoardSetImporter.load(_:)` imports a folder, zip or file list; `AirRecipe.apply(to:)` and `ToolLibrary.applyingMakeraPCB(to:)` set up machine and tools; `PCBPlanner.plan(_:options:)` returns the planned project and a `PlanReport`; `JobPreflight.evaluate(_:)` lists blocking and advisory issues; `JobBuilder.build(project:setup:steps:)` makes the `JobPackage`; `JobExport.write(...)` writes the folder; `JobIntegrity.verify(_:)` checks it. `BoardSummary.make(_:)` gives the layer, role and hole-group summary the app's board card shows.

This change depends on `port-engine-to-linux`.

## Goals / Non-Goals

**Goals:**
- A thin executable over the engine, with no CAM logic of its own.
- The same job folder as the app for the same inputs.
- Usable in scripts: exit codes and JSON output.

**Non-Goals:**
- Single-operation commands, geometry editing, controller access, interactive prompts.

## Decisions

### D1. Name `cupria-cli`
An executable product named `cupria` would sit next to `Cupria` in `.build/` and in the repository root. macOS file systems are usually case-insensitive, so the two would collide. `cupria-cli` avoids that.

### D2. Argument parsing with swift-argument-parser
Three subcommands with typed enum flags (`--machine`, `--holes`, `--output-mode`, `--side`) are exactly what the library is for, and it produces help text and usage errors. Map its usage error to exit status 2.
*Alternative:* a hand-written parser to avoid a dependency. Rejected: more code, worse help output; the library is Apple's and permissively licensed.

### D3. Machine setup resolution
Order: `--setup <file>` (decoded as `FabricationSetup`, as written by `JobExport` to `machine-and-tools.json`) wins; otherwise the profile from `--machine`, with `ToolLibrary.applyingMakeraPCB` for Makera profiles and `AirRecipe.apply` for `carvera-air`. Giving both, or neither, is a usage error: silently ignoring one of them could run a job on the wrong machine profile.

With a built-in profile the thickness comes from the `.gbrjob`. With `--setup` the file's thickness stays, because it may have been measured, and the planner warns when it differs from the board's. (An earlier draft let the `.gbrjob` win; that would break the byte-identical reproduction of an app export.) `--thickness` and `--stock` override either.

The retract height is part of the project, not of `machine-and-tools.json`. For an Air setup the tool uses the Air recipe's 5 mm; a retract height changed in the app is not reproduced. The report prints the height used.

Built-in profiles place the artwork 3 mm from the stock corner, as the app's button does; KiCad coordinates otherwise lie outside the stock. A setup file's offset is kept unless `--place` is given.

### D4. Output
Human-readable text to standard output by default. With `--json`, one JSON document per run on standard output (inspect: layers and roles; plan: folder, steps, estimates, warnings; verify: result), messages on standard error. Exit codes: 0 success, 1 input/plan/preflight/verify failure, 2 usage error.

### D5. Where the code lives
A new executable target `CupriaCLI` in `app/Sources/CupriaCLI/`, depending only on `CopperCore` and `ArgumentParser`, built on both platforms. Any logic the app's `Workspace.swift` does before export that the tool also needs (for example the board-thickness override) moves into `CopperCore` first, so the app and tool share it instead of copying it.

### D6. Bottom copper
Gerber files show the bottom as seen through the board. The planner does not mirror; in the app the user does that with "Flip all artwork". The tool has `--flip`, which calls the same `BoardLayout.flip`, and warns when bottom copper is planned without it. Flipping is not automatic, because some tools export files that are already mirrored. `--flip` with top copper is refused.

### D7. Gaps narrower than the cutter
Isolation offsets that merge leave two islands connected, and the engine did not report it. `CAM.unseparatedIslands` counts them by comparing the number of islands before and after growing the copper by the cutter radius. It is a warning, not an error: islands of one net may touch. The app does not show it yet.

### D8. Empty files in a board set
KiCad writes a `B_Cu` file for a single-sided board and an NPTH file when there are no such holes. The importer refused the whole board over them. Files that are complete but hold no coordinates are now listed as ignored; truncated or unreadable copper, outline and drill files still stop the import. This also changes the app.

## Risks / Trade-offs

- [The app does setup steps in the view model that the engine does not] → Task 1.1 compares the app's export path with the planned CLI path and moves shared steps into `CopperCore`.
- [Byte-identical programs between app and tool depend on identical setup] → `--setup` reads the exact file the app writes; a check exports a job through the engine, then runs `cupria-cli plan` on the same board with that job's `machine-and-tools.json` and compares the programs.
- [Another dependency] → Raise with the repository owner in the PR.
