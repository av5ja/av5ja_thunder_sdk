// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "ThunderSDK",
    defaultLocalization: "en",
    platforms: [
        .iOS(.v17), .macOS(.v13),
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "Thunder",
            targets: ["Thunder"]
        ),
        .library(
            name: "Raccoon",
            targets: ["Raccoon"]
        ),
        // Extension-safe subset of Mudmouth without UI dependencies.
        .library(
            name: "MudmouthCore",
            targets: ["MudmouthCore"]
        ),
        .library(
            name: "Mudmouth",
            targets: ["Mudmouth"]
        ),
        .library(
            name: "Firebolt",
            targets: ["Thunder", "Firebolt", "Raccoon"]
        ),
    ],
    dependencies: [
        .package(url: "https://github.com/Alamofire/Alamofire.git", from: "5.9.1"),
        .package(url: "https://github.com/apple/swift-nio-ssl.git", exact: "2.26.0"),
        .package(url: "https://github.com/apple/swift-nio.git", exact: "2.64.0"),
        .package(url: "https://github.com/apple/swift-certificates.git", exact: "1.2.0"),
        .package(url: "https://github.com/stleamist/BetterSafariView.git", exact: "2.4.2"),
        .package(url: "https://github.com/1024jp/GzipSwift.git", from: "6.0.0"),
        .package(url: "https://github.com/qtmleap/QuantumLeap.git", from: "1.5.0"),
    ],
    targets: [
        // Targets are the basic building blocks of a package, defining a module or a test suite.
        // Targets can depend on other targets in this package and products from dependencies.
        .target(
            name: "Thunder"
        ),
        .target(
            name: "Raccoon",
            dependencies: [
                "Thunder",
                .product(name: "QuantumLeapCore", package: "QuantumLeap"),
                .product(name: "QuantumLeapLogging", package: "QuantumLeap"),
            ]
        ),
        .target(
            name: "MudmouthCore",
            // Linked into the packet tunnel extension: never add a target that imports SwiftUI or UIKit (Thunder does).
            dependencies: [
                .product(name: "Gzip", package: "GzipSwift"),
                .product(name: "QuantumLeapKeychain", package: "QuantumLeap"),
                .product(name: "QuantumLeapLogging", package: "QuantumLeap"),
                .product(name: "X509", package: "swift-certificates"),
                .product(name: "NIO", package: "swift-nio"),
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOPosix", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOSSL", package: "swift-nio-ssl"),
            ]
        ),
        .target(
            name: "Mudmouth",
            dependencies: [
                "BetterSafariView",
                "MudmouthCore",
                "Thunder",
                .product(name: "QuantumLeapLogging", package: "QuantumLeap"),
                .product(name: "QuantumLeapUI", package: "QuantumLeap"),
            ]
        ),
        .target(
            name: "Firebolt",
            dependencies: [
                "Alamofire",
                "Mudmouth",
                "Thunder",
                .product(name: "QuantumLeapKeychain", package: "QuantumLeap"),
                .product(name: "QuantumLeapLogging", package: "QuantumLeap"),
            ],
            // `Resources`ディレクトリごとコピーするとiOSのcodesignに失敗するので、個別に指定する
            resources: [
                .copy("Resources/splatnet3-adapter.js"),
                .copy("Resources/Golden"),
            ]
        ),
        .testTarget(
            name: "ThunderTests",
            dependencies: ["Thunder"]
        ),
        .testTarget(
            name: "RaccoonTests",
            dependencies: ["Raccoon", "Thunder"]
        ),
        .testTarget(
            name: "MudmouthTests",
            dependencies: [
                "Mudmouth",
                "MudmouthCore",
                .product(name: "Gzip", package: "GzipSwift"),
                .product(name: "QuantumLeapKeychain", package: "QuantumLeap"),
                .product(name: "NIO", package: "swift-nio"),
                .product(name: "NIOHTTP1", package: "swift-nio"),
                .product(name: "NIOEmbedded", package: "swift-nio"),
            ]
        ),
        .testTarget(
            name: "FireboltTests",
            dependencies: [
                "Firebolt",
                "Thunder",
                "Mudmouth",
                .product(name: "QuantumLeapKeychain", package: "QuantumLeap"),
            ]
        ),
    ]
)
