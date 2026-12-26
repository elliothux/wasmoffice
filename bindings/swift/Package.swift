// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "WasmOffice",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "WasmOffice",
            targets: ["WasmOffice"]
        ),
    ],
    targets: [
        .systemLibrary(
            name: "CWasmOffice"
        ),
        .target(
            name: "WasmOffice",
            dependencies: ["CWasmOffice"],
            linkerSettings: [
                .linkedLibrary("wasmoffice_native"),
                .linkedLibrary("pthread", .when(platforms: [.linux])),
                .linkedLibrary("dl", .when(platforms: [.linux])),
                .linkedLibrary("m"),
            ]
        ),
        .testTarget(
            name: "WasmOfficeTests",
            dependencies: ["WasmOffice"]
        ),
    ]
)
