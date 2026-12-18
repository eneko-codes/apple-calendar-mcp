// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "apple-calendar-mcp",
    platforms: [.macOS("27.0")],
    targets: [
        .target(name: "CalendarMCPCore"),
        .executableTarget(
            name: "apple-calendar-mcp",
            dependencies: ["CalendarMCPCore"],
            linkerSettings: [
                .unsafeFlags([
                    "-Xlinker", "-sectcreate",
                    "-Xlinker", "__TEXT",
                    "-Xlinker", "__info_plist",
                    "-Xlinker", "Resources/Info.plist",
                ])
            ]
        ),
        .testTarget(name: "CalendarMCPCoreTests", dependencies: ["CalendarMCPCore"]),
    ]
)
