import Foundation

@testable import CalendarMCPCore

final class FakeEventStore: EventStore, @unchecked Sendable {
    var status: CalendarAuthorization
    var sourceList: [SourceRecord]
    var calendarList: CalendarList
    var records: [EventRecord]
    private(set) var deleted: [(id: EventID, span: EventSpan)] = []
    private(set) var updated: [(id: EventID, changes: EventChanges, span: EventSpan)] = []
    private(set) var created: [EventChanges] = []
    private(set) var removedCalendars: [String] = []
    private(set) var refreshes = 0
    private(set) var accessRequests = 0
    private(set) var searches: [(startDate: Date, endDate: Date, calendars: [String]?)] = []
    var searchDelay: Duration?
    var requestAccessError: (any Error)?

    init(
        status: CalendarAuthorization = .fullAccess,
        sources: [SourceRecord] = Fixtures.sources,
        calendars: [CalendarRecord] = Fixtures.calendars,
        defaultCalendar: String? = Fixtures.personal.calendarIdentifier,
        events: [EventRecord] = Fixtures.events
    ) {
        self.status = status
        self.sourceList = sources
        self.calendarList = CalendarList(calendars: calendars, defaultCalendarForNewEvents: defaultCalendar)
        self.records = events
    }

    func authorization() -> CalendarAuthorization { status }

    func requestAccess() async throws -> CalendarAuthorization {
        accessRequests += 1
        if let requestAccessError { throw requestAccessError }
        if status == .notDetermined { status = .fullAccess }
        return status
    }

    func sources() async throws -> [SourceRecord] { sourceList.reversed() }

    private(set) var calendarQueries: [[String]?] = []

    func calendars(sourceIdentifiers: [String]?) async throws -> CalendarList {
        calendarQueries.append(sourceIdentifiers)
        if let unknown = sourceIdentifiers?.first(where: { identifier in
            !sourceList.contains { $0.sourceIdentifier == identifier }
        }) {
            throw ToolError.sourceNotFound(unknown)
        }
        let kept = calendarList.calendars.filter { calendar in
            sourceIdentifiers.map { $0.contains(calendar.source.sourceIdentifier) } ?? true
        }
        return CalendarList(
            calendars: kept.reversed(), defaultCalendarForNewEvents: calendarList.defaultCalendarForNewEvents)
    }

    private func calendarIndex(_ identifier: String) throws -> Int {
        guard let index = calendarList.calendars.firstIndex(where: { $0.calendarIdentifier == identifier }) else {
            throw ToolError.calendarNotFound(identifier)
        }
        return index
    }

    func createCalendar(title: String, sourceIdentifier: String, color: ColorComponents?) async throws -> CalendarRecord {
        guard let source = sourceList.first(where: { $0.sourceIdentifier == sourceIdentifier }) else {
            throw ToolError.sourceNotFound(sourceIdentifier)
        }
        let record = Fixtures.calendar(
            "cal-created-\(calendarList.calendars.count + 1)", title, source: source, color: color)
        calendarList.calendars.append(record)
        return record
    }

    func updateCalendar(calendarIdentifier: String, changes: CalendarChanges) async throws -> CalendarRecord {
        let index = try calendarIndex(calendarIdentifier)
        if let title = changes.title { calendarList.calendars[index].title = title }
        if let color = changes.color { calendarList.calendars[index].color = color }
        return calendarList.calendars[index]
    }

    func deleteCalendar(calendarIdentifier: String) async throws -> CalendarRemoval {
        let index = try calendarIndex(calendarIdentifier)
        removedCalendars.append(calendarIdentifier)
        records.removeAll { $0.calendar.calendarIdentifier == calendarIdentifier }
        let removed = calendarList.calendars[index]
        if removed.allowedEntityTypes.contains("reminder") {
            return CalendarRemoval(calendar: removed, stillExists: true)
        }
        calendarList.calendars.remove(at: index)
        return CalendarRemoval(calendar: removed, stillExists: false)
    }

    func refreshSources() async throws { refreshes += 1 }

    func events(startDate: Date, endDate: Date, calendarIdentifiers: [String]?) async throws -> [EventSummary] {
        searches.append((startDate, endDate, calendarIdentifiers))
        if let unknown = calendarIdentifiers?.first(where: { identifier in
            !calendarList.calendars.contains { $0.calendarIdentifier == identifier }
        }) {
            throw ToolError.calendarNotFound(unknown)
        }
        if let searchDelay { try? await Task.sleep(for: searchDelay) }
        return records.filter { record in
            guard record.startDate < endDate, record.endDate > startDate || record.startDate >= startDate else {
                return false
            }
            return calendarIdentifiers.map { $0.contains(record.calendar.calendarIdentifier) } ?? true
        }.reversed().map(Fixtures.summary(of:))
    }

