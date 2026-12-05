import Foundation

/// The catalogue is the authorisation surface: a tool that is not listed here cannot
/// be called, and the name it is listed under is the label on the permission switch in
/// Claude Desktop. Names follow one rule across the owner's servers: the app, then the
/// verb, then the object, so a write is never spelled like a read.
///
/// Every argument and every key of a result is the EventKit property it maps to, with
/// EventKit's type: an enumeration by its Swift case name, a date in ISO 8601, a time
/// interval in seconds. The one argument that is not EventKit's own is
/// `calendar_search_events`'s `query`, a text filter the server applies to what EventKit
/// returns.
public enum ToolCatalog {

    public static let statusName = "calendar_status"
    public static let listSourcesName = "calendar_list_sources"
    public static let listCalendarsName = "calendar_list_calendars"
    public static let createCalendarName = "calendar_create_calendar"
    public static let updateCalendarName = "calendar_update_calendar"
    public static let deleteCalendarName = "calendar_delete_calendar"
    public static let refreshSourcesName = "calendar_refresh_sources"
    public static let searchName = "calendar_search_events"
    public static let getName = "calendar_get_event"
    public static let createName = "calendar_create_event"
    public static let updateName = "calendar_update_event"
    public static let deleteName = "calendar_delete_event"

    public static func all() -> [Tool] {
        [
            status, listSources, listCalendars, createCalendar, updateCalendar, deleteCalendar,
            refreshSources, search, get, create, update, delete,
        ]
    }

    // MARK: Schema helpers

    private static func object(properties: [String: Value], required: [String] = [], description: String? = nil)
        -> Value
    {
        var schema: [String: Value] = [
            "type": "object",
            "properties": .object(properties),
            "additionalProperties": false,
        ]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        if let description { schema["description"] = .string(description) }
        return .object(schema)
    }

    /// `type` is the single string `"string"`, never `["string", "null"]`. Claude
    /// Desktop's schema sanitiser drops a property outright when its `type` is a union
    /// and hands the model a bare `{}` in its place, and an array or object beside it is
    /// then sent as a string and refused. So the way to empty a property is `""`, which
    /// `Arguments.stringEdit` reads as cleared.
    private static func string(_ description: String) -> Value {
        ["type": "string", "description": .string(description)]
    }

    private static func names(_ values: [String], _ description: String) -> Value {
        ["type": "string", "enum": .array(values.map { .string($0) }), "description": .string(description)]
    }

    private static func number(_ description: String) -> Value {
        ["type": "number", "description": .string(description)]
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default def: Int) -> Value {
        [
            "type": "integer", "description": .string(description), "minimum": .int(range.lowerBound),
            "maximum": .int(range.upperBound), "default": .int(def),
        ]
    }

    private static func integers(_ description: String) -> Value {
        ["type": "array", "items": ["type": "integer"], "description": .string(description)]
    }

    private static func array(of items: Value, _ description: String) -> Value {
        ["type": "array", "items": items, "description": .string(description)]
    }

    private static func boolean(_ description: String) -> Value {
        ["type": "boolean", "description": .string(description)]
    }

    private static func limit(_ things: String, range: ClosedRange<Int>, default def: Int) -> Value {
        integer("Maximum number of \(things) in one page.", range: range, default: def)
    }

    private static func offset(_ things: String) -> Value {
        integer(
            """
            Number of \(things) to skip. A result that does not hold every one says, in its \
            first lines, the offset to pass for the next page.
            """, range: Configuration.offsetRange, default: 0)
    }

    private static let confirm: Value = [
        "type": "boolean", "default": false, "description": "Must be true. Without it the call is refused.",
    ]

    static let dateHelp = """
        ISO 8601: 2026-08-12T09:00:00+02:00, 2026-08-12T09:00 (this Mac's time zone) or \
        2026-08-12 (midnight starting that day).
        """

    // MARK: EventKit values

    private static let eventIdentifier = string("The event's eventIdentifier, as calendar_search_events returns it.")

    private static let occurrenceDate = string(
        """
        The occurrence's occurrenceDate, as calendar_search_events returns it. Needed for one \
        occurrence of a repeating event: every occurrence shares its eventIdentifier. \(dateHelp)
        """)

    private static let span = names(
        EventKitNames.span,
        """
        EKSpan, for an occurrence of a repeating event: thisEvent (default) or futureEvents, \
        which also reaches every later occurrence.
        """)

