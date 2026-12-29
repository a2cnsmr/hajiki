// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Hassha",
    platforms: [.macOS("26.0")],
    dependencies: [
        // 1.0 未満の間は互換性のない変更がありうるので、マイナーバージョンまで固定する（SPEC 6.1）
        .package(url: "https://github.com/a2cnsmr/utusi.git", .upToNextMinor(from: "0.5.0")),
    ],
    targets: [
        .target(name: "HasshaCore", dependencies: [.product(name: "UtusiCore", package: "utusi")]),
        .executableTarget(name: "Hassha", dependencies: ["HasshaCore", .product(name: "UtusiCore", package: "utusi")],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "HasshaCoreTests", dependencies: ["HasshaCore", .product(name: "UtusiCore", package: "utusi")]),
    ]
)
