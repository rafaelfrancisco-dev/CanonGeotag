// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "CanonProtocol",
    platforms: [
        .iOS(.v26),
        .macOS(.v26),
    ],
    products: [
        .library(name: "CanonProtocol", targets: ["CanonProtocol"]),
        .library(name: "GeotagPolicy", targets: ["GeotagPolicy"]),
    ],
    targets: [
        .target(name: "CanonProtocol"),
        /// The app's decisions (when to send, when to run GPS, when to remind
        /// about the time zone), kept free of CoreBluetooth and UIKit so they
        /// can be tested on macOS.
        .target(name: "GeotagPolicy", dependencies: ["CanonProtocol"]),
        .testTarget(name: "CanonProtocolTests", dependencies: ["CanonProtocol"]),
        .testTarget(name: "GeotagPolicyTests", dependencies: ["GeotagPolicy"]),
    ],
    swiftLanguageModes: [.v6]
)
