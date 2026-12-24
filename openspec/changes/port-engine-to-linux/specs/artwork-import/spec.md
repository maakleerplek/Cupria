# Spec Delta

## MODIFIED Requirements

### Requirement: PDF artwork import
The system SHALL import page 1 of a PDF by rasterizing it at media-box scale and thresholding it like a raster image. The result is not a lossless vector import. On Linux, rasterizing uses the external `pdftoppm` program; without it, PDF import is refused with a message to install poppler-utils.

#### Scenario: PDF page
- **WHEN** a user imports a two-page PDF
- **THEN** only page 1 is imported, as a layer named "PDF page 1" with a note that it was rasterized

#### Scenario: Linux without pdftoppm
- **WHEN** a PDF is imported on Linux and `pdftoppm` is not installed
- **THEN** the import fails with a message to install poppler-utils, and no layer is added
