import Foundation

/// Addresses one event as EventKit does: its `eventIdentifier`, and for an occurrence of
/// a repeating series its `occurrenceDate`.
///
/// Every occurrence of a series shares one `eventIdentifier` (`EKCalendarItem.h`: "use
/// the start date" to tell them apart), and `occurrenceDate` is the one start that stays
/// fixed when an occurrence is moved (`EKEvent.h`).
public struct EventID: Sendable, Equatable, Hashable {
    public let eventIdentifier: String
    /// nil for an event that does not repeat, or when the caller addresses the series by
    /// its first occurrence.
    public let occurrenceDate: Date?

    public init(eventIdentifier: String, occurrenceDate: Date? = nil) {
        self.eventIdentifier = eventIdentifier
        self.occurrenceDate = occurrenceDate
    }
}

/// `EKSource`.
public struct SourceRecord: Sendable, Equatable {
    public var sourceIdentifier: String
    public var title: String
    /// A name from `EventKitNames.sourceType`.
    public var sourceType: String
    public var isDelegate: Bool

    public init(sourceIdentifier: String, title: String, sourceType: String, isDelegate: Bool = false) {
        self.sourceIdentifier = sourceIdentifier
        self.title = title
        self.sourceType = sourceType
        self.isDelegate = isDelegate
    }
}

/// A colour as its sRGB components, each from 0 to 1, the components `NSColor` gives.
public struct ColorComponents: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// `EKCalendar`.
public struct CalendarRecord: Sendable, Equatable {
    public var calendarIdentifier: String
    public var title: String
    /// A name from `EventKitNames.calendarType`.
    public var type: String
    public var color: ColorComponents?
    public var allowsContentModifications: Bool
    public var isSubscribed: Bool
    public var isImmutable: Bool
    /// Names from `EventKitNames.entityType`.
    public var allowedEntityTypes: [String]
    /// Names from `EventKitNames.availability`; empty when the calendar supports none.
    public var supportedEventAvailabilities: [String]
    public var source: SourceRecord

    public init(
        calendarIdentifier: String, title: String, type: String, color: ColorComponents?,
        allowsContentModifications: Bool, isSubscribed: Bool, isImmutable: Bool,
        allowedEntityTypes: [String], supportedEventAvailabilities: [String], source: SourceRecord
    ) {
        self.calendarIdentifier = calendarIdentifier
        self.title = title
        self.type = type
        self.color = color
        self.allowsContentModifications = allowsContentModifications
        self.isSubscribed = isSubscribed
        self.isImmutable = isImmutable
        self.allowedEntityTypes = allowedEntityTypes
        self.supportedEventAvailabilities = supportedEventAvailabilities
        self.source = source
    }
}

/// Every calendar that holds events, and the one EventKit adds new events to by default.
public struct CalendarList: Sendable, Equatable {
    public var calendars: [CalendarRecord]
    public var defaultCalendarForNewEvents: String?

    public init(calendars: [CalendarRecord], defaultCalendarForNewEvents: String?) {
        self.calendars = calendars
        self.defaultCalendarForNewEvents = defaultCalendarForNewEvents
    }
}

/// `EKStructuredLocation`.
public struct StructuredLocation: Sendable, Equatable {
    public var title: String?
    /// `geoLocation`'s coordinate, in degrees; both or neither.
    public var latitude: Double?
    public var longitude: Double?
    /// Metres; 0 means the system's default radius.
    public var radius: Double

    public init(title: String?, latitude: Double? = nil, longitude: Double? = nil, radius: Double = 0) {
        self.title = title
        self.latitude = latitude
        self.longitude = longitude
        self.radius = radius
    }
}

/// `EKAlarm`. Exactly one of `relativeOffset` and `absoluteDate` triggers it.
public struct Alarm: Sendable, Equatable {
    /// Seconds from the start of the event; negative is before.
    public var relativeOffset: Double?
    public var absoluteDate: Date?
    /// A name from `EventKitNames.alarmType`. Read only: it follows from the fields below.
    public var type: String
    public var soundName: String?
    public var emailAddress: String?
    /// A name from `EventKitNames.alarmProximity`.
    public var proximity: String
    public var structuredLocation: StructuredLocation?

    public init(
        relativeOffset: Double? = nil, absoluteDate: Date? = nil, type: String = "display",
        soundName: String? = nil, emailAddress: String? = nil, proximity: String = "none",
        structuredLocation: StructuredLocation? = nil
    ) {
        self.relativeOffset = relativeOffset
        self.absoluteDate = absoluteDate
        self.type = type
        self.soundName = soundName
        self.emailAddress = emailAddress
        self.proximity = proximity
        self.structuredLocation = structuredLocation
    }
}

