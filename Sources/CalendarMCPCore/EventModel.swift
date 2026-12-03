import Foundation

/// Addresses one event, and — when it belongs to a repeating series — one occurrence
/// of it.
///
/// EventKit gives every occurrence of a series the **same** `eventIdentifier`, so an
/// identifier alone cannot say which Tuesday the caller meant. The occurrence start is
/// appended to close that gap.
///
/// The separator is `|` rather than `:` because a CalDAV `eventIdentifier` can itself
/// contain a colon, which would make the split ambiguous.
public struct EventID: Sendable, Equatable, Hashable {
    public static let separator: Character = "|"

    public let seriesIdentifier: String
    /// nil for a one-off event, or when the caller addressed the series as a whole.
    public let occurrenceStart: Date?

    public init(seriesIdentifier: String, occurrenceStart: Date? = nil) {
        self.seriesIdentifier = seriesIdentifier
        self.occurrenceStart = occurrenceStart
    }

    /// UTC with seconds, so an encoded id does not shift meaning when the machine's
    /// time zone changes between the search that produced it and the call that uses it.
    ///
    /// Computed, not stored: `ISO8601DateFormatter` is not Sendable, and Swift 6 rejects
    /// a static `let` of one as shared mutable global state.
    static var occurrenceFormatter: ISO8601DateFormatter {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }

    public var encoded: String {
        guard let occurrenceStart else { return seriesIdentifier }
        return seriesIdentifier + String(Self.separator)
            + Self.occurrenceFormatter.string(from: occurrenceStart)
    }

    public static func decode(_ raw: String) -> EventID {
        // rsplit: only the last separator is the boundary, because the series
        // identifier may legitimately contain one.
        guard let index = raw.lastIndex(of: separator) else {
            return EventID(seriesIdentifier: raw)
        }
        let tail = String(raw[raw.index(after: index)...])
        guard let start = occurrenceFormatter.date(from: tail) else {
            // Not a timestamp, so the separator was part of the identifier itself.
            return EventID(seriesIdentifier: raw)
        }
        return EventID(seriesIdentifier: String(raw[..<index]), occurrenceStart: start)
    }
}

/// Which part of a repeating series a write applies to. Mirrors `EKSpan`.
public enum EventSpan: String, Sendable, Equatable {
    case this
    case future
}

public struct CalendarInfo: Sendable, Equatable {
    public let title: String
    public let sourceName: String
    public let isWritable: Bool
    public let isDefaultForNewEvents: Bool

    public init(
        title: String, sourceName: String, isWritable: Bool, isDefaultForNewEvents: Bool
    ) {
        self.title = title
        self.sourceName = sourceName
        self.isWritable = isWritable
        self.isDefaultForNewEvents = isDefaultForNewEvents
    }
}

/// A calendar as a write names it: a title alone can belong to two accounts.
public struct CalendarName: Sendable, Equatable {
    public let title: String
    public let account: String

    public init(title: String, account: String) {
        self.title = title
        self.account = account
    }
}

/// One event as a search sees it. `end` is exclusive, as in `EventDetail`.
public struct EventSummary: Sendable, Equatable {
    public let id: EventID
    public let title: String
    public let start: Date
    public let end: Date
    public let isAllDay: Bool
    public let calendarTitle: String
    public let location: String?
    /// Matched by a search's `query`, never shown in a row.
    public let notes: String?
    public let isRecurring: Bool

    public init(
        id: EventID, title: String, start: Date, end: Date, isAllDay: Bool,
        calendarTitle: String, location: String?, notes: String?, isRecurring: Bool
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarTitle = calendarTitle
        self.location = location
        self.notes = notes
        self.isRecurring = isRecurring
    }
}

public struct Attendee: Sendable, Equatable {
    public let name: String
    public let status: String

    public init(name: String, status: String) {
        self.name = name
        self.status = status
    }
}

