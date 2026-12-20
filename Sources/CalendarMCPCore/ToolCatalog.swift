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
    public static let moveName = "calendar_move_event"
    public static let deleteName = "calendar_delete_event"

    public static func all() -> [Tool] {
        [
            status, listSources, listCalendars, createCalendar, updateCalendar, deleteCalendar,
            refreshSources, search, get, create, update, move, delete,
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

    private static func names(_ values: [String], _ description: String, default def: String? = nil) -> Value {
        var schema: [String: Value] = [
            "type": "string", "enum": .array(values.map { .string($0) }), "description": .string(description),
        ]
        if let def { schema["default"] = .string(def) }
        return .object(schema)
    }

    private static func number(_ description: String, range: ClosedRange<Double>? = nil) -> Value {
        var schema: [String: Value] = ["type": "number", "description": .string(description)]
        if let range {
            schema["minimum"] = .double(range.lowerBound)
            schema["maximum"] = .double(range.upperBound)
        }
        return .object(schema)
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
        integer("How many \(things) to return.", range: range, default: def)
    }

    private static func offset(_ things: String) -> Value {
        integer("How many \(things) to skip.", range: Configuration.offsetRange, default: 0)
    }

    private static let confirm: Value = [
        "type": "boolean", "default": false, "description": "Acknowledges the act.",
    ]

    static let dateHelp = "ISO 8601 date or date and time."

    private static let eventIdentifier = string("The event's eventIdentifier.")

    private static let occurrenceDate = string("The occurrenceDate of one occurrence of a repeating event. \(dateHelp)")

    private static let span = names(
        EventKitNames.span, "Whether the act reaches only the named occurrence or also every later one.",
        default: "thisEvent")

    private static let color = object(
        properties: [
            "red": number("Red component.", range: 0...1), "green": number("Green component.", range: 0...1),
            "blue": number("Blue component.", range: 0...1), "alpha": number("Opacity.", range: 0...1),
        ], required: ["red", "green", "blue"], description: "The calendar's color as sRGB components.")

    private static let structuredLocation = object(
        properties: [
            "title": string("The place's name."),
            "geoLocation": object(
                properties: [
                    "latitude": number("Latitude in degrees.", range: -90...90),
                    "longitude": number("Longitude in degrees.", range: -180...180),
                ],
                required: ["latitude", "longitude"], description: "The place's coordinate."),
            "radius": number("Radius in metres."),
        ], description: "A place with an optional coordinate.")

    private static let alarm = object(
        properties: [
            "relativeOffset": number("Seconds from the event's start; negative is before."),
            "absoluteDate": string("When the alarm fires. \(dateHelp)"),
            "soundName": string("A system sound to play."),
            "emailAddress": string("An address to email."),
            "proximity": names(EventKitNames.alarmProximity, "Whether the alarm fires on entering or leaving the place."),
            "structuredLocation": structuredLocation,
        ], description: "An alarm, set by relativeOffset or absoluteDate.")

    private static let recurrenceRule = object(
        properties: [
            "frequency": names(EventKitNames.recurrenceFrequency, "The unit the rule repeats in."),
            "interval": ["type": "integer", "minimum": 1, "default": 1, "description": "Every how many frequency units."],
            "daysOfTheWeek": array(
                of: object(
                    properties: [
                        "dayOfTheWeek": names(EventKitNames.weekday, "The weekday."),
                        "weekNumber": [
                            "type": "integer", "default": 0,
                            "description": "Which such day within the month or year; 0 is every one, −1 the last.",
                        ],
                    ], required: ["dayOfTheWeek"]),
                "Weekdays the rule falls on."),
            "daysOfTheMonth": integers("Days of the month; −1 is the last."),
            "monthsOfTheYear": integers("Months of the year, 1 to 12."),
            "weeksOfTheYear": integers("Weeks of the year."),
            "daysOfTheYear": integers("Days of the year."),
            "setPositions": integers("Which of the days the other lists select; −1 is the last."),
            "recurrenceEnd": object(
                properties: [
                    "endDate": string("The last day it may occur. \(dateHelp)"),
                    "occurrenceCount": ["type": "integer", "minimum": 1, "description": "How many times it occurs."],
                ], description: "When the repetition ends, by endDate or occurrenceCount."),
        ], required: ["frequency"], description: "A recurrence rule.")

    private static func eventProperties(clearing: Bool) -> [String: Value] {
        let empty = clearing ? " \"\" empties it." : ""
        return [
            "title": string("The title."),
            "startDate": string("When it starts. \(dateHelp)"),
            "endDate": string("When it ends; for an all-day event, the midnight after its last day. \(dateHelp)"),
            "isAllDay": boolean("Whether it is an all-day event."),
            "timeZone": string("An IANA time zone identifier; \"\" makes the event floating."),
            "location": string("The location as text; setting it replaces structuredLocation.\(empty)"),
            "structuredLocation": structuredLocation,
            "url": string("A URL.\(empty)"),
            "notes": string("Notes.\(empty)"),
            "availability": names(EventKitNames.availability, "How the event shows the user's time."),
            "alarms": array(of: alarm, clearing ? "Replaces every alarm; [] removes them." : "Its alarms; [] gives it none."),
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

    private static func expectedName(_ kind: String) -> Value {
        string("The \(kind)'s title as it is now.")
    }

    static let status = Tool(
        name: statusName,
        title: "Calendar permission status",
        description: "Reports whether this server has access to Calendar and its own limits.",
        inputSchema: object(properties: [:]),
        annotations: readOnly, effect: .read, on: "Calendar permission")

    static let listSources = Tool(
        name: listSourcesName,
        title: "List calendar sources",
        description: "Lists the accounts that hold calendars, delegated ones included.",
        inputSchema: object(properties: [
            "limit": limit("sources", range: Configuration.sourceLimitRange, default: Configuration.defaultSourceLimit),
            "offset": offset("sources"),
        ]),
        annotations: readOnly, effect: .read, on: "source")

    static let listCalendars = Tool(
        name: listCalendarsName,
        title: "List calendars",
        description: "Lists the event calendars, all or only those of the given sources.",
        inputSchema: object(properties: [
            "sourceIdentifiers": array(of: ["type": "string"], "The sources whose calendars to list."),
            "limit": limit("calendars", range: Configuration.calendarLimitRange, default: Configuration.defaultCalendarLimit),
            "offset": offset("calendars"),
        ]),
        annotations: readOnly, effect: .read, on: "calendar")

    static let createCalendar = Tool(
        name: createCalendarName,
        title: "Create a calendar",
        description: "Creates an event calendar in a source.",
        inputSchema: object(
            properties: [
                "title": string("The calendar's title."),
                "sourceIdentifier": string("The source to create it in."),
                "color": color,
            ], required: ["title", "sourceIdentifier"]),
        annotations: additive, effect: .create, on: "calendar")

    static let updateCalendar = Tool(
        name: updateCalendarName,
        title: "Change a calendar",
        description: "Changes the title or the color of a calendar.",
        inputSchema: object(
            properties: [
                "calendarIdentifier": string("The calendar's calendarIdentifier."),
                "title": string("The new title."),
                "color": color,
            ], required: ["calendarIdentifier"]),
        annotations: overwriting, effect: .update, on: "calendar",
        unconfirmedBecause:
            "An ordinary edit of a calendar's title or color, shown at once in Calendar and set back by another update.")

    static let deleteCalendar = Tool(
        name: deleteCalendarName,
        title: "Delete a calendar",
        description: "Deletes a calendar and every event in it.",
        inputSchema: object(
            properties: [
                "calendarIdentifier": string("The calendar's calendarIdentifier."),
                "expected_name": expectedName("calendar"),
                "confirm": confirm,
            ], required: ["calendarIdentifier", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "calendar")

    static let refreshSources = Tool(
        name: refreshSourcesName,
        title: "Refresh calendar sources",
        description: "Asks every calendar account to pull new data from its server.",
        inputSchema: object(properties: [:]),
        annotations: synchronising, effect: .update, on: "source",
        unconfirmedBecause:
            "It only asks the accounts to synchronise what they already hold: nothing is created, changed or lost by the call, and repeating it is harmless.")

    static let search = Tool(
        name: searchName,
        title: "Search calendar events",
        description: "Finds the events that overlap a date range, optionally within given calendars and by text.",
        inputSchema: object(
            properties: [
                "startDate": string("The start of the range. \(dateHelp)"),
                "endDate": string("The end of the range, not included. \(dateHelp)"),
                "calendarIdentifiers": array(of: ["type": "string"], "The calendars to search."),
                "query": string("Text that an event's title, location, notes or url must contain."),
                "limit": limit("events", range: Configuration.searchLimitRange, default: Configuration.defaultSearchLimit),
                "offset": offset("events"),
            ], required: ["startDate", "endDate"]),
        annotations: readOnly, effect: .read, on: "event")

    static let get = Tool(
        name: getName,
        title: "Read an event",
        description: "Reads one event with its attendees, alarms and recurrence.",
        inputSchema: object(properties: [
            "eventIdentifier": eventIdentifier,
            "occurrenceDate": occurrenceDate,
            "calendarItemIdentifier": string("Instead of eventIdentifier: the event's calendarItemIdentifier."),
            "calendarItemExternalIdentifier": string("Instead of eventIdentifier: the event's calendarItemExternalIdentifier."),
            "limit": limit("attendees", range: Configuration.attendeeLimitRange, default: Configuration.defaultAttendeeLimit),
            "offset": offset("attendees"),
            "character_offset": integer(
                "How many characters of the record to skip.", range: Configuration.offsetRange, default: 0),
            "max_characters": integer(
                "How many characters of the record to return.", range: Configuration.maxCharactersRange,
                default: Configuration.defaultMaxCharacters),
        ]),
        annotations: readOnly, effect: .read, on: "event")

    static let create = Tool(
        name: createName,
        title: "Create an event",
        description: "Creates an event, repeating when it has recurrence rules.",
        inputSchema: object(
            properties: eventProperties(clearing: false).merging([
                "calendarIdentifier": string("The calendar to create it in.")
            ]) { _, new in new }, required: ["title", "startDate", "endDate"]),
        annotations: additive, effect: .create, on: "event")

    static let update = Tool(
        name: updateName,
        title: "Change an event",
        description: "Changes properties of one event or of its occurrences.",
        inputSchema: object(
            properties: eventProperties(clearing: true).merging([
                "eventIdentifier": eventIdentifier, "occurrenceDate": occurrenceDate, "span": span,
            ]) { _, new in new }, required: ["eventIdentifier"]),
        annotations: overwriting, effect: .update, on: "event",
        unconfirmedBecause:
            "An ordinary edit of one event, shown at once in Calendar and set back by another update.")

    static let move = Tool(
        name: moveName,
        title: "Move an event",
        description: "Moves one event to another calendar.",
        inputSchema: object(
            properties: [
                "eventIdentifier": eventIdentifier, "occurrenceDate": occurrenceDate, "span": span,
                "calendarIdentifier": string("The calendar to move it to."),
                "expected_name": expectedName("event"),
            ], required: ["eventIdentifier", "calendarIdentifier", "expected_name"]),
        annotations: changing, effect: .update, on: "event")

    static let delete = Tool(
        name: deleteName,
        title: "Delete an event",
        description: "Deletes one event, or one occurrence of a repeating event and optionally every later one.",
        inputSchema: object(
            properties: [
                "eventIdentifier": eventIdentifier, "occurrenceDate": occurrenceDate, "span": span,
                "expected_name": expectedName("event"),
                "confirm": confirm,
            ], required: ["eventIdentifier", "expected_name", "confirm"]),
        annotations: destructive, effect: .delete, on: "event")
}
