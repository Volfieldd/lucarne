// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lucarne",
    defaultLocalization: "fr",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "HomeyKit", targets: ["HomeyKit"]),
        .executable(name: "Lucarne", targets: ["Lucarne"]),
    ],
    targets: [
        // Client de la Web API locale Homey : modèles, REST, résolution des widgets.
        .target(name: "HomeyKit"),
        // App de barre de menus (SwiftUI MenuBarExtra).
        .executableTarget(name: "Lucarne", dependencies: ["HomeyKit"]),
        .testTarget(
            name: "HomeyKitTests",
            dependencies: ["HomeyKit"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
