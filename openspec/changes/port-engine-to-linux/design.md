# Design

## Context

`app/Package.swift` declares five targets: `CClipper` (vendored Clipper2, C++17), `CopperCore` (engine, ~6,300 lines), `Cupria` (SwiftUI/AppKit app), `CopperChecks` (standalone check runner) and `CopperCoreTests` (XCTest). `platforms: [.macOS(.v14)]` does not stop a Linux build by itself; the Apple-only imports do. They sit in seven places (the SVG importer was found by the compile spike; see `spike-errors.txt`):

| File | Apple-only API | Used for |
| --- | --- | --- |
| `CopperCore/Artwork.swift` | CoreImage, ImageIO, CoreGraphics | QR codes, raster import, PDF import, film PDF export |
| `CopperCore/JobIntegrity.swift` | CryptoKit | SHA-256 of job files |
| `CopperCore/ControllerMonitor.swift` | Network, Darwin | TCP and serial telemetry |
| `CopperCore/CarveraProtocol.swift` | — (device-path rule only) | `ControllerEndpoint.validate()` accepts `/dev/cu.*` and `/dev/ttys*` only |
| `CopperCore/BoardSet.swift` | `/usr/bin/ditto` (process) | unpacking zip board sets |
| `CopperCore/Interchange.swift` | `XMLParser` lives in `FoundationXML` on Linux | SVG import |
| `Tests/.../CoreTests.swift` (generates `Checks/main.swift`) | Vision, CoreGraphics, ImageIO, Darwin sockets, `/usr/bin/ditto` | QR scan check, test PNG, loopback TCP server, test zips |

`CopperCore` itself uses no Combine; the GUI's `Workspace.swift` does, but the GUI stays macOS-only. G-code numbers come from `number(_:_:)` in `Model.swift`, which formats with `String(format:locale: en_US_POSIX)`.

Swift is not installed on the analysis machine, so nothing here has been compiled on Linux yet. Task group 1 (the spike) checks these assumptions.

## Goals / Non-Goals

**Goals:**
- Engine, check runner and XCTest suite build and pass on Linux with the Swift 6 toolchain.
- The macOS app builds and behaves as before; `build-app.sh` is unchanged.
- Engine output is byte-identical on both platforms for the same inputs.
- One command, `scripts/check-local.sh`, validates either platform.

**Non-Goals:**
- A Linux GUI, a CLI tool, Linux packaging, Windows.
- Rewriting working macOS code where no portability gain exists.

## Decisions

### D1. One shared code path where output must match; gates where it need not
Artwork output (QR geometry, raster vectorizing, film PDF) and job hashing feed files that must be identical across platforms, so they move to portable code **on both platforms**. Transport code (TCP, serial) produces no files, so it keeps the macOS implementation and adds a Linux one behind `#if canImport(Network)` / `#if canImport(Glibc)`.
*Alternative:* gate everything and keep macOS untouched. Rejected: two QR or PDF implementations would make the parity requirement impossible to meet.

### D2. QR codes from a vendored C encoder
Vendor Nayuki's QR Code generator (C, MIT licence) as a new C target `CQRCode`, next to `CClipper`. It returns the module grid directly, so `Artwork.qr` builds squares per dark module instead of rasterizing a CoreImage bitmap. Error-correction level M and the four-module quiet zone stay.
*Trade-off:* the encoder may choose a different mask pattern than CoreImage, so QR geometry changes once on macOS. It still encodes the same text. Update the QR golden checks after this change.
*Alternative:* a pure-Swift port. Rejected for now: more code to own; the C library is small and widely used.

### D3. Raster decoding with stb_image
Vendor `stb_image.h` (public domain / MIT) as a C target `CImage` and decode PNG, JPEG, BMP and GIF on both platforms. On macOS, formats stb_image cannot read (TIFF, HEIC, WebP and others the import dialog accepts) still go through ImageIO, so no format is lost; parity holds for the four common formats. The existing thresholding and run-length vectorizing in `Artwork.vectorize` stays, but reads from a plain RGBA buffer instead of a `CGContext`. Scaling to 256 px on the long side uses nearest-neighbour sampling, matching today's `interpolationQuality = .none`.

