// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "AIStorageMap",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "AIStorageMap", targets: ["StorageMapApp"]),
        .executable(name: "storage-map-check", targets: ["StorageMapCheck"])
    ],
    targets: [
        .target(name: "StorageCore"),
        .executableTarget(name: "StorageMapApp", dependencies: ["StorageCore"]),
        .executableTarget(name: "StorageMapCheck", dependencies: ["StorageCore"]),
        .testTarget(name: "StorageCoreTests", dependencies: ["StorageCore"])
    ]
)
