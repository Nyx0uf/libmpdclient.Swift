// swift-tools-version: 6.4
import PackageDescription

/// Native Swift client for the Music Player Daemon protocol, independent of any app.
let package = Package(
	name: "libmpdclient.Swift",
	platforms: [.macOS(.v26), .iOS(.v26)],
	products: [
		.library(name: "MPDClient", targets: ["MPDClient"])
	],
	targets: [
		.target(
			name: "MPDClient",
			swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]
		),
		.testTarget(
			name: "MPDClientTests",
			dependencies: ["MPDClient"],
			swiftSettings: [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]
		)
	],
	swiftLanguageModes: [.v6]
)
