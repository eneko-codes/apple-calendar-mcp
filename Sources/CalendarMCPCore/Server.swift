import Foundation

public enum CalendarMCPServer {

    public static let name = "apple-calendar-mcp"
    public static let version = "1.0.0"

    public static let instructions = """
        Access to the macOS Calendar app through EventKit, with EventKit's own names: property names as arguments and result keys, enumerations by their Swift case names (busy, weekly, futureEvents), dates in ISO 8601, alarm offsets in seconds. Results are JSON.

        Sources, calendars and events are addressed by the identifier a listing gives, shown beside the title a person knows. An occurrence of a repeating event is addressed by eventIdentifier and occurrenceDate. Deleting a calendar or an event, and moving an event to another calendar, takes expected_name, the present title; deleting also takes confirm=true. A write that fails is not repeated until the object has been read again.

        Listings come in pages and a long event in windows of \(Configuration.defaultMaxCharacters) characters; each result says in its first lines what it left out and the arguments that return the rest. A search looks at no more than \(Configuration.longestScanDays) days in one call and says where it stopped. A call that has not finished after \(Configuration.callTimeout.components.seconds) seconds is abandoned; for a tool that writes, the change may still have been made.

        EventKit cannot invite attendees or set an event's status: attendees, organizer and status are read only.
        """

    public static func run(store: any EventStore = SystemEventStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(
            handler: handler(tools: CalendarTools(store: store), log: CallLog(server: name).append))
    }

    public static func handler(tools: CalendarTools, log: @escaping @Sendable (String) -> Void) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(), tools: tools, log: log)
    }
}