public struct EventDetail: Sendable, Equatable {
    public let id: EventID
    public let title: String
    public let start: Date
    /// The first instant after the event. For an all-day event that is the midnight after
    /// its last day, whatever instant EventKit holds (see `SystemEventStore`), so it is the
    /// `end` a create takes to make the same days.
    public let end: Date
    public let isAllDay: Bool
    public let calendarTitle: String
    /// The account the calendar belongs to, which tells apart two calendars of one name.
    public let calendarAccount: String
    public let calendarIsWritable: Bool
    public let location: String?
    public let notes: String?
    public let url: String?
    /// Minutes before the start, negative for "before". EventKit also allows absolute
    /// alarms; those are surfaced as their offset from the start.
    public let alarmOffsetsMinutes: [Int]
    public let isRecurring: Bool
    public let recurrenceSummary: String?
    /// Read-only. EventKit cannot add or modify participants, so this is reported and
    /// never written.
    public let attendees: [Attendee]
    public let timeZoneIdentifier: String?

    public init(
        id: EventID, title: String, start: Date, end: Date, isAllDay: Bool,
        calendarTitle: String, calendarAccount: String, calendarIsWritable: Bool,
        location: String?, notes: String?,
        url: String?, alarmOffsetsMinutes: [Int], isRecurring: Bool,
        recurrenceSummary: String?, attendees: [Attendee], timeZoneIdentifier: String?
    ) {
        self.id = id
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.calendarTitle = calendarTitle
        self.calendarAccount = calendarAccount
        self.calendarIsWritable = calendarIsWritable
        self.location = location
        self.notes = notes
        self.url = url
        self.alarmOffsetsMinutes = alarmOffsetsMinutes
        self.isRecurring = isRecurring
        self.recurrenceSummary = recurrenceSummary
        self.attendees = attendees
        self.timeZoneIdentifier = timeZoneIdentifier
    }

    /// Whether the event is finished as of `now`, purely for display (see `Format`).
    ///
    /// It is the **end**, not the start: an event that is running right now has not
    /// happened yet in any useful sense.
    public func hasEnded(asOf now: Date) -> Bool { end <= now }
}

/// One field of an update. An omitted field and an emptied one must not collapse into the
/// same value: the first leaves the event alone, the second removes what it held.
public enum FieldEdit<Value: Sendable & Equatable>: Sendable, Equatable {
    case unchanged
    case cleared
    case set(Value)
}

public struct EventDraft: Sendable, Equatable {
    /// A title and an account the tool layer has proved name exactly one calendar.
    public var calendar: CalendarName
    public var title: String
    public var start: Date
    /// Exclusive, as in `EventDetail`.
    public var end: Date
    public var isAllDay: Bool
    public var location: String?
    public var notes: String?
    public var url: String?
    public var alarmOffsetsMinutes: [Int]

    public init(
        calendar: CalendarName, title: String, start: Date, end: Date, isAllDay: Bool,
        location: String? = nil, notes: String? = nil, url: String? = nil,
        alarmOffsetsMinutes: [Int] = []
    ) {
        self.calendar = calendar
        self.title = title
        self.start = start
        self.end = end
        self.isAllDay = isAllDay
        self.location = location
        self.notes = notes
        self.url = url
        self.alarmOffsetsMinutes = alarmOffsetsMinutes
    }
}

public struct EventChanges: Sendable, Equatable {
    public var title: FieldEdit<String> = .unchanged
    public var start: FieldEdit<Date> = .unchanged
    public var end: FieldEdit<Date> = .unchanged
    public var location: FieldEdit<String> = .unchanged
    public var notes: FieldEdit<String> = .unchanged
    public var url: FieldEdit<String> = .unchanged
    public var alarmOffsetsMinutes: FieldEdit<[Int]> = .unchanged
    /// Not a `FieldEdit`: an event always belongs to some calendar, so there is no
    /// "cleared" state to represent — only absent (leave it) or a calendar to move it to,
    /// named by its title and account together.
    public var calendar: CalendarName?

    public init() {}

    /// The argument names of the fields this edit actually touches, in output order.
    ///
    /// One place pairs a field with the name callers know it by; building that pairing at
    /// the call site meant writing the name twice per field, where a mismatch compiles
    /// cleanly and only shows up as a confirmation that under-reports what changed.
    public var changedFields: [String] {
        var names: [String] = []
        if title != .unchanged { names.append("title") }
        if start != .unchanged { names.append("start") }
        if end != .unchanged { names.append("end") }
        if calendar != nil { names.append("calendar") }
        if location != .unchanged { names.append("location") }
        if notes != .unchanged { names.append("notes") }
        if url != .unchanged { names.append("url") }
        if alarmOffsetsMinutes != .unchanged { names.append("alarms") }
        return names
    }

    public var isEmpty: Bool { changedFields.isEmpty }
}

