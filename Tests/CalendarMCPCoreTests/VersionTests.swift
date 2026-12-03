import Foundation
import Testing

@testable import CalendarMCPCore

@Suite("Version agreement")
struct VersionTests {

    /// Derived from this file's own path: SwiftPM makes no promise about the working
    /// directory a test runs in.
    private static let repositoryRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CalendarMCPCoreTests
        .deletingLastPathComponent()  // Tests
        .deletingLastPathComponent()  // package root

    private func manifest() throws -> [String: Any] {
        let data = try Data(contentsOf: Self.repositoryRoot.appending(path: "extension/manifest.json"))
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    /// The installer keys on the manifest version alone, so a build whose three version
    /// strings disagree describes a build nobody has.
    @Test("The manifest, the server constant and Info.plist carry the same version")
    func versionsAgree() throws {
        let plist = try infoPlist()
        #expect(try manifest()["version"] as? String == CalendarMCPServer.version)
        #expect(plist["CFBundleShortVersionString"] as? String == CalendarMCPServer.version)
    }

    /// A tool missing from the manifest has no permission switch at all, and the manifest
    /// is read before the server has ever run.
    @Test("The manifest lists exactly the tools the server offers")
    func manifestListsEveryTool() throws {
        let listed = try #require(try manifest()["tools"] as? [[String: Any]])
        let names = listed.compactMap { $0["name"] as? String }
        #expect(names == ToolCatalog.all().map(\.name))
        for tool in listed {
            #expect((tool["description"] as? String)?.isEmpty == false)
        }
    }

    /// The manifest is plain JSON and cannot take a figure from a constant, so this holds
    /// the bounds it states to the ones the code enforces.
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

    /// The identifier the designated requirement quotes. `pack.sh` pins the same string;
    /// if they ever disagree, TCC sees two different subjects.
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

    /// The key macOS looks for, and the one `pack.sh` checks survived linking and signing.
    /// A wrong one means access is denied with no prompt at all.
    @Test("The Info.plist carries the full-access usage description pack.sh checks for")
    func usageDescriptionIsPresent() throws {
        let key = "NSCalendarsFullAccessUsageDescription"
        #expect((try infoPlist()[key] as? String)?.isEmpty == false)
        let script = try String(
            contentsOf: Self.repositoryRoot.appending(path: "scripts/pack.sh"), encoding: .utf8)
        #expect(script.contains("grep -q \"\(key)\""))
    }

    /// Plug and play: nothing is configurable beyond Claude Desktop's own per-tool
    /// switches, so there is no `user_config` and nothing to pass in `args`.
    @Test("The manifest has no user setting and passes the server no argument")
    func noUserConfig() throws {
        let manifest = try manifest()
        #expect(manifest["user_config"] == nil)
        let server = try #require(manifest["server"] as? [String: Any])
        let configuration = try #require(server["mcp_config"] as? [String: Any])
        #expect((configuration["args"] as? [String])?.isEmpty == true)
    }

    /// The server is built from the system's own frameworks and nothing else. A dependency
    /// is a decision for the owner, so adding one has to break this test first.
    @Test("The package declares no third-party dependency")
    func noDependencies() throws {
        let package = try String(
            contentsOf: Self.repositoryRoot.appending(path: "Package.swift"), encoding: .utf8)
        #expect(!package.contains(".package("), "Package.swift declares a dependency")
        #expect(!package.contains(".product("))
    }
}
