// swift-tools-version:6.2
import PackageDescription

// Runs the real tracker on Linux against a made-up phone. Everything in Tracker and Runs is a link to the
// real file, except the stand-ins for Apple's frameworks and for the SQLite store in Shims.
let package = Package(name: "TrackingSimulation", targets: [
    .target(name: "CoreLocation", path: "Shims/CoreLocation"),
    .target(name: "CoreMotion", path: "Shims/CoreMotion"),
    .target(name: "CryptoKit", path: "Shims/CryptoKit"),
    .target(name: "UIKit", path: "Shims/UIKit"),
    .target(
        name: "KeepsakeTracking", dependencies: ["CoreLocation", "CoreMotion", "CryptoKit", "UIKit"], path: "Tracker",
        swiftSettings: [.unsafeFlags(["-enable-testing"])]
    ),
    // Not optimised, because Swift 6.2 on Linux builds a crash into the scorer otherwise. The tracker itself is.
    .executableTarget(
        name: "simulate", dependencies: ["KeepsakeTracking", "CoreLocation"], path: "Runs",
        swiftSettings: [.unsafeFlags(["-Onone"])]
    ),
], swiftLanguageModes: [.v6])
