// swift-tools-version: 6.0
// 試作。utusi はタグを指定して取り込む（SPEC 6.1）
import PackageDescription

let package = Package(
    name: "HajikiSpike",
    platforms: [.macOS("26.0")],
    dependencies: [.package(url: "https://github.com/a2cnsmr/utusi.git", .upToNextMinor(from: "0.5.0"))],
    targets: [
        .executableTarget(name: "LibrarySpike", dependencies: [.product(name: "UtusiCore", package: "utusi")],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "CommandSpike", swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
