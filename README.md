# Cupria

**PCB CAM for Mac.** A native SwiftUI/AppKit workspace for preparing PCB artwork, generating toolpaths and inspecting CNC output.

**Development preview, not a complete FlatCAM replacement.** This repository contains the working macOS app, its Swift/C++ source, a FlatCAM Linux GUI audit, user stories, fixtures, test evidence and the remaining acceptance criteria.

![Cupria workspace](audit/cupria-overview.png)

## Download and build

[Download the Apple Silicon preview](https://github.com/Tom-Michiels/Cupria/releases/tag/v0.1.0-preview). Requires macOS 14 or newer. Unzip and open **Cupria.app**. The build is locally ad-hoc signed, not notarized. Docker, Python and Qt are not required to run the app.

Build on macOS with Swift 6 and Apple Command Line Tools or Xcode:

```sh
cd app
./build-app.sh
```

The script produces `Cupria.app` and a distribution ZIP in the repository root. The supplied release is ARM64. Intel builds have not been tested.

## Workflow

1. Open a Gerber, Excellon, supported SVG/DXF file, or use the example board.
2. Select a layer and choose **Prepare → Isolation routing → Create toolpaths**.
3. Open **Machine**, check tool diameter, cut depth, safe Z, feeds and spindle speed.
4. Generate a CNC job, inspect the preview and export the NC file.
5. Save the document as `.cupria`. Earlier prototype `.coppercam` projects remain readable.

The app includes layer visibility/locking, undo/redo, drawing, grid snapping, measurement, isolation, rectangular cutout with tabs, pocketing, copper clearing, hole milling, panelization, booleans, transforms and basic interchange exports. See [usage instructions](app/LEESMIJ.txt) and the [feature matrix](audit/features-user-stories.csv).

For the new multi-tool flow, open **Fabrication** (⇧⌘P): **Setup → Tools → Job → Checks → Artwork → Export**. The workspace adds persistent machine/tool settings, ordered operations, geometric checks and a reproducible controller handoff. See [the ten-improvement plan](docs/IMPLEMENTATION-PLAN.md), [workflow review](docs/WORKFLOW-REVIEW.md) and [Makera setup](docs/MAKERA-WORKFLOW.md). These changes are under review in dependent PRs; the downloadable v0.1 preview predates them.

## Evidence and limits

- 24 baseline operations exercised through the native GUI on representative fixtures. The new Fabrication screens compile, but GUI acceptance is pending: the native automation connection currently fails before interaction.
- 92 core check functions passed locally; 91 test behavior and one optionally exports reference fixtures. The new combined job test covers isolation, drilling, tabbed cutout, height compensation and Air/Carvera/GRBL output.
- FlatCAM ran in an Ubuntu Docker GUI. Core workflows were exercised, 19 additional plugin panels and nine preference categories inspected.
- 262 Python modules inventoried, with user stories for all 34 plugin modules. Static extraction is not a full manual review or exhaustive GUI test.
- A two-pass isolation overwrite defect in the reference Tcl route was reproduced. The separately tested [patch](audit/proposed-isolation-fix.patch) retains both passes. This does not establish the same defect in FlatCAM's separate GUI isolation plugin.

The [Dutch audit report](audit/Verslag.html) includes screenshots, source links, observations, measured geometry comparisons and open acceptance work. Download/clone the repository and open this HTML file locally; GitHub's file view displays its source. Historical screenshots and evidence retain the original temporary name *CopperCAM Studio*. That name was replaced with Cupria because CopperCAM is an existing unrelated product.

Missing or incomplete: aperture blocks and macro strokes, advanced SVG/DXF, full electrical/netlist DRC, interactive registration, several editors, solder paste, Tcl compatibility and calibrated film output. Offline height maps, geometric checks, rest machining, actual-outline cutouts and bounded raster/PDF import now have implementations and focused core coverage. No physical milling or machine connection has been tested. See [ROADMAP.md](ROADMAP.md).

## Tests

```sh
./scripts/check-local.sh
# Optional explicit report path:
./scripts/check-local.sh /tmp/cupria-test-results.json
```

The standalone runner executes the same test functions using a small assertion adapter; this host has Command Line Tools, without XCTest. All new validation runs locally. GitHub Actions is disabled at repository level at the owner’s request; no hosted CI is used. Core/build checks do not establish GUI or hardware coverage.

The local script regenerates the runner, runs core checks, builds the native app, and runs XCTest too when full Xcode is selected. It stops on failure. Packaging is a separate local command: `./app/build-app.sh`. There are no GitHub workflow files in this branch; keep repository Actions disabled when merging older PR branches.

For reference output, create a directory and set `COPPERCAM_REFERENCE_DIR` when running CopperChecks. This legacy environment variable and internal `CopperCore` module name remain stable.

## FlatCAM credits

Cupria is inspired by **[FlatCAM](https://github.com/jpcgt/flatcam)** and **[FlatCAM Evo](https://github.com/mekatrol/flatcam)**. Thank you to **Juan Pablo Caram**, **Marius Stanciu**, the FlatCAM contributors and the maintainers of the tested source tree for the original PCB CAM workflows and open source work.

Reference commit: `d0a86cf4f1ac41a206b20f316d4a29f28a93bbff` in `mekatrol/flatcam`. This is an independent native implementation informed by that code and behavior, not an official FlatCAM release or endorsed port. Cupria does not bundle a Python/Qt FlatCAM runtime.

Polygon operations use **Clipper2 by Angus Johnson and contributors**, pinned to `f9c5eb6e14a59f6f5d65fbfb3564519a561cf4fd`.

See [CREDITS.md](CREDITS.md), [MIT license](LICENSE), [FlatCAM's original MIT notice](licenses/FLATCAM-LICENSE.txt) and [Clipper2's Boost license](licenses/CLIPPER2-LICENSE.txt). These notices are also bundled in the application. Credits are available in **About Cupria**.

## Repository layout

- `app/` — native package, icon, build script, core checks and GUI fixtures.
- `audit/` — report, feature inventory, screenshots, test results and reference outputs.
- `scripts/` — static audit/report generators and native icon source.
- `Dockerfile`, `start.sh`, `LEESMIJ.txt` — repeat the Linux GUI reference setup.
- `licenses/` — original third-party license notices.
