// swift-tools-version: 6.2
// LocalLLM: a small open model run on the device's GPU through MLX, for devices where Apple's
// Foundation Models are not available (deviceNotEligible). A spike: see README.md for why it breaks
// the "Apple SDK only" rule, and what it is allowed to do.
//
// Pinned exactly, so a build is the same build next week:
//   mlx-swift-lm 3.33.0   (MIT, Apple's ml-explore org): model code, loading, generation
//   mlx-swift    0.33.x   (MIT, Apple's ml-explore org): the array library and its Metal kernels
//   swift-transformers 1.1.9 (Apache-2.0, Hugging Face): the tokenizer and its chat template.
//     1.1.9 is the last release that does not pull in swift-huggingface (and through it swift-nio).
import PackageDescription

let package = Package(
    name: "LocalLLM",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "LocalLLM", targets: ["LocalLLM"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift-lm", exact: "3.33.0"),
        .package(url: "https://github.com/ml-explore/mlx-swift", .upToNextMinor(from: "0.33.0")),
        .package(url: "https://github.com/huggingface/swift-transformers", exact: "1.1.9"),
    ],
    targets: [
        .target(
            name: "LocalLLM",
            dependencies: [
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXLLM", package: "mlx-swift-lm"),
                .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
                .product(name: "Tokenizers", package: "swift-transformers"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
