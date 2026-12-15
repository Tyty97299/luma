// swift-tools-version: 5.9
import PackageDescription

/// The maths that does not need a camera, built as its own module so a plain
/// `swift test` (no simulator, no phone) can check it on macOS or Linux.
///
/// The app target also compiles these files. They are Foundation only, so the
/// package stays portable.
let package = Package(
    name: "LumaMath",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "LumaMath", targets: ["LumaMath"])
    ],
    targets: [
        .target(
            name: "LumaMath",
            path: "Luma",
            sources: [
                "Engine/ColorScience.swift",
                "Engine/GeometryMath.swift",
                "Engine/NoiseModel.swift",
                "Engine/SharpnessMath.swift",
                "Engine/TilePlanner.swift",
                "Model/CaptureMode.swift"
            ]
        ),
        .testTarget(
            name: "LumaMathTests",
            dependencies: ["LumaMath"],
            path: "Tests/LumaMathTests"
        )
    ]
)
