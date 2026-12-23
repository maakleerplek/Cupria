# Proposal

## Why

Once the engine builds on Linux (change `port-engine-to-linux`), Linux users still have no way to use it: everything is driven from the macOS app. A command-line tool gives Linux, and scripted macOS use, the main Cupria workflow—fabrication files in, verified CNC job folder out—without waiting for a Linux interface. It also lets the same job be produced reproducibly in scripts.

## What Changes

- Add an executable `cupria-cli` that builds on macOS and Linux and uses only the engine.
- `cupria-cli inspect <files|folder|zip>`: import a board set and print its layers, assigned PCB roles, board size, thickness and hole groups.
- `cupria-cli plan <files|folder|zip> --machine <profile> --out <folder>`: import, apply the machine's starting recipe, plan all toolpaths with the given plan options, run preflight, build the job and write the job folder exactly as the app's export does.
- `cupria-cli verify <job folder>`: check a job folder against its manifest.
- Machine and tool settings can come from a `machine-and-tools.json` file exported by the app, so a job made in the app can be reproduced from the command line.
- Defined exit codes and an optional `--json` output for scripts.

Out of scope: editing geometry, single-operation commands (isolation only, etc.), talking to a controller, a Linux GUI, and Linux packages.

## Capabilities

### New Capabilities

- `command-line-tool`: running import, planning, export and verification from a terminal on macOS and Linux.

### Modified Capabilities

- `platform-support`: the command-line tool is part of what runs on Linux.

- `board-set-import`: empty Gerber and drill files, which KiCad writes for single-sided boards, no longer stop the import.

## Impact

- Code: new target `app/Sources/CupriaCLI/`, `app/Package.swift`; checks for the tool in `app/Checks/main.swift`.
- Dependencies: `apple/swift-argument-parser` (Apache 2.0), to be agreed with the repository owner.
- Depends on `port-engine-to-linux` being applied first.
- Docs: README gains a command-line section.
