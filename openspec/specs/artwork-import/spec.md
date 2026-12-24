# artwork-import Specification

## Purpose

Turns single PCB artwork files (Gerber, Excellon, SVG, DXF, G-code, raster images and PDF pages) into layers that the CAM operations can work on.

## Requirements

### Requirement: Parser chosen by file type
Importing one file SHALL pick the parser from the file extension and content: `.svg` as SVG, `.dxf` as DXF, `.nc`/`.gcode`/`.tap`/`.ngc` without an `M48` header as G-code, `.drl`/`.xln`/`.exc` or any text with `M48` as Excellon, and everything else as Gerber.

#### Scenario: Excellon detected by content
- **WHEN** a user imports a file with an unknown extension whose text contains `M48`
- **THEN** it is parsed as an Excellon drill file and its plating is inferred

#### Scenario: Gerber fallback
- **WHEN** a user imports `board-F_Cu.gbr`
- **THEN** it is parsed as Gerber and becomes a copper layer

### Requirement: Import size and encoding limits
A single imported text file SHALL be at most 50 MB and SHALL decode as UTF-8 or ISO Latin-1; otherwise the import fails with an error and no layer is added.

#### Scenario: Oversized file
- **WHEN** a user imports a 60 MB Gerber file
- **THEN** the import is refused with a size error

### Requirement: Gerber coverage
The Gerber parser SHALL support standard apertures, flashes, region fills, macro-aperture flashes, `G74` single-quadrant arcs and the `LM`/`LR`/`LS` transforms. Aperture blocks and macro strokes are not supported.

#### Scenario: Macro flash
- **WHEN** a Gerber file flashes a macro aperture
- **THEN** the flash appears as copper geometry in the imported layer

### Requirement: Raster artwork import
The system SHALL import a raster image as geometry by thresholding it at a requested physical width, at no more than 256 pixels on the long side. Files of 50 MB or more are refused.

#### Scenario: Bitmap logo
- **WHEN** a user imports a PNG logo with a width of 20 mm
- **THEN** dark pixels become filled geometry 20 mm wide, with a note giving the pixel size

### Requirement: PDF artwork import
The system SHALL import page 1 of a PDF by rasterizing it at media-box scale and thresholding it like a raster image. The result is not a lossless vector import.

#### Scenario: PDF page
- **WHEN** a user imports a two-page PDF
- **THEN** only page 1 is imported, as a layer named "PDF page 1" with a note that it was rasterized
