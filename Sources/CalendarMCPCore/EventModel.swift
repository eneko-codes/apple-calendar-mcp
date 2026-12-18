import Foundation

public struct EventID: Sendable, Equatable, Hashable {
    public let eventIdentifier: String
    public let occurrenceDate: Date?

    public init(eventIdentifier: String, occurrenceDate: Date? = nil) {
        self.eventIdentifier = eventIdentifier
        self.occurrenceDate = occurrenceDate
    }
}

public struct SourceRecord: Sendable, Equatable {
    public var sourceIdentifier: String
    public var title: String
    public var sourceType: String
    public var isDelegate: Bool

    public init(sourceIdentifier: String, title: String, sourceType: String, isDelegate: Bool = false) {
        self.sourceIdentifier = sourceIdentifier
        self.title = title
        self.sourceType = sourceType
        self.isDelegate = isDelegate
    }
}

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

public struct CalendarRecord: Sendable, Equatable {
    public var calendarIdentifier: String
    public var title: String
    public var type: String
    public var color: ColorComponents?
    public var allowsContentModifications: Bool
    public var isSubscribed: Bool
    public var isImmutable: Bool
    public var allowedEntityTypes: [String]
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

public struct CalendarList: Sendable, Equatable {
    public var calendars: [CalendarRecord]
    public var defaultCalendarForNewEvents: String?

    public init(calendars: [CalendarRecord], defaultCalendarForNewEvents: String?) {
        self.calendars = calendars
        self.defaultCalendarForNewEvents = defaultCalendarForNewEvents
    }
}

public struct StructuredLocation: Sendable, Equatable {
    public var title: String?
    public var latitude: Double?
    public var longitude: Double?
    public var radius: Double

    public init(title: String?, latitude: Double? = nil, longitude: Double? = nil, radius: Double = 0) {
        self.title = title
        self.latitude = latitude
        self.longitude = longitude
        self.radius = radius
    }
}

public struct Alarm: Sendable, Equatable {
    public var relativeOffset: Double?
    public var absoluteDate: Date?
    public var type: String
    public var soundName: String?
    public var emailAddress: String?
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

public struct RecurrenceDayOfWeek: Sendable, Equatable {
    public var dayOfTheWeek: String
    public var weekNumber: Int

    public init(dayOfTheWeek: String, weekNumber: Int = 0) {
        self.dayOfTheWeek = dayOfTheWeek
        self.weekNumber = weekNumber
    }
}

public enum RecurrenceEnd: Sendable, Equatable {
    case endDate(Date)
    case occurrenceCount(Int)
}

public struct RecurrenceRule: Sendable, Equatable {
    public var frequency: String
    public var interval: Int
    public var firstDayOfTheWeek: Int
    public var daysOfTheWeek: [RecurrenceDayOfWeek]?
    public var daysOfTheMonth: [Int]?
    public var daysOfTheYear: [Int]?
    public var weeksOfTheYear: [Int]?
    public var monthsOfTheYear: [Int]?
    public var setPositions: [Int]?
    public var recurrenceEnd: RecurrenceEnd?
    public var calendarIdentifier: String?

    public init(
        frequency: String, interval: Int = 1, firstDayOfTheWeek: Int = 0,
        daysOfTheWeek: [RecurrenceDayOfWeek]? = nil, daysOfTheMonth: [Int]? = nil,
        daysOfTheYear: [Int]? = nil, weeksOfTheYear: [Int]? = nil, monthsOfTheYear: [Int]? = nil,
        setPositions: [Int]? = nil, recurrenceEnd: RecurrenceEnd? = nil,
        calendarIdentifier: String? = nil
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
        self.calendarIdentifier = calendarIdentifier
    }
}

public struct Participant: Sendable, Equatable {
    public var name: String?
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

public struct EventSummary: Sendable, Equatable {
    public var id: EventID
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var isAllDay: Bool
    public var calendar: CalendarReference
    public var location: String?
    public var hasRecurrenceRules: Bool
    public var status: String
    public var availability: String
    public var calendarItemIdentifier: String
    public var notes: String?
    public var url: String?

    public init(
        id: EventID, calendarItemIdentifier: String, title: String, startDate: Date, endDate: Date, isAllDay: Bool,
        calendar: CalendarReference, location: String? = nil,
        hasRecurrenceRules: Bool = false, status: String = "none", availability: String = "busy",
        notes: String? = nil, url: String? = nil
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.calendar = calendar
        self.location = location
        self.hasRecurrenceRules = hasRecurrenceRules
        self.status = status
        self.availability = availability
        self.calendarItemIdentifier = calendarItemIdentifier
        self.notes = notes
        self.url = url
    }
}

public struct EventRecord: Sendable, Equatable {
    public var id: EventID
    public var calendarItemIdentifier: String
    public var calendarItemExternalIdentifier: String?
    public var isDetached: Bool
    public var title: String
    public var startDate: Date
    public var endDate: Date
    public var isAllDay: Bool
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

public enum FieldEdit<Value: Sendable & Equatable>: Sendable, Equatable {
    case unchanged
    case cleared
    case set(Value)

    var isChanged: Bool { self != .unchanged }
}

public struct EventChanges: Sendable, Equatable {
    public var calendarIdentifier: String?
    public var title: FieldEdit<String> = .unchanged
    public var startDate: FieldEdit<Date> = .unchanged
    public var endDate: FieldEdit<Date> = .unchanged
    public var isAllDay: FieldEdit<Bool> = .unchanged
    public var timeZone: FieldEdit<String> = .unchanged
    public var location: FieldEdit<String> = .unchanged
    public var structuredLocation: FieldEdit<StructuredLocation> = .unchanged
    public var url: FieldEdit<String> = .unchanged
    public var notes: FieldEdit<String> = .unchanged
    public var availability: FieldEdit<String> = .unchanged
    public var alarms: FieldEdit<[Alarm]> = .unchanged
    public var recurrenceRules: FieldEdit<[RecurrenceRule]> = .unchanged

    public init() {}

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

public struct CalendarChanges: Sendable, Equatable {
    public var title: String?
    public var color: ColorComponents?

    public init(title: String? = nil, color: ColorComponents? = nil) {
        self.title = title
        self.color = color
    }

    public var isEmpty: Bool { title == nil && color == nil }
}
