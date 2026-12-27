// swift-tools-version: 6.0

import PackageDescription

#if os(Linux)
// Build the same Studio engine and terminal entry point without Apple's SDKs.
// Quick Clips, AppAuth and publishing stay in the macOS package below.
let package = Package(
    name: "clip4X",
    products: [.executable(name: "clip4x", targets: ["Clip4XCLI"])],
    targets: [
        .target(name: "Clip4XCore", exclude: [
            "ClipPipeline.swift", "FaceAndCropAnalyzer.swift", "WorkflowRunner.swift",
            "YouTubeConfig.swift", "YouTubeDownloader.swift", "YouTubeLibrary.swift",
            "YouTubeUploader.swift", "ZernioScheduler.swift"
        ]),
        .executableTarget(name: "Clip4XCLI", dependencies: ["Clip4XCore"]),
        .testTarget(name: "Clip4XCoreTests", dependencies: ["Clip4XCore"], exclude: [
            "ExportPipelineTests.swift", "LocalAIMomentRankerTests.swift", "WorkflowRunnerTests.swift",
            "YouTubeImportTests.swift", "YouTubeUploaderTests.swift", "ZernioSchedulerTests.swift"
        ])
    ]
)
#else
let package = Package(
    name: "clip4X",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Clip4X", targets: ["Clip4X"]),
        .executable(name: "clip4x", targets: ["Clip4XCLI"])
    ],
    dependencies: [
        .package(url: "https://github.com/openid/AppAuth-iOS.git", from: "1.7.5")
    ],
    targets: [
        .target(name: "Clip4XCore"),
        .executableTarget(
            name: "Clip4X",
            dependencies: [
                "Clip4XCore",
                .product(name: "AppAuth", package: "AppAuth-iOS")
            ]
        ),
        .executableTarget(
            name: "Clip4XCLI",
            dependencies: ["Clip4XCore"]
        ),
        .testTarget(
            name: "Clip4XCoreTests",
            dependencies: ["Clip4XCore"]
        )
    ]
)
#endif
