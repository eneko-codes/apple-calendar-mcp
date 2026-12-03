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
    case alarmTooFar
    case rangeEndsBeforeItStarts
    case endBeforeStart
    case notFound(id: String)
    /// `available` lists only the calendars that accept writes when `writableOnly`.
    case calendarNotFound(title: String, available: [String], writableOnly: Bool)
    case calendarAmbiguous(title: String, accounts: [String])
    case calendarIndistinguishable(title: String, account: String)
    case accountNotFound(title: String, account: String, accounts: [String])
    case accountWithoutCalendar
    case calendarReadOnly(title: String)
    case cannotMoveRecurringEvent(title: String)
    case confirmationRequired(action: String)
    case nothingToUpdate
    case storeFailure(String)
    case timedOut(seconds: Int)

    /// A list short enough for an error or a header: the first few names, each clipped, and
    /// the number of the others.
    static func few(_ names: [String]) -> String {
        let shown = names.prefix(Configuration.fewNames).map(ToolStandard.echo)
        let others = names.count - shown.count
        return shown.joined(separator: ", ") + (others > 0 ? " and \(others) more" : "")
    }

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
                Argument '\(argument)' is not a date this server accepts: '\(ToolStandard.echo(value))'

                Use one of:
                \(DateParsing.acceptedForms)

                Both start and end given as a plain day makes an all-day event.
                """

        case .nonexistentDate(let argument, let value):
            return """
                Argument '\(argument)' names a day or a time that does not exist: '\(ToolStandard.echo(value))'

                Check the day of the month, and that the time is not one the clocks skip when
                they go forward. Nothing was moved to a nearby date.
                """

        case .alarmTooFar:
            let days = Configuration.alarmReachDays
            return """
                Argument 'alarms' is not valid: an alarm must be within \(days) days of the \
                start, as "-15m", "-1h", "-1d" or "0".
                """

        case .rangeEndsBeforeItStarts:
            return """
                'to_date' is before 'from_date'. Pass a range that starts before it ends, for \
                example from_date=2026-08-01 and to_date=2026-08-31; both days are included.
                """

        case .endBeforeStart:
            return "'end' is before 'start'. An event cannot finish before it begins."

        case .notFound(let id):
            return """
                No event exists with id '\(ToolStandard.echo(id))'.

                Event identifiers change when an account is resynchronised, and an
                occurrence id also encodes its start time. Find it again with
                calendar_search_events rather than reusing an earlier id.
                """

        case .calendarNotFound(let title, let available, let writableOnly):
            // Two accounts can each hold a calendar of one name; it is listed once.
            var seen: Set<String> = []
            let names = available.filter { seen.insert($0).inserted }
            let list = names.isEmpty ? "(none)" : Self.few(names)
            return """
                No calendar named '\(ToolStandard.echo(title))'.

                \(writableOnly ? "Writable calendars" : "Calendars"): \(list)

                Call calendar_list_calendars for every calendar, its account and whether it
                accepts writes.
                """

        case .calendarAmbiguous(let title, let accounts):
            return """
                More than one calendar is called '\(ToolStandard.echo(title))'.

                It exists in: \(Self.few(accounts))

                This server will not guess which one you mean: an event written to the
                wrong one is lost until someone goes looking. Say which account you mean:
                  account="\(ToolStandard.echo(accounts.first ?? "…"))"
                """

        case .calendarIndistinguishable(let title, let account):
            return """
                Account '\(ToolStandard.echo(account))' holds more than one calendar called \
                '\(ToolStandard.echo(title))', and nothing here tells them apart.

                Rename one of them in Calendar.app, then call again.
                """

        case .accountNotFound(let title, let account, let accounts):
            return """
                No calendar named '\(ToolStandard.echo(title))' belongs to an account named \
                '\(ToolStandard.echo(account))'.

                It exists in: \(Self.few(accounts))

                Call calendar_list_calendars to see which account each calendar belongs to.
                """

        case .accountWithoutCalendar:
            return """
                'account' says which account 'calendar' means, and no 'calendar' was given.

                Pass both to move the event, or neither to leave its calendar as it is.
                """

        case .calendarReadOnly(let title):
            return """
                Calendar '\(ToolStandard.echo(title))' is read-only, so nothing can be written to it.

                Subscribed and holiday calendars are read-only by nature. Call
                calendar_list_calendars to see which ones accept writes.
                """

        case .cannotMoveRecurringEvent(let title):
            return """
                Cannot move '\(ToolStandard.echo(title))' to another calendar: it is part of a recurring series.

                EventKit has no concept of one occurrence living in a different calendar
                from the rest of the series, so a recurring event's calendar is not
                changed here at all — not this occurrence, not the whole series. Move it
                from Calendar.app.
                """

        case .confirmationRequired(let action):
            return """
                \(action) requires confirm=true.

                This is destructive. Call again with confirm=true only if you really mean
                to delete it.
                """

        case .nothingToUpdate:
            return """
                No field to change was given.

                Pass a field with a value to set it, "" to empty location, notes or url,
                or [] to remove every alarm. Omitting a field leaves it untouched.
                """

        case .storeFailure(let detail):
            // EventKit's own wording, which this server does not control the length of.
            let shown = detail.count > Configuration.storeFailureWidth
                ? String(detail.prefix(Configuration.storeFailureWidth)) + "…" : detail
            return "Calendar returned an error: \(shown)"

        case .timedOut(let seconds):
            return """
                The call did not finish within \(seconds) seconds and was abandoned.

                If macOS is showing a dialog asking for access to Calendar, answer it and \
                call again. A search can be narrowed with from_date and to_date. A write \
                that was abandoned may still go through: look the event up with \
                calendar_search_events before trying it again.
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
