// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LocationDiagnostics",
    platforms: [.macOS(.v13), .iOS(.v17)],
    targets: [
        .target(name: "DiagnosticsCore"),
        .testTarget(name: "DiagnosticsCoreTests", dependencies: ["DiagnosticsCore"])
    ]
)
