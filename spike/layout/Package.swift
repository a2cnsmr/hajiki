// swift-tools-version: 6.0
// 試作。隣のフォルダにある madori を直接参照する
import PackageDescription

let package = Package(
    name: "LayoutSpike",
    platforms: [.macOS("26.0")],
    dependencies: [.package(path: "../../../madori")],
    targets: [
        .executableTarget(name: "LayoutSpike", dependencies: [.product(name: "MadoriEngine", package: "madori"),
                                                              .product(name: "MadoriCore", package: "madori")],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
