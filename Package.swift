// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Spozfont",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Spozfont",
            path: "Sources/Spozfont"
        ),
    ]
)
