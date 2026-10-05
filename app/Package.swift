// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Cupria",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Cupria", targets: ["Cupria"]), .executable(name: "CopperChecks", targets: ["CopperChecks"]), .library(name: "CopperCore", targets: ["CopperCore"])],
    targets: [
        .target(name: "CClipper", publicHeadersPath: "include", cxxSettings: [.headerSearchPath(".")]),
        .target(name: "CopperCore", dependencies: ["CClipper"]),
        .executableTarget(name: "Cupria", dependencies: ["CopperCore"]),
        .executableTarget(name: "CopperChecks", dependencies: ["CopperCore"], path: "Checks"),
        .testTarget(name: "CopperCoreTests", dependencies: ["CopperCore"])
    ],
    swiftLanguageModes: [.v5],
    cxxLanguageStandard: .cxx17
)
