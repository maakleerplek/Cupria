# project-files Specification

## Purpose

Saves and opens Cupria projects, keeping layers, machining settings, the fabrication setup, job steps and the plan state in one portable file.

## Requirements

### Requirement: Project file format
A project SHALL be saved as a `.cupria` file containing pretty-printed JSON with sorted keys and schema version 1.

#### Scenario: Save
- **WHEN** a user saves a project
- **THEN** the file is UTF-8 JSON that a text diff can compare line by line

### Requirement: Legacy prototype projects
Projects saved by the earlier prototype as `.coppercam` SHALL open like `.cupria` files.

#### Scenario: Open legacy file
- **WHEN** a user opens `native-gui-operations.coppercam`
- **THEN** its layers and settings load as a normal project

### Requirement: Validation on open
Opening a project SHALL reject an unsupported schema version, duplicate layer IDs, more than 5,000 layers, non-finite or out-of-range geometry, invalid tool diameters or drill data, and invalid machining, fabrication or height-map settings.

#### Scenario: Future schema
- **WHEN** a user opens a project with schema version 2
- **THEN** opening fails with an unsupported-version error

### Requirement: Forward-compatible fields
Projects saved before a field was added SHALL open with that field's default value.

#### Scenario: Older plan options
- **WHEN** a project saved without the newest plan options is opened
- **THEN** it opens and the missing options take their defaults