/// `EKRecurrenceDayOfWeek`.
public struct RecurrenceDayOfWeek: Sendable, Equatable {
    /// A name from `EventKitNames.weekday`.
    public var dayOfTheWeek: String
    /// 0 for every such day; ±1 to ±53 for one of them within the month or the year.
    public var weekNumber: Int

    public init(dayOfTheWeek: String, weekNumber: Int = 0) {
        self.dayOfTheWeek = dayOfTheWeek
        self.weekNumber = weekNumber
    }
}

/// `EKRecurrenceEnd`: a date or a number of occurrences.
public enum RecurrenceEnd: Sendable, Equatable {
    case endDate(Date)
    case occurrenceCount(Int)
}

/// `EKRecurrenceRule`.
public struct RecurrenceRule: Sendable, Equatable {
    /// A name from `EventKitNames.recurrenceFrequency`.
    public var frequency: String
    public var interval: Int
    /// 0 when not set, else 1 (Sunday) to 7. Read only.
    public var firstDayOfTheWeek: Int
    public var daysOfTheWeek: [RecurrenceDayOfWeek]?
    public var daysOfTheMonth: [Int]?
    public var daysOfTheYear: [Int]?
    public var weeksOfTheYear: [Int]?
    public var monthsOfTheYear: [Int]?
    public var setPositions: [Int]?
    public var recurrenceEnd: RecurrenceEnd?

    public init(
        frequency: String, interval: Int = 1, firstDayOfTheWeek: Int = 0,
        daysOfTheWeek: [RecurrenceDayOfWeek]? = nil, daysOfTheMonth: [Int]? = nil,
        daysOfTheYear: [Int]? = nil, weeksOfTheYear: [Int]? = nil, monthsOfTheYear: [Int]? = nil,
        setPositions: [Int]? = nil, recurrenceEnd: RecurrenceEnd? = nil
    ) {
        self.frequency = frequency
        self.interval = interval
        self.firstDayOfTheWeek = firstDayOfTheWeek
        self.daysOfTheWeek = daysOfTheWeek
        self.daysOfTheMonth = daysOfTheMonth
        self.daysOfTheYear = daysOfTheYear
        self.weeksOfTheYear = weeksOfTheYear
        self.monthsOfTheYear = monthsOfTheYear
        self.setPositions = setPositions
        self.recurrenceEnd = recurrenceEnd
    }
}

/// `EKParticipant`. Read only: EventKit cannot add or change participants
/// (developer.apple.com/documentation/eventkit/ekparticipant).
public struct Participant: Sendable, Equatable {
    public var name: String?
    /// Usually a `mailto:` URL.
    public var url: String
    public var participantStatus: String
    public var participantRole: String
    public var participantType: String
    public var isCurrentUser: Bool

    public init(
        name: String?, url: String, participantStatus: String = "unknown",
        participantRole: String = "unknown", participantType: String = "person",
        isCurrentUser: Bool = false
    ) {
        self.name = name
        self.url = url
        self.participantStatus = participantStatus
        self.participantRole = participantRole
        self.participantType = participantType
        self.isCurrentUser = isCurrentUser
    }
}

/// The calendar an event belongs to, as an event names it.
public struct CalendarReference: Sendable, Equatable {
    public var calendarIdentifier: String
    public var title: String
    public var allowsContentModifications: Bool

    public init(calendarIdentifier: String, title: String, allowsContentModifications: Bool = true) {
        self.calendarIdentifier = calendarIdentifier
        self.title = title
        self.allowsContentModifications = allowsContentModifications
    }
}

/// One event as a search lists it: the properties that identify and place it.
public struct EventSummary: Sendable, Equatable {
    public var id: EventID
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var isAllDay: Bool
    public var calendar: CalendarReference
    public var location: String?
    /// Matched by a search's `query`, never shown in a row.
    public var notes: String?
    public var hasRecurrenceRules: Bool
    public var status: String
    public var availability: String

    public init(
        id: EventID, title: String, startDate: Date, endDate: Date, isAllDay: Bool,
        calendar: CalendarReference, location: String? = nil, notes: String? = nil,
        hasRecurrenceRules: Bool = false, status: String = "none", availability: String = "busy"
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.calendar = calendar
        self.location = location
        self.notes = notes
        self.hasRecurrenceRules = hasRecurrenceRules
        self.status = status
        self.availability = availability
    }
}

