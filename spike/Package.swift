// swift-tools-version: 6.0
// 試作。手元の utusi を直接参照する（製品の Package.swift ではタグを指定する。SPEC 6.1）
import PackageDescription

let package = Package(
    name: "HasshaSpike",
    platforms: [.macOS("26.0")],
    dependencies: [.package(path: "../../utusi")],
    targets: [
        .executableTarget(name: "LibrarySpike", dependencies: [.product(name: "UtusiCore", package: "utusi")],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "CommandSpike", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
