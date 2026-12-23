# Spec Delta

## ADDED Requirements

### Requirement: Empty fabrication files
A board-set import SHALL skip Gerber and Excellon files that are complete but hold no coordinates, and list them as ignored. A truncated or unreadable copper, outline or drill file SHALL still stop the import.

#### Scenario: Single-sided KiCad board
- **WHEN** a KiCad output folder holds a `B_Cu` file and an NPTH drill file without any artwork
- **THEN** the board imports with the remaining layers and both files are listed as empty

#### Scenario: Truncated drill file
- **WHEN** a drill file has no holes and no end-of-program command
- **THEN** the import fails and names the file