    private static let color = object(
        properties: [
            "red": number("0–1."), "green": number("0–1."), "blue": number("0–1."),
            "alpha": number("0–1; 1 when left out."),
        ], required: ["red", "green", "blue"], description: "The calendar's color as sRGB components.")

    private static let structuredLocation = object(
        properties: [
            "title": string("The place's name."),
            "geoLocation": object(
                properties: ["latitude": number("Degrees, −90 to 90."), "longitude": number("Degrees, −180 to 180.")],
                required: ["latitude", "longitude"]),
            "radius": number("Metres; 0 or left out for the system's default."),
        ], description: "EKStructuredLocation: a place with an optional coordinate.")

    private static let alarm = object(
        properties: [
            "relativeOffset": number("Seconds from the event's start, 0 or negative: −900 is 15 minutes before."),
            "absoluteDate": string("When the alarm fires. \(dateHelp)"),
            "soundName": string("A system sound to play, which makes it an audio alarm."),
            "emailAddress": string("An address to email, which makes it an email alarm."),
            "proximity": names(EventKitNames.alarmProximity, "EKAlarmProximity; enter or leave needs structuredLocation."),
            "structuredLocation": structuredLocation,
        ], description: "EKAlarm: exactly one of relativeOffset and absoluteDate.")

    private static let recurrenceRule = object(
        properties: [
            "frequency": names(EventKitNames.recurrenceFrequency, "EKRecurrenceFrequency."),
            "interval": ["type": "integer", "minimum": 1, "default": 1, "description": "Every how many frequency units."],
            "daysOfTheWeek": array(
                of: object(
                    properties: [
                        "dayOfTheWeek": names(EventKitNames.weekday, "EKWeekday."),
                        "weekNumber": [
                            "type": "integer", "default": 0,
                            "description": "0 for every such day; ±1–5 in a month, ±1–53 in a year; −1 is the last.",
                        ],
                    ], required: ["dayOfTheWeek"]),
                "Weekly, monthly or yearly rules."),
            "daysOfTheMonth": integers("Monthly rules: ±1–31; −1 is the last day."),
            "monthsOfTheYear": integers("Yearly rules: 1–12."),
            "weeksOfTheYear": integers("Yearly rules: ±1–53."),
            "daysOfTheYear": integers("Yearly rules: ±1–366."),
            "setPositions": integers("±1–366: which of the days the other lists select; −1 is the last."),
            "recurrenceEnd": object(
                properties: [
                    "endDate": string("The last day it may occur. \(dateHelp)"),
                    "occurrenceCount": ["type": "integer", "minimum": 1, "description": "How many times it occurs."],
                ], description: "EKRecurrenceEnd: one of endDate and occurrenceCount. Left out, it repeats forever."),
        ], required: ["frequency"], description: "EKRecurrenceRule.")

    /// The properties an event write sets, shared by create and update.
    private static func eventProperties(clearing: Bool) -> [String: Value] {
        let empty = clearing ? " \"\" empties it." : ""
        return [
            "calendarIdentifier": string(
                clearing
                    ? "Moves the event to this calendar, from calendar_list_calendars."
                    : "The calendar, from calendar_list_calendars. Left out: defaultCalendarForNewEvents."),
            "title": string("The title."),
            "startDate": string("When it starts. \(dateHelp)"),
            "endDate": string("When it ends. \(dateHelp)"),
            "isAllDay": boolean("Whether it is an all-day event."),
            "timeZone": string(
                "An IANA time zone such as Europe/Madrid. \"\" makes the event floating: the same clock time in any zone."
                    + (clearing ? "" : " Left out: this Mac's.")),
            "location": string("The location as text; setting it replaces structuredLocation.\(empty)"),
            "structuredLocation": structuredLocation,
            "url": string("A URL.\(empty)"),
            "notes": string("Notes.\(empty)"),
            "availability": names(EventKitNames.availability, "EKEventAvailability, where the calendar supports it."),
            "alarms": array(of: alarm, clearing ? "Replaces every alarm; [] removes them." : "Its alarms."),
            "recurrenceRules": array(
                of: recurrenceRule, clearing ? "Replaces the recurrence; [] makes it a single event." : "Makes it repeat."),
        ]
    }

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    // MARK: Status