    func event(_ id: EventID) async throws -> EventRecord? {
        records.first { $0.id == id }
    }

    func event(calendarItemIdentifier: String) async throws -> EventRecord? {
        records.first { $0.calendarItemIdentifier == calendarItemIdentifier }
    }

    func events(externalIdentifier: String) async throws -> [EventRecord] {
        records.filter { $0.calendarItemExternalIdentifier == externalIdentifier }
    }

    func createEvent(_ changes: EventChanges) async throws -> EventRecord {
        created.append(changes)
        let identifier = changes.calendarIdentifier ?? calendarList.defaultCalendarForNewEvents ?? ""
        let calendar = calendarList.calendars.first { $0.calendarIdentifier == identifier }
        var record = EventRecord(
            id: EventID(eventIdentifier: "created-\(records.count + 1)"), title: "", startDate: .distantPast,
            endDate: .distantPast, timeZone: Fixtures.timeZone.identifier,
            calendar: CalendarReference(
                calendarIdentifier: identifier, title: calendar?.title ?? "",
                allowsContentModifications: calendar?.allowsContentModifications ?? false))
        Self.apply(changes, to: &record)
        if record.hasRecurrenceRules { record.id = EventID(eventIdentifier: record.id.eventIdentifier, occurrenceDate: record.startDate) }
        records.append(record)
        return record
    }

    func updateEvent(_ id: EventID, changes: EventChanges, span: EventSpan) async throws -> EventRecord {
        guard let index = records.firstIndex(where: { $0.id == id }) else { throw ToolError.eventNotFound(id) }
        updated.append((id, changes, span))
        if let identifier = changes.calendarIdentifier,
            let calendar = calendarList.calendars.first(where: { $0.calendarIdentifier == identifier })
        {
            records[index].calendar = CalendarReference(
                calendarIdentifier: identifier, title: calendar.title,
                allowsContentModifications: calendar.allowsContentModifications)
        }
        Self.apply(changes, to: &records[index])
        return records[index]
    }

    func deleteEvent(_ id: EventID, span: EventSpan) async throws -> EventRecord {
        guard let index = records.firstIndex(where: { $0.id == id }) else { throw ToolError.eventNotFound(id) }
        deleted.append((id, span))
        return records.remove(at: index)
    }

    private static func apply(_ changes: EventChanges, to record: inout EventRecord) {
        func applied<T>(_ edit: FieldEdit<T>, _ current: T?) -> T? {
            switch edit {
            case .unchanged: return current
            case .cleared: return nil
            case .set(let value): return value
            }
        }
        record.title = applied(changes.title, record.title) ?? record.title
        record.startDate = applied(changes.startDate, record.startDate) ?? record.startDate
        record.endDate = applied(changes.endDate, record.endDate) ?? record.endDate
        record.isAllDay = applied(changes.isAllDay, record.isAllDay) ?? record.isAllDay
        record.timeZone = applied(changes.timeZone, record.timeZone)
        if changes.location.isChanged {
            record.location = applied(changes.location, record.location)
            record.structuredLocation = record.location.map { StructuredLocation(title: $0) }
        }
        if changes.structuredLocation.isChanged {
            record.structuredLocation = applied(changes.structuredLocation, record.structuredLocation)
            record.location = record.structuredLocation?.title
        }
        record.url = applied(changes.url, record.url)
        record.notes = applied(changes.notes, record.notes)
        record.availability = applied(changes.availability, record.availability) ?? record.availability
        record.alarms = applied(changes.alarms, record.alarms) ?? []
        record.recurrenceRules = applied(changes.recurrenceRules, record.recurrenceRules) ?? []
    }
}

struct ToolResult: Sendable {
    var text: String
    var isError: Bool
    var objects: [TouchedObject] = []
    var failure: String?

    var json: [String: Any] {
        let start = text.hasPrefix("{") ? text.startIndex : (text.range(of: "\n\n{")?.lowerBound).map { text.index($0, offsetBy: 2) }
        guard let start, let data = String(text[start...]).data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }

    var notices: String {
        guard !text.hasPrefix("{"), let end = text.range(of: "\n\n{") else { return "" }
        return String(text[..<end.lowerBound])
    }
}

