# manufacturing-checks Specification

## Purpose

Finds geometric manufacturing problems in a board and blocking problems in a job before anything is exported, so a user does not mill a board that cannot work.

## Requirements

### Requirement: Geometric design-rule checks
The system SHALL check a copper layer, with optional drills and outline, against rules for copper clearance (0.2 mm), edge clearance (0.3 mm), annular ring (0.15 mm) and minimum drill (0.3 mm), all adjustable. Each finding names the rule and marks witness points on the board.

#### Scenario: Copper too close
- **WHEN** two copper islands are 0.1 mm apart with the default rules
- **THEN** a clearance finding is reported with witness points at the closest spot

### Requirement: Check size limits
A geometric check SHALL handle at most 2,500 copper edges, 300 copper islands and 10,000 holes, and SHALL ask for a smaller selection beyond that.

#### Scenario: Large board
- **WHEN** a copper layer has 400 islands
- **THEN** the check is refused with a request to check smaller selections

### Requirement: Job preflight
Before export, a preflight SHALL list issues, each linked to the workflow page that fixes it and marked blocking or advisory. It covers a missing or invalid machine setup, an output mode the machine cannot run, a missing retract height, leveling conflicts, no enabled steps and duplicate step IDs.

#### Scenario: No surface compensation on Carvera
- **WHEN** a Carvera job has neither controller leveling nor a height map
- **THEN** preflight shows an advisory, non-blocking warning that engraving depth depends on surface flatness

#### Scenario: No steps
- **WHEN** a project has a machine setup but no enabled steps
- **THEN** preflight shows a blocking issue asking to plan a PCB job
