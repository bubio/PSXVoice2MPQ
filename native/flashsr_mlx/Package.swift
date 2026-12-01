// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "FSRStages",
    platforms: [.macOS("14.0")],
    products: [
        .library(name: "FlashSRC", type: .dynamic, targets: ["FlashSRC"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.31.6"),
    ],
    targets: [
        .target(name: "FlashSRModels", dependencies: [
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "MLXNN", package: "mlx-swift"),
            .product(name: "MLXFast", package: "mlx-swift"),
        ], exclude: ["LICENSE-speech-swift", "VENDORED.txt"]),
        .target(name: "FlashSRC", dependencies: [
            "FlashSRModels",
            .product(name: "MLX", package: "mlx-swift"),
        ]),
        .executableTarget(name: "fsr-tool", dependencies: [
            "FlashSRModels",
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "MLXNN", package: "mlx-swift"),
        ]),
    ]
)
