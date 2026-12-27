// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SignSync",
    platforms: [.iOS(.v16), .macOS(.v14)],
    products: [
        .library(name: "SignSync", targets: ["SignSync"]),
        .library(name: "SignCloud", targets: ["SignCloud"]),
    ],
    targets: [
        // Encryption, pairing, merging and the mailbox. Both apps use it.
        .target(name: "SignSync"),
        // Sign-in with Cloudflare and setting up the Worker. Only the Mac app uses it.
        .target(name: "SignCloud"),
        .testTarget(name: "SignSyncTests", dependencies: ["SignSync", "SignCloud"]),
    ]
)
