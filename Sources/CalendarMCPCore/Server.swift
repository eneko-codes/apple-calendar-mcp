import Foundation

public enum CalendarMCPServer {

    public static let name = "apple-calendar-mcp"
    public static let version = "2.0.0"

    public static func run(store: any EventStore = SystemEventStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: CalendarTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: CalendarTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
