# Spec Delta

## Purpose

Lets users import a board, plan the job, check it visually and export it in a browser, on Linux and macOS.

## ADDED Requirements

### Requirement: Start the interface
`cupria-cli serve` SHALL start a server on the loopback address only, print its address and open it in the default browser unless `--no-open` is given. Files given on the command line SHALL be imported at start.

#### Scenario: Start with a board
- **WHEN** a user runs `cupria-cli serve fab`
- **THEN** the browser shows the board in `fab`

### Requirement: Desktop application
`cupria-cli serve --app` SHALL open a running Cupria instead of starting a second one, use another port when its own is taken by another program, and stop after its last page in the browser is closed.

#### Scenario: Close the page
- **WHEN** a user closes the last Cupria page
- **THEN** the program ends within ten seconds

#### Scenario: Start twice
- **WHEN** a user starts Cupria from the menu while it runs
- **THEN** the browser opens the running one, with its board

### Requirement: Refuse other websites
The server SHALL refuse requests addressed to another host name, and requests that change something without the interface's own header.

#### Scenario: Request from another website
- **WHEN** another website posts to the server's address
- **THEN** the server answers with status 403 and nothing changes

### Requirement: Import in the browser
The interface SHALL import dropped or chosen files, a folder or a zip as one board, and show its layers with their roles, size, thickness, holes and ignored files.

#### Scenario: Unreadable copper file
- **WHEN** a dropped copper file cannot be read
- **THEN** the message names the file and the current board stays

### Requirement: Plan with visible settings
The interface SHALL offer the machine, stock size and thickness, retract height, cutters, copper side, mirroring, clearing, hole strategy, tabs, mask stage and output mode. The resulting program SHALL equal that of `cupria-cli plan` with the same settings.

#### Scenario: Same program as the command line
- **WHEN** the LED badge is planned with the Carvera Air defaults in both
- **THEN** the programs are byte-identical

#### Scenario: Cancel
- **WHEN** a user cancels a running plan
- **THEN** planning stops and the previous settings remain

### Requirement: Preview of the exported program
The interface SHALL draw the moves of the exported program, per step and tool, with zoom and pan, and a view of the result with cuts at the cutter's real width.

#### Scenario: Unknown motion
- **WHEN** the program holds a motion command the preview cannot draw
- **THEN** the interface says that the preview is incomplete

### Requirement: Simulation
The interface SHALL replay the program move by move, with the current step, tool, position and depth.

#### Scenario: Scrub
- **WHEN** a user drags the simulation slider to the middle
- **THEN** the cuts made so far and the cutter position are shown

### Requirement: Show narrow gaps
The interface SHALL mark the places where copper stays connected because the gap is narrower than the isolation cut.

#### Scenario: Fine clearance
- **WHEN** two pads are 0.2 mm apart and the cut is 0.25 mm wide
- **THEN** the gap between them is marked and listed as a warning

### Requirement: Export only a current job
The interface SHALL offer the job folder as a zip and each program as a file, and SHALL block both when a setting changed after planning.

#### Scenario: Setting changed
- **WHEN** a user changes the stock thickness after planning
- **THEN** the job is marked out of date and cannot be downloaded until it is planned again
