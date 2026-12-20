# Spec Delta

## ADDED Requirements

### Requirement: Command-line tool on both platforms
The `cupria-cli` executable SHALL build and run on macOS 14 or newer and on Linux with the Swift 6 toolchain, and produce byte-identical programs and setup sheets on both for the same inputs.

#### Scenario: Same job on both systems
- **WHEN** `cupria-cli plan` runs with the same board, machine and options on macOS and on Linux
- **THEN** the two job folders hold the same file names, and their programs and `SETUP.txt` are byte-identical
