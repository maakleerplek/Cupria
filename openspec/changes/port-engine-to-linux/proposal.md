# Proposal

## Why

Cupria only runs on macOS, yet its CAM engine is almost entirely plain Swift: 34 of the 40 `CopperCore` files use only Foundation. Making the engine and its checks build on Linux is the first, low-risk step towards a Linux command-line tool and later a Linux interface (see the feasibility study of 20 December 2026). It also lets Linux developers run the engine's full check suite.

## What Changes

- Start with a one-day compile spike on Linux that records every build error before any code changes, and update the task estimates from it.
- Build `CClipper`, `CopperCore`, `CopperChecks` and the XCTest suite with the Swift 6 toolchain on Linux (x86_64 and ARM64; Fedora and Ubuntu tested). The macOS GUI target is declared only on macOS.
- Replace the Apple-only parts of the engine with portable code behind `#if canImport(...)` gates or, where the portable code is simpler, on both platforms:
  - QR artwork: a pure-Swift QR encoder instead of CoreImage.
  - Raster artwork import: a bundled public-domain image decoder instead of ImageIO.
  - Film PDF export: a small built-in PDF writer instead of CoreGraphics.
  - PDF artwork import on Linux: through `pdftoppm` when installed, otherwise refused with a clear message.
  - Job manifest hashing: `swift-crypto` instead of CryptoKit.
  - Controller TCP: POSIX sockets instead of Network.framework; serial: Glibc termios.
  - Zip board-set import: `unzip` instead of `ditto`.
- Accept Linux serial devices (`/dev/ttyUSB*`, `/dev/ttyACM*`) in the controller monitor.
- **BREAKING (spec):** "No other operating systems" no longer holds: the engine is supported on Linux. The macOS app itself is unchanged.
- Require G-code programs and setup sheets to be byte-identical on macOS and Linux for the same inputs, and job JSON files to match apart from generated identifiers (layer, tool and step IDs are random UUIDs, so those files differ between any two runs).
- Make `scripts/check-local.sh` work on Linux.

Out of scope: a Linux GUI, a command-line tool (change `add-command-line-tool`), packaging or distributing Linux binaries, and Windows.

## Capabilities

### New Capabilities

None.

### Modified Capabilities

- `platform-support`: the engine and its checks build and pass on Linux; output must match across platforms; validation runs on both.
- `controller-monitor`: serial device paths depend on the operating system.
- `artwork-import`: PDF import on Linux depends on an external `pdftoppm`.

## Impact

- Code: `app/Package.swift`, `app/Sources/CopperCore/{Artwork,JobIntegrity,ControllerMonitor,CarveraProtocol,BoardSet,Interchange}.swift`, `app/generate-checks.py`, a new C target for the image decoder, `app/Checks/main.swift`, `app/Tests/CopperCoreTests/CoreTests.swift`, `scripts/check-local.sh`.
- Dependencies: adds `swift-crypto` (Apache 2.0) as a package dependency and vendors a public-domain image decoder. Both need the repository owner's agreement.
- Systems: Linux needs the Swift 6 toolchain and `unzip`; PDF import also needs `pdftoppm` (poppler-utils). GitHub Actions runs the checks on both systems (`.github/workflows/checks.yml`).
- The QR code and film PDF output may change in bytes (not in geometry) on macOS too, because both platforms move to the new code.
