// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HomeOffice",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(name: "HomeOffice"),
        .testTarget(name: "HomeOfficeTests", dependencies: ["HomeOffice"]),
    ],
    swiftLanguageModes: [.v5]
)
