import Foundation

/// The catalogue is the authorisation surface: a tool that is not listed here cannot
/// be called, and the name it is listed under is the label on the permission switch in
/// Claude Desktop. Names follow one rule across the owner's servers: the app, then the
/// verb, then the object when it is not the app's own thing, so a write is never spelled
/// like a read.
public enum ToolCatalog {

    public static let statusName = "calendar_status"
    public static let searchName = "calendar_search_events"
    public static let listName = "calendar_list_calendars"
    public static let getName = "calendar_get_event"
    public static let createName = "calendar_create_event"
    public static let updateName = "calendar_update_event"
    public static let deleteName = "calendar_delete_event"

    public static func all() -> [Tool] {
        [status, list, search, get, create, update, delete]
    }

    // MARK: Schema helpers

    private static func object(properties: [String: Value], required: [String] = []) -> Value {
        var schema: [String: Value] = [
            "type": .string("object"),
            "properties": .object(properties),
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map { .string($0) })
        }
        schema["additionalProperties"] = .bool(false)
        return .object(schema)
    }

    /// A text field, including one an update may empty.
    ///
    /// `type` is the single string `"string"`, never `["string", "null"]`. Claude
    /// Desktop's schema sanitiser drops a property outright when its `type` is a union
    /// and hands the model a bare `{}` in its place. Text fields survive that by luck —
    /// an unschema'd string is still sent as a string — but an array alongside them is
    /// serialised to a string and rejected on arrival. So the clearing affordance is the
    /// empty string, which `stringEdit` reads as `.cleared`. An explicit `null` is honoured
    /// too, for a client that sends one, but the schema does not offer it.
    private static func string(_ description: String) -> Value {
        .object(["type": .string("string"), "description": .string(description)])
    }

    private static func integer(_ description: String, range: ClosedRange<Int>, default def: Int)
        -> Value
    {
        .object([
            "type": .string("integer"), "description": .string(description),
            "minimum": .int(range.lowerBound), "maximum": .int(range.upperBound),
            "default": .int(def),
        ])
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

    private static func stringList(_ description: String) -> Value {
        .object([
            "type": .string("array"),
            "items": .object(["type": .string("string")]),
            "description": .string(description),
        ])
    }

    private static let dateHelp = """
        Accepts 2026-08-12 (whole day), 2026-08-12T09:00 (local time), or \
        2026-08-12T09:00:00+02:00 (explicit offset).
        """

    private static let allDayEndHelp = """
        An all-day event ends on the day after its last day: 2026-08-12 to 2026-08-13 is \
        one day.
        """

    private static let accountHelp = """
        Optional account name, exactly as calendar_list_calendars shows it. Only needed when \
        two calendars share a name.
        """

    private static let spanProperty: Value = .object([
        "type": .string("string"),
        "enum": .array([.string("this"), .string("future")]),
        "default": .string("this"),
        "description": .string(
            """
            Only meaningful for a repeating series. "this" affects the single occurrence \
            you addressed; "future" affects it and every later one. Defaults to "this" so \
            a series is never rewritten by accident.
            """),
    ])

    private static let alarmsProperty: Value = .object([
        "type": .string("array"),
        "items": .object(["type": .string("string")]),
        "description": .string(
            """
            Reminders relative to the start: "-15m", "-1h", "-1d", or "0" for the moment \
            it begins. Negative means before. Each must be within \
            \(Configuration.alarmReachDays) days of the start.
            """),
    ])

    // MARK: Reads

    static let status = Tool(
        name: statusName,
        title: "Calendar permission status",
        description: """
            Checks whether this server has permission to reach Calendar. It reads no events.

            Returns the permission state, exactly what to enable and where when it is \
            missing, and the sizes that results keep to.
            """,
        inputSchema: object(properties: [:]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let list = Tool(
        name: listName,
        title: "List calendars",
        description: """
            Lists the calendars of every account.

            Returns \(Configuration.defaultCalendarLimit) calendars to a page, in name \
            order, each with its account, whether it accepts writes, and whether it is the \
            default for new events.
            """,
        inputSchema: object(properties: [
            "limit": limit(
                "calendars", range: Configuration.calendarLimitRange,
                default: Configuration.defaultCalendarLimit),
            "offset": offset("calendars"),
        ]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let search = Tool(
        name: searchName,
        title: "Search calendar events",
        description: """
            Finds events between 'from_date' and 'to_date', both days included, and from \
            today onwards when neither is given. 'from_date' alone runs on with no end; \
            'to_date' alone covers the \(Configuration.longestScanDays) days up to it. \
            'query' matches text in the title, the location and the notes; 'calendars' \
            matches the calendar name. One call looks at no more than \
            \(Configuration.longestScanDays) days, oldest first, and stops as soon as its \
            page is full.

            Returns \(Configuration.defaultSearchLimit) events to a page, oldest first, one \
            line each with day, time, title, calendar, location and id, after the range and \
            the time zone it used. A title, calendar name or location is cut to \
            \(Configuration.rowFieldWidth) characters.
            """,
        inputSchema: object(
            properties: [
                "from_date": string(
                    """
                    First day or moment of the range, included. Without it the search starts \
                    today, or, when to_date is given, \(Configuration.longestScanDays) days \
                    before to_date. \(dateHelp)
                    """),
                "to_date": string(
                    """
                    Last day or moment of the range, included: a plain day runs to the end \
                    of that day. Without it the search runs on from from_date. \(dateHelp)
                    """),
                "query": string(
                    "Optional text to match against title, location and notes."),
                "calendars": stringList(
                    "Optional calendar names to search. Omit to search all of them."),
                "limit": limit(
                    "events", range: Configuration.searchLimitRange,
                    default: Configuration.defaultSearchLimit),
                "offset": offset("events"),
            ]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let get = Tool(
        name: getName,
        title: "Full event record",
        description: """
            Reads one event by its id. For a repeating series the id encodes which \
            occurrence is meant, so it cannot be shortened or rebuilt by hand.

            Returns when the event is, its calendar, whether it is past, in progress or \
            upcoming, its id, alarms, recurrence, location, url, its first \
            \(Configuration.defaultAttendeeLimit) attendees by name, and its notes, in a \
            window of \(Configuration.defaultMaxCharacters) characters.
            """,
        inputSchema: object(
            properties: [
                "id": string("Identifier returned by calendar_search_events."),
                "limit": limit(
                    "attendees", range: Configuration.attendeeLimitRange,
                    default: Configuration.defaultAttendeeLimit),
                "offset": offset("attendees"),
                "character_offset": integer(
                    """
                    Number of characters of the record to skip. A result that does not hold \
                    all of it says, in its first lines, the value to pass for the rest.
                    """, range: Configuration.offsetRange, default: 0),
                "max_characters": integer(
                    "The most characters of the record to return.",
                    range: Configuration.maxCharactersRange,
                    default: Configuration.defaultMaxCharacters),
            ],
            required: ["id"]),
        annotations: .init(
            readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    // MARK: Writes

    static let create = Tool(
        name: createName,
        title: "Create an event",
        description: """
            Adds one event to a calendar: a single event with no recurrence and no \
            attendees, which EventKit does not let a program add. It is all-day when \
            'start' and 'end' are both plain days (2026-08-12), and timed otherwise. A date \
            in the past is accepted.

            Returns a receipt: the title, when the event is, its id, and a flag when the \
            event lies in the past.

            Refuses a calendar that does not accept writes, such as a subscribed or holiday \
            calendar.
            """,
        inputSchema: object(
            properties: [
                "calendar": string("Name of the calendar, exactly as calendar_list_calendars shows it."),
                "account": string(accountHelp),
                "title": string("Event title."),
                "start": string("When it begins. \(dateHelp)"),
                "end": string("When it ends. \(allDayEndHelp) \(dateHelp)"),
                "location": string("Optional location."),
                "notes": string("Optional notes."),
                "url": string("Optional URL."),
                "alarms": alarmsProperty,
            ],
            required: ["calendar", "title", "start", "end"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false
        )
    )

    static let update = Tool(
        name: updateName,
        title: "Modify an event",
        description: """
            Changes fields of one event, whether it is past, in progress or upcoming. A \
            field left out stays as it is; "" empties location, notes or url, and [] \
            removes every alarm. On a repeating series, 'span' sets whether the change \
            reaches one occurrence or that one and all later ones.

            Returns a receipt: the fields changed, when the event now is, and its id, which \
            is a new one when an occurrence of a series was moved.

            Refuses to change the calendar of a repeating event: EventKit cannot hold one \
            occurrence in a different calendar from the rest.
            """,
        inputSchema: object(
            properties: [
                "id": string("Identifier returned by calendar_search_events."),
                "span": spanProperty,
                "title": string("New title."),
                "start": string("New start. \(dateHelp)"),
                "end": string("New end. \(allDayEndHelp) \(dateHelp)"),
                "calendar": string(
                    "Move the event to this calendar, exactly as calendar_list_calendars shows it. "
                        + "Refused for a recurring event."),
                "account": string(accountHelp + " Taken only with 'calendar'."),
                "location": string("New location. \"\" clears it."),
                "notes": string("New notes. \"\" clears them."),
                "url": string("New URL. \"\" clears it."),
                "alarms": stringList(
                    "Replaces ALL alarms. [] removes them. Format: \"-15m\", \"-1h\", \"-1d\", "
                        + "each within \(Configuration.alarmReachDays) days of the start."
                ),
            ],
            required: ["id"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false)
    )

    static let delete = Tool(
        name: deleteName,
        title: "Delete an event",
        description: """
            Permanently deletes one event, whether it is past, in progress or upcoming. It \
            cannot be undone, and nothing can read the event afterwards. On a repeating \
            series, 'span' sets whether one occurrence or that one and every later one is \
            removed.

            Returns what it removed, once, as the arguments calendar_create_event takes to \
            make an event like it, up to \(Configuration.deletedRecordCharacters) characters.

            Refuses a call without confirm=true.
            """,
        inputSchema: object(
            properties: [
                "id": string("Identifier returned by calendar_search_events."),
                "span": spanProperty,
                "confirm": .object([
                    "type": .string("boolean"),
                    "default": .bool(false),
                    "description": .string("Must be true. Without it the call is refused."),
                ]),
            ],
            required: ["id", "confirm"]),
        annotations: .init(
            readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)
    )
}
