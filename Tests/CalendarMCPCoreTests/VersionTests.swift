import Foundation
import Testing

@testable import CalendarMCPCore

@Suite("Version agreement")
struct VersionTests {
    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test("The manifest, the server constant and Info.plist carry the same version")
    func versionsAgree() throws {
        let plist = try infoPlist()
        #expect(try manifest()["version"] as? String == CalendarMCPServer.version)
        #expect(plist["CFBundleShortVersionString"] as? String == CalendarMCPServer.version)
    }

    @Test("The manifest lists exactly the tools the server offers")
    func manifestListsEveryTool() throws {
        let listed = try #require(try manifest()["tools"] as? [[String: Any]])
        let names = listed.compactMap { $0["name"] as? String }
        #expect(names == ToolCatalog.all().map(\.name))
        for tool in listed {
            #expect((tool["description"] as? String)?.isEmpty == false)
        }
    }

    @Test("The manifest states the sizes the server enforces")
    func manifestStatesTheSizes() throws {
        let description = try #require(try manifest()["long_description"] as? String)
        #expect(description.contains("no more than \(Configuration.longestScanDays) days"))
        #expect(description.contains("after \(Configuration.callTimeout.components.seconds) seconds"))
    }

    private func infoPlist() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/Info.plist"))
        return try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
    }

    @Test("The bundle identifier matches the one pack.sh signs with")
    func bundleIdentifierIsPinned() throws {
        let plist = try infoPlist()
        #expect(plist["CFBundleIdentifier"] as? String == "codes.eneko.\(CalendarMCPServer.name)")
        #expect(plist["CFBundleName"] as? String == CalendarMCPServer.name)
        let script = try String(
            contentsOf: Self.repositoryRoot.appending(path: "scripts/pack.sh"), encoding: .utf8)
        #expect(script.contains("--identifier \"codes.eneko.$NAME\""))
        #expect(script.contains("NAME=\"\(CalendarMCPServer.name)\""))
    }

    @Test("The Info.plist carries the full-access usage description pack.sh checks for")
    func usageDescriptionIsPresent() throws {
        let key = "NSCalendarsFullAccessUsageDescription"
        #expect((try infoPlist()[key] as? String)?.isEmpty == false)
        let script = try String(
            contentsOf: Self.repositoryRoot.appending(path: "scripts/pack.sh"), encoding: .utf8)
        #expect(script.contains("grep -q \"\(key)\""))
    }

    @Test("The README's tool table quotes the first paragraph of every tool's description")
    func readmeQuotesTheDescriptions() throws {
        let readme = try String(contentsOf: Self.repositoryRoot.appending(path: "README.md"), encoding: .utf8)
        for tool in ToolCatalog.all() {
            let first = try #require(tool.description?.components(separatedBy: "\n\n").first)
            #expect(readme.contains("| `\(tool.name)` | \(first) |\n"), "\(tool.name)")
        }
    }

    @Test("The entitlements are the App Sandbox, Calendars and the log folder, and nothing else")
    func entitlementsAreExact() throws {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "Resources/entitlements.plist"))
        let entitlements = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        #expect(Set(entitlements.keys) == [
            "com.apple.security.app-sandbox", "com.apple.security.personal-information.calendars",
            "com.apple.security.temporary-exception.files.home-relative-path.read-write",
        ])
        #expect(entitlements["com.apple.security.app-sandbox"] as? Bool == true)
        #expect(entitlements["com.apple.security.personal-information.calendars"] as? Bool == true)
        #expect(
            entitlements["com.apple.security.temporary-exception.files.home-relative-path.read-write"] as? [String]
                == ["/Library/Logs/codes.eneko.mcp/"])
    }

    @Test("Packing prepares the icon of Calendar, and checks the sandbox and the tools")
    func packingChecks() throws {
        let script = try String(contentsOf: Self.repositoryRoot.appending(path: "scripts/pack.sh"), encoding: .utf8)
        for step in [
            "APPLICATION=\"/System/Applications/Calendar.app\"",
            "scripts/prepare-icon.sh\" Resources/icon.png extension/icon.png \"$APPLICATION\"",
            "scripts/check-sandbox.sh", "scripts/check-tools.sh",
        ] {
            #expect(script.contains(step), "\(step)")
        }
    }

    @Test("The version is 1.0.0 and no text names an earlier one")
    func firstVersion() throws {
        #expect(CalendarMCPServer.version == "1.0.0")
        let readme = try String(contentsOf: Self.repositoryRoot.appending(path: "README.md"), encoding: .utf8)
        let long = try #require(try manifest()["long_description"] as? String)
        for text in [readme, long, CalendarMCPServer.instructions] + ToolCatalog.all().compactMap(\.description) {
            #expect(!text.lowercased().contains("previous version") && !text.lowercased().contains("earlier version"))
        }
    }

    @Test("The package requires macOS 27.0")
    func minimumSystem() throws {
        let package = try String(
            contentsOf: Self.repositoryRoot.appending(path: "Package.swift"), encoding: .utf8)
        #expect(package.contains(".macOS(\"27.0\")"))
    }

    @Test("The manifest has no user setting and passes the server no argument")
    func noUserConfig() throws {
        let manifest = try manifest()
        #expect(manifest["user_config"] == nil)
        let server = try #require(manifest["server"] as? [String: Any])
        let configuration = try #require(server["mcp_config"] as? [String: Any])
        #expect((configuration["args"] as? [String])?.isEmpty == true)
    }

    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try String(
            contentsOf: Self.repositoryRoot.appending(path: "Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("), "Package.swift declares a dependency")
        #expect(!package.contains(".product("))
    }
}
