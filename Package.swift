// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "SheetSwift",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "SheetSwift", targets: ["SheetSwift"])
    ],
    targets: [
        .target(
            name: "SheetSwift",
            linkerSettings: [.linkedLibrary("z"), .linkedLibrary("xml2")]
        ),
        .testTarget(name: "SheetSwiftTests", dependencies: ["SheetSwift"]),
    ]
)