    static let status = Tool(
        name: statusName,
        title: "Calendar permission status",
        description: """
            Checks whether this server may reach Calendar, without asking macOS. Reads nothing.

            Returns EKAuthorizationStatus for events, what to enable when it is not \
            fullAccess, and the sizes results keep to.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly)

    // MARK: Sources and calendars

    static let listSources = Tool(
        name: listSourcesName,
        title: "List calendar sources",
        description: """
            Lists every EKSource, the accounts that hold calendars, delegated ones included.

            Returns \(Configuration.defaultSourceLimit) to a page, ordered by title then \
            sourceIdentifier: sourceIdentifier, title, sourceType, isDelegate.
            """,
        inputSchema: object(properties: [
            "limit": limit("sources", range: Configuration.sourceLimitRange, default: Configuration.defaultSourceLimit),
            "offset": offset("sources"),
        ]),
        annotations: readOnly)

    static let listCalendars = Tool(
        name: listCalendarsName,
        title: "List calendars",
        description: """
            Lists every EKCalendar that holds events.

            Returns defaultCalendarForNewEvents and \(Configuration.defaultCalendarLimit) \
            calendars to a page, ordered by title then calendarIdentifier, each with \
            calendarIdentifier, title, type, color, allowsContentModifications, \
            isSubscribed, isImmutable, allowedEntityTypes, supportedEventAvailabilities and \
            its source.
            """,
        inputSchema: object(properties: [
            "limit": limit("calendars", range: Configuration.calendarLimitRange, default: Configuration.defaultCalendarLimit),
            "offset": offset("calendars"),
        ]),
        annotations: readOnly)

    static let createCalendar = Tool(
        name: createCalendarName,
        title: "Create a calendar",
        description: """
            Creates an event calendar in a source, with EKEventStore.saveCalendar. Some \
            sources do not allow calendars to be added, and EventKit refuses then. The \
            account syncs the new calendar to every device; calendar_delete_calendar undoes it.

            Returns the new calendar as calendar_list_calendars lists it.
            """,
        inputSchema: object(
            properties: [
                "title": string("The calendar's title."),
                "sourceIdentifier": string("The source to create it in, from calendar_list_sources."),
                "color": color,
            ], required: ["title", "sourceIdentifier"]),
        annotations: .init(readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false))

    static let updateCalendar = Tool(
        name: updateCalendarName,
        title: "Change a calendar",
        description: """
            Changes a calendar's title or color, with EKEventStore.saveCalendar. EventKit \
            refuses a calendar that isImmutable. The previous values are overwritten and \
            this server cannot restore them; the account syncs the change to every device.

            Returns the calendar as calendar_list_calendars lists it.
            """,
        inputSchema: object(
            properties: [
                "calendarIdentifier": string("The calendar, from calendar_list_calendars."),
                "title": string("The new title."),
                "color": color,
            ], required: ["calendarIdentifier"]),
        annotations: .init(readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false))

    static let deleteCalendar = Tool(
        name: deleteCalendarName,
        title: "Delete a calendar",
        description: """
            Permanently removes a calendar and every event in it, with \
            EKEventStore.removeCalendar. It cannot be undone, and the account syncs the \
            removal to every device. EventKit refuses a calendar that isImmutable.

            Returns the calendar that was removed. Refuses a call without confirm=true.
            """,
        inputSchema: object(
            properties: [
                "calendarIdentifier": string("The calendar, from calendar_list_calendars."),
                "confirm": confirm,
            ], required: ["calendarIdentifier", "confirm"]),
        annotations: .init(readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false))

    static let refreshSources = Tool(
        name: refreshSourcesName,
        title: "Refresh calendar sources",
        description: """
            Asks EventKit to pull new data from the accounts' servers, with \
            EKEventStore.refreshSourcesIfNecessary. macOS syncs only when it judges it \
            necessary, and the sync finishes after the call returns.

            Returns a confirmation that the request was made.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly)

    // MARK: Events

    static let search = Tool(
        name: searchName,
        title: "Search calendar events",
        description: """
            Finds the events that overlap a range, with \
            EKEventStore.predicateForEvents. One call looks at no more than \
            \(Configuration.longestScanDays) days, oldest first, and stops as soon as its \
            page is full.

            Returns \(Configuration.defaultSearchLimit) events to a page ordered by \
            startDate, each with eventIdentifier, occurrenceDate (set for an occurrence of \
            a repeating event), title, startDate, endDate, isAllDay, calendar, location, \
            hasRecurrenceRules, status and availability, after the startDate and endDate \
            EventKit was asked for, the second not included. A title, calendar title or \
            location is clipped to \(Configuration.rowFieldWidth) characters.
            """,
        inputSchema: object(properties: [
            "startDate": string(
                """
                The start of the range, included. Left out: midnight today, or with endDate alone \
                \(Configuration.longestScanDays) days before endDate. \(dateHelp)
                """),
            "endDate": string(
                """
                The end of the range, included: a plain day runs to its end, and a moment takes \
                the events that start on it. Left out: no end. \(dateHelp)
                """),
            "calendarIdentifiers": array(
                of: ["type": "string"], "The calendars to search, from calendar_list_calendars. Left out: all of them."),
            "query": string(
                "Keeps the events whose title, location or notes contain this text, ignoring case. Left out: every event."),
            "limit": limit("events", range: Configuration.searchLimitRange, default: Configuration.defaultSearchLimit),
            "offset": offset("events"),
        ]),
        annotations: readOnly)

