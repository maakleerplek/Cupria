# Tasks

## 1. Preparation

- [x] 1.1 Trace the app's path from board import to export in `Workspace.swift` and `FabricationView.swift`; list each step done outside `CopperCore`
- [x] 1.2 Move any such step the tool also needs (e.g. the `.gbrjob` thickness override) into `CopperCore`, with a check, and call it from the app

## 2. Target and parsing

- [x] 2.1 Add the `apple/swift-argument-parser` dependency, pinned to an exact version
- [x] 2.2 Add executable product and target `cupria-cli` / `CupriaCLI` in `app/Package.swift`, built on macOS and Linux
- [x] 2.3 Define the `inspect`, `plan` and `verify` subcommands and their flags; map usage errors to exit status 2

## 3. Commands

- [x] 3.1 `inspect`: load the board set and print layers, roles, board size, thickness and hole groups from `BoardSummary`
- [x] 3.2 `plan`: resolve the machine setup (`--setup` file, else `--machine` profile and recipe), plan with the flag options, run `JobPreflight`, build and write the job folder
- [x] 3.3 `plan`: refuse an existing `--out` folder before any work, and print blocking preflight issues and exit 1
- [x] 3.4 `verify`: run `JobIntegrity.verify` and report the result
- [x] 3.5 `--json` output for all three commands; messages to standard error

- [x] 3.6 `--flip`, `--stock`, `--thickness`, `--place` and `--no-mask`, needed for real boards (design D3, D6)
- [x] 3.7 Warn about copper gaps narrower than the isolation cut (design D7)
- [x] 3.8 Skip empty KiCad files on import, with a check (design D8)

## 4. Checks

- [x] 4.1 Add checks that run each subcommand on `examples/kicad-led-badge` and on a broken set (two outlines)
- [x] 4.2 Check that `plan`, given the board and the `machine-and-tools.json` of a job the check suite exported, reproduces that job's program byte for byte
- [x] 4.3 Check exit codes 0, 1 and 2

## 5. Documentation

- [x] 5.1 Add a command-line section to `README.md` with the three commands and an example

## 6. Verification on both systems

- [ ] 6.1 macOS: `scripts/check-local.sh` passes and the app is unaffected
- [x] 6.2 Linux (Fedora and the `swift:6` container): `scripts/check-local.sh` passes and `cupria-cli plan` produces the example job
- [ ] 6.3 The programs and `SETUP.txt` from the same `plan` run on macOS and Linux are byte-identical
