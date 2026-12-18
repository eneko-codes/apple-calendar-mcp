import Foundation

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

    private static func object(
        properties: [String: Value], required: [String] = [], dependentRequired: [String: [String]] = [:],
        description: String? = nil
    ) -> Value {
        var schema: [String: Value] = [
            "type": "object",
            "properties": .object(properties),
            "additionalProperties": false,
        ]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        if !dependentRequired.isEmpty {
            schema["dependentRequired"] = .object(dependentRequired.mapValues { .array($0.map { .string($0) }) })
        }
        if let description { schema["description"] = .string(description) }
        return .object(schema)
    }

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

    private static let eventIdentifier = string("The event's eventIdentifier, as calendar_search_events returns it.")

    private static let occurrenceDate = string(
        """
        The occurrence's occurrenceDate, as calendar_search_events returns it. Names one \
        occurrence of a repeating event, because every occurrence shares its eventIdentifier; left \
        out, the first occurrence is meant. \(dateHelp)
        """)

    private static let span = names(
        EventKitNames.span,
        """
        EKSpan, for a repeating event: thisEvent (default) reaches only the occurrence named by \
        occurrenceDate and leaves the rest of the series as it is; futureEvents also reaches every \
        later occurrence.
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
                required: ["latitude", "longitude"], description: "The place's coordinate."),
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

    private static func eventProperties(clearing: Bool) -> [String: Value] {
        let empty = clearing ? " \"\" empties it." : ""
        return [
            "calendarIdentifier": string(
                clearing
                    ? "Moves the event to this calendar, from calendar_list_calendars. Requires expected_name."
                    : "The calendar, from calendar_list_calendars. Left out: defaultCalendarForNewEvents."),
            "title": string("The title."),
            "startDate": string("When it starts. \(dateHelp)"),
            "endDate": string("When it ends. For an all-day event, the midnight after its last day: 2026-08-12 to 2026-08-13 is the one day 12 August, and EventKit gives its end back as 23:59:59 of that day. \(dateHelp)"),
            "isAllDay": boolean("Whether it is an all-day event."),
            "timeZone": string(
                "An IANA time zone such as Europe/Paris. \"\" makes the event floating: the same clock time in any zone."
                    + (clearing ? "" : " Left out: EventKit's default for a new event.")),
            "location": string("The location as text; setting it replaces structuredLocation.\(empty)"),
            "structuredLocation": structuredLocation,
            "url": string("A URL.\(empty)"),
            "notes": string("Notes.\(empty)"),
            "availability": names(EventKitNames.availability, "EKEventAvailability, where the calendar supports it."),
            "alarms": array(of: alarm, clearing
                    ? "Replaces every alarm; [] removes them."
                    : "Its alarms. Left out: the default alert macOS gives a new event, if any; [] gives it none."),
            "recurrenceRules": array(
                of: recurrenceRule, clearing ? "Replaces the recurrence; [] makes it a single event." : "Makes it repeat."),
        ]
    }

    private static let readOnly = Tool.Annotations(
        readOnlyHint: true, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let additive = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false)

    private static let changing = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: false)

    private static let overwriting = Tool.Annotations(
        readOnlyHint: false, destructiveHint: true, idempotentHint: true, openWorldHint: false)

    private static let destructive = Tool.Annotations(
        readOnlyHint: false, destructiveHint: true, idempotentHint: false, openWorldHint: false)

    private static let synchronising = Tool.Annotations(
        readOnlyHint: false, destructiveHint: false, idempotentHint: true, openWorldHint: true)

    static let confirmationActions = [
        deleteCalendarName: "Deleting a calendar with every event in it",
        deleteName: "Deleting an event",
    ]

    private static func expectedName(_ kind: String, from tools: String, extra: String = "") -> Value {
        string(
            """
            The \(kind)'s title as it is now, from \(tools): the call is refused, and nothing is changed, when it differs. \
            Letter case and surrounding spaces are ignored.\(extra)
            """)
    }

    private static let clippedTitle = """
        A search clips a title longer than \(Configuration.rowFieldWidth) characters; calendar_get_event gives it whole.
        """

    private static let sourceFields = "sourceIdentifier, title, sourceType and isDelegate"

    private static let calendarFields = """
        calendarIdentifier, title, type, color (red, green, blue and alpha, each 0–1), \
        allowsContentModifications, isSubscribed, isImmutable, allowedEntityTypes, \
        supportedEventAvailabilities and source (\(sourceFields))
        """

    private static let receiptFields = """
        eventIdentifier, occurrenceDate, title, startDate, endDate, isAllDay, timeZone, \
        calendar (calendarIdentifier and title) and hasRecurrenceRules
        """

    private static let eventFields = """
        eventIdentifier, occurrenceDate, calendarItemIdentifier, calendarItemExternalIdentifier, isDetached, title, startDate, endDate (as EventKit holds it, an all-day event's included), isAllDay, timeZone (null for a floating event), calendar (calendarIdentifier, title and allowsContentModifications), location, structuredLocation (title, geoLocation with latitude and longitude, radius in metres), url, notes, availability, status, creationDate, lastModifiedDate, organizer and attendees (name, url, participantStatus, participantRole, participantType, isCurrentUser; \(Configuration.defaultAttendeeLimit) attendees to a page, ordered by name then url), alarms (relativeOffset in seconds, absoluteDate, type, soundName, emailAddress, proximity, structuredLocation), recurrenceRules (frequency, interval, firstDayOfTheWeek (0 when not set, else 1 for Sunday to 7), daysOfTheWeek, daysOfTheMonth, daysOfTheYear, weeksOfTheYear, monthsOfTheYear, setPositions, recurrenceEnd, and calendarIdentifier, which is the rule's own identifier), hasRecurrenceRules and birthdayContactIdentifier.
        """

    private static let dateUnits = "Dates are ISO 8601 with the offset of this Mac's time zone."

    static let status = Tool(
        name: statusName,
        title: "Calendar permission status",
        description: """
            Checks whether this server may reach Calendar, without asking macOS. Reads nothing.

            Returns authorizationStatus (notDetermined, restricted, denied, writeOnly or fullAccess), timeZone (this Mac's), binary (the path of this server) and limits (sourcesPerPage, calendarsPerPage, eventsPerPage, searchReachDays, eventRecordCharacters, attendeesPerPage, deletedRecordCharacters and callTimeoutSeconds), after the steps to take when access is not full.
            """,
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "Calendar permission")

    static let listSources = Tool(
        name: listSourcesName,
        title: "List calendar sources",
        description: """
            Lists every EKSource, the accounts that hold calendars, delegated ones included.

            Returns \(Configuration.defaultSourceLimit) sources to a page, ordered by title then sourceIdentifier, each with \(sourceFields). isDelegate is true for an account shared with this user by someone else.
            """,
        inputSchema: object(properties: [
            "limit": limit("sources", range: Configuration.sourceLimitRange, default: Configuration.defaultSourceLimit),
            "offset": offset("sources"),
        ]),
        annotations: readOnly, effect: .read, on: "source")

    static let listCalendars = Tool(
        name: listCalendarsName,
        title: "List calendars",
        description: """
            Lists every EKCalendar that holds events, or with sourceIdentifiers only those of the sources named, as EKEventStore(sources:) does; that reaches the calendars of delegated sources too.

            Returns defaultCalendarForNewEvents (a calendarIdentifier, or null) and \(Configuration.defaultCalendarLimit) calendars to a page, ordered by title then calendarIdentifier, each with \(calendarFields).
            """,
        inputSchema: object(properties: [
            "sourceIdentifiers": array(
                of: ["type": "string"],
                "The sources whose calendars to list, from calendar_list_sources. Left out: every source."),
            "limit": limit("calendars", range: Configuration.calendarLimitRange, default: Configuration.defaultCalendarLimit),
            "offset": offset("calendars"),
        ]),
        annotations: readOnly, effect: .read, on: "calendar")

    static let createCalendar = Tool(
        name: createCalendarName,
        title: "Create a calendar",
        description: """
            Creates an event calendar in a source, with EKEventStore.saveCalendar. Some sources do not allow calendars to be added, and EventKit refuses then. The account syncs the new calendar to every device; calendar_delete_calendar undoes it.

            Returns the new calendar with \(calendarFields).
            """,
        inputSchema: object(
            properties: [
                "title": string("The calendar's title."),
                "sourceIdentifier": string("The source to create it in, from calendar_list_sources."),
                "color": color,
            ], required: ["title", "sourceIdentifier"]),
        annotations: additive, effect: .create, on: "calendar")

    static let updateCalendar = Tool(
        name: updateCalendarName,
        title: "Change a calendar",
        description: """
            Changes a calendar's title or color, with EKEventStore.saveCalendar. EventKit refuses a calendar that isImmutable. The previous values are overwritten and this server cannot restore them; the account syncs the change to every device.

            Returns changedFields (title, color or both) and the calendar as stored, with \(calendarFields).
            """,
        inputSchema: object(
            properties: [
                "calendarIdentifier": string("The calendar, from calendar_list_calendars."),
                "title": string("The new title."),
                "color": color,
            ], required: ["calendarIdentifier"]),
        annotations: overwriting, effect: .update, on: "calendar",
        unconfirmedBecause:
            "An ordinary edit of a calendar's title or color, shown at once in Calendar and set back by another update.")

    static let deleteCalendar = Tool(
        name: deleteCalendarName,
        title: "Delete a calendar",
        description: """
            Permanently removes a calendar and every event in it, with EKEventStore.removeCalendar. It cannot be undone, and the account syncs the removal to every device. EventKit refuses a calendar that isImmutable. A calendar whose allowedEntityTypes holds reminder as well as event is a mixed one: without access to Reminders EventKit removes only its events and keeps the calendar.

            Returns removed, the calendar as it was before the call, with \(calendarFields).

            Refuses a call without confirm=true, and a call whose expected_name differs from the calendar's present title.
            """,
        inputSchema: object(
            properties: [
                "calendarIdentifier": string("The calendar, from calendar_list_calendars."),
                "expected_name": expectedName("calendar", from: "calendar_list_calendars"),
                "confirm": confirm,
            ], required: ["calendarIdentifier", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "calendar")

    static let refreshSources = Tool(
        name: refreshSourcesName,
        title: "Refresh calendar sources",
        description: """
            Starts a synchronisation: asks every account that holds calendars to pull new data from its server, with EKEventStore.refreshSourcesIfNecessary. EventKit decides whether one is necessary, and it finishes after the call returns, so events and calendars read afterwards can differ from those read before. The call itself creates, changes and deletes nothing.

            Returns refreshSourcesIfNecessary (requested) and sources, the first \(Configuration.defaultSourceLimit) accounts asked, ordered by title, each with \(sourceFields).
            """,
        inputSchema: object(properties: [:]),
        annotations: synchronising, effect: .update, on: "source",
        unconfirmedBecause:
            "It only asks the accounts to synchronise what they already hold: nothing is created, changed or lost by the call, and repeating it is harmless.")

    static let search = Tool(
        name: searchName,
        title: "Search calendar events",
        description: """
            Finds the events that overlap a range, with EKEventStore.predicateForEvents, which filters by date and calendar only; the optional text filter query is this server's own. One call looks at no more than \(Configuration.longestScanDays) days, oldest first.

            Returns startDate, endDate, timeZone and query as the search used them, and \(Configuration.defaultSearchLimit) events to a page ordered by startDate, each with eventIdentifier, occurrenceDate (set for an occurrence of a repeating event, null otherwise), calendarItemIdentifier, title, startDate, endDate, isAllDay, calendar (calendarIdentifier and title), location, hasRecurrenceRules, status (none, confirmed, tentative or canceled) and availability. A title, calendar title or location is clipped to \(Configuration.rowFieldWidth) characters. \(dateUnits)
            """,
        inputSchema: object(
            properties: [
                "startDate": string("The start of the range. \(dateHelp)"),
                "endDate": string(
                    """
                    The end of the range, not included: an event that starts on it is not found. \
                    A plain day is midnight starting it, so 2026-08-01 to 2026-08-02 is the \
                    whole of 1 August. \(dateHelp)
                    """),
                "calendarIdentifiers": array(
                    of: ["type": "string"],
                    "The calendars to search, from calendar_list_calendars. Left out: all of them."),
                "query": string(
                    """
                    A text filter of this server, not EventKit's: keeps the events whose title, \
                    location, notes or url contain it, ignoring case and diacritics, among those \
                    the date range and calendars returned. Left out: every event.
                    """),
                "limit": limit("events", range: Configuration.searchLimitRange, default: Configuration.defaultSearchLimit),
                "offset": offset("events"),
            ], required: ["startDate", "endDate"]),
        annotations: readOnly, effect: .read, on: "event")

    static let get = Tool(
        name: getName,
        title: "Read an event",
        description: """
            Reads one EKEvent by eventIdentifier (and occurrenceDate for an occurrence of a repeating event), by calendarItemIdentifier, or by calendarItemExternalIdentifier, the server's own identifier, which is the same on every device. Pass exactly one of the three.

            Returns the event as JSON in a window of \(Configuration.defaultMaxCharacters) characters, with \(eventFields) \(dateUnits)
            """,
        inputSchema: object(properties: [
            "eventIdentifier": eventIdentifier,
            "occurrenceDate": occurrenceDate,
            "calendarItemIdentifier": string(
                "Instead of eventIdentifier: the event's calendarItemIdentifier, as calendar_search_events or calendar_get_event returns it; it names the first occurrence of a repeating event."),
            "calendarItemExternalIdentifier": string(
                "Instead of eventIdentifier: the server-provided identifier, as calendar_get_event returns it. An identifier several events share is refused, naming them."),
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
        annotations: readOnly, effect: .read, on: "event")

    static let create = Tool(
        name: createName,
        title: "Create an event",
        description: """
            Saves a new EKEvent, repeating when it has recurrenceRules. EventKit cannot invite attendees, so an event made here has none. The account syncs it to every device; calendar_delete_event undoes it.

            Returns the saved event as EventKit stored it, with \(receiptFields). \(dateUnits)
            """,
        inputSchema: object(properties: eventProperties(clearing: false), required: ["title", "startDate", "endDate"]),
        annotations: additive, effect: .create, on: "event")

    static let update = Tool(
        name: updateName,
        title: "Change an event",
        description: """
            Changes properties of one EKEvent and saves it. A property left out stays as it is. On a repeating event, span thisEvent (the default) changes only the occurrence named by occurrenceDate, and futureEvents that occurrence and every later one. The previous values are overwritten and this server cannot restore them; the account syncs the change to every device.

            Returns changedFields, the names of the properties set, and the saved event as EventKit stored it, with \(receiptFields): EventKit can give a moved event a new eventIdentifier. \(dateUnits)

            Refuses a call whose expected_name differs from the event's present title.
            """,
        inputSchema: object(
            properties: eventProperties(clearing: true).merging([
                "eventIdentifier": eventIdentifier, "occurrenceDate": occurrenceDate, "span": span,
                "expected_name": expectedName(
                    "event", from: "calendar_search_events or calendar_get_event",
                    extra: " \(clippedTitle) Required with calendarIdentifier; optional otherwise."),
            ]) { _, new in new }, required: ["eventIdentifier"],
            dependentRequired: ["calendarIdentifier": ["expected_name"]]),
        annotations: overwriting, effect: .update, on: "event",
        unconfirmedBecause:
            "An ordinary edit of one event, shown at once in Calendar and set back by another update; moving it to another calendar needs expected_name.")

    static let delete = Tool(
        name: deleteName,
        title: "Delete an event",
        description: """
            Permanently removes one EKEvent. For a repeating event, span thisEvent (the default) removes only the occurrence named by occurrenceDate and leaves the rest of the series, and futureEvents removes that occurrence and every later one; an event that does not repeat is removed whole. It cannot be undone, the account syncs the removal to every device, and nothing can read the event afterwards.

            Returns removed, the event as it was before the call, once, in at most \(Configuration.deletedRecordCharacters) characters, with \(eventFields) \(dateUnits)

            Refuses a call without confirm=true, and a call whose expected_name differs from the event's present title.
            """,
        inputSchema: object(
            properties: [
                "eventIdentifier": eventIdentifier, "occurrenceDate": occurrenceDate, "span": span,
                "expected_name": expectedName(
                    "event", from: "calendar_search_events or calendar_get_event",
                    extra: " \(clippedTitle) For an occurrence of a repeating event it is the series' title, without the date."),
                "confirm": confirm,
            ], required: ["eventIdentifier", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "event")
}
