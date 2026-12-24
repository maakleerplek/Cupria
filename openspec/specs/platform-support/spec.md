# platform-support Specification

## Purpose

Defines which operating systems and architectures Cupria runs and builds on, how it is distributed, and where its validation runs.

## Requirements

### Requirement: macOS desktop platform
Cupria SHALL run as a native desktop application on macOS 14 or newer. Apple Silicon (ARM64) is the supported architecture; Intel builds are untested.

#### Scenario: Supported macOS version
- **WHEN** a user opens Cupria.app on macOS 14 or newer on Apple Silicon
- **THEN** the application starts without requiring Docker, Python or Qt

#### Scenario: Older macOS
- **WHEN** a user tries to run Cupria on macOS 13 or older
- **THEN** the system refuses to launch the application, because the package targets macOS 14

### Requirement: No other operating systems
Cupria SHALL NOT be offered for any operating system other than macOS. No component of the package is built or tested on Linux or Windows.

#### Scenario: Linux host
- **WHEN** a developer runs the package build on Linux
- **THEN** the build is unsupported: the application target and parts of the engine depend on Apple-only frameworks

### Requirement: Distribution archive
The release build SHALL produce `Cupria.app` and a ZIP archive named after the build architecture. The app bundle is ad-hoc signed and its signature is verified before archiving; it is not notarized.

#### Scenario: Packaging
- **WHEN** a developer runs `app/build-app.sh` on macOS
- **THEN** `Cupria.app` and `Cupria-macOS-<arch>.zip` appear in the repository root, with the licence notices and credits bundled as resources

### Requirement: Local-only validation
All tests and builds SHALL run on the developer's machine. Hosted CI is not used; GitHub Actions stays disabled at repository level.

#### Scenario: Local check run
- **WHEN** a developer runs `scripts/check-local.sh`
- **THEN** the standalone check runner executes the engine checks, writes a JSON report, builds the native app, and stops on the first failure

#### Scenario: XCTest availability
- **WHEN** the selected developer directory is Command Line Tools without full Xcode
- **THEN** the XCTest suite is skipped with a message, and the standalone checks still run
