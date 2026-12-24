// swift-tools-version: 6.2
import PackageDescription

let package = Package(
  name: "OtherIMEDataReader",
  products: [
    // Products define the executables and libraries a package produces, making them visible to other packages.
    .library(
      name: "OtherIMEDataReader",
      targets: ["OtherIMEDataReader"]
    ),
    .library(
      name: "AsusSmartInputDBKit",
      targets: ["AsusSmartInputDBKit"]
    ),
  ],
  dependencies: [
    .package(path: "../CSQLite3Lib"),
    .package(path: "../vChewing_LangModelAssembly"),
    .package(path: "../vChewing_Tekkon"),
  ],
  targets: [
    // Targets are the basic building blocks of a package, defining a module or a test suite.
    // Targets can depend on other targets in this package and products from dependencies.
    .target(
      name: "KeyKeyUserDBKit",
      dependencies: [
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
      ]
    ),
    .target(
      name: "AsusSmartInputDBKit",
      dependencies: [
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
      ]
    ),
    .target(
      name: "OtherIMEDataReader",
      dependencies: [
        "KeyKeyUserDBKit",
      ],
      swiftSettings: [
        .defaultIsolation(MainActor.self), // set Default Actor Isolation
      ]
    ),
    .target(
      name: "AsusBaseLexiconKit",
      dependencies: [
        "AsusSmartInputDBKit",
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
        .product(name: "LangModelAssembly", package: "vChewing_LangModelAssembly"),
        .product(name: "Tekkon", package: "vChewing_Tekkon"),
      ]
    ),
    .executableTarget(
      name: "AsusBaseLexiconConverter",
      dependencies: ["AsusBaseLexiconKit"]
    ),
    .testTarget(
      name: "AsusSmartInputDBKitTests",
      dependencies: [
        "AsusSmartInputDBKit",
        "AsusBaseLexiconKit",
        .product(name: "CSQLite3Lib", package: "CSQLite3Lib"),
      ]
    ),
  ]
)
