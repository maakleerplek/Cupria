# Credits and provenance

## FlatCAM and FlatCAM Evo

Cupria's PCB CAM workflows and feature audit are informed by FlatCAM and FlatCAM Evo:

- **Juan Pablo Caram** — original FlatCAM, copyright 2014–2018.
- **Marius Stanciu** — FlatCAM Evo, copyright 2018–2023.
- **FlatCAM contributors and maintainers**, including the tested `mekatrol/flatcam` source tree.
- Original project: https://github.com/jpcgt/flatcam
- Tested source: https://github.com/mekatrol/flatcam/tree/d0a86cf4f1ac41a206b20f316d4a29f28a93bbff
- Original license: [MIT, preserved verbatim](licenses/FLATCAM-LICENSE.txt).

The audit includes source-derived labels/tooltips and a small proposed FlatCAM patch. Their original copyright and MIT notice are preserved. The complete upstream tree is fetched separately for Docker reproduction; it is not copied into Cupria's Swift package.

Cupria is an independent project. No affiliation, endorsement, complete feature parity, or general superiority over FlatCAM is claimed.

## Clipper2

Polygon boolean operations and offsets use **Clipper2**, by **Angus Johnson and contributors**.

- Upstream: https://github.com/AngusJohnson/Clipper2
- Commit: `f9c5eb6e14a59f6f5d65fbfb3564519a561cf4fd`
- License: [Boost Software License 1.0](licenses/CLIPPER2-LICENSE.txt).
- Original copyright headers remain in `app/Sources/CClipper/`.

## QR Code generator

QR code artwork is encoded with the **QR Code generator library (C)** by **Project Nayuki**.

- Upstream: https://github.com/nayuki/QR-Code-generator
- Commit: `9a217d443937f60cc56c1458c39a211d7f2d3af5`
- License: [MIT](licenses/QRCODEGEN-LICENSE.txt).
- Original copyright headers remain in `app/Sources/CQRCode/`.

## stb_image

Raster artwork (PNG, JPEG, BMP, GIF) is decoded with **stb_image** by **Sean Barrett and contributors**.

- Upstream: https://github.com/nothings/stb
- Commit: `21866938dc8288aec83f31bb02e655a0d3847cd7`
- License: [public domain or MIT, at your choice](licenses/STB-IMAGE-LICENSE.txt).
- The original header remains in `app/Sources/CImage/`.

## Cupria

The [Carvera Community Controller](https://github.com/Carvera-Community/Carvera_Controller), its contributors and the community firmware maintainers provided the public wire-protocol reference for Cupria's independently implemented Swift status monitor. Research versions: controller `63da3c0a8ab6bca2563ff4c2aadb7ab5323335bf`, firmware `2fd69ee0542e75f1ad0561e93317308c32ebe863`. No controller Python source, CAD model or artwork is bundled. The procedural machine illustration is original Cupria code. Autodesk Fusion's documented machine/stock visualization workflow informed the feature; no Autodesk assets or code are included. See [research and implementation notes](docs/COMMUNITY-CONTROLLER-NL.md).

The native SwiftUI/AppKit interface, Swift CAM layer, tests, generated example artwork, icon and audit tooling were developed for this project with AI assistance using OpenAI Codex. The native application uses Apple's system frameworks and the bundled Clipper2 bridge. No FlatCAM icon or branding is presented as Cupria's own.

The early prototype used the temporary name **CopperCAM Studio**. It was renamed **Cupria — PCB CAM for Mac** after a name search found the unrelated [Galaad CopperCAM product](https://www.galaad.net/coppercam-download-eng.html). Historical evidence and `.coppercam` fixtures retain that temporary name; they do not originate from Galaad's software.

Cupria is a project name selected for its copper association and short macOS-style presentation. The web/GitHub name search was a basic collision check, not a trademark clearance.
