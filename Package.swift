// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Earl",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "GAIA", targets: ["GAIA"]),
        .executable(name: "momentum-probe", targets: ["momentum-probe"]),
        .executable(name: "Earl", targets: ["Earl"]),
    ],
    targets: [
        // Protocol + Bluetooth transport, shared by the probe and (later) the menu bar app.
        .target(
            name: "GAIA",
            linkerSettings: [.linkedFramework("IOBluetooth")]
        ),
        // Command-line tool for reverse-engineering the headphones.
        .executableTarget(
            name: "momentum-probe",
            dependencies: ["GAIA"],
            linkerSettings: [
                // Embed an Info.plist so macOS has a Bluetooth usage description for the CLI.
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Support/probe-Info.plist",
                ]),
            ]
        ),
        // Earl, the menu bar app. Build Earl.app with Support/make-app.sh.
        .executableTarget(
            name: "Earl",
            dependencies: ["GAIA"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Support/Earl-Info.plist",
                ]),
            ]
        ),
        .testTarget(name: "GAIATests", dependencies: ["GAIA"]),
    ]
)
