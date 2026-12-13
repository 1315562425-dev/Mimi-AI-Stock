// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MimiCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "MimiCore", targets: ["MimiCore"]),
    ],
    targets: [
        .target(
            name: "MimiCore",
            path: "Sources",
            exclude: [
                "UI",
                "AppViewModel.swift",
                "ContentView.swift",
                "MimiAIStockApp.swift",
                "Stage0SQLiteStore.swift"
            ],
            sources: ["Core", "Database", "Data", "Services"]
        ),
        .testTarget(
            name: "MimiCoreTests",
            dependencies: ["MimiCore"],
            path: "Tests/MimiCoreTests",
            resources: [
                .copy("parity_fixtures.json")
            ]
        ),
    ]
)
