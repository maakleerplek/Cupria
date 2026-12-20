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
Order: `--setup <file>` (decoded as `FabricationSetup`, as written by `JobExport` to `machine-and-tools.json`) wins; otherwise the profile from `--machine`, with `ToolLibrary.applyingMakeraPCB` for Makera profiles and `AirRecipe.apply` for `carvera-air`. Board thickness from the `.gbrjob` overrides the setup's thickness, as in the app.

### D4. Output
Human-readable text to standard output by default. With `--json`, one JSON document per run on standard output (inspect: layers and roles; plan: folder, steps, estimates, warnings; verify: result), messages on standard error. Exit codes: 0 success, 1 input/plan/preflight/verify failure, 2 usage error.

### D5. Where the code lives
A new executable target `CupriaCLI` in `app/Sources/CupriaCLI/`, depending only on `CopperCore` and `ArgumentParser`, built on both platforms. Any logic the app's `Workspace.swift` does before export that the tool also needs (for example the board-thickness override) moves into `CopperCore` first, so the app and tool share it instead of copying it.

## Risks / Trade-offs

- [The app does setup steps in the view model that the engine does not] → Task 1.1 compares the app's export path with the planned CLI path and moves shared steps into `CopperCore`.
- [Byte-identical programs between app and tool depend on identical setup] → `--setup` reads the exact file the app writes; a check exports a job through the engine, then runs `cupria-cli plan` on the same board with that job's `machine-and-tools.json` and compares the programs.
- [Another dependency] → Raise with the repository owner in the PR.
