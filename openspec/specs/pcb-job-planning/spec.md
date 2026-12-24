# pcb-job-planning Specification

## Purpose

Turns a board with assigned PCB roles, a machine setup and a tool list into an ordered, staged list of job steps, so a complete PCB can be made with one planning action.

## Requirements

### Requirement: One-action job plan
Planning SHALL replace earlier generated steps with steps for isolation, optional board-limited clearing, holes, mask openings and the final cutout. It needs a machine setup, a single copper side, exactly one board outline, an engraving cutter and an end mill; any missing input stops planning with a message naming it.

#### Scenario: Two outlines
- **WHEN** a project has two layers with the board-outline role
- **THEN** planning fails with "Assign exactly one Board outline role in Setup."

#### Scenario: Both copper sides
- **WHEN** a board has top and bottom copper and no side is selected
- **THEN** planning asks for the copper side; both sides are never cut together automatically

### Requirement: Plan options
Planning SHALL follow options for copper side, clearing on/off, hole strategy (auto, drill or mill), number of cutout tabs (4 by default), cutout stage and mask stage. Saved projects without newer option fields still open with defaults.

#### Scenario: Holes milled
- **WHEN** the hole strategy is "mill"
- **THEN** holes become hole-milling steps instead of drilling steps

### Requirement: Two-stage jobs around the solder mask
Steps SHALL be ordered into a machining stage and an after-mask stage. Mask openings default to the after-mask stage at 0.05 mm deep, measured on the masked surface. The mask stage is added automatically only when a mask layer exists for the chosen side.

#### Scenario: Board with F.Mask
- **WHEN** a KiCad set with F.Cu and F.Mask is planned
- **THEN** the job has a machining stage and an after-mask stage containing the mask openings

### Requirement: Through depths follow the stock
Drilling, hole milling and cutout steps SHALL default to the board thickness plus 0.1 mm; engraving steps default to 0.1 mm deep.

#### Scenario: 1.6 mm board
- **WHEN** the board thickness is 1.6 mm
- **THEN** a new cutout step cuts 1.7 mm deep

### Requirement: Carvera Air starting recipe
Applying the Carvera Air recipe SHALL select the Air machine profile, prefer hole milling, set 150 × 100 mm stock, place the board 3 mm from the stock corner, use a 5 mm retract and two isolation passes at 0.1 mm, and enable controller leveling unless a height map is loaded.

#### Scenario: Recipe with a height map
- **WHEN** the recipe is applied to a project that already has a height map
- **THEN** controller leveling stays off and the height map is kept

### Requirement: Dismissed steps
A user SHALL be able to dismiss a planned step and restore all dismissed steps later; dismissed steps stay out of the job across re-planning.

#### Scenario: Re-plan after dismissing
- **WHEN** a user dismisses the clearing step and plans again
- **THEN** the clearing step stays out until the user restores dismissed steps
