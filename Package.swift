// swift-tools-version: 5.9
import PackageDescription

/// The maths that does not need a camera, built as its own module so a plain
/// `swift test` (no simulator, no phone) can check it on macOS or Linux.
///
/// The app target also compiles these files. They are Foundation only, except
/// for the CoreImage look stage, which is behind `#if canImport(CoreImage)`,
/// so the package stays portable.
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
                "Camera/MotionPicker.swift",
                "Engine/ColorScience.swift",
                "Engine/CoreImageStages.swift",
                "Engine/FrameAligner.swift",
                "Engine/PhotoEncoder.swift",
                "Engine/GeometryMath.swift",
                "Engine/NoiseModel.swift",
                "Engine/OrientationMath.swift",
                "Engine/PhotoTuning.swift",
                "Engine/SharpnessMath.swift",
                "Engine/TilePlanner.swift",
                "Model/CaptureMode.swift",
                "Model/Look.swift"
            ],
            swiftSettings: [.unsafeFlags(["-strict-concurrency=complete"])]
        ),
        .testTarget(
            name: "LumaMathTests",
            dependencies: ["LumaMath"],
            path: "Tests/LumaMathTests",
            swiftSettings: [.unsafeFlags(["-strict-concurrency=complete"])]
        ),
        // The picture check: synthetic frames through the real engine maths.
        // The CPU tests run everywhere; the kernel tests need Metal and skip
        // cleanly without it (see Tests/LumaPictureTests).
        .testTarget(
            name: "LumaPictureTests",
            dependencies: ["LumaMath"],
            path: "Tests/LumaPictureTests",
            swiftSettings: [.unsafeFlags(["-strict-concurrency=complete"])]
        )
    ]
)
