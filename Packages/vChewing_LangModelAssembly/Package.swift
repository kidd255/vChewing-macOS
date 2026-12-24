// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "LangModelAssembly",
  platforms: [
    .macOS(.v12),
  ],
  products: [
    .library(
      name: "LangModelAssembly",
      targets: ["LangModelAssembly"]
    ),
    .library(
      name: "LMAssemblyMaterials4Tests",
      targets: ["LMAssemblyMaterials4Tests"]
    ),
    .library(
      name: "LearningDBKit",
      targets: ["LearningDBKit"]
    ),
  ],
  dependencies: [
    .package(path: "../CSQLite3Lib"),
    .package(path: "../RMJay_LineReader"),
    .package(path: "../vChewing_Homa"),
    .package(path: "../vChewing_Shared"),
    .package(path: "../vChewing_SwiftExtension"),
    .package(path: "../vChewing_Tekkon"),
  ],
  targets: [
    .target(
      name: "TrieKit",
      dependencies: [
        .product(name: "SwiftExtension", package: "vChewing_SwiftExtension"),
      ]
    ),
    .target(
      name: "LearningDBKit",
      dependencies: [
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
      ]
    ),
    .target(
      name: "LMAssemblyMaterials4Tests",
      resources: [
        .process("Resources"),
      ]
    ),
    .target(
      name: "LangModelAssembly",
      dependencies: [
        "TrieKit",
        "LearningDBKit",
        .product(name: "LineReader", package: "RMJay_LineReader"),
        .product(name: "Homa", package: "vChewing_Homa"),
        .product(name: "Shared", package: "vChewing_Shared"),
        .product(name: "SwiftExtension", package: "vChewing_SwiftExtension"),
      ],
      resources: [
        .process("Resources"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .testTarget(
      name: "LearningDBKitTests",
      dependencies: ["LearningDBKit"]
    ),
    .testTarget(
      name: "TrieKitTests",
      dependencies: [
        "TrieKit",
        "LMAssemblyMaterials4Tests",
        .product(name: "Homa", package: "vChewing_Homa"),
        .product(name: "Tekkon", package: "vChewing_Tekkon"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .testTarget(
      name: "LangModelAssemblyTests",
      dependencies: [
        "LangModelAssembly",
        "LearningDBKit",
        "LMAssemblyMaterials4Tests",
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
        .product(name: "Homa", package: "vChewing_Homa"),
        .product(name: "HomaSharedTestComponents", package: "vChewing_Homa"),
        .product(name: "Tekkon", package: "vChewing_Tekkon"),
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
  ]
)
