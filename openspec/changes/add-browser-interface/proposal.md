# Proposal

## Why

Linux users can plan a job with `cupria-cli`, but cannot see what it will do. Checking toolpaths before milling needs a picture: where the cutter goes, what is left, and where the design is too fine for the tool. On 23 December 2026 the user of the Linux port chose a browser interface over GTK, because one interface can then serve Linux and macOS.

## What Changes

- Add `cupria-cli serve`: a local web server on the loopback address that opens the interface in the browser.
- The interface covers board import (drag and drop), stock, tools and plan options, planning with progress and cancel, a zoomable preview, a simulation of the exported program, and download of the job.
- The preview is drawn from the exported G-code, not from the planner's own paths, so it shows what the machine will run.
- Add installation scripts for Linux and macOS, and an application mode that stops with its last page.
- Show where copper gaps are narrower than the cutter.
- Move the steps between options and job, now in the `plan` command, into code that `plan` and `serve` share.

Out of scope: editing geometry or single job steps, the 3D machine view, artwork tools, the controller monitor, sending jobs to the machine, and replacing the macOS app.

## Capabilities

### New Capabilities

- `browser-interface`: planning, checking and exporting a job in a browser on Linux and macOS.

### Modified Capabilities

- `platform-support`: the browser interface is part of what runs on Linux.

## Impact

- Code: `app/Sources/CupriaCLI/` (server, web files), `app/Sources/CopperCore/CAM.swift` (narrow gaps).
- Dependencies: `hummingbird` (Apache 2.0) and the SwiftNIO packages it uses; to be agreed with the repository owner.
- Depends on `add-command-line-tool`. Replaces the prototype comparison in `choose-linux-interface`.
