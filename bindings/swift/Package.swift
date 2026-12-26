// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Wasmoffice",
    platforms: [
        .macOS(.v13),
        .iOS(.v16),
    ],
    products: [
        .library(
            name: "Wasmoffice",
            targets: ["Wasmoffice"]
        ),
    ],
    targets: [
        .systemLibrary(
            name: "CWasmoffice"
        ),
        .target(
            name: "Wasmoffice",
            dependencies: ["CWasmoffice"],
            linkerSettings: [
                .linkedLibrary("wasmoffice_native"),
                .linkedLibrary("pthread", .when(platforms: [.linux])),
                .linkedLibrary("dl", .when(platforms: [.linux])),
                .linkedLibrary("m"),
            ]
        ),
    ]
)
