// swift-tools-version:5.9
//
// StayPlay — Swift Package Manager manifest.
//
// `swift build` builds the menu bar app as a plain executable (handy for CI and
// quick local runs); `swift test` runs the pure-logic unit tests in StayPlayCore.
// For a proper .app bundle (Info.plist, LSUIElement, icons, entitlements) use the
// XcodeGen project described in project.yml.

import PackageDescription

let package = Package(
    name: "StayPlay",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "StayPlay", targets: ["StayPlay"]),
        .library(name: "StayPlayCore", targets: ["StayPlayCore"])
    ],
    targets: [
        .target(
            name: "StayPlayCore",
            path: "Sources/StayPlayCore"
        ),
        .executableTarget(
            name: "StayPlay",
            dependencies: ["StayPlayCore"],
            path: "Sources/StayPlay"
        ),
        .testTarget(
            name: "StayPlayTests",
            dependencies: ["StayPlayCore"],
            path: "Tests/StayPlayTests"
        )
    ]
)
