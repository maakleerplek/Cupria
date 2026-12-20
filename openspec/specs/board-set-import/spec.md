# board-set-import Specification

## Purpose

Imports a whole set of fabrication files (typically a KiCad output folder or zip) as one board, assigning each file a PCB role so the job can be planned without manual layer setup.

## Requirements

### Requirement: Board-set recognition
A selection SHALL be imported as one board when it is a folder, a zip archive, or several files that look like Gerber/Excellon/`.gbrjob` and name at least two board layers.

#### Scenario: KiCad folder
- **WHEN** a user drops a KiCad fabrication folder onto Cupria
- **THEN** its files are imported together as one board

#### Scenario: Single Gerber file
- **WHEN** a user imports one copper Gerber file
- **THEN** it is imported as a loose layer, not as a board set

### Requirement: PCB role assignment
Each imported layer SHALL get a PCB role (top/bottom copper, board outline, holes and slots, top/bottom solder mask, silkscreen and paste, or auxiliary). The role comes from the Gerber X2 file-function attribute when present, otherwise from the file name and layer kind.

#### Scenario: X2 attribute wins
- **WHEN** a Gerber file carries a `.FileFunction` attribute for the board profile
- **THEN** the layer's role is board outline, whatever its file name

#### Scenario: Bottom silkscreen is not copper
- **WHEN** a file named `silkscreen_bottom.gbo` is imported without X2 attributes
- **THEN** its role is silkscreen and paste, not bottom copper

### Requirement: Board information
A board-set import SHALL record board information, including copper side and board thickness where the job file provides them.

#### Scenario: Job file thickness
- **WHEN** the set contains a `.gbrjob` file stating the board thickness
- **THEN** the imported board uses that thickness for through-cut depths

### Requirement: Import limits and archive safety
A board-set import SHALL refuse more than 500 files, single files over 50 MB, zip archives over 300 MB and archives that unpack to more than 500 MB. Nothing unpacked may point outside its temporary folder, and the temporary folder is removed afterwards.

#### Scenario: Oversized archive
- **WHEN** a user imports a 400 MB zip
- **THEN** the import fails with a message that the archive is larger than 300 MB

#### Scenario: macOS metadata in zip
- **WHEN** a zip contains `__MACOSX` resource-fork entries
- **THEN** those entries are ignored and the board imports as if they were absent
