# Spec Delta

## ADDED Requirements

### Requirement: Linux engine support
The polygon library, the CAM engine, the standalone check runner and the XCTest suite SHALL build and pass with the Swift 6 toolchain on Linux, on x86_64 and ARM64. The desktop application is not built on Linux.

#### Scenario: Engine build on Fedora
- **WHEN** a developer runs `swift build` in `app/` on Fedora with the Swift 6 toolchain
- **THEN** the engine and the check runner build without errors and the macOS application target is not part of the build

#### Scenario: Checks on Linux
- **WHEN** a developer runs the standalone checks and `swift test` on Linux
- **THEN** every check passes, except those marked as needing a macOS-only framework, which report as skipped

### Requirement: Cross-platform output parity
For the same inputs, the engine SHALL produce byte-identical G-code programs and setup sheets on macOS and on Linux. Job JSON files (project, steps, tools, manifest) SHALL be equal once generated identifiers and the hashes that depend on them are ignored.

#### Scenario: Example job on both systems
- **WHEN** the Carvera Air sensor example job is generated on macOS and on Linux
- **THEN** `00_complete_job.nc` and `SETUP.txt` are identical byte for byte on both, and `job-steps.json` matches once step, layer and tool identifiers are ignored

## RENAMED Requirements

- FROM: `### Requirement: Local-only validation`
- TO: `### Requirement: Validation on both systems`

## MODIFIED Requirements

### Requirement: Validation on both systems
Every test and build SHALL be runnable on the developer's machine with the scripts in the repository. GitHub Actions SHALL run those same scripts on macOS and Linux for each pull request. A change touching the engine SHALL be validated on both macOS and Linux before it is merged.

#### Scenario: Pull request
- **WHEN** a pull request is opened or updated
- **THEN** the checks run on macOS and on Linux, and the generated job files of both systems are compared

#### Scenario: Local check run
- **WHEN** a developer runs `scripts/check-local.sh`
- **THEN** the standalone check runner executes the engine checks, writes a JSON report, builds the native app, and stops on the first failure

#### Scenario: Local check run on Linux
- **WHEN** a developer runs `scripts/check-local.sh` on Linux
- **THEN** the script runs the standalone checks and `swift test`, skips the native app build with a message, and stops on the first failure

#### Scenario: XCTest availability
- **WHEN** the selected developer directory is Command Line Tools without full Xcode
- **THEN** the XCTest suite is skipped with a message, and the standalone checks still run

## REMOVED Requirements

### Requirement: No other operating systems
**Reason**: The engine and its checks now build and run on Linux.
**Migration**: The macOS desktop application stays macOS-only; see "Linux engine support" for what runs on Linux. Windows remains unsupported.
