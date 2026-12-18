import Foundation

public protocol EventStore: Sendable {
    func authorization() -> CalendarAuthorization

    func requestAccess() async throws -> CalendarAuthorization

    func sources() async throws -> [SourceRecord]

    func calendars(sourceIdentifiers: [String]?) async throws -> CalendarList

    func createCalendar(title: String, sourceIdentifier: String, color: ColorComponents?) async throws
        -> CalendarRecord

    func updateCalendar(calendarIdentifier: String, changes: CalendarChanges) async throws -> CalendarRecord

    func deleteCalendar(calendarIdentifier: String) async throws -> CalendarRemoval

    func refreshSources() async throws

    func events(startDate: Date, endDate: Date, calendarIdentifiers: [String]?) async throws
        -> [EventSummary]

    func event(_ id: EventID) async throws -> EventRecord?

    func event(calendarItemIdentifier: String) async throws -> EventRecord?

    func events(externalIdentifier: String) async throws -> [EventRecord]

    func createEvent(_ changes: EventChanges) async throws -> EventRecord

    func updateEvent(_ id: EventID, changes: EventChanges, span: EventSpan) async throws -> EventRecord

    func deleteEvent(_ id: EventID, span: EventSpan) async throws -> EventRecord
}

public struct CalendarRemoval: Sendable, Equatable {
    public var calendar: CalendarRecord
    public var stillExists: Bool

    public init(calendar: CalendarRecord, stillExists: Bool) {
        self.calendar = calendar
        self.stillExists = stillExists
    }
}
