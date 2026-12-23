# Spec Delta

## ADDED Requirements

### Requirement: Installation scripts
The repository SHALL have a script per system that builds Cupria and installs, updates or removes it for the current user without root: on Linux the browser interface with a menu entry and icon, on macOS the native app and `cupria-cli`.

#### Scenario: Fedora menu
- **WHEN** a Fedora user has run `scripts/install-linux.sh`
- **THEN** Cupria is in the applications menu and opens in the default browser

#### Scenario: Toolchain removed
- **WHEN** the Swift toolchain is removed after installing on Linux
- **THEN** Cupria still starts

### Requirement: Browser interface on both platforms
`cupria-cli serve` SHALL build and run on macOS 14 or newer and on Linux with the Swift 6 toolchain, without other software than a browser.

#### Scenario: Fedora
- **WHEN** a Fedora user runs `cupria-cli serve`
- **THEN** the interface works in Firefox and Chrome
