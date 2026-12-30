// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "HomeOffice",
    platforms: [.macOS(.v26)],
    targets: [.executableTarget(name: "HomeOffice")],
    swiftLanguageModes: [.v5]
)
