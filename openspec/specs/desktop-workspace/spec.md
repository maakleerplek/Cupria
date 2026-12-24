# desktop-workspace Specification

## Purpose

The interactive desktop interface: a board canvas with layers and editing tools, a guided Fabrication workspace from board to export, and a 3D machine view, all driving the CAM engine.

## Requirements

### Requirement: Board canvas and layers
The workspace SHALL show all layers on a zoomable board canvas, with per-layer visibility and locking, layer duplicate and delete, a toggleable snapping grid, measurement, drawing tools and "fit all layers".

#### Scenario: Hide a layer
- **WHEN** a user hides the silkscreen layer
- **THEN** the canvas stops drawing it and operations still see the layer

### Requirement: Undo and redo
Edits to the project SHALL be undoable and redoable with Command-Z and Shift-Command-Z, for up to the last 40 undo checkpoints.

#### Scenario: Undo a generated toolpath
- **WHEN** a user creates isolation toolpaths and presses Command-Z
- **THEN** the toolpath layer is removed and the project is as before

### Requirement: Opening by menu and drag-and-drop
The workspace SHALL open projects and import artwork through Open / Import (Command-O) and by dropping files, folders or zips onto the window. A dropped board set imports as one board.

#### Scenario: Drop a KiCad zip
- **WHEN** a user drops a KiCad output zip onto the window
- **THEN** the board imports as one set with its PCB roles assigned

### Requirement: Fabrication workspace
The Fabrication workspace (Shift-Command-P) SHALL guide the user through the pages Board, Tools, Job, Checks, Artwork and Export, each showing a ready, warning or blocked badge.

#### Scenario: Missing setup
- **WHEN** no machine setup has been chosen
- **THEN** the Board page is not marked ready and export is blocked by preflight

### Requirement: Machine controller view
The controller window (Shift-Command-M) SHALL show a rotatable 3D view of the machine, stock and toolpaths with saved stock placement, plus live status from the controller monitor. The live spindle is shown only when the status is fresh, reports its units, and the bed is registered for the selected machine. It does not simulate collisions or material removal.

#### Scenario: Unregistered bed
- **WHEN** the controller reports positions but the bed is not registered
- **THEN** the live spindle is hidden, with a note explaining what is missing

### Requirement: Canvas image export
The workspace SHALL export the canvas as a PNG or PDF image.

#### Scenario: PNG export
- **WHEN** a user chooses Export Canvas as PNG
- **THEN** a PNG of the current canvas is saved where the user chooses
