// swift-tools-version: 6.0
// Best Card Picker: Swift port of the shared card rules engine, plus the
// app-side core (storage, MapKit category mapping) shared by the iPhone app
// and its widget extension. No third-party dependencies.
import PackageDescription

let package = Package(
    name: "BestCardEngine",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "BestCardEngine", targets: ["BestCardEngine"]),
        .library(name: "CardPickerCore", targets: ["CardPickerCore"]),
    ],
    targets: [
        // Pure scoring logic and the card catalog. Bundles copies of
        // data/cards.json, merchants.json, categories.json and catalog.json
        // (refreshed by ios/scripts/sync-shared-data.sh).
        .target(
            name: "BestCardEngine",
            resources: [
                .copy("Resources/cards.json"), .copy("Resources/merchants.json"), .copy("Resources/categories.json"),
                .copy("Resources/catalog.json"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        // Storage, settings, saved places, MapKit category mapping.
        .target(
            name: "CardPickerCore",
            dependencies: ["BestCardEngine"],
            // brands.json: ~3,900 US chains from the name-suggestion-index
            // (BSD-3-Clause, license copied alongside). ios/scripts/build-brands.py.
            resources: [.copy("Resources/brands.json"), .copy("Resources/brands-LICENSE.md")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "BestCardEngineTests",
            dependencies: ["BestCardEngine"],
            resources: [
                .copy("Resources/golden_tests.json"), .copy("Resources/ts_parity.json"), .copy("Resources/ts_last_digits.json"),
                .copy("Resources/ts_random_parity.json"), .copy("Resources/catalog_tests.json"), .copy("Resources/ts_catalog.json"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "CardPickerCoreTests",
            dependencies: ["CardPickerCore"],
            // build3_*: what build 3's storage code saved (the upgrade test).
            resources: [
                .copy("Resources/ts_app.json"), .copy("Resources/cards_main.json"),
                .copy("Resources/build3_best-card-picker.json"), .copy("Resources/build3_snapshot.json"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
