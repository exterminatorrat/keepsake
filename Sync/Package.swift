// swift-tools-version: 6.0
import PackageDescription

// No outside dependencies. On Apple platforms SQLite comes with the system;
// CSQLite is only used to run the tests on Linux.
let package = Package(
    name: "KeepsakeSync",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [.library(name: "KeepsakeSync", targets: ["KeepsakeSync"])],
    targets: [
        .systemLibrary(name: "CSQLite", providers: [.apt(["libsqlite3-dev"])]),
        .target(name: "KeepsakeSync", dependencies: [
            .target(name: "CSQLite", condition: .when(platforms: [.linux]))
        ]),
        .testTarget(name: "KeepsakeSyncTests", dependencies: ["KeepsakeSync"])
    ]
)
