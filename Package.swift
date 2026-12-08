// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Encoche",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.2.5")
    ],
    targets: [
        .executableTarget(
            name: "Encoche",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm")],
            path: "Sources/Encoche",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
