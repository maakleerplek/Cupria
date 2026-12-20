# job-export Specification

## Purpose

Builds controller programs from planned job steps for a chosen machine profile and writes them, with a setup sheet and an integrity manifest, into a new job folder.

## Requirements

### Requirement: Machine profiles
The system SHALL offer the profiles Generic CNC / GRBL, Makera Carvera Air, Makera Carvera and LinuxCNC with configured M6, each with work area, spindle and feed limits, tool-change mode and tool slots. The Carvera Air SHALL NOT use automatic tool changes.

#### Scenario: Air with automatic changes
- **WHEN** a user sets the Carvera Air profile to automatic M6
- **THEN** validation fails with a message to choose manual M6 or separate files

### Requirement: Output modes
An export SHALL write one combined program, one program per stage, or one numbered file per step. A machine without M6 tool changes SHALL only export one file per step.

#### Scenario: GRBL machine
- **WHEN** the generic GRBL profile is asked for a combined program
- **THEN** export is refused with "This machine has no M6 tool changes; export one file per step."

### Requirement: Job validity before export
Building a job SHALL require 1 to 100 enabled steps, unique tool numbers, a retract height between 0 and 100 mm, the cutout as the last step of its stage, and not both controller leveling and a height map. On Carvera machines tool number 0 is reserved for the probe.

#### Scenario: Cutout not last
- **WHEN** an isolation step follows the cutout in the same stage
- **THEN** building fails with "Move board cutout to the final step so the board stays held."

### Requirement: Carvera program dialect
Programs for Carvera machines SHALL retract and stop the spindle before each `M6`, start the spindle with a 2-second `G4 S2` dwell whenever the speed changes, note the tool diameter after each change, and end with retract, `M5` and `M30`.

#### Scenario: Tool change
- **WHEN** a combined Carvera program switches from T1 to T2
- **THEN** the program contains, in order, a retract, `M5`, a tool-change comment and `M6 T2`

### Requirement: Job folder with integrity manifest
Export SHALL write into a new folder and never overwrite existing output. The folder holds the programs, `SETUP.txt`, `project.cupria`, `machine-and-tools.json`, `job-steps.json` and a `manifest.json` with each file's size and SHA-256 hash. The folder is verified after writing and removed if any step fails.

#### Scenario: Existing folder
- **WHEN** the chosen job folder already exists
- **THEN** export is refused and nothing is written

#### Scenario: Stale job
- **WHEN** the setup changed after the job was built
- **THEN** export is refused with a request to rebuild

#### Scenario: Tampered output
- **WHEN** a program file in an exported folder is changed and the folder is verified
- **THEN** verification fails naming the changed file

### Requirement: Per-step estimates
The export SHALL show, per step, the estimated cutting time and feed-path length.

#### Scenario: Export legend
- **WHEN** a user opens the export page for a planned job
- **THEN** each step lists its estimated minutes and path length in millimetres
