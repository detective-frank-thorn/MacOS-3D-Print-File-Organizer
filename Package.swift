// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "PrintArchive",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "PrintArchive", targets: ["PrintArchive"])
    ],
    targets: [
        .executableTarget(
            name: "PrintArchive",
            path: "Sources/PrintArchive"
        )
    ]
)
