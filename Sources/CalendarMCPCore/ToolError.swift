import Foundation

public enum CalendarAuthorization: Sendable, Equatable {
    case notDetermined
    case restricted
    case denied
    /// macOS 14+. Can create events but cannot read any, so it is not enough for this
    /// server: search, get, update and delete all read the calendar.
    case writeOnly
    case fullAccess

    public var isUsable: Bool { self == .fullAccess }
}

public enum ToolError: Error, Equatable {
    case notAuthorized(CalendarAuthorization)
    case missingArgument(String)
    case badArgument(name: String, reason: String)
    case unknownTool(String)
    case unknownArgument(name: String, tool: String, taken: [String])
    case badDate(argument: String, value: String)
    case nonexistentDate(argument: String, value: String)
    case rangeEndsBeforeItStarts
    case eventNotFound(EventID)
    case calendarNotFound(String)
    case sourceNotFound(String)
    case calendarReadOnly(title: String)
    case confirmationRequired(action: String)
    case nothingToUpdate
    case storeFailure(String)
    case timedOut(seconds: Int)

    public var message: String {
        switch self {
        case .notAuthorized(let status):
            return Self.authorizationMessage(status)

        case .missingArgument(let name):
            return "Missing required argument '\(name)'."

        case .badArgument(let name, let reason):
            return "Argument '\(name)' is not valid: \(reason)"

        case .unknownTool(let name):
            return "'\(ToolStandard.echo(name))' is not a tool of this server."

        case .unknownArgument(let name, let tool, let taken):
            let list = taken.isEmpty ? "It takes no arguments." : "It takes: \(taken.joined(separator: ", "))."
            return "'\(ToolStandard.echo(name))' is not an argument of \(tool). \(list)"

        case .badDate(let argument, let value):
            return """
                Argument '\(argument)' is not an ISO 8601 date this server accepts: \
                '\(ToolStandard.echo(value))'

                Use one of:
                \(DateParsing.acceptedForms)
                """

        case .nonexistentDate(let argument, let value):
            return """
                Argument '\(argument)' names a day or a time that does not exist: '\(ToolStandard.echo(value))'

                Check the day of the month, and that the time is not one the clocks skip when \
                they go forward. Nothing was moved to a nearby date.
                """

        case .rangeEndsBeforeItStarts:
            return """
                'endDate' is not after 'startDate'. Pass a range that starts before it ends, \
                for example startDate=2026-08-01 and endDate=2026-09-01.
                """

        case .eventNotFound(let id):
            let occurrence = id.occurrenceDate.map { _ in " with that occurrenceDate" } ?? ""
            return """
                No event exists with eventIdentifier '\(ToolStandard.echo(id.eventIdentifier))'\(occurrence).

                EventKit can change an event's identifier when it moves to another calendar or \
                when an account resynchronises. Find it again with calendar_search_events.
                """

        case .calendarNotFound(let identifier):
            return """
                No event calendar has calendarIdentifier '\(ToolStandard.echo(identifier))'.

                calendar_list_calendars lists every calendar with its calendarIdentifier.
                """

        case .sourceNotFound(let identifier):
            return """
                No source has sourceIdentifier '\(ToolStandard.echo(identifier))'.

                calendar_list_sources lists every source with its sourceIdentifier.
                """

        case .calendarReadOnly(let title):
            return """
                Calendar '\(ToolStandard.echo(title))' has allowsContentModifications false, so \
                no event in it can be added, changed or removed.
                """

        case .confirmationRequired(let action):
            return """
                \(action) requires confirm=true.

                It cannot be undone. Call again with confirm=true only if that is meant.
                """

        case .nothingToUpdate:
            return """
                No property to change was given. A property left out stays as it is; pass one \
                with a value to set it.
                """

        case .storeFailure(let detail):
            // EventKit's own wording, which this server does not control the length of.
            let shown = detail.count > Configuration.storeFailureWidth
                ? String(detail.prefix(Configuration.storeFailureWidth)) + "…" : detail
            return "EventKit returned an error: \(shown)"

        case .timedOut(let seconds):
            return """
                The call did not finish within \(seconds) seconds and was abandoned.

                If macOS is showing a dialog asking for access to Calendar, answer it and \
                call again. A search can be narrowed with startDate and endDate. A write \
                that was abandoned may still go through: look it up before trying it again.
                """
        }
    }

    static func authorizationMessage(_ status: CalendarAuthorization) -> String {
        switch status {
        case .fullAccess:
            return "Calendar access granted (full)."

        case .notDetermined:
            return """
                No Calendar access: macOS has not asked yet.

                Call a tool that reads events, such as calendar_list_calendars: that asks
                macOS, and the consent dialog should appear. calendar_status only reports.

                If it does not, check that the binary calendar_status names still carries its
                embedded Info.plist:
                  otool -P <that binary> | grep NSCalendarsFullAccessUsageDescription
                """

        case .denied:
            return """
                No Calendar access: it is denied.

                Grant it in:
                  System Settings → Privacy & Security → Calendars → enable "apple-calendar-mcp"

                Then restart Claude Desktop: the permission is resolved when the process
                starts.
                """

        case .writeOnly:
            return """
                Only write-only Calendar access was granted, which is not enough.

                macOS 14 split the permission in two. Write-only can add events but cannot
                read any, and searching, reading, updating and deleting an event all read
                the calendar.

                Grant full access in:
                  System Settings → Privacy & Security → Calendars → enable "apple-calendar-mcp"
                """

        case .restricted:
            return """
                No Calendar access: restricted by a system policy (parental controls or a
                device management profile).

                This cannot be granted from System Settings; the policy imposing it has to
                be lifted.
                """
        }
    }
}
