# Spec Delta

## Purpose

Lets users import a board, plan a complete PCB job, export it and verify job folders from a terminal on macOS and Linux, with the same output as the desktop app.

## ADDED Requirements

### Requirement: Inspect a board set
`cupria-cli inspect` SHALL import the given files, folder or zip as a board set and print each layer's file name and assigned PCB role, plus the board size, thickness and hole groups.

#### Scenario: KiCad example
- **WHEN** a user runs `cupria-cli inspect examples/kicad-led-badge`
- **THEN** the output lists F_Cu as top copper, Edge_Cuts as board outline, F_Mask as top solder mask, both drill files as holes and slots, and the board thickness from the job file

### Requirement: Plan and export a job
`cupria-cli plan` SHALL import a board set, apply the chosen machine profile (`carvera-air`, `carvera`, `generic` or `linuxcnc`) and its starting recipe, plan all toolpaths, build the job, and write a new job folder with the same files as the app's export.

#### Scenario: Air job from the example board
- **WHEN** a user runs `cupria-cli plan examples/kicad-led-badge --machine carvera-air --out job`
- **THEN** a new folder `job` holds the program, `SETUP.txt`, `project.cupria`, `machine-and-tools.json`, `job-steps.json` and `manifest.json`, and the folder verifies

#### Scenario: Output folder exists
- **WHEN** the folder given with `--out` already exists
- **THEN** nothing is written and the tool exits with status 1 and a message that existing output is never overwritten

### Requirement: Plan options on the command line
`plan` SHALL accept the plan options as flags: copper side, clearing on or off, hole strategy (auto, drill, mill), number of tabs, the solder-mask stage, stock size, stock thickness, and the output mode (combined, per stage, per step). Unset flags take the app's defaults.

#### Scenario: Milled holes, no clearing
- **WHEN** a user adds `--holes mill --no-clearing`
- **THEN** the job contains hole-milling steps and no clearing step

### Requirement: Settings from the app
`plan` SHALL accept `--setup <machine-and-tools.json>` and use that machine profile and tool list instead of the built-in defaults.

#### Scenario: Reproduce an app export
- **WHEN** a user plans with the `machine-and-tools.json` from a job the app exported, with the same board and options
- **THEN** the resulting program is byte-identical to the app's program

#### Scenario: Setup file for another board
- **WHEN** a user adds `--place`
- **THEN** the board is placed 3 mm from the lower-left stock corner instead of at the file's offset

### Requirement: Bottom side
`plan` SHALL mirror the whole board when `--flip` is given for the bottom side, and warn when bottom copper is planned without it.

#### Scenario: Bottom without flip
- **WHEN** a user plans with `--side bottom` and no `--flip`
- **THEN** the job is written and a warning says that the board comes out mirrored

#### Scenario: Flip on the top side
- **WHEN** a user gives `--flip` for a job that machines the top copper
- **THEN** no folder is written and the tool exits with status 1

### Requirement: Warn about gaps narrower than the cutter
`plan` SHALL warn how many copper islands stay connected because the gap to a neighbour is narrower than the isolation cut.

#### Scenario: Fine clearances
- **WHEN** two copper islands are 0.2 mm apart and the isolation cut is 0.25 mm wide
- **THEN** a warning says that one island stays connected and names the cutter

### Requirement: Preflight before writing
`plan` SHALL run the job preflight and stop with exit status 1 when any blocking issue remains, listing every issue. Advisory issues are printed as warnings and do not stop the export.

#### Scenario: Two board outlines
- **WHEN** a board set yields two layers with the board-outline role
- **THEN** no folder is written and the message names the outline problem

### Requirement: Verify a job folder
`cupria-cli verify <folder>` SHALL check every file against the folder's manifest and exit 0 when all match, or 1 naming the first file that differs or is missing.

#### Scenario: Edited program
- **WHEN** a program file in the folder was changed after export
- **THEN** `verify` exits 1 and names that file

### Requirement: Scriptable output
Every command SHALL exit 0 on success, 1 on a user or input error, and 2 on invalid usage. With `--json`, it SHALL print one JSON document on standard output and send human-readable messages to standard error.

#### Scenario: Unknown flag
- **WHEN** a user runs `cupria-cli plan --colour red`
- **THEN** the tool prints usage help to standard error and exits 2
