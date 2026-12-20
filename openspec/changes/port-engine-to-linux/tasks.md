# Tasks

## 1. Compile spike (1 day, no code kept)

- [ ] 1.1 Install the Swift 6 toolchain on Fedora with `swiftly`, and pull the `swift:6` Docker image (Ubuntu)
- [ ] 1.2 Run `swift build --product CopperChecks` in `app/` on both and save the full error list to `openspec/changes/port-engine-to-linux/spike-errors.txt`
- [ ] 1.3 Temporarily stub the six files from the design table and rebuild, to surface Foundation-on-Linux errors hidden behind them; record those too
- [ ] 1.4 Update the estimates in this file and add tasks for any surprises; discard the stubs

## 2. Package manifest

- [ ] 2.1 Declare the `Cupria` product and target only `#if os(macOS)` in `app/Package.swift`
- [ ] 2.2 Add the `apple/swift-crypto` dependency, pinned to an exact version
- [ ] 2.3 Confirm `swift build` on macOS still builds every target and `app/build-app.sh` still produces a signed app

## 3. Hashing

- [ ] 3.1 Replace `import CryptoKit` with `import Crypto` in `JobIntegrity.swift`
- [ ] 3.2 Check that the existing manifest hashes in the check suite are unchanged on macOS

## 4. Zip board-set import

- [ ] 4.1 Replace the `ditto -x -k` call in `BoardSet.swift` with `unzip -q … -x '__MACOSX/*' -d …`, finding `unzip` in `/usr/bin` or `/bin`
- [ ] 4.2 Build the test zip in `Checks/main.swift` and `CoreTests.swift` with `zip -r` instead of `ditto -c -k`
- [ ] 4.3 Keep the existing checks for size limits, `__MACOSX` entries and paths escaping the folder passing on both platforms

## 5. Artwork

- [ ] 5.1 Vendor Nayuki's QR Code generator (C) as target `CQRCode`, with its licence in `licenses/` and `CREDITS.md`
- [ ] 5.2 Rewrite `Artwork.qr` to build module squares from the encoder's grid, keeping level M, the 1–1,000 byte limit and the four-module quiet zone
- [ ] 5.3 Vendor `stb_image.h` as target `CImage`, with its licence notice
- [ ] 5.4 Rewrite `Artwork.raster` and `Artwork.vectorize` to decode through `CImage` into an RGBA buffer with nearest-neighbour scaling to 256 px
- [ ] 5.5 Write a minimal single-page PDF writer and use it in `Artwork.filmPDF` on both platforms
- [ ] 5.6 Gate `Artwork.pdf`: CoreGraphics on macOS; `pdftoppm` plus `CImage` on Linux; a clear error naming poppler-utils when `pdftoppm` is missing
- [ ] 5.7 Gate the Vision QR scan check with `#if canImport(Vision)` and add a module-grid check that runs on both platforms
- [ ] 5.8 Update QR and film PDF golden values once, on macOS, and note the change in the PR

## 6. Controller monitor

- [ ] 6.1 Make `ControllerEndpoint.validate()` accept `/dev/cu.*` and `/dev/ttys*` on macOS, and `/dev/ttyUSB*`, `/dev/ttyACM*` and `/dev/pts/*` on Linux
- [ ] 6.2 Replace `import Darwin` with a `Darwin`/`Glibc` conditional import and fix any termios differences
- [ ] 6.3 Add a POSIX-socket TCP transport for Linux behind `#if !canImport(Network)`, read-only like the macOS transport
- [ ] 6.4 Map `EACCES` on opening a serial device to a message naming the device and the `dialout` group
- [ ] 6.5 Run the loopback TCP and pseudo-terminal controller tests on Linux

## 7. Scripts and parity

- [ ] 7.1 Make `scripts/check-local.sh` branch on `uname -s`: on Linux, run the checks and `swift test`, and skip `xcode-select` and the app build with a message
- [ ] 7.2 Add `scripts/parity-check.sh` that generates the example jobs, prints SHA-256 sums of the programs and `SETUP.txt`, and writes the JSON files with UUIDs replaced by ordered placeholders
- [ ] 7.3 Compare the parity output of macOS and Linux; fix any differences (JSON encoder options, float formatting) until they match, PDF import excepted
- [ ] 7.4 Update `README.md` (Tests, Repository layout) with the Linux build and check instructions

## 8. Verification on both systems

- [ ] 8.1 macOS: `scripts/check-local.sh` passes, `app/build-app.sh` builds, the app opens the LED badge example and exports a job
- [ ] 8.2 Linux (Fedora native and the `swift:6` container): `scripts/check-local.sh` passes
- [ ] 8.3 The `scripts/parity-check.sh` outputs from macOS and Linux are identical
- [ ] 8.4 Paste both check reports and the parity comparison into the pull request