func call(
    _ name: String, _ arguments: [String: Value] = [:], store: FakeEventStore = FakeEventStore(),
    timeout: Duration = Configuration.callTimeout, scanBudget: Duration = Configuration.scanBudget
) async -> ToolResult {
    let tools = CalendarTools(
        store: store, calendar: Fixtures.calendar, timeout: timeout, scanBudget: scanBudget)
    let result = await tools.handle(.init(name: name, arguments: arguments))
    return ToolResult(text: result.text, isError: result.isError, objects: result.objects, failure: result.failure)
}

enum Fixtures {
    static let timeZone = TimeZone(identifier: "America/New_York")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    static let now = date(2026, 8, 9, 12, 0)

    static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(
            from: DateComponents(timeZone: timeZone, year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    static let icloud = SourceRecord(sourceIdentifier: "src-icloud", title: "iCloud", sourceType: "calDAV")
    static let subscribed = SourceRecord(sourceIdentifier: "src-subscribed", title: "Subscribed Calendars", sourceType: "subscribed")
    static let sources = [icloud, subscribed]

    static func calendar(
        _ identifier: String, _ title: String, source: SourceRecord = icloud, writable: Bool = true,
        color: ColorComponents? = ColorComponents(red: 0.2, green: 0.4, blue: 0.8)
    ) -> CalendarRecord {
        CalendarRecord(
            calendarIdentifier: identifier, title: title, type: writable ? "calDAV" : "subscription", color: color,
            allowsContentModifications: writable, isSubscribed: !writable, isImmutable: !writable,
            allowedEntityTypes: ["event"],
            supportedEventAvailabilities: writable ? ["busy", "free"] : [], source: source)
    }

    static let personal = calendar("cal-personal", "Personal")
    static let work = calendar("cal-work", "Work")
    static let holidays = calendar("cal-holidays", "Holidays", source: subscribed, writable: false)
    static let calendars = [personal, work, holidays]

    static func reference(_ calendar: CalendarRecord) -> CalendarReference {
        CalendarReference(
            calendarIdentifier: calendar.calendarIdentifier, title: calendar.title,
            allowsContentModifications: calendar.allowsContentModifications)
    }

    static func event(
        id: String, title: String, start: Date, end: Date, calendar: CalendarRecord = work,
        isAllDay: Bool = false, location: String? = nil, notes: String? = nil, url: String? = nil,
        alarms: [Alarm] = [], recurring: Bool = false, attendees: [Participant] = [],
        externalIdentifier: String? = nil
    ) -> EventRecord {
        EventRecord(
            id: EventID(eventIdentifier: id, occurrenceDate: recurring ? start : nil),
            calendarItemIdentifier: "item-\(id)", calendarItemExternalIdentifier: externalIdentifier ?? "ext-\(id)",
            title: title, startDate: start, endDate: end, isAllDay: isAllDay, timeZone: timeZone.identifier,
            calendar: reference(calendar), location: location,
            structuredLocation: location.map { StructuredLocation(title: $0) }, url: url, notes: notes,
            attendees: attendees, alarms: alarms,
            recurrenceRules: recurring ? [RecurrenceRule(frequency: "weekly")] : [])
    }

    static func summary(of record: EventRecord) -> EventSummary {
        EventSummary(
            id: record.id, calendarItemIdentifier: record.calendarItemIdentifier, title: record.title, startDate: record.startDate, endDate: record.endDate,
            isAllDay: record.isAllDay, calendar: record.calendar, location: record.location,
            hasRecurrenceRules: record.hasRecurrenceRules, status: record.status, availability: record.availability,
            notes: record.notes, url: record.url)
    }

    static let events: [EventRecord] = [
        event(
            id: "ev-past", title: "Quarterly review", start: date(2026, 8, 3, 9, 0), end: date(2026, 8, 3, 10, 30),
            location: "Room 2", notes: "Prepare Q2 figures.",
            attendees: [Participant(name: "Aurora Fakeperson", url: "mailto:aurora@example.com", participantStatus: "accepted")]),
        event(id: "ev-running", title: "Standup", start: date(2026, 8, 9, 11, 30), end: date(2026, 8, 9, 12, 30)),
        event(
            id: "ev-future", title: "Dentist", start: date(2026, 8, 12, 16, 0), end: date(2026, 8, 12, 16, 30),
            calendar: personal, location: "Clinic", alarms: [Alarm(relativeOffset: -3600)]),
        event(
            id: "ev-series", title: "Weekly sync", start: date(2026, 8, 14, 10, 0), end: date(2026, 8, 14, 10, 30),
            recurring: true),
        event(
            id: "ev-holiday", title: "Public holiday", start: date(2026, 8, 15), end: date(2026, 8, 15, 23, 59),
            calendar: holidays, isAllDay: true),
    ]
}