/// `EKEvent` with everything EventKit lets a program read.
public struct EventRecord: Sendable, Equatable {
    public var id: EventID
    public var calendarItemIdentifier: String
    public var calendarItemExternalIdentifier: String?
    public var isDetached: Bool
    public var title: String
    public var startDate: Date
    /// As EventKit holds it: nothing here rewrites it, all-day events included.
    public var endDate: Date
    public var isAllDay: Bool
    /// nil for a floating event, one that happens at the same clock time in any zone.
    public var timeZone: String?
    public var calendar: CalendarReference
    public var location: String?
    public var structuredLocation: StructuredLocation?
    public var url: String?
    public var notes: String?
    public var availability: String
    public var status: String
    public var creationDate: Date?
    public var lastModifiedDate: Date?
    public var organizer: Participant?
    public var attendees: [Participant]
    public var alarms: [Alarm]
    public var recurrenceRules: [RecurrenceRule]
    public var birthdayContactIdentifier: String?

    public init(
        id: EventID, calendarItemIdentifier: String = "", calendarItemExternalIdentifier: String? = nil,
        isDetached: Bool = false, title: String, startDate: Date, endDate: Date, isAllDay: Bool = false,
        timeZone: String? = nil, calendar: CalendarReference, location: String? = nil,
        structuredLocation: StructuredLocation? = nil, url: String? = nil, notes: String? = nil,
        availability: String = "busy", status: String = "none", creationDate: Date? = nil,
        lastModifiedDate: Date? = nil, organizer: Participant? = nil, attendees: [Participant] = [],
        alarms: [Alarm] = [], recurrenceRules: [RecurrenceRule] = [],
        birthdayContactIdentifier: String? = nil
    ) {
        self.id = id
        self.calendarItemIdentifier = calendarItemIdentifier
        self.calendarItemExternalIdentifier = calendarItemExternalIdentifier
        self.isDetached = isDetached
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.timeZone = timeZone
        self.calendar = calendar
        self.location = location
        self.structuredLocation = structuredLocation
        self.url = url
        self.notes = notes
        self.availability = availability
        self.status = status
        self.creationDate = creationDate
        self.lastModifiedDate = lastModifiedDate
        self.organizer = organizer
        self.attendees = attendees
        self.alarms = alarms
        self.recurrenceRules = recurrenceRules
        self.birthdayContactIdentifier = birthdayContactIdentifier
    }

    public var hasRecurrenceRules: Bool { !recurrenceRules.isEmpty }
}

/// One field of a write. An omitted field and an emptied one must not collapse into the
/// same value: the first leaves the event alone, the second removes what it held.
public enum FieldEdit<Value: Sendable & Equatable>: Sendable, Equatable {
    case unchanged
    case cleared
    case set(Value)

    var isChanged: Bool { self != .unchanged }
}

/// The properties a program can set on an `EKEvent`. Used for both creating and updating:
/// a create starts from an empty event, so `.unchanged` there means EventKit's default.
public struct EventChanges: Sendable, Equatable {
    public var calendarIdentifier: String?
    public var title: FieldEdit<String> = .unchanged
    public var startDate: FieldEdit<Date> = .unchanged
    public var endDate: FieldEdit<Date> = .unchanged
    public var isAllDay: FieldEdit<Bool> = .unchanged
    /// `.cleared` makes the event floating.
    public var timeZone: FieldEdit<String> = .unchanged
    /// Setting `location` replaces `structuredLocation` with one of that title (`EKEvent.h`).
    public var location: FieldEdit<String> = .unchanged
    public var structuredLocation: FieldEdit<StructuredLocation> = .unchanged
    public var url: FieldEdit<String> = .unchanged
    public var notes: FieldEdit<String> = .unchanged
    public var availability: FieldEdit<String> = .unchanged
    public var alarms: FieldEdit<[Alarm]> = .unchanged
    public var recurrenceRules: FieldEdit<[RecurrenceRule]> = .unchanged

    public init() {}

    /// The property names this write touches, in the order the schema lists them.
    public var changedFields: [String] {
        var names: [String] = []
        if calendarIdentifier != nil { names.append("calendarIdentifier") }
        if title.isChanged { names.append("title") }
        if startDate.isChanged { names.append("startDate") }
        if endDate.isChanged { names.append("endDate") }
        if isAllDay.isChanged { names.append("isAllDay") }
        if timeZone.isChanged { names.append("timeZone") }
        if location.isChanged { names.append("location") }
        if structuredLocation.isChanged { names.append("structuredLocation") }
        if url.isChanged { names.append("url") }
        if notes.isChanged { names.append("notes") }
        if availability.isChanged { names.append("availability") }
        if alarms.isChanged { names.append("alarms") }
        if recurrenceRules.isChanged { names.append("recurrenceRules") }
        return names
    }

    public var isEmpty: Bool { changedFields.isEmpty }
}

/// The properties a program can set on an `EKCalendar`.
public struct CalendarChanges: Sendable, Equatable {
    public var title: String?
    public var color: ColorComponents?

    public init(title: String? = nil, color: ColorComponents? = nil) {
        self.title = title
        self.color = color
    }

    public var isEmpty: Bool { title == nil && color == nil }
}
