# artwork-generation Specification

## Purpose

Creates helper artwork from a board: copper thieving, registration marks, solder-mask openings, drills from pads, QR codes, and printable film PDFs.

## Requirements

### Requirement: Copper thieving
The system SHALL fill the area around copper with a grid of round dots that keep a set clearance from existing copper. The grid holds 1 to 5,000 candidate dots and the pitch must exceed the dot diameter.

#### Scenario: Too many dots
- **WHEN** the margin and pitch would yield more than 5,000 candidate dots
- **THEN** generation is refused with an error

### Requirement: Registration marks
The system SHALL place a registration cross at each corner of the board bounds, expanded by a margin.

#### Scenario: Four crosses
- **WHEN** a user generates markers for a board
- **THEN** one layer with four crosses is added

### Requirement: Mask openings and drill extraction
The system SHALL derive mask openings by expanding pads by a set amount (at most 10 mm either way), and SHALL derive drills from flashed pads when the drill is smaller than every pad.

#### Scenario: Drill larger than a pad
- **WHEN** a user extracts 1.0 mm drills from a layer with a 0.8 mm pad
- **THEN** extraction is refused

### Requirement: QR code artwork
The system SHALL generate a QR code from 1 to 1,000 bytes of UTF-8 text at error-correction level M, as copper geometry of the requested width. The width includes a quiet zone of four modules on every side.

#### Scenario: QR width
- **WHEN** a user generates a 20 mm QR code
- **THEN** the layer, quiet zone included, is 20 mm wide and has a note asking to verify scanability

### Requirement: Film PDF export
The system SHALL export closed geometry as a single-page PDF at 1:1 scale, positive or negative, with a margin around the layer.

#### Scenario: Negative film
- **WHEN** a user exports a copper layer as negative film
- **THEN** the PDF page is black with the copper drawn white, at true size
