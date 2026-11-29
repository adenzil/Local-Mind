// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LocalMindCore",
    platforms: [.macOS(.v26)],
    products: [.library(name: "LocalMindCore", targets: ["Domain", "Persistence", "DocumentProcessing", "AnswerGeneration", "Retrieval"])],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.0"),
        .package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20"),
    ],
    targets: [
        .target(name: "Domain"),
        .target(name: "Persistence", dependencies: ["Domain", .product(name: "GRDB", package: "GRDB.swift")]),
        .target(name: "DocumentProcessing", dependencies: ["Domain", "Persistence", .product(name: "ZIPFoundation", package: "ZIPFoundation")]),
        .target(name: "AnswerGeneration", dependencies: ["Domain"]),
        .target(name: "Retrieval", dependencies: ["Domain"]),
        .testTarget(name: "DomainTests", dependencies: ["Domain"], resources: [.copy("Fixtures")]),
        .testTarget(name: "RetrievalTests", dependencies: ["Domain", "DocumentProcessing", "Retrieval"]),
        .testTarget(name: "LibraryTests", dependencies: ["Domain", "Persistence", "DocumentProcessing", "AnswerGeneration",
                                                        .product(name: "GRDB", package: "GRDB.swift")],
                    resources: [.copy("Fixtures")]),
    ],
    swiftLanguageModes: [.v6]
)
