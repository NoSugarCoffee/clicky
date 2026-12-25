// swift-tools-version: 6.2

// Builds only the app's pure-logic files so their tests run with `swift test`.
// The app itself is built by leanring-buddy.xcodeproj; running xcodebuild from
// a terminal resets the app's macOS privacy permissions, so this package is the
// way to run tests outside Xcode.

import PackageDescription

let appSwiftSettings: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .defaultIsolation(MainActor.self),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("InferIsolatedConformances"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
]

let package = Package(
    name: "Clicky",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "Clicky",
            path: "leanring-buddy",
            sources: [
                "ClaudeStreamEvent.swift",
                "ExplanationProtocolPrompt.swift",
                "ExplanationSegment.swift",
                "HandDrawnStroke.swift",
                "OrderedSpeechQueue.swift",
                "ScreenAnchor.swift",
            ],
            swiftSettings: appSwiftSettings
        ),
        .testTarget(
            name: "ClickyTests",
            dependencies: ["Clicky"],
            path: "leanring-buddyTests",
            exclude: ["leanring_buddyTests.swift"],
            sources: [
                "ClaudeStreamEventTests.swift",
                "ExplanationProtocolPromptTests.swift",
                "ExplanationSegmentTests.swift",
                "HandDrawnStrokeTests.swift",
                "OrderedSpeechQueueTests.swift",
                "ScreenAnchorTests.swift",
            ],
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .enableUpcomingFeature("MemberImportVisibility"),
            ]
        ),
    ]
)
