# toolpath-operations Specification

## Purpose

Generates milling and drilling toolpaths from imported PCB layers: isolation, clearing, holes, cutouts, rest machining and panels, with optional surface compensation from a height map.

## Requirements

### Requirement: Isolation routing
Isolation SHALL offset the merged copper of a copper layer outward by half the tool diameter, adding one further offset per extra pass at the configured overlap. A layer that is not copper or has no geometry is refused.

#### Scenario: Two isolation passes
- **WHEN** a user runs isolation with a 0.2 mm tool, 2 passes and 30% overlap
- **THEN** the toolpath holds offsets at 0.1 mm and 0.24 mm from the copper

#### Scenario: Wrong layer kind
- **WHEN** a user runs isolation on a drill layer
- **THEN** the operation fails with an error and no toolpath is added

### Requirement: Copper clearing and pocketing
The system SHALL clear copper or pocket an area with overlapping passes, and SHALL limit board-level clearing to the board outline when one is known.

#### Scenario: Board-limited clearing
- **WHEN** a board has a known outline and the planner adds copper clearing
- **THEN** no clearing path leaves the board outline

### Requirement: Hole drilling and milling
Holes SHALL be drilled when the tool matches the hole, and milled as concentric passes when the hole or slot is larger than the tool. A tool larger than a hole or slot is refused.

#### Scenario: Hole larger than the tool
- **WHEN** a 1.0 mm hole is milled with a 0.8 mm tool
- **THEN** the toolpath circles inside the hole instead of plunging once

### Requirement: Board cutout
The system SHALL cut the board free either around its bounding rectangle with tabs, or along the actual board outline with bridges (4 by default).

#### Scenario: Outline cutout
- **WHEN** a board has an irregular Edge.Cuts outline
- **THEN** the cutout follows that outline and leaves the requested number of bridges

### Requirement: Rest machining
Rest machining SHALL clear, with smaller tools in turn, the area the previous tools could not reach, and return the region still left uncut together with the area removed.

#### Scenario: Two-tool clearing
- **WHEN** a region is cleared with a 1.0 mm and then a 0.2 mm tool
- **THEN** the 0.2 mm paths cover only what the 1.0 mm sweep missed, and the region left uncut is returned

### Requirement: Height-map compensation
The system SHALL accept a height map as a CSV grid of x, y, z offsets and SHALL adjust cut depths by bilinear interpolation. A cutting path outside the mapped area is refused.

#### Scenario: Path outside the map
- **WHEN** a toolpath extends past the height map's grid
- **THEN** G-code generation fails with a message that the map does not cover the full path

### Requirement: G-code dialects for single operations
Single-operation G-code SHALL be written in millimetres or inches for the GRBL or LinuxCNC post-processor, with step-down passes computed from the cut depth and step-down.

#### Scenario: Pass count
- **WHEN** the cut depth is 2.1 mm with a 0.3 mm step-down
- **THEN** exactly 7 passes are generated
