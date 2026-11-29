// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LocalMindMLX",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "LocalMindMLX", targets: ["LocalMindMLX"]),
        .executable(name: "E5Evaluation", targets: ["E5Evaluation"]),
    ],
    dependencies: [
        .package(path: "../LocalMindCore"),
        .package(url: "https://github.com/ml-explore/mlx-swift.git", exact: "0.31.4"),
        .package(url: "https://github.com/ml-explore/mlx-swift-lm.git", exact: "3.31.3"),
        .package(url: "https://github.com/huggingface/swift-transformers.git", exact: "1.1.9"),
    ],
    targets: [
        .target(name: "LocalMindMLX", dependencies: [
            .product(name: "LocalMindCore", package: "LocalMindCore"),
            .product(name: "MLX", package: "mlx-swift"),
            .product(name: "MLXEmbedders", package: "mlx-swift-lm"),
            .product(name: "MLXLMCommon", package: "mlx-swift-lm"),
            .product(name: "Tokenizers", package: "swift-transformers"),
        ]),
        .executableTarget(name: "E5Evaluation", dependencies: [
            "LocalMindMLX",
            .product(name: "LocalMindCore", package: "LocalMindCore"),
        ]),
    ],
    swiftLanguageModes: [.v6]
)
