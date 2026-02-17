// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "danger-verify",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(
            name: "danger-verify",
            path: "Sources"
        ),
    ]
)
