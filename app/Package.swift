// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Raindrops",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "Raindrops", targets: ["Raindrops"])],
    dependencies: [.package(url: "https://github.com/vapor/vapor.git", exact: "4.122.2")],
    targets: [.executableTarget(name: "Raindrops", dependencies: [.product(name: "Vapor", package: "vapor")], path: ".", exclude: ["Package.swift", "Raindrops.app"], resources: [.copy("site")])]
)
