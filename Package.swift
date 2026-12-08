// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "notionalia",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "SidecarCore", targets: ["SidecarCore"]),
        // Product names are what users type. Targets/modules keep their
        // original names (SidecarCore/SidecarApp) so history is untouched.
        .executable(name: "notionalia", targets: ["SidecarApp"]),
        .executable(name: "notionalia-probe", targets: ["NotionaliaProbe"]),
        .executable(name: "notionalia-chat", targets: ["NotionaliaChat"]),
        .executable(name: "notionalia-checks", targets: ["SidecarChecks"]),
    ],
    targets: [
        .target(name: "SidecarCore"),
        .executableTarget(name: "NotionaliaProbe", dependencies: ["SidecarCore"]),
        .executableTarget(name: "NotionaliaChat", dependencies: ["SidecarCore"]),
        .executableTarget(
            name: "SidecarApp",
            dependencies: ["SidecarCore"],
            path: "Sources/SidecarApp",
            resources: [.copy("Resources")]
        ),
        .executableTarget(
            name: "SidecarChecks",
            dependencies: ["SidecarCore"],
            path: "Sources/SidecarChecks"
        ),
    ],
    swiftLanguageModes: [.v5]
)
