import Foundation

public enum CalendarMCPServer {

    public static let name = "apple-calendar-mcp"
    public static let version = "1.0.0"

    /// Returned from `initialize`. It carries what per-tool descriptions cannot state
    /// once: the id workflow, that results come in pages, and where policy actually lives.
    public static let instructions = """
        Access to the macOS Calendar app through EventKit, Apple's calendar framework.

        EVERY NAME IS EVENTKIT'S. Arguments and results use EventKit's property names and \
        values: EKEvent's startDate, endDate, isAllDay, timeZone, availability, alarms and \
        recurrenceRules; enumerations by their Swift case names (busy, weekly, \
        futureEvents); dates in ISO 8601; alarm offsets in seconds. Results are JSON, and \
        a property EventKit holds as nil is null.

        Workflow: calendar_list_calendars gives each calendar's calendarIdentifier, which \
        writes and searches take. calendar_search_events gives each event's eventIdentifier; \
        for an occurrence of a repeating event it also gives occurrenceDate, because every \
        occurrence shares one eventIdentifier. Pass both to address that occurrence, and \
        span=futureEvents to reach the later ones too. EventKit can change an identifier \
        when an event moves calendar or an account resynchronises: search again rather \
        than reuse an old one. calendarItemExternalIdentifier is the server's own and the \
        same on every device.

        RESULTS COME IN PAGES. Listings return one page of rows, and calendar_get_event one \
        window of an event's JSON with one page of its attendees. When something exists \
        that a result does not hold, its first lines say how much there is and the exact \
        arguments that return the rest: limit and offset for rows, character_offset and \
        max_characters for a long record. A limit, an offset or a window outside its \
        range is moved to the nearest allowed value, and the first lines say which one was \
        used. An argument a tool does not take is refused, not ignored.

        calendar_search_events returns the events that overlap startDate to endDate (not \
        included); with neither it starts at midnight today. One call looks at no more \
        than \(Configuration.longestScanDays) days, oldest first, and stops when its page \
        is full; when it stops early it says the startDate that continues.

        Dates take three ISO 8601 forms: 2026-08-12T09:00:00+02:00, 2026-08-12T09:00 (this \
        Mac's time zone) and 2026-08-12 (midnight starting that day). A day or a time that \
        does not exist is refused, never moved. An event whose timeZone is null is \
        floating: it keeps its clock time in every zone.

        EventKit cannot invite attendees or set an event's status: attendees, organizer \
        and status are read only. To cancel an event, delete it.

        Writes answer with a short receipt as EventKit stored the event. \
        calendar_delete_event and calendar_delete_calendar are permanent and require \
        confirm=true; deleting a calendar removes every event in it.

        EVERY CALL IS BOUNDED. A call that has not finished after \
        \(Configuration.callTimeout.components.seconds) seconds is abandoned and answered \
        with an error saying so. A write abandoned that way may still go through: look it \
        up before repeating it.

        This server exposes the calendar's full capability. What may be used at any moment \
        is decided by the permission switches in the client, not by this code.
        """

    /// The store is a parameter so the whole server can be driven by a double. Nothing
    /// in this function opens a calendar by itself.
    public static func run(store: any EventStore = SystemEventStore()) async {
        Diagnostics.started(version: version)
        await serveStandardStreams(handler: handler(tools: CalendarTools(store: store)))
    }

    public static func handler(tools: CalendarTools) -> MCPHandler {
        MCPHandler(
            name: name, version: version, instructions: instructions,
            catalog: ToolCatalog.all(), tools: tools)
    }
}
