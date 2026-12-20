# Tasks

## 1. Preparation

- [ ] 1.1 Trace the app's path from board import to export in `Workspace.swift` and `FabricationView.swift`; list each step done outside `CopperCore`
- [ ] 1.2 Move any such step the tool also needs (e.g. the `.gbrjob` thickness override) into `CopperCore`, with a check, and call it from the app

## 2. Target and parsing

- [ ] 2.1 Add the `apple/swift-argument-parser` dependency, pinned to an exact version
- [ ] 2.2 Add executable product and target `cupria-cli` / `CupriaCLI` in `app/Package.swift`, built on macOS and Linux
- [ ] 2.3 Define the `inspect`, `plan` and `verify` subcommands and their flags; map usage errors to exit status 2

## 3. Commands

- [ ] 3.1 `inspect`: load the board set and print layers, roles, board size, thickness and hole groups from `BoardSummary`
- [ ] 3.2 `plan`: resolve the machine setup (`--setup` file, else `--machine` profile and recipe), plan with the flag options, run `JobPreflight`, build and write the job folder
- [ ] 3.3 `plan`: refuse an existing `--out` folder before any work, and print blocking preflight issues and exit 1
- [ ] 3.4 `verify`: run `JobIntegrity.verify` and report the result
- [ ] 3.5 `--json` output for all three commands; messages to standard error

## 4. Checks

- [ ] 4.1 Add checks that run each subcommand on `examples/kicad-led-badge` and on a broken set (two outlines)
- [ ] 4.2 Check that `plan`, given the board and the `machine-and-tools.json` of a job the check suite exported, reproduces that job's program byte for byte
- [ ] 4.3 Check exit codes 0, 1 and 2

## 5. Documentation

- [ ] 5.1 Add a command-line section to `README.md` with the three commands and an example

## 6. Verification on both systems

- [ ] 6.1 macOS: `scripts/check-local.sh` passes and the app is unaffected
- [ ] 6.2 Linux (Fedora and the `swift:6` container): `scripts/check-local.sh` passes and `cupria-cli plan` produces the example job
- [ ] 6.3 The programs and `SETUP.txt` from the same `plan` run on macOS and Linux are byte-identical
