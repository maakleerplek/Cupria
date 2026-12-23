# Tasks

## 1. Shared planning
- [x] 1.1 Move the steps from options to job out of the `plan` command into code shared with `serve`; `plan` output stays the same
- [x] 1.2 `CAM.narrowGaps`, with a check

## 2. Server
- [x] 2.1 `cupria-cli serve` with Hummingbird on 127.0.0.1, embedded web files, `--port` and `--no-open`
- [x] 2.2 Host and header checks
- [x] 2.3 Board import, default setup, plan (start, state, cancel), program and zip

## 3. Interface
- [x] 3.1 Import by drop, files or folder; board summary
- [x] 3.2 Machine, stock, cutters and plan options; remembered in the browser
- [x] 3.3 Canvas with layers, toolpaths and result view; zoom and pan
- [x] 3.4 Simulation
- [x] 3.5 Warnings, narrow gaps, out-of-date state and downloads

## 4. Checks
- [x] 4.1 Server checks: refusals, import, plan equal to the command line, cancel, download
- [x] 4.2 Drive the page in a real browser with the LED badge and a real two-sided board
- [x] 4.3 `scripts/check-local.sh` passes on Fedora and in the Ubuntu container
- [ ] 4.4 macOS: builds and works

## 5. Installation
- [x] 5.1 `serve --app`: reuse, other port, stop with the last page; with a check
- [x] 5.2 `scripts/install-linux.sh`, tested on Fedora with KDE
- [x] 5.3 `scripts/install-macos.sh`
- [ ] 5.4 macOS: run the script, start the app, uninstall

## 6. Documentation
- [x] 6.1 README section
