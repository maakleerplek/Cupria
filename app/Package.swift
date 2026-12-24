// swift-tools-version: 6.0
import PackageDescription

var products: [Product] = [
    .executable(name: "CopperChecks", targets: ["CopperChecks"]),
    .library(name: "CopperCore", targets: ["CopperCore"]),
    // Not named "cupria": that collides with the app on case-insensitive file systems.
    .executable(name: "cupria-cli", targets: ["CupriaCLI"]),
]
var targets: [Target] = [
    .target(name: "CClipper", publicHeadersPath: "include", cxxSettings: [.headerSearchPath(".")]),
    // Vendored C: QR encoding (Nayuki, MIT) and image decoding (stb_image, public domain/MIT).
    .target(name: "CQRCode"),
    .target(name: "CImage"),
    .target(
        name: "CopperCore",
        dependencies: ["CClipper", "CQRCode", "CImage", .product(name: "Crypto", package: "swift-crypto")]),
    .executableTarget(
        name: "CupriaCLI",
        dependencies: [
            "CopperCore",
            .product(name: "ArgumentParser", package: "swift-argument-parser"),
            .product(name: "Hummingbird", package: "hummingbird"),
        ],
        resources: [.embedInCode("web")]),
    .executableTarget(name: "CopperChecks", dependencies: ["CopperCore"], path: "Checks"),
    .testTarget(name: "CopperCoreTests", dependencies: ["CopperCore"]),
]
// The desktop app uses SwiftUI, AppKit and SceneKit, which exist only on macOS. The engine,
// the command-line tool, the check runner and the tests also build on Linux.
#if os(macOS)
products.insert(.executable(name: "Cupria", targets: ["Cupria"]), at: 0)
targets.append(.executableTarget(name: "Cupria", dependencies: ["CopperCore"]))
#endif

let package = Package(
    name: "Cupria",
    platforms: [.macOS(.v14)],
    products: products,
    dependencies: [
        // SHA-256 for job manifests. On Apple platforms it forwards to CryptoKit.
        .package(url: "https://github.com/apple/swift-crypto.git", exact: "5.4.0"),
        // Command-line parsing for cupria-cli only.
        .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.8.2"),
        // Local HTTP server for the browser interface (`cupria-cli serve`).
        .package(url: "https://github.com/hummingbird-project/hummingbird.git", exact: "2.29.0"),
    ],
    targets: targets,
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