### D4. Film PDF written by hand
`Artwork.filmPDF` writes a minimal PDF 1.4 file with one page, one content stream of `m`/`l`/`h`/`f` operators and a cross-reference table. No fonts or images are needed. Numbers use `number(_:_:)` so they print the same on both platforms.

### D5. PDF import
macOS keeps `CGPDFDocument` rasterizing. Linux runs `pdftoppm -f 1 -l 1 -r <dpi> -png` into a temporary folder, then decodes the PNG through D3. Without `pdftoppm` on `PATH`, import is refused (see the `artwork-import` delta). PDF import is therefore the one place where output may differ between platforms; parity checks exclude it.
*Alternative:* link Poppler or MuPDF. Rejected: GPL/AGPL licences conflict with Cupria's MIT licence.

### D6. Hashing through swift-crypto
Add `apple/swift-crypto` as a package dependency and `import Crypto`. On Apple platforms it forwards to CryptoKit, so hashes are unchanged.

### D7. Transport on Linux
- TCP: a blocking POSIX socket (`getaddrinfo`, `connect`) read on the existing Dispatch queue with a `DispatchSourceRead`, mirroring the serial path. Keeps the read-only rule: only `CarveraProtocol` probes and status queries are written.
- Serial: the existing termios code compiles against Glibc with `import Glibc` in place of `import Darwin`; `TIOCEXCL`, `TIOCNXCL` and `cfsetspeed` exist there. `ControllerEndpoint.validate()` takes the platform's device prefixes. A failed `open` with `EACCES` produces the `dialout` hint.

### D8. Zip import with unzip on both platforms
Replace `ditto -x -k` with `/usr/bin/unzip -q <zip> -x '__MACOSX/*' -d <folder>`. The entry listing already uses `unzip -Z1`. The tests build their zip with `/usr/bin/zip -r` instead of `ditto -c -k`. Locate both tools via a short list (`/usr/bin`, `/bin`) instead of one fixed path.

### D9. Package manifest and scripts
- `Package.swift`: declare the `Cupria` product and target only `#if os(macOS)`; add `CQRCode`, `CImage` and the `swift-crypto` dependency.
- `Checks/main.swift` and `CoreTests.swift`: wrap the Vision QR scan in `#if canImport(Vision)`; on Linux, check the QR module grid against the encoder's own output instead.
- `scripts/check-local.sh`: branch on `uname -s`; on Linux, skip `xcode-select` and the app build and always run `swift test`.

### D10. Proving parity
Add a parity script, `scripts/parity-check.sh`, that generates the example jobs (`CUPRIA_AIR_SAMPLE_DIR`, `CUPRIA_KICAD_EXAMPLE_DIR`), writes SHA-256 sums of the programs and `SETUP.txt`, and writes the JSON files with every UUID replaced by a placeholder in order of appearance. Layer, tool and step IDs are random `UUID()` values, so `project.cupria`, `job-steps.json`, `machine-and-tools.json` and `manifest.json` differ between any two runs, even on one machine. Running the script on both systems and diffing the two outputs gives the cross-platform evidence. JSON output needs care: check that `JSONEncoder` with `.sortedKeys` escapes `/` and formats doubles the same on Linux Foundation; if not, set `.withoutEscapingSlashes` on both platforms or normalise output.

### D11. Linux environments
Use the official `swift:6` Docker image (Ubuntu) and the native Fedora toolchain (via `swiftly`). Both must pass.

## Risks / Trade-offs

- [Foundation differs on Linux: `URL.resourceValues`, `ObjCBool`, `NSString.pathExtension`, `NSMutableData`] → The spike lists every failure before estimates are fixed.
- [JSON formatting differs across Foundation implementations] → D10 parity check; normalise encoder options if needed.
- [QR geometry changes on macOS once] → Accept it; document it in the changelog; the same text still scans.
- [New dependencies need the owner's agreement] → Raise in the pull request; both are permissive and small.
- [Not every developer has both systems] → GitHub Actions runs the local scripts on macOS and Linux for each pull request. It was first left out, because the original repository has Actions disabled; the repository in the `maakleerplek` organization is public, where the standard runners are free.
- [Serial hardware is untested on both systems] → Pseudo-terminal tests cover the code path; hardware testing stays open, as on macOS today.