    static let get = Tool(
        name: getName,
        title: "Read an event",
        description: """
            Reads one EKEvent by eventIdentifier (and occurrenceDate for an occurrence of a \
            repeating event), or by calendarItemExternalIdentifier, the server's own \
            identifier, which is the same on every device.

            Returns every property EventKit gives: identifiers, isDetached, title, \
            startDate, endDate, isAllDay, timeZone, calendar, location, \
            structuredLocation, url, notes, availability, status, creationDate, \
            lastModifiedDate, organizer, \(Configuration.defaultAttendeeLimit) attendees to a \
            page ordered by name then url, alarms, recurrenceRules and birthdayContactIdentifier, as JSON in a window \
            of \(Configuration.defaultMaxCharacters) characters.
            """,
        inputSchema: object(properties: [
            "eventIdentifier": eventIdentifier,
            "occurrenceDate": occurrenceDate,
            "calendarItemExternalIdentifier": string("Instead of eventIdentifier: the server-provided identifier."),
            "limit": limit("attendees", range: Configuration.attendeeLimitRange, default: Configuration.defaultAttendeeLimit),
            "offset": offset("attendees"),
            "character_offset": integer(
                """
                Number of characters of the record to skip. A result that does not hold all of \
                it says, in its first lines, the value to pass for the rest.
                """, range: Configuration.offsetRange, default: 0),
            "max_characters": integer(
                "The most characters of the record to return.", range: Configuration.maxCharactersRange,
                default: Configuration.defaultMaxCharacters),
        ]),
        annotations: readOnly)

    static let create = Tool(
        name: createName,
        title: "Create an event",
        description: """
            Saves a new EKEvent, repeating when it has recurrenceRules. EventKit cannot \
            invite attendees, so an event made here has none. The account syncs it to every \
            device; calendar_delete_event undoes it.

            Returns the saved event's eventIdentifier, occurrenceDate, title, startDate, \
            endDate, isAllDay, timeZone, calendar and hasRecurrenceRules, as EventKit \
            stored them.
            """,
        inputSchema: object(properties: eventProperties(clearing: false), required: ["title", "startDate", "endDate"]),
        annotations: .init(readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false))

    static let update = Tool(
        name: updateName,
        title: "Change an event",
        description: """
            Changes properties of one EKEvent and saves it. A property left out stays as it \
            is. On an occurrence of a repeating event, span says whether the change reaches \
            that occurrence alone or every later one too. The previous values are overwritten \
            and this server cannot restore them; the account syncs the change to every device.

            Returns changedFields and the saved event's eventIdentifier, occurrenceDate, \
            title, startDate, endDate, isAllDay, timeZone, calendar and \
            hasRecurrenceRules: EventKit can give a moved event a new eventIdentifier.
            """,
        inputSchema: object(
            properties: eventProperties(clearing: true).merging([
                "eventIdentifier": eventIdentifier, "occurrenceDate": occurrenceDate, "span": span,
            ]) { _, new in new }, required: ["eventIdentifier"]),
        annotations: .init(readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false))

    static let delete = Tool(
        name: deleteName,
        title: "Delete an event",
        description: """
            Permanently removes one EKEvent, or with span futureEvents an occurrence and \
            every later one. It cannot be undone, and nothing can read the event afterwards.

            Returns the removed event once, as calendar_get_event reads it, up to \
            \(Configuration.deletedRecordCharacters) characters. Refuses a call without \
            confirm=true.
            """,
        inputSchema: object(
            properties: [
                "eventIdentifier": eventIdentifier, "occurrenceDate": occurrenceDate, "span": span,
                "confirm": confirm,
            ], required: ["eventIdentifier", "confirm"]),
        annotations: .init(readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false))
}
